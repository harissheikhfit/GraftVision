-- GraftVision migration
-- Task: APPROVAL-002
-- Purpose: Reusable Doctor approval domain with exact source/dependency revisions,
--   actor/time evidence, and the submit/approve/reject/amend/supersede state machine.
-- Created UTC: 20260928125718
-- Compatibility: Additive only. No role or permission catalogue changes. Audit action
--   and resource catalogues are extended additively for the approval domain.
-- Security: Every transition asserts verified Doctor authority in the request clinic;
--   tenant derives from trusted session context; RLS is forced with deny-all; the
--   controlled functions are SECURITY DEFINER with a pinned empty search path and
--   revoked public execution; direct table mutation is denied by a controlled trigger.
-- Transaction and locks: Approval rows are locked FOR UPDATE; partial unique indexes
--   serialize concurrent open and approved requests per resource root; idempotency
--   keys make operation retries safe.
-- Tenant and RLS impact: New clinic-owned tables carry clinic_id, force RLS, and
--   grant no ordinary access. Approval rows cannot reference other clinics.
-- Data impact: New tables only; no backfill; no existing rows touched.
-- Verification: supabase/tests/database/approval_foundation.test.sql (pgTAP);
--   tooling/verify-approval-policy.mjs; Docker execution pending on the owner MacBook.
-- graftvision:dangerous-sql-approved task=APPROVAL-002
-- graftvision:dangerous-sql-reason Controlled approval state transitions, idempotency
--   inserts, supersession updates, and audit writes guarded by Doctor authority,
--   exact source-revision checks, and row locks.
-- graftvision:corrective-plan Forward-fix through an additive migration. Approval
--   decisions are immutable once written; audit history is preserved.
--
-- Reusable approval/record contract per docs/DATABASE_SCHEMA.md section 28:
--   approval_record carries approver user/membership, active role at decision time,
--   clinic, patient where relevant, resource type and stable root, exact version,
--   approval type, decision, reason/comment, timestamp, source revision,
--   revoked/superseded state, and replacement approval where applicable.

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'audit.correct', 'audit.create', 'authority.cross_scope_denied', 'authority.scope_change',
    'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_view', 'clinic.create', 'clinic.inactivate', 'clinic.onboarding_attest',
    'clinic.onboarding_blocked', 'clinic.onboarding_ready', 'clinic.onboarding_reopened',
    'clinic.read', 'clinic.reactivate', 'clinic.settings_conflict', 'clinic.settings_update',
    'clinic.settings_view', 'clinic.suspend', 'consultation.concurrency_conflict',
    'consultation.create', 'consultation.doctor_assign', 'consultation.doctor_reassign',
    'consultation.status_change', 'consultation.complete', 'consultation.reopen',
    'clinical_history.version_create', 'clinical_history.material_amend',
    'clinical_history.submit_review', 'clinical_history.doctor_review',
    'clinical_history.amendment_request', 'clinical_history.supersede', 'clinical_history.retract',
    'doctor_private_note.create', 'doctor_private_note.amend', 'doctor_private_note.retract',
    'doctor_private_note.sensitive_read', 'doctor.verification.expired',
    'doctor.verification.pending', 'doctor.verification.rejected', 'doctor.verification.revoked',
    'doctor.verification.verified', 'invitation.accept', 'invitation.create', 'invitation.resend',
    'invitation.revoke', 'membership.create', 'membership.deactivate', 'membership.read',
    'membership.reactivate', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change', 'platform.admin',
    'role.assign', 'role.remove', 'session.create', 'session.deny_inactive_user', 'session.end',
    'session.expire_absolute', 'session.expire_idle', 'session.lock', 'session.logout_after_lock',
    'session.reauthentication_failed', 'session.revoke_authorization_change',
    'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.unlock', 'storage_key.validate', 'system.migration',
    'user.deactivate', 'user.reactivate', 'preliminary_assessment.version_create',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.supersede',
    'preliminary_assessment.retract', 'planning.finalized', 'planning.invalidated',
    'scan_session.create', 'scan_session.complete', 'scan_session.expire', 'scan_session.pair',
    'scan_session.revoke', 'scan_session.transition', 'scan_capture.upload_completed',
    'scan_capture.asset_superseded', 'scan_capture.preview_accessed', 'scan_quality.validation_saved',
    'scan_quality.retake_requested', 'scan_quality.override_recorded',
    'scan_quality.analyzer_handoff_created', 'reconstruction.manifest_created',
    'reconstruction.job_created', 'reconstruction.job_claimed', 'reconstruction.job_progressed',
    'reconstruction.job_retried', 'reconstruction.job_succeeded', 'reconstruction.job_failed',
    'reconstruction.job_cancelled', 'reconstruction.input_accessed',
    'reconstruction.asset_normalized', 'reconstruction.prepared_manifest_created',
    'reconstruction.preparation_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.execution_failed',
    'reconstruction.artifact_recorded', 'reconstruction.output_manifest_created',
    'region.version_created', 'ai_map.proposal_created', 'ai_map.proposal_completed',
    'ai_map.proposal_failed', 'ai_map.proposal_imported', 'ai_map.annotation_accepted',
    'ai_map.annotation_rejected',
    'approval.submitted', 'approval.approved', 'approval.rejected', 'approval.amended',
    'approval.superseded'
  );
