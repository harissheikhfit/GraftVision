-- GraftVision migration
-- Task: PLATFORM-002
-- Purpose: Complete per-clinic operational overview plus platform user management
--   (list users, assign/remove PLATFORM_ADMIN and PLATFORM_SUPPORT roles).
--
-- The overview is a SECURITY DEFINER function, not a plain view, so the
-- PLATFORM_OWNER authority check runs on every call. Every projected column is
-- operational metadata: identifiers, statuses, plan limits, usage aggregates,
-- backup coverage, and payment standing. No patient, consultation, report, or
-- scan tables are referenced.
--
-- Role management is PLATFORM_OWNER-only (ADMIN-PERM-004). PLATFORM_OWNER can
-- never be granted through assign_platform_role: the only path to ownership is
-- the existing first-owner bootstrap. remove_platform_role refuses to leave the
-- platform without at least one active owner (FINAL_PLATFORM_OWNER_PROTECTED).
-- Reasons are blank-checked (1-1000 chars); role changes are idempotent
-- (already-assigned / not-assigned return is_new=false with no writes) and
-- write immutable platform_admin_history + audit_event rows.
--
-- Depends on 20260929240301 (platform_admin_history vocabulary) and the
-- entitlement/usage/backup contracts (platform_plan, clinic_subscription,
-- clinic_usage_current, clinic_backup_status).
-- Created UTC: 20260929240302
-- graftvision:dangerous-sql-approved task=PLATFORM-002
-- graftvision:dangerous-sql-reason Reviewed owner-only overview and platform role management: metadata-only projections, bootstrap-only ownership, immutable history, and audited role changes.
-- graftvision:corrective-plan Forward-fix from the reviewed platform-admin snapshot; historical migrations remain unchanged.

-- ---------------------------------------------------------------------------
-- platform_admin_history: role-management action vocabulary.
-- ---------------------------------------------------------------------------

alter table public.platform_admin_history
  drop constraint platform_admin_history_action_check,
  add constraint platform_admin_history_action_check
    check (action in (
      'owner_bootstrap', 'clinic_metadata_update', 'clinic_admin_assign',
      'clinic_admin_replace', 'clinic_admin_remove',
      'clinic_access_grant', 'clinic_access_suspend', 'clinic_access_block',
      'clinic_access_reactivate', 'clinic_plan_assign',
      'platform_role_assign', 'platform_role_remove'
    ));

-- ---------------------------------------------------------------------------
-- Complete per-clinic operational overview. Metadata only.
-- ---------------------------------------------------------------------------

