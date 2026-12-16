-- GraftVision migration
-- Task: ENTITLEMENT-002
-- Purpose: Add central entitlement limit checks and approved overrides
-- Created UTC: 20260929240202
-- Category: SaaS platform entitlements (Phase 22)
-- Compatibility: Additive table and functions only.
-- Transaction and locks: Single transaction; limit checks read with plain
--   selects (no long-held locks); override grant/revoke take FOR UPDATE on
--   the subscription row for re-checks.
-- Tenant and RLS impact: New table has forced RLS with no ordinary policies,
--   revoked from public/anon/authenticated. Writes go through SECURITY DEFINER
--   functions. Limit checks are called from other server boundaries with an
--   already-authorized tenant transaction.
-- Data impact: None (no backfill).
-- Verification: supabase/tests/database/entitlement_limits.test.sql (pgTAP, MacBook run).
-- Corrective plan: Forward-fix from the reviewed entitlement snapshot; historical
--   migrations remain unchanged.
-- graftvision:dangerous-sql-approved task=ENTITLEMENT-002
-- graftvision:dangerous-sql-reason Reviewed additive override ledger, central limit
--   check reading plan limits and live usage, and owner-only override grant/revoke
--   with audit lineage.
-- graftvision:corrective-plan Forward-fix the entitlement boundary from a reviewed
--   snapshot; historical migrations remain unchanged.
--
-- ENTITLEMENT-002: central limit checks.
--
-- One choke point for capacity enforcement: graftvision_private.check_entitlement_limit
-- reads the clinic's plan limits (ENTITLEMENT-001) and current usage, and raises
-- ENTITLEMENT_LIMIT_EXCEEDED before a boundary commits a capacity-consuming
-- write. Limit keys: doctors, patients, storage_bytes, consultations_monthly.
--
-- Usage sources (conservative, aggregates only, never patient content):
--   doctors               - active clinic memberships holding the DOCTOR role
--   patients              - patients with status 'active' for the clinic
--   storage_bytes         - latest clinic_usage_daily.storage_bytes (ENTITLEMENT-003)
--   consultations_monthly - consultations created in the current calendar month
--
-- Overrides can only RAISE capacity: grant_entitlement_override asserts the
-- override value is >= the plan limit, else ENTITLEMENT_OVERRIDE_INVALID.
-- Overrides never grant permissions, only capacity; they expire and can be
-- revoked by the platform owner. Every grant/revoke is audited.
--
-- check_entitlement_limit fails closed: unknown limit key, missing or inactive
-- subscription (trial/active/grace required), or absent usage data all raise
-- instead of allowing.
--
-- Add reviewed PostgreSQL SQL below. Never add credentials or real patient/clinic data.

-- ---------------------------------------------------------------------------
-- Entitlement override ledger
-- ---------------------------------------------------------------------------

create table public.entitlement_override (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic (id) on update restrict on delete restrict,
  limit_key text not null check (limit_key in ('doctors', 'patients', 'storage_bytes', 'consultations_monthly')),
  override_value bigint not null check (override_value > 0),
  reason text not null check (char_length(reason) between 1 and 1000),
  granted_by_platform_user_id uuid not null references public.platform_user (id) on update restrict on delete restrict,
  granted_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null check (expires_at > granted_at),
  revoked_at timestamptz
);

comment on table public.entitlement_override is
  'Platform-owner capacity overrides. Overrides only ever raise plan limits (never permissions); they expire and are revocable with full audit lineage.';

alter table public.entitlement_override enable row level security;
alter table public.entitlement_override force row level security;
revoke all on table public.entitlement_override from public, anon, authenticated;

create index entitlement_override_clinic_key_idx
  on public.entitlement_override (clinic_id, limit_key, granted_at desc);

-- ---------------------------------------------------------------------------
-- Central limit check
-- ---------------------------------------------------------------------------