$$;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'audit_event', 'application_session', 'clinic', 'clinic_invitation',
    'clinic_membership', 'clinic_membership_role', 'consultation',
    'consultation_assignment', 'clinical_history', 'doctor_private_note',
    'doctor_verification', 'patient', 'patient_privacy_acknowledgement',
    'platform_user', 'platform_user_role', 'storage_object_key', 'system',
    'preliminary_assessment', 'consultation_lifecycle_event', 'scan_session',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_analyzer_handoff',
    'reconstruction_input_manifest', 'reconstruction_job', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'reconstruction_artifact', 'reconstruction_output_manifest',
    'ai_map_proposal_package', 'model_annotation_package', 'approval_request'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

create table public.approval_request (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid references public.patient(id),
  resource_type text not null check (resource_type in (
    'graft_plan_version', 'measurement_version', 'hairline_design_version', 'report_version'
  )),
  resource_root_id uuid not null,
  resource_id uuid not null,
  source_revision integer not null check (source_revision > 0),
  dependency_revisions jsonb not null default '{}'::jsonb
    check (jsonb_typeof(dependency_revisions) = 'object'),
  approval_type text not null default 'doctor_clinical'
    check (approval_type in ('doctor_clinical')),
  approval_status text not null default 'submitted'
    check (approval_status in ('submitted', 'approved', 'rejected', 'amended', 'superseded')),
  requested_by_platform_user_id uuid not null references public.platform_user(id),
  decided_by_platform_user_id uuid references public.platform_user(id),
  decision_reason text check (
    decision_reason is null
    or (decision_reason <> '' and octet_length(convert_to(decision_reason, 'UTF8')) <= 2000)
  ),
  supersedes_approval_id uuid references public.approval_request(id),
  superseded_by_approval_id uuid references public.approval_request(id),
  decided_at timestamptz,
  idempotency_key uuid not null,
  created_at timestamptz not null default timezone('utc', statement_timestamp()),
  updated_at timestamptz not null default timezone('utc', statement_timestamp()),
  constraint approval_request_clinic_idempotency_unique unique (clinic_id, idempotency_key),
  constraint approval_request_decision_check check (
    (
      approval_status in ('approved', 'rejected', 'amended', 'superseded')
      and decided_by_platform_user_id is not null
      and decided_at is not null
    )
    or (
      approval_status = 'submitted'
      and decided_by_platform_user_id is null
      and decided_at is null
    )
  )
);

comment on table public.approval_request is
  'APPROVAL-002 reusable approval record: exact decision over an exact resource version with pinned source/dependency revisions, Doctor actor, and timestamp.';

create table public.approval_idempotency (
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in ('submit', 'approve', 'reject', 'amend', 'supersede')),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_resource_id uuid not null,
  result_status text not null check (result_status in ('submitted', 'approved', 'rejected', 'amended', 'superseded')),
  created_at timestamptz not null default timezone('utc', statement_timestamp()),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

comment on table public.approval_idempotency is
  'APPROVAL-002 idempotency records for the five approval operations; replays return the recorded result without mutating state.';

alter table public.approval_request enable row level security;
alter table public.approval_request force row level security;
alter table public.approval_idempotency enable row level security;
alter table public.approval_idempotency force row level security;

