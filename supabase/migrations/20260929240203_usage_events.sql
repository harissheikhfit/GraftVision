-- GraftVision migration
-- Task: ENTITLEMENT-003
-- Purpose: Add clinic usage daily aggregates and idempotent usage events
-- Created UTC: 20260929240203
-- Category: SaaS platform usage (Phase 22)
-- Compatibility: Additive table, view, and functions only.
-- Transaction and locks: Single transaction; usage events use INSERT .. ON
--   CONFLICT (no row lock needed for the upsert).
-- Tenant and RLS impact: New table has forced RLS with no ordinary policies,
--   revoked from public/anon/authenticated. Reads and writes go through
--   SECURITY DEFINER functions that enforce clinic scope or platform-owner
--   authority in SQL. The view carries no RLS of its own and is only read
--   through those functions.
-- Data impact: None (no backfill).
-- Verification: supabase/tests/database/usage_events.test.sql (pgTAP, MacBook run).
-- Corrective plan: Forward-fix from the reviewed entitlement snapshot; historical
--   migrations remain unchanged.
-- graftvision:dangerous-sql-approved task=ENTITLEMENT-003
-- graftvision:dangerous-sql-reason Reviewed additive usage aggregate table and
--   view, idempotent upsert with monotonic guards, and clinic-scoped vs
--   platform-owner read paths.
-- graftvision:corrective-plan Forward-fix the entitlement boundary from a reviewed
--   snapshot; historical migrations remain unchanged.
--
-- ENTITLEMENT-003: usage events and aggregates.
--
-- public.clinic_usage_daily stores one aggregate row per clinic per day:
-- doctor_count, patient_count, reports_generated, storage_bytes. These are
-- operational aggregates only — the table carries no patient identifiers, no
-- clinical content, and no finance data. There is no finance ledger anywhere
-- in the entitlement design (explicit TASKS.md exclusion).
--
-- public.clinic_usage_current is the latest row per clinic, feeding the owner
-- overview (per-clinic usage vs plan limits) and the storage_bytes limit check
-- in ENTITLEMENT-002.
--
-- record_usage_event upserts idempotently (same clinic + day re-record
-- overwrites), rejects negative values, and is callable by a clinic-scoped
-- session for its own clinic or by the platform owner for any clinic.
--
-- Add reviewed PostgreSQL SQL below. Never add credentials or real patient/clinic data.

-- ---------------------------------------------------------------------------
-- Daily usage aggregates (no patient content, no finance data)
-- ---------------------------------------------------------------------------

create table public.clinic_usage_daily (
  clinic_id uuid not null references public.clinic (id) on update restrict on delete restrict,
  usage_date date not null,
  doctor_count integer not null check (doctor_count >= 0),
  patient_count integer not null check (patient_count >= 0),
  reports_generated integer not null check (reports_generated >= 0),
  storage_bytes bigint not null check (storage_bytes >= 0),
  constraint clinic_usage_daily_pk primary key (clinic_id, usage_date)
);

comment on table public.clinic_usage_daily is
  'Per-clinic per-day operational aggregates (doctors, patients, reports, storage bytes). Aggregates only: no patient identifiers, no clinical content, no finance data.';

alter table public.clinic_usage_daily enable row level security;
alter table public.clinic_usage_daily force row level security;
revoke all on table public.clinic_usage_daily from public, anon, authenticated;

create view public.clinic_usage_current as
select distinct on (d.clinic_id)
  d.clinic_id,
  d.usage_date,
  d.doctor_count,
  d.patient_count,
  d.reports_generated,
  d.storage_bytes
from public.clinic_usage_daily d
order by d.clinic_id, d.usage_date desc;

comment on view public.clinic_usage_current is
  'Latest usage aggregate row per clinic. Read only through controlled entitlement functions.';

revoke all on table public.clinic_usage_current from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Clinic scope helper: valid clinic session for exactly this clinic
-- ---------------------------------------------------------------------------

