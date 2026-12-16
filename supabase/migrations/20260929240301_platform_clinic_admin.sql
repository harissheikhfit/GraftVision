-- GraftVision migration
-- Task: PLATFORM-001
-- Purpose: Owner-controlled clinic list/detail, access lifecycle (grant/suspend/block/reactivate), and plan assignment.
--
-- All functions are PLATFORM_OWNER-only through has_platform_owner_admin_authority and run as
-- SECURITY DEFINER with an empty search_path. Projections are operational metadata only: no
-- patient, consultation, report, or scan columns appear anywhere.
--
-- Step-up consideration: grant/suspend/block/reactivate and plan assignment are
-- destructive-ish. This codebase has no separate step-up token; the step-up is the
-- platform-authority-scope session itself: has_platform_owner_admin_authority requires the
-- caller's application session to carry authority_scope='platform' AND a live PLATFORM_OWNER
-- role. Clinic-scoped sessions can never satisfy it, so the elevation boundary is the
-- platform login. Every transition is fail-closed, takes FOR UPDATE locks, blank-checks the
-- 1-1000 character operator reason, writes immutable clinic_status_history +
-- platform_admin_history + audit_event rows, and is idempotent (already-in-target-state
-- returns is_new=false with no writes).
--
-- Depends on the entitlement catalogue (20260929240201: platform_plan, clinic_subscription),
-- the usage view (20260929240203: clinic_usage_current), and the backup contract
-- (public.clinic_backup_status). The backup table is referenced by the detail projection;
-- if the backup migration has not landed this migration fails loudly at first call.
-- Created UTC: 20260929240301
-- graftvision:dangerous-sql-approved task=PLATFORM-001
-- graftvision:dangerous-sql-reason Reviewed owner-only clinic administration: metadata-only projections, controlled status transitions with immutable history, and audited plan assignment.
-- graftvision:corrective-plan Forward-fix from the reviewed platform-admin snapshot; historical migrations remain unchanged.

-- ---------------------------------------------------------------------------
-- Extend the clinic status vocabulary with 'blocked' (owner-only abuse hold).
-- Additive constraint changes only; existing rows are unaffected.
-- ---------------------------------------------------------------------------

alter table public.clinic
  drop constraint clinic_status_check,
  add constraint clinic_status_check
    check (status in ('active', 'suspended', 'inactive', 'blocked'));

alter table public.clinic_status_history
  drop constraint clinic_status_history_new_status_check,
  add constraint clinic_status_history_new_status_check
    check (new_status in ('active', 'suspended', 'inactive', 'blocked'));

alter table public.clinic_status_history
  drop constraint clinic_status_history_previous_status_check,
  add constraint clinic_status_history_previous_status_check
    check (previous_status is null or previous_status in ('active', 'suspended', 'inactive', 'blocked'));

alter table public.clinic_status_history
  drop constraint clinic_status_history_reason_code_check,
  add constraint clinic_status_history_reason_code_check
    check (
      reason_code in (
        'PLATFORM_APPROVED',
        'OPERATIONAL_HOLD',
        'OPERATIONAL_RESOLVED',
        'PLATFORM_INACTIVATED',
        'PLATFORM_BLOCKED'
      )
    );

-- ---------------------------------------------------------------------------
-- platform_admin_history: new action vocabulary for access lifecycle + plans.
-- ---------------------------------------------------------------------------

alter table public.platform_admin_history
  drop constraint platform_admin_history_action_check,
  add constraint platform_admin_history_action_check
    check (action in (
      'owner_bootstrap', 'clinic_metadata_update', 'clinic_admin_assign',
      'clinic_admin_replace', 'clinic_admin_remove',
      'clinic_access_grant', 'clinic_access_suspend', 'clinic_access_block',
      'clinic_access_reactivate', 'clinic_plan_assign'
    ));