revoke all on public.approval_request, public.approval_idempotency from public, anon, authenticated;

create trigger approval_request_controlled
before insert or update or delete on public.approval_request
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger approval_idempotency_controlled
before insert or update or delete on public.approval_idempotency
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create unique index approval_request_one_open_per_root
  on public.approval_request (clinic_id, resource_root_id, resource_type)
  where approval_status = 'submitted';

create unique index approval_request_one_approved_per_root
  on public.approval_request (clinic_id, resource_root_id, resource_type)
  where approval_status = 'approved';

create index approval_request_root_idx
  on public.approval_request (clinic_id, resource_root_id, resource_type, approval_status);

create index approval_request_patient_idx
  on public.approval_request (clinic_id, patient_id)
  where patient_id is not null;

create function graftvision_private.assert_approval_doctor_authority(
  p_session_id uuid,
  p_clinic_id uuid
)
returns table (platform_user_id uuid, clinic_membership_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := graftvision_private.current_platform_user_id();
begin
  if v_actor_id is null then
    raise exception using errcode = '42501', message = 'APPROVAL_NOT_DOCTOR_AUTHORIZED';
  end if;

  return query
  select u.id, m.id
  from public.application_session s
  join public.platform_user u on u.id = s.platform_user_id
  join public.clinic c on c.id = s.clinic_id
  join public.clinic_membership m
    on m.platform_user_id = u.id
    and m.clinic_id = s.clinic_id
  join public.clinic_membership_role cmr
    on cmr.clinic_membership_id = m.id
    and cmr.role_code = 'DOCTOR'
  join public.doctor_verification dv
    on dv.clinic_id = m.clinic_id
    and dv.platform_user_id = m.platform_user_id
  where s.id = p_session_id
    and s.platform_user_id = v_actor_id
    and s.authority_scope = 'clinic'
    and s.clinic_id = p_clinic_id
    and u.status = 'active'
    and c.status = 'active'
    and m.membership_status = 'active'
    and dv.status = 'verified'
    and dv.expires_at > clock_timestamp();

  if not found then
    raise exception using errcode = '42501', message = 'APPROVAL_NOT_DOCTOR_AUTHORIZED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_approval_doctor_authority(uuid, uuid)
from public, anon, authenticated;

create function graftvision_private.submit_approval(
  p_session_id uuid,
  p_clinic_id uuid,
  p_patient_id uuid,
  p_resource_type text,
  p_resource_root_id uuid,
  p_resource_id uuid,
  p_source_revision integer,
  p_dependency_revisions jsonb,
  p_supersedes_approval_id uuid,
  p_idempotency_key uuid
)
returns table (approval_id uuid, approval_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_existing public.approval_idempotency%rowtype;
  v_dependencies jsonb := coalesce(p_dependency_revisions, '{}'::jsonb);
  v_dependency_digest text;
  v_payload_hash text;
  v_approval_id uuid;
begin
  select * into v_actor
  from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);

  if p_resource_type not in (
    'graft_plan_version', 'measurement_version', 'hairline_design_version', 'report_version'
  ) then
    raise exception using errcode = '22023', message = 'APPROVAL_RESOURCE_TYPE_INVALID';
  end if;

  if p_source_revision is null or p_source_revision < 1 then
    raise exception using errcode = '22023', message = 'APPROVAL_SOURCE_REVISION_INVALID';
  end if;

  if jsonb_typeof(v_dependencies) <> 'object' then
    raise exception using errcode = '22023', message = 'APPROVAL_DEPENDENCY_REVISIONS_INVALID';
  end if;

  if exists (
    select 1
    from jsonb_each_text(v_dependencies) as dependency
    where dependency.key !~ '^[a-z][a-z0-9_]{0,63}$'
      or dependency.value !~ '^[1-9][0-9]{0,8}$'
  ) then
    raise exception using errcode = '22023', message = 'APPROVAL_DEPENDENCY_REVISIONS_INVALID';
  end if;

  if p_patient_id is not null then
    perform 1 from public.patient where id = p_patient_id and clinic_id = p_clinic_id;
    if not found then
      raise exception using errcode = '22023', message = 'APPROVAL_PATIENT_MISMATCH';
    end if;
  end if;

  if p_supersedes_approval_id is not null then
    perform 1
    from public.approval_request
    where id = p_supersedes_approval_id
      and clinic_id = p_clinic_id;
    if not found then
      raise exception using errcode = '22023', message = 'APPROVAL_SUPERSEDE_TARGET_INVALID';
    end if;
  end if;

  select coalesce(
    (select string_agg(dependency.key || '=' || dependency.value, ',' order by dependency.key)
     from jsonb_each_text(v_dependencies) as dependency),
    ''
  ) into v_dependency_digest;

  v_payload_hash := encode(extensions.digest(
    p_resource_type || '|' || p_resource_root_id::text || '|' || p_resource_id::text || '|' ||
    p_source_revision::text || '|' || v_dependency_digest,
    'sha256'
  ), 'hex');

  select * into v_existing
  from public.approval_idempotency
  where clinic_id = p_clinic_id
    and actor_platform_user_id = v_actor.platform_user_id
    and request_family = 'submit'
    and idempotency_key = p_idempotency_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_status, false;
    return;
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  insert into public.approval_request (
    clinic_id, patient_id, resource_type, resource_root_id, resource_id,
    source_revision, dependency_revisions, approval_type, approval_status,
    requested_by_platform_user_id, supersedes_approval_id, idempotency_key
  ) values (
    p_clinic_id, p_patient_id, p_resource_type, p_resource_root_id, p_resource_id,
    p_source_revision, v_dependencies, 'doctor_clinical', 'submitted',
    v_actor.platform_user_id, p_supersedes_approval_id, p_idempotency_key
  )
  returning id into v_approval_id;

  insert into public.approval_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_status
  ) values (
    p_clinic_id, v_actor.platform_user_id, 'submit', p_idempotency_key,
    v_payload_hash, v_approval_id, 'submitted'
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'approval.submitted',
    'approval_request', v_approval_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'approval.submit',
      'current_revision', p_source_revision,
      'new_status', 'submitted'
    )
  );

  return query select v_approval_id, 'submitted'::text, true;