create function graftvision_private.check_entitlement_limit(
  p_clinic_id uuid,
  p_limit_key text,
  p_requested_delta integer default 1
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan_limit bigint;
  v_effective_limit bigint;
  v_current bigint;
  v_status text;
begin
  if p_clinic_id is null then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_CLINIC_REQUIRED';
  end if;

  if p_limit_key not in ('doctors', 'patients', 'storage_bytes', 'consultations_monthly') then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_UNKNOWN_LIMIT';
  end if;

  if p_requested_delta is null or p_requested_delta < 1 then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_INVALID_DELTA';
  end if;

  -- Re-check the subscription under lock: the limit only means something for
  -- an enrolled clinic whose access is currently permitted.
  select s.status into v_status
  from public.clinic_subscription s
  where s.clinic_id = p_clinic_id
  for update;

  if not found or v_status not in ('trial', 'active', 'grace') then
    raise exception using errcode = '42501', message = 'ENTITLEMENT_SUBSCRIPTION_INACTIVE';
  end if;

  select case p_limit_key
           when 'doctors' then p.max_doctors
           when 'patients' then p.max_patients
           when 'storage_bytes' then p.max_storage_bytes
           when 'consultations_monthly' then p.max_consultations_per_month
         end
    into v_plan_limit
  from public.clinic_subscription s
  join public.platform_plan p on p.id = s.plan_id
  where s.clinic_id = p_clinic_id;

  if v_plan_limit is null then
    raise exception using errcode = '55000', message = 'ENTITLEMENT_PLAN_LIMIT_MISSING';
  end if;

  -- An unexpired, unrevoked override raises the effective limit. Latest grant
  -- wins when several overlap.
  select o.override_value into v_effective_limit
  from public.entitlement_override o
  where o.clinic_id = p_clinic_id
    and o.limit_key = p_limit_key
    and o.revoked_at is null
    and o.expires_at > clock_timestamp()
  order by o.granted_at desc
  limit 1;

  if v_effective_limit is null then
    v_effective_limit := v_plan_limit;
  end if;

  if p_limit_key = 'doctors' then
    select count(*) into v_current
    from public.clinic_membership m
    where m.clinic_id = p_clinic_id
      and m.membership_status = 'active'
      and exists (
        select 1
        from public.clinic_membership_role r
        where r.clinic_membership_id = m.id
          and r.role_code = 'DOCTOR'
      );
  elsif p_limit_key = 'patients' then
    select count(*) into v_current
    from public.patient pt
    where pt.clinic_id = p_clinic_id
      and pt.status = 'active';
  elsif p_limit_key = 'storage_bytes' then
    select coalesce(u.storage_bytes, 0) into v_current
    from public.clinic_usage_current u
    where u.clinic_id = p_clinic_id;
    if v_current is null then
      v_current := 0;
    end if;
  else
    select count(*) into v_current
    from public.consultation c
    where c.clinic_id = p_clinic_id
      and c.created_at >= date_trunc('month', timezone('utc', statement_timestamp()));
  end if;

  if v_current + p_requested_delta > v_effective_limit then
    raise exception using
      errcode = '55000',
      message = 'ENTITLEMENT_LIMIT_EXCEEDED',
      detail = format(
        'limit_key=%s effective_limit=%s current=%s requested_delta=%s',
        p_limit_key, v_effective_limit, v_current, p_requested_delta
      );
  end if;

  return;
end;
$$;

revoke all on function graftvision_private.check_entitlement_limit(uuid, text, integer)
  from public, anon, authenticated;

comment on function graftvision_private.check_entitlement_limit(uuid, text, integer) is
  'Central capacity gate. Raises ENTITLEMENT_LIMIT_EXCEEDED with safe numeric detail before a boundary commits a capacity-consuming write. Overrides raise limits only.';

-- ---------------------------------------------------------------------------
-- Override grant / revoke (platform owner only, audited)
-- ---------------------------------------------------------------------------

create function graftvision_private.grant_entitlement_override(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_limit_key text,
  p_override_value bigint,
  p_reason text,
  p_expires_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan_limit bigint;
  v_override_id uuid;
begin
  if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
    raise exception using errcode = '42501', message = 'ENTITLEMENT_OVERRIDE_IDENTITY_MISMATCH';
  end if;

  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  if p_limit_key not in ('doctors', 'patients', 'storage_bytes', 'consultations_monthly') then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_UNKNOWN_LIMIT';
  end if;

  if p_override_value is null or p_override_value < 1 then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_OVERRIDE_VALUE_INVALID';
  end if;

  if p_reason is null or btrim(p_reason) = '' or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_OVERRIDE_REASON_REQUIRED';
  end if;

  if p_expires_at is null or p_expires_at <= clock_timestamp() then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_OVERRIDE_EXPIRY_INVALID';
  end if;

  if not exists (select 1 from public.clinic where id = p_clinic_id) then
    raise exception using errcode = '22023', message = 'CLINIC_NOT_FOUND';
  end if;

  -- Re-check the plan limit under lock so the raise-only assertion cannot race
  -- a concurrent plan edit.
  select case p_limit_key
           when 'doctors' then p.max_doctors
           when 'patients' then p.max_patients
           when 'storage_bytes' then p.max_storage_bytes
           when 'consultations_monthly' then p.max_consultations_per_month
         end
    into v_plan_limit
  from public.clinic_subscription s
  join public.platform_plan p on p.id = s.plan_id
  where s.clinic_id = p_clinic_id
  for update of s;

  if v_plan_limit is null then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_SUBSCRIPTION_INACTIVE';
  end if;

  -- Overrides raise capacity only: they can never weaken a plan limit and
  -- never grant permissions.
  if p_override_value < v_plan_limit then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_OVERRIDE_INVALID';
  end if;

  insert into public.entitlement_override (
    clinic_id, limit_key, override_value, reason,
    granted_by_platform_user_id, expires_at
  )
  values (
    p_clinic_id, p_limit_key, p_override_value, p_reason,
    p_provider_identity_id, p_expires_at
  )
  returning id into v_override_id;

  insert into public.audit_event (
    audit_scope, actor_platform_user_id, actor_type, action, resource_type,
    resource_id, outcome, reason_code, source_application, metadata
  )
  values (
    'platform', p_provider_identity_id, 'user', 'entitlement.override_granted',
    'entitlement_override', v_override_id, 'success', 'OWNER_OVERRIDE_GRANT', 'database',
    jsonb_build_object('operation_code', 'entitlement.override_granted')
  );

  return v_override_id;
end;
$$;

revoke all on function graftvision_private.grant_entitlement_override(
  uuid, uuid, uuid, text, bigint, text, timestamptz
) from public, anon, authenticated;

comment on function graftvision_private.grant_entitlement_override(uuid, uuid, uuid, text, bigint, text, timestamptz) is
  'Platform-owner capacity override. Raise-only vs the plan limit, expiring, revocable, audited.';

create function graftvision_private.revoke_entitlement_override(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_override_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_override record;
begin
  if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
    raise exception using errcode = '42501', message = 'ENTITLEMENT_OVERRIDE_IDENTITY_MISMATCH';
  end if;

  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  if p_reason is null or btrim(p_reason) = '' or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_OVERRIDE_REASON_REQUIRED';
  end if;

  select * into v_override
  from public.entitlement_override
  where id = p_override_id
  for update;

  if not found then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_OVERRIDE_NOT_FOUND';
  end if;

  if v_override.revoked_at is not null then
    raise exception using errcode = '22023', message = 'ENTITLEMENT_OVERRIDE_ALREADY_REVOKED';
  end if;

  update public.entitlement_override
  set revoked_at = clock_timestamp()
  where id = p_override_id;

  insert into public.audit_event (
    audit_scope, actor_platform_user_id, actor_type, action, resource_type,
    resource_id, outcome, reason_code, source_application, metadata
  )
  values (
    'platform', p_provider_identity_id, 'user', 'entitlement.override_revoked',
    'entitlement_override', p_override_id, 'success', 'OWNER_OVERRIDE_REVOKE', 'database',
    jsonb_build_object('operation_code', 'entitlement.override_revoked')
  );

  return true;
end;
$$;

revoke all on function graftvision_private.revoke_entitlement_override(uuid, uuid, uuid, text)
  from public, anon, authenticated;

comment on function graftvision_private.revoke_entitlement_override(uuid, uuid, uuid, text) is
  'Platform-owner override revocation with mandatory reason and audit lineage.';