-- ---------------------------------------------------------------------------
-- Audit metadata validator: allow a free-text operator 'reason' (1-1000 chars)
-- and the 'plan_code' / 'previous_plan_code' code fields. Strict superset of
-- the 20260801000015 validator: every previously allowed key keeps its rule.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_metadata(candidate jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  metadata_key text;
  metadata_value jsonb;
begin
  if candidate is null
    or jsonb_typeof(candidate) <> 'object'
    or octet_length(convert_to(candidate::text, 'UTF8')) > 2048 then
    return false;
  end if;

  for metadata_key, metadata_value in
    select key, value from jsonb_each(candidate)
  loop
    case metadata_key
      when 'affected_count', 'current_revision', 'expected_revision', 'new_version', 'result_revision' then
        if jsonb_typeof(metadata_value) <> 'number'
          or metadata_value::text !~ '^[0-9]{1,7}$'
          or metadata_value::text::bigint > 1000000 then
          return false;
        end if;
      when 'changed_fields' then
        if jsonb_typeof(metadata_value) <> 'array'
          or jsonb_array_length(metadata_value) > 32
          or exists (
            select 1
            from jsonb_array_elements(metadata_value) as item(value)
            where jsonb_typeof(item.value) <> 'string'
              or item.value #>> '{}' !~ '^[a-z][a-z0-9_]{0,62}$'
          ) then
          return false;
        end if;
      when 'scan_session_id', 'asset_id' then
        if jsonb_typeof(metadata_value) <> 'string'
          or metadata_value #>> '{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
          return false;
        end if;
      when 'assigned_role', 'capture_step', 'device_label', 'error_code', 'new_status',
           'operation_code', 'outcome_code', 'override_reason_code', 'policy_decision_code',
           'plan_code', 'previous_plan_code', 'previous_status', 'prior_quality_state',
           'quality_state', 'removed_role',
           'reason_code', 'route_family', 'storage_object_class', 'validator_version' then
        if jsonb_typeof(metadata_value) <> 'string'
          or metadata_value #>> '{}' !~ '^[A-Za-z][A-Za-z0-9_.:-]{0,63}$' then
          return false;
        end if;
      when 'reason' then
        if jsonb_typeof(metadata_value) <> 'string'
          or length(btrim(metadata_value #>> '{}')) = 0
          or length(metadata_value #>> '{}') > 1000 then
          return false;
        end if;
      else
        return false;
    end case;
  end loop;

  return true;
exception
  when others then
    return false;
end;
$$;

revoke all on function graftvision_private.is_valid_audit_metadata(jsonb)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Metadata-only clinic list for the platform owner.
-- ---------------------------------------------------------------------------

create function graftvision_private.list_clinics_for_platform(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_status_filter text default null
)
returns table (
  clinic_id uuid,
  name text,
  status text,
  subscription_status text,
  plan_code text,
  billing_period text,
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
  if p_status_filter is not null
    and p_status_filter not in ('active', 'suspended', 'inactive', 'blocked') then
    raise exception using errcode = '22023', message = 'INVALID_STATUS_FILTER';
  end if;

  return query
  select c.id, c.display_name, c.status, s.status, p.code, p.billing_period, c.created_at
  from public.clinic c
  left join public.clinic_subscription s on s.clinic_id = c.id
  left join public.platform_plan p on p.id = s.plan_id
  where p_status_filter is null or c.status = p_status_filter
  order by c.created_at, c.id;
end;
$$;

revoke all on function graftvision_private.list_clinics_for_platform(uuid, uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Metadata-only clinic detail: plan limits, current usage, backup coverage,
-- and payment standing. No patient or clinical content.
-- ---------------------------------------------------------------------------

create function graftvision_private.get_clinic_detail_for_platform(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid
)
returns table (
  clinic_id uuid,
  name text,
  clinic_code text,
  status text,
  timezone text,
  created_at timestamptz,
  subscription_status text,
  plan_code text,
  plan_name text,
  billing_period text,
  max_doctors integer,
  max_patients integer,
  max_storage_bytes bigint,
  max_consultations_per_month integer,
  current_period_start timestamptz,
  current_period_end timestamptz,
  grace_until timestamptz,
  doctor_count integer,
  patient_count integer,
  reports_generated integer,
  data_volume_bytes bigint,
  backup_coverage_pct numeric,
  last_successful_backup_at timestamptz,
  consecutive_backup_failures integer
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
  if not exists (select 1 from public.clinic c where c.id = p_clinic_id) then
    raise exception using errcode = '22023', message = 'CLINIC_NOT_FOUND';
  end if;

  return query
  select c.id, c.display_name, c.clinic_code, c.status, c.timezone, c.created_at,
    s.status, p.code, p.name, p.billing_period,
    p.max_doctors, p.max_patients, p.max_storage_bytes, p.max_consultations_per_month,
    s.current_period_start, s.current_period_end, s.grace_until,
    u.doctor_count, u.patient_count, u.reports_generated, u.storage_bytes,
    b.coverage_pct, b.last_successful_backup_at, b.consecutive_failures
  from public.clinic c
  left join public.clinic_subscription s on s.clinic_id = c.id
  left join public.platform_plan p on p.id = s.plan_id
  left join public.clinic_usage_current u on u.clinic_id = c.id
  left join public.clinic_backup_status b on b.clinic_id = c.id
  where c.id = p_clinic_id;
end;
$$;

revoke all on function graftvision_private.get_clinic_detail_for_platform(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Shared access-transition engine. The four public wrappers below pin the
-- allowed from-states, history reason codes, and audit reason codes.
-- ---------------------------------------------------------------------------

create function graftvision_private.platform_transition_clinic_access(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_target_status text,
  p_allowed_from_statuses text[],
  p_history_reason_code text,
  p_admin_action text,
  p_audit_reason_code text,
  p_reason text
)
returns table (
  is_new boolean,
  clinic_id uuid,
  previous_status text,
  new_status text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_current public.clinic%rowtype;
  v_audit_id uuid;
begin
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-007'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;
  if p_reason is null
    or length(btrim(p_reason)) = 0
    or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'CLINIC_ACCESS_REASON_REQUIRED';
  end if;

  select * into v_current from public.clinic where id = p_clinic_id for update;
  if not found then
    raise exception using errcode = '22023', message = 'CLINIC_NOT_FOUND';
  end if;

  if v_current.status = p_target_status then
    return query select false, v_current.id, v_current.status, v_current.status;
    return;
  end if;

  if not (v_current.status = any (p_allowed_from_statuses)) then
    raise exception using errcode = '22023', message = 'CLINIC_ACCESS_TRANSITION_INVALID';
  end if;

  perform set_config('graftvision.clinic_lifecycle_controlled', 'on', true);
  update public.clinic
  set status = p_target_status,
      updated_at = timezone('utc', statement_timestamp())
  where id = p_clinic_id;
  perform set_config('graftvision.clinic_lifecycle_controlled', 'off', true);

  insert into public.audit_event(
    audit_scope, actor_platform_user_id, actor_type, action, resource_type, resource_id,
    outcome, reason_code, source_application, metadata
  ) values (
    'platform', p_provider_identity_id, 'user', 'platform.admin', 'clinic', p_clinic_id,
    'success', p_audit_reason_code, 'database',
    jsonb_build_object(
      'reason', p_reason,
      'previous_status', v_current.status,
      'new_status', p_target_status
    )
  ) returning id into v_audit_id;

  insert into public.clinic_status_history(
    clinic_id, previous_status, new_status, reason_code, actor_platform_user_id, audit_event_id
  ) values (
    p_clinic_id, v_current.status, p_target_status,
    p_history_reason_code, p_provider_identity_id, v_audit_id
  );

  insert into public.platform_admin_history(
    action, clinic_id, actor_platform_user_id, reason_code
  ) values (
    p_admin_action, p_clinic_id, p_provider_identity_id, p_audit_reason_code
  );

  return query select true, p_clinic_id, v_current.status, p_target_status;
end;
$$;

revoke all on function graftvision_private.platform_transition_clinic_access(
  uuid, uuid, uuid, text, text[], text, text, text, text
) from public, anon, authenticated;

create function graftvision_private.platform_grant_clinic_access(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_reason text
)
returns table (
  is_new boolean,
  clinic_id uuid,
  previous_status text,
  new_status text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  return query select t.is_new, t.clinic_id, t.previous_status, t.new_status
  from graftvision_private.platform_transition_clinic_access(
    p_session_id, p_provider_identity_id, p_clinic_id,
    'active', array['inactive'],
    'PLATFORM_APPROVED', 'clinic_access_grant', 'CLINIC_ACCESS_GRANTED', p_reason
  ) as t;
end;
$$;

revoke all on function graftvision_private.platform_grant_clinic_access(uuid, uuid, uuid, text)
  from public, anon, authenticated;

create function graftvision_private.platform_suspend_clinic(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_reason text
)
returns table (
  is_new boolean,
  clinic_id uuid,
  previous_status text,
  new_status text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  return query select t.is_new, t.clinic_id, t.previous_status, t.new_status
  from graftvision_private.platform_transition_clinic_access(
    p_session_id, p_provider_identity_id, p_clinic_id,
    'suspended', array['active'],
    'OPERATIONAL_HOLD', 'clinic_access_suspend', 'CLINIC_ACCESS_SUSPENDED', p_reason
  ) as t;
end;
$$;

revoke all on function graftvision_private.platform_suspend_clinic(uuid, uuid, uuid, text)
  from public, anon, authenticated;

create function graftvision_private.platform_block_clinic(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_reason text
)
returns table (
  is_new boolean,
  clinic_id uuid,
  previous_status text,
  new_status text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  return query select t.is_new, t.clinic_id, t.previous_status, t.new_status
  from graftvision_private.platform_transition_clinic_access(
    p_session_id, p_provider_identity_id, p_clinic_id,
    'blocked', array['active', 'suspended'],
    'PLATFORM_BLOCKED', 'clinic_access_block', 'CLINIC_ACCESS_BLOCKED', p_reason
  ) as t;
end;
$$;

revoke all on function graftvision_private.platform_block_clinic(uuid, uuid, uuid, text)
  from public, anon, authenticated;

create function graftvision_private.platform_reactivate_clinic(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_reason text
)
returns table (
  is_new boolean,
  clinic_id uuid,
  previous_status text,
  new_status text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  return query select t.is_new, t.clinic_id, t.previous_status, t.new_status
  from graftvision_private.platform_transition_clinic_access(
    p_session_id, p_provider_identity_id, p_clinic_id,
    'active', array['suspended', 'blocked'],
    'OPERATIONAL_RESOLVED', 'clinic_access_reactivate', 'CLINIC_ACCESS_REINSTATED', p_reason
  ) as t;
end;
$$;

revoke all on function graftvision_private.platform_reactivate_clinic(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Plan assignment. Deactivated plans cannot be assigned. Idempotent when the
-- clinic already sits on the requested plan.
-- ---------------------------------------------------------------------------

create function graftvision_private.platform_assign_plan(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_plan_code text,
  p_reason text
)
returns table (
  is_new boolean,
  clinic_id uuid,
  plan_code text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan public.platform_plan%rowtype;
  v_current_plan_id uuid;
  v_current_plan_code text;
begin
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-007'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;
  if p_reason is null
    or length(btrim(p_reason)) = 0
    or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'CLINIC_PLAN_REASON_REQUIRED';
  end if;

  select * into v_plan
  from public.platform_plan p
  where p.code = p_plan_code
  for update;
  if not found or not v_plan.is_active then
    raise exception using errcode = '22023', message = 'PLATFORM_PLAN_NOT_AVAILABLE';
  end if;

  perform 1 from public.clinic c where c.id = p_clinic_id for update;
  if not found then
    raise exception using errcode = '22023', message = 'CLINIC_NOT_FOUND';
  end if;

  select s.plan_id into v_current_plan_id
  from public.clinic_subscription s
  where s.clinic_id = p_clinic_id
  for update;
  if not found then
    raise exception using errcode = '22023', message = 'CLINIC_SUBSCRIPTION_MISSING';
  end if;

  if v_current_plan_id = v_plan.id then
    return query select false, p_clinic_id, v_plan.code;
    return;
  end if;

  select p.code into v_current_plan_code
  from public.platform_plan p
  where p.id = v_current_plan_id;

  update public.clinic_subscription
  set plan_id = v_plan.id,
      updated_at = timezone('utc', statement_timestamp())
  where clinic_id = p_clinic_id;

  insert into public.platform_admin_history(
    action, clinic_id, actor_platform_user_id, reason_code
  ) values (
    'clinic_plan_assign', p_clinic_id, p_provider_identity_id, 'CLINIC_PLAN_ASSIGNED'
  );

  insert into public.audit_event(
    audit_scope, actor_platform_user_id, actor_type, action, resource_type, resource_id,
    outcome, reason_code, source_application, metadata
  ) values (
    'platform', p_provider_identity_id, 'user', 'platform.admin', 'clinic_subscription',
    p_clinic_id, 'success', 'CLINIC_PLAN_ASSIGNED', 'database',
    jsonb_build_object(
      'reason', p_reason,
      'plan_code', v_plan.code,
      'previous_plan_code', v_current_plan_code
    )
  );

  return query select true, p_clinic_id, v_plan.code;
end;
$$;

revoke all on function graftvision_private.platform_assign_plan(uuid, uuid, uuid, text, text)
  from public, anon, authenticated;