end;
$$;

revoke all on function graftvision_private.submit_approval(uuid, uuid, uuid, text, uuid, uuid, integer, jsonb, uuid, uuid)
from public, anon, authenticated;

create function graftvision_private.approve_approval(
  p_session_id uuid,
  p_clinic_id uuid,
  p_approval_id uuid,
  p_expected_source_revision integer,
  p_decision_reason text,
  p_idempotency_key uuid
)
returns table (approval_id uuid, approval_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_request public.approval_request%rowtype;
  v_existing public.approval_idempotency%rowtype;
  v_superseded_id uuid;
  v_reason text := nullif(trim(coalesce(p_decision_reason, '')), '');
begin
  select * into v_actor
  from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);

  select * into strict v_request
  from public.approval_request
  where id = p_approval_id
  for update;

  if v_request.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'APPROVAL_ACCESS_DENIED';
  end if;

  select * into v_existing
  from public.approval_idempotency
  where clinic_id = p_clinic_id
    and actor_platform_user_id = v_actor.platform_user_id
    and request_family = 'approve'
    and idempotency_key = p_idempotency_key;

  if found then
    if v_existing.result_resource_id <> p_approval_id then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_status, false;
    return;
  end if;

  if v_request.approval_status <> 'submitted' then
    raise exception using errcode = '22023', message = 'APPROVAL_NOT_SUBMITTED';
  end if;

  if v_request.source_revision <> p_expected_source_revision then
    raise exception using errcode = '40001', message = 'APPROVAL_SOURCE_REVISION_CONFLICT';
  end if;

  if v_reason is not null and octet_length(convert_to(v_reason, 'UTF8')) > 2000 then
    raise exception using errcode = '22023', message = 'APPROVAL_REASON_INVALID';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  select id into v_superseded_id
  from public.approval_request
  where clinic_id = v_request.clinic_id
    and resource_root_id = v_request.resource_root_id
    and resource_type = v_request.resource_type
    and approval_status = 'approved'
    and id <> p_approval_id
  for update;

  if found then
    update public.approval_request
    set approval_status = 'superseded',
        superseded_by_approval_id = p_approval_id,
        decided_by_platform_user_id = v_actor.platform_user_id,
        decided_at = clock_timestamp(),
        updated_at = clock_timestamp()
    where id = v_superseded_id;

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    ) values (
      'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'approval.superseded',
      'approval_request', v_superseded_id, 'success', p_idempotency_key, 'database',
      jsonb_build_object(
        'operation_code', 'approval.supersede',
        'previous_status', 'approved',
        'new_status', 'superseded'
      )
    );
  end if;

  update public.approval_request
  set approval_status = 'approved',
      decided_by_platform_user_id = v_actor.platform_user_id,
      decision_reason = v_reason,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
  where id = p_approval_id;

  insert into public.approval_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_status
  ) values (
    p_clinic_id, v_actor.platform_user_id, 'approve', p_idempotency_key,
    encode(extensions.digest(p_approval_id::text || ':approve:' || p_expected_source_revision::text, 'sha256'), 'hex'),
    p_approval_id, 'approved'
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'approval.approved',
    'approval_request', p_approval_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'approval.approve',
      'previous_status', 'submitted',
      'new_status', 'approved',
      'expected_revision', p_expected_source_revision,
      'current_revision', v_request.source_revision
    )
  );

  return query select p_approval_id, 'approved'::text, true;