create function graftvision_private.platform_clinic_overview(
  p_session_id uuid,
  p_provider_identity_id uuid
)
returns table (
  clinic_id uuid,
  name text,
  clinic_code text,
  status text,
  subscription_status text,
  plan_code text,
  plan_name text,
  billing_period text,
  onboarding_stage text,
  doctor_count integer,
  max_doctors integer,
  patient_count integer,
  max_patients integer,
  reports_generated integer,
  max_consultations_per_month integer,
  data_volume_bytes bigint,
  max_storage_bytes bigint,
  backup_coverage_pct numeric,
  last_successful_backup_at timestamptz,
  grace_until timestamptz,
  days_until_period_end integer
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'TENANT-ACCESS-002'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  return query
  select c.id, c.display_name, c.clinic_code, c.status,
    s.status, p.code, p.name, p.billing_period,
    r.state,
    u.doctor_count, p.max_doctors,
    u.patient_count, p.max_patients,
    u.reports_generated, p.max_consultations_per_month,
    u.storage_bytes, p.max_storage_bytes,
    b.coverage_pct, b.last_successful_backup_at,
    s.grace_until,
    case
      when s.current_period_end is null then null
      else (s.current_period_end::date - current_date)
    end
  from public.clinic c
  left join public.clinic_subscription s on s.clinic_id = c.id
  left join public.platform_plan p on p.id = s.plan_id
  left join public.clinic_onboarding_readiness r on r.clinic_id = c.id
  left join public.clinic_usage_current u on u.clinic_id = c.id
  left join public.clinic_backup_status b on b.clinic_id = c.id
  order by c.created_at, c.id;
end;
$$;

revoke all on function graftvision_private.platform_clinic_overview(uuid, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.platform_clinic_overview(uuid, uuid) is
  'PLATFORM-002: per-clinic operational overview for the platform owner. Metadata only: no patient, consultation, report, or scan tables are referenced.';

-- ---------------------------------------------------------------------------
-- Platform user listing (operational identity metadata only).
-- ---------------------------------------------------------------------------

create function graftvision_private.list_platform_users(
  p_session_id uuid,
  p_provider_identity_id uuid
)
returns table (
  id uuid,
  external_identity_id text,
  status text,
  role_codes text[],
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'TENANT-ACCESS-002'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  return query
  select u.id, u.external_identity_id, u.status,
    coalesce(
      (select array_agg(r.role_code order by r.role_code)
       from public.platform_user_role r
       where r.platform_user_id = u.id),
      '{}'::text[]
    ),
    u.created_at
  from public.platform_user u
  order by u.created_at, u.id;
end;
$$;

revoke all on function graftvision_private.list_platform_users(uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Platform role assignment / removal. Never PLATFORM_OWNER.
-- ---------------------------------------------------------------------------

create function graftvision_private.assign_platform_role(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_target_user_id uuid,
  p_role_code text,
  p_reason text
)
returns table (
  is_new boolean,
  platform_user_id uuid,
  role_code text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_target public.platform_user%rowtype;
begin
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;
  if p_reason is null
    or length(btrim(p_reason)) = 0
    or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'PLATFORM_ROLE_REASON_REQUIRED';
  end if;
  if p_role_code = 'PLATFORM_OWNER' then
    raise exception using errcode = '42501', message = 'PLATFORM_OWNER_GRANT_FORBIDDEN';
  end if;
  if p_role_code not in ('PLATFORM_ADMIN', 'PLATFORM_SUPPORT')
    or not exists (
      select 1 from public.role_definition d
      where d.role_code = p_role_code and d.role_type = 'platform'
    ) then
    raise exception using errcode = '22023', message = 'PLATFORM_ROLE_NOT_GRANTABLE';
  end if;

  select * into v_target
  from public.platform_user u
  where u.id = p_target_user_id
  for update;
  if not found or v_target.status <> 'active' then
    raise exception using errcode = '22023', message = 'PLATFORM_USER_NOT_AVAILABLE';
  end if;

  if exists (
    select 1 from public.platform_user_role r
    where r.platform_user_id = p_target_user_id and r.role_code = p_role_code
  ) then
    return query select false, p_target_user_id, p_role_code;
    return;
  end if;

  insert into public.platform_user_role(platform_user_id, role_code)
  values (p_target_user_id, p_role_code);

  insert into public.platform_admin_history(
    action, target_platform_user_id, actor_platform_user_id, reason_code
  ) values (
    'platform_role_assign', p_target_user_id, p_provider_identity_id, 'PLATFORM_ROLE_ASSIGNED'
  );

  insert into public.audit_event(
    audit_scope, actor_platform_user_id, actor_type, action, resource_type, resource_id,
    outcome, reason_code, source_application, metadata
  ) values (
    'platform', p_provider_identity_id, 'user', 'platform.admin', 'platform_user',
    p_target_user_id, 'success', 'PLATFORM_ROLE_ASSIGNED', 'database',
    jsonb_build_object('reason', p_reason, 'assigned_role', p_role_code)
  );

  return query select true, p_target_user_id, p_role_code;
end;
$$;

revoke all on function graftvision_private.assign_platform_role(uuid, uuid, uuid, text, text)
  from public, anon, authenticated;

create function graftvision_private.remove_platform_role(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_target_user_id uuid,
  p_role_code text,
  p_reason text
)
returns table (
  is_new boolean,
  platform_user_id uuid,
  role_code text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_target public.platform_user%rowtype;
  v_owner_count integer;
begin
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;
  if p_reason is null
    or length(btrim(p_reason)) = 0
    or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'PLATFORM_ROLE_REASON_REQUIRED';
  end if;
  if p_role_code = 'PLATFORM_OWNER' then
    raise exception using errcode = '42501', message = 'PLATFORM_OWNER_GRANT_FORBIDDEN';
  end if;
  if p_role_code not in ('PLATFORM_ADMIN', 'PLATFORM_SUPPORT') then
    raise exception using errcode = '22023', message = 'PLATFORM_ROLE_NOT_GRANTABLE';
  end if;

  select * into v_target
  from public.platform_user u
  where u.id = p_target_user_id
  for update;
  if not found then
    raise exception using errcode = '22023', message = 'PLATFORM_USER_NOT_FOUND';
  end if;

  if not exists (
    select 1 from public.platform_user_role r
    where r.platform_user_id = p_target_user_id and r.role_code = p_role_code
  ) then
    return query select false, p_target_user_id, p_role_code;
    return;
  end if;

  -- Ownership is never removable through this path, but guard the invariant
  -- explicitly: the platform must always keep at least one active owner.
  select count(*) into v_owner_count
  from public.platform_user u
  join public.platform_user_role r on r.platform_user_id = u.id
  where u.status = 'active' and r.role_code = 'PLATFORM_OWNER';
  if v_owner_count < 1 then
    raise exception using errcode = '42501', message = 'FINAL_PLATFORM_OWNER_PROTECTED';
  end if;

  delete from public.platform_user_role
  where platform_user_id = p_target_user_id and role_code = p_role_code;

  insert into public.platform_admin_history(
    action, target_platform_user_id, actor_platform_user_id, reason_code
  ) values (
    'platform_role_remove', p_target_user_id, p_provider_identity_id, 'PLATFORM_ROLE_REMOVED'
  );

  insert into public.audit_event(
    audit_scope, actor_platform_user_id, actor_type, action, resource_type, resource_id,
    outcome, reason_code, source_application, metadata
  ) values (
    'platform', p_provider_identity_id, 'user', 'platform.admin', 'platform_user',
    p_target_user_id, 'success', 'PLATFORM_ROLE_REMOVED', 'database',
    jsonb_build_object('reason', p_reason, 'removed_role', p_role_code)
  );

  return query select true, p_target_user_id, p_role_code;
end;
$$;

revoke all on function graftvision_private.remove_platform_role(uuid, uuid, uuid, text, text)
  from public, anon, authenticated;