create function graftvision_private.require_clinic_session_scope(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session record;
begin
  if p_session_id is null or p_provider_identity_id is null or p_clinic_id is null then
    raise exception using errcode = '42501', message = 'USAGE_SCOPE_REQUIRED';
  end if;

  if not graftvision_private.validate_application_session(p_session_id) then
    raise exception using errcode = '42501', message = 'USAGE_SESSION_INVALID';
  end if;

  select * into v_session
  from public.application_session
  where id = p_session_id;

  if not found
    or v_session.platform_user_id <> p_provider_identity_id
    or v_session.authority_scope <> 'clinic'
    or v_session.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'USAGE_SCOPE_DENIED';
  end if;

  return;
end;
$$;

revoke all on function graftvision_private.require_clinic_session_scope(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- record_usage_event: idempotent upsert
-- ---------------------------------------------------------------------------

create function graftvision_private.record_usage_event(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_usage_date date,
  p_doctors integer,
  p_patients integer,
  p_reports integer,
  p_storage_bytes bigint
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_is_owner boolean;
  v_session record;
begin
  -- Authority: a clinic-scoped session for this clinic, or the platform owner.
  -- Inspect the session scope first so clinic sessions never pay for the
  -- cross-scope owner check.
  if p_session_id is not null and p_provider_identity_id is not null
    and graftvision_private.validate_application_session(p_session_id) then
    select * into v_session
    from public.application_session
    where id = p_session_id;
    if found
      and v_session.platform_user_id = p_provider_identity_id
      and v_session.authority_scope = 'clinic'
      and v_session.clinic_id = p_clinic_id then
      v_is_owner := false;
    else
      v_is_owner :=
        graftvision_private.current_platform_user_id() is not distinct from p_provider_identity_id
        and graftvision_private.has_platform_owner_admin_authority(
          p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
        );
      if not v_is_owner then
        raise exception using errcode = '42501', message = 'USAGE_SCOPE_DENIED';
      end if;
    end if;
  else
    v_is_owner := false;
  end if;

  if not v_is_owner then
    perform graftvision_private.require_clinic_session_scope(
      p_session_id, p_provider_identity_id, p_clinic_id
    );
  end if;

  if p_clinic_id is null then
    raise exception using errcode = '22023', message = 'USAGE_CLINIC_REQUIRED';
  end if;

  if p_usage_date is null or p_usage_date > (timezone('utc', statement_timestamp()))::date then
    raise exception using errcode = '22023', message = 'USAGE_DATE_INVALID';
  end if;

  -- Monotonic guard: aggregates cannot go negative.
  if p_doctors is null or p_doctors < 0
    or p_patients is null or p_patients < 0
    or p_reports is null or p_reports < 0
    or p_storage_bytes is null or p_storage_bytes < 0 then
    raise exception using errcode = '22023', message = 'USAGE_VALUE_NEGATIVE';
  end if;

  if not exists (select 1 from public.clinic where id = p_clinic_id) then
    raise exception using errcode = '22023', message = 'CLINIC_NOT_FOUND';
  end if;

  insert into public.clinic_usage_daily as d (
    clinic_id, usage_date, doctor_count, patient_count, reports_generated, storage_bytes
  )
  values (
    p_clinic_id, p_usage_date, p_doctors, p_patients, p_reports, p_storage_bytes
  )
  on conflict (clinic_id, usage_date)
  do update set
    doctor_count = excluded.doctor_count,
    patient_count = excluded.patient_count,
    reports_generated = excluded.reports_generated,
    storage_bytes = excluded.storage_bytes;

  -- Audit-safe: the event carries counts only, never patient content.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action, resource_type,
    outcome, source_application, metadata
  )
  values (
    'clinic', p_clinic_id, p_provider_identity_id,
    case when p_provider_identity_id is null then 'system' else 'user' end,
    'usage.recorded', 'clinic_usage_daily', 'success', 'database',
    jsonb_build_object('affected_count', 1)
  );
end;
$$;

revoke all on function graftvision_private.record_usage_event(
  uuid, uuid, uuid, date, integer, integer, integer, bigint
) from public, anon, authenticated;

comment on function graftvision_private.record_usage_event(uuid, uuid, uuid, date, integer, integer, integer, bigint) is
  'Idempotent daily usage upsert. Same clinic + day re-record overwrites; negative values rejected; aggregates only.';

-- ---------------------------------------------------------------------------
-- Read paths: clinic-scoped current usage, platform overview
-- ---------------------------------------------------------------------------

create function graftvision_private.read_clinic_usage_current(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid
)
returns table (
  usage_date date,
  doctor_count integer,
  patient_count integer,
  reports_generated integer,
  storage_bytes bigint
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_is_owner boolean;
begin
  v_is_owner :=
    p_session_id is not null
    and graftvision_private.current_platform_user_id() is not distinct from p_provider_identity_id
    and graftvision_private.has_platform_owner_admin_authority(
      p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
    );

  if not v_is_owner then
    perform graftvision_private.require_clinic_session_scope(
      p_session_id, p_provider_identity_id, p_clinic_id
    );
  end if;

  return query
  select u.usage_date, u.doctor_count, u.patient_count, u.reports_generated, u.storage_bytes
  from public.clinic_usage_current u
  where u.clinic_id = p_clinic_id;
end;
$$;

revoke all on function graftvision_private.read_clinic_usage_current(uuid, uuid, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.read_clinic_usage_current(uuid, uuid, uuid) is
  'Latest usage aggregates for one clinic. Clinic-scoped callers see only their own clinic.';

create function graftvision_private.read_platform_usage_overview(
  p_session_id uuid,
  p_provider_identity_id uuid
)
returns table (
  clinic_id uuid,
  usage_date date,
  doctor_count integer,
  patient_count integer,
  reports_generated integer,
  storage_bytes bigint
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
    raise exception using errcode = '42501', message = 'USAGE_READ_IDENTITY_MISMATCH';
  end if;

  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  return query
  select u.clinic_id, u.usage_date, u.doctor_count, u.patient_count,
         u.reports_generated, u.storage_bytes
  from public.clinic_usage_current u
  order by u.clinic_id;
end;
$$;

revoke all on function graftvision_private.read_platform_usage_overview(uuid, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.read_platform_usage_overview(uuid, uuid) is
  'Platform-owner usage overview: latest aggregate row per clinic (operational metadata only).';