end;
$$;

revoke all on function graftvision_private.approve_approval(uuid, uuid, uuid, integer, text, uuid)
from public, anon, authenticated;

create function graftvision_private.reject_approval(
  p_session_id uuid,
  p_clinic_id uuid,
  p_approval_id uuid,
  p_decision_reason text,
  p_idempotency_key uuid
)
returns table (approval_id uuid, approval_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_request public.approval_request%rowtype;
  v_existing public.approval_idempotency%rowtype;
  v_reason text := nullif(trim(coalesce(p_decision_reason, '')), '');
begin
  select * into v_actor
  from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);

  select * into strict v_request
  from public.approval_request
  where id = p_approval_id
  for update;

  if v_request.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'APPROVAL_ACCESS_DENIED';
  end if;

  select * into v_existing
  from public.approval_idempotency
  where clinic_id = p_clinic_id
    and actor_platform_user_id = v_actor.platform_user_id
    and request_family = 'reject'
    and idempotency_key = p_idempotency_key;

  if found then
    if v_existing.result_resource_id <> p_approval_id then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_status, false;
    return;
  end if;

  if v_request.approval_status <> 'submitted' then
    raise exception using errcode = '22023', message = 'APPROVAL_NOT_SUBMITTED';
  end if;

  if v_reason is null then
    raise exception using errcode = '22023', message = 'APPROVAL_REASON_REQUIRED';
  end if;

  if octet_length(convert_to(v_reason, 'UTF8')) > 2000 then
    raise exception using errcode = '22023', message = 'APPROVAL_REASON_INVALID';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  update public.approval_request
  set approval_status = 'rejected',
      decided_by_platform_user_id = v_actor.platform_user_id,
      decision_reason = v_reason,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
  where id = p_approval_id;

  insert into public.approval_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_status
  ) values (
    p_clinic_id, v_actor.platform_user_id, 'reject', p_idempotency_key,
    encode(extensions.digest(p_approval_id::text || ':reject', 'sha256'), 'hex'),
    p_approval_id, 'rejected'
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'approval.rejected',
    'approval_request', p_approval_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'approval.reject',
      'previous_status', 'submitted',
      'new_status', 'rejected'
    )
  );

  return query select p_approval_id, 'rejected'::text, true;
end;
$$;

revoke all on function graftvision_private.reject_approval(uuid, uuid, uuid, text, uuid)
from public, anon, authenticated;

create function graftvision_private.amend_approval(
  p_session_id uuid,
  p_clinic_id uuid,
  p_approval_id uuid,
  p_decision_reason text,
  p_idempotency_key uuid
)
returns table (approval_id uuid, approval_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_request public.approval_request%rowtype;
  v_existing public.approval_idempotency%rowtype;
  v_reason text := nullif(trim(coalesce(p_decision_reason, '')), '');
begin
  select * into v_actor
  from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);

  select * into strict v_request
  from public.approval_request
  where id = p_approval_id
  for update;

  if v_request.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'APPROVAL_ACCESS_DENIED';
  end if;

  select * into v_existing
  from public.approval_idempotency
  where clinic_id = p_clinic_id
    and actor_platform_user_id = v_actor.platform_user_id
    and request_family = 'amend'
    and idempotency_key = p_idempotency_key;

  if found then
    if v_existing.result_resource_id <> p_approval_id then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_status, false;
    return;
  end if;

  if v_request.approval_status <> 'submitted' then
    raise exception using errcode = '22023', message = 'APPROVAL_NOT_SUBMITTED';
  end if;

  if v_reason is null then
    raise exception using errcode = '22023', message = 'APPROVAL_REASON_REQUIRED';
  end if;

  if octet_length(convert_to(v_reason, 'UTF8')) > 2000 then
    raise exception using errcode = '22023', message = 'APPROVAL_REASON_INVALID';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  update public.approval_request
  set approval_status = 'amended',
      decided_by_platform_user_id = v_actor.platform_user_id,
      decision_reason = v_reason,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
  where id = p_approval_id;

  insert into public.approval_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_status
  ) values (
    p_clinic_id, v_actor.platform_user_id, 'amend', p_idempotency_key,
    encode(extensions.digest(p_approval_id::text || ':amend', 'sha256'), 'hex'),
    p_approval_id, 'amended'
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'approval.amended',
    'approval_request', p_approval_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'approval.amend',
      'previous_status', 'submitted',
      'new_status', 'amended'
    )
  );

  return query select p_approval_id, 'amended'::text, true;
end;
$$;

revoke all on function graftvision_private.amend_approval(uuid, uuid, uuid, text, uuid)
from public, anon, authenticated;

create function graftvision_private.supersede_approval(
  p_session_id uuid,
  p_clinic_id uuid,
  p_approval_id uuid,
  p_superseding_approval_id uuid,
  p_idempotency_key uuid
)
returns table (approval_id uuid, approval_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_request public.approval_request%rowtype;
  v_superseding public.approval_request%rowtype;
  v_existing public.approval_idempotency%rowtype;
begin
  select * into v_actor
  from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);

  select * into strict v_request
  from public.approval_request
  where id = p_approval_id
  for update;

  if v_request.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'APPROVAL_ACCESS_DENIED';
  end if;

  select * into strict v_superseding
  from public.approval_request
  where id = p_superseding_approval_id
  for update;

  if v_superseding.clinic_id <> p_clinic_id
    or v_superseding.resource_root_id <> v_request.resource_root_id
    or v_superseding.resource_type <> v_request.resource_type
    or v_superseding.id = v_request.id
  then
    raise exception using errcode = '22023', message = 'APPROVAL_SUPERSEDE_MISMATCH';
  end if;

  select * into v_existing
  from public.approval_idempotency
  where clinic_id = p_clinic_id
    and actor_platform_user_id = v_actor.platform_user_id
    and request_family = 'supersede'
    and idempotency_key = p_idempotency_key;

  if found then
    if v_existing.result_resource_id <> p_approval_id then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_status, false;
    return;
  end if;

  if v_request.approval_status not in ('submitted', 'amended', 'approved') then
    raise exception using errcode = '22023', message = 'APPROVAL_NOT_SUPERSEDABLE';
  end if;

  if v_superseding.approval_status not in ('submitted', 'approved') then
    raise exception using errcode = '22023', message = 'APPROVAL_SUPERSEDE_MISMATCH';
  end if;

  if v_superseding.source_revision < v_request.source_revision then
    raise exception using errcode = '40001', message = 'APPROVAL_SOURCE_REVISION_CONFLICT';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  update public.approval_request
  set approval_status = 'superseded',
      superseded_by_approval_id = p_superseding_approval_id,
      decided_by_platform_user_id = v_actor.platform_user_id,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
  where id = p_approval_id;

  insert into public.approval_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_status
  ) values (
    p_clinic_id, v_actor.platform_user_id, 'supersede', p_idempotency_key,
    encode(extensions.digest(p_approval_id::text || ':supersede:' || p_superseding_approval_id::text, 'sha256'), 'hex'),
    p_approval_id, 'superseded'
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'approval.superseded',
    'approval_request', p_approval_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'approval.supersede',
      'previous_status', v_request.approval_status,
      'new_status', 'superseded',
      'current_revision', v_superseding.source_revision
    )
  );

  return query select p_approval_id, 'superseded'::text, true;
end;
$$;

revoke all on function graftvision_private.supersede_approval(uuid, uuid, uuid, uuid, uuid)
from public, anon, authenticated;
