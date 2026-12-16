-- SUPPORT-001: support request and approval domain.
--
-- Named, clinic-approved, scoped, expiring grants for platform support
-- access (SUPPORT-SEC-001, SUPPORT-PERM-001). Support access is disabled
-- by default: a platform support engineer gains no clinical access before
-- a clinic-side approver (clinic owner / clinic administrator, or a doctor
-- for clinical patient scope) approves a grant naming the engineer, the
-- module scope, a patient for clinical scopes, the permitted actions,
-- a reason, and a bounded duration.
--
-- Permitted actions are a strict subset of ('view','diagnose','configure'):
-- approval, share, export, delete, and role changes can never be granted.
-- The approver cannot be the named engineer (no self-approve) and cannot
-- approve grants for other clinics (no cross-tenant). MVP has no
-- break-glass: every access follows this approved temporary workflow.
--
-- Grant policy is versioned through the clinical-rule registry
-- (APPROVAL-004): every controlled grant function loads the effective
-- `support-access-v1` rule (max duration hours, max concurrent active
-- grants per clinic) and fails closed with SUPPORT_RULE_UNAVAILABLE when
-- no effective rule version exists. No clinic-specific grant policy is
-- hardcoded.
--
-- Rule registration note: `graftvision_private.register_clinical_rule`
-- requires a live platform-owner session, so the v1 rule is deliberately
-- UNSEEDED here. A platform owner registers it after deploy with a
-- payload shaped like:
--
--   {
--     "description": "Support access policy v1 (SUPPORT-001).",
--     "resource_types": ["support_grant"],
--     "material_fields": ["grant"],
--     "max_duration_hours": 72,
--     "max_concurrent_active_grants_per_clinic": 3
--   }
--
-- Later policy changes are new registry versions (register/retire), never
-- edits to applied migrations.
--
-- Lifecycle: requested -> approved (expires_at is set) -> revoked /
-- expired; or requested -> denied. Grant rows are append-only history
-- guarded by an immutability trigger; state transitions happen only
-- inside the controlled functions below, which hold a session flag while
-- writing. Creation is idempotent on (clinic_id, idempotency_key): a
-- replay with the same logical payload returns the existing grant with
-- is_new=false; a changed payload raises SUPPORT_IDEMPOTENCY_MISMATCH.
-- The payload hash covers the logical identity only (clinic, engineer,
-- module scope, patient, sorted actions, duration) — never per-attempt
-- values, so a legitimate retry with the same key can always replay.
--
-- Every request, approval, and denial writes a support_grant_event row
-- and an audit_event row (support.grant_requested, support.grant_approved,
-- support.grant_denied).
--
-- Task: SUPPORT-001
-- graftvision:dangerous-sql-approved task=SUPPORT-001
-- graftvision:dangerous-sql-reason Controlled support-grant lifecycle:
--   clinic-side request/approve/deny with verified clinic authority, no
--   self-approve, no cross-tenant, scoped expiring grants, fail-closed
--   versioned rule, idempotent creation, tenant isolation, audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Grants and grant events are append-only; denial and revocation never
--   erase history.

-- ---------------------------------------------------------------------------
-- Support grant ledger tables.
-- ---------------------------------------------------------------------------

create table public.support_grant (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  engineer_platform_user_id uuid not null references public.platform_user(id),
  requested_by uuid not null references public.platform_user(id),
  approved_by uuid references public.platform_user(id),
  module_scope text not null check (module_scope in (
    'patients', 'consultations', 'scans', 'measurements',
    'graft_plans', 'reports', 'clinic_settings',
    'user_management', 'subscription_billing', 'report_metadata'
  )),
  patient_id uuid references public.patient(id),
  permitted_actions text[] not null check (
    permitted_actions <@ array['view', 'diagnose', 'configure']
    and array_length(permitted_actions, 1) > 0
  ),
  reason text not null check (length(btrim(reason)) > 0 and length(reason) <= 1000),
  duration_hours integer not null check (duration_hours between 1 and 72),
  status text not null default 'requested'
    check (status in ('requested', 'approved', 'denied', 'revoked', 'expired')),
  expires_at timestamptz,
  deny_reason text,
  idempotency_key uuid not null,
  payload_hash text not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  -- Composite tenant key used by child tables' foreign keys.
  unique (clinic_id, id),
  unique (clinic_id, idempotency_key),
  -- Patient scoping (product decision 2026-09-29): patient_id is required
  -- for clinical modules; only the operational non-patient modules
  -- ('clinic_settings', 'user_management', 'subscription_billing',
  -- 'report_metadata') may omit it.
  constraint support_grant_patient_scope_check check (
    (module_scope in (
       'clinic_settings', 'user_management', 'subscription_billing',
       'report_metadata'
     ) and patient_id is null)
    or (module_scope not in (
       'clinic_settings', 'user_management', 'subscription_billing',
       'report_metadata'
     ) and patient_id is not null)
  ),
  constraint support_grant_deny_reason_check check (
    (status = 'denied' and deny_reason is not null and length(btrim(deny_reason)) > 0
      and length(deny_reason) <= 1000 and approved_by is null and expires_at is null)
    or (status <> 'denied' and deny_reason is null)
  ),
  constraint support_grant_approval_consistency_check check (
    (status = 'requested' and approved_by is null and expires_at is null)
    or (status = 'approved' and approved_by is not null and expires_at is not null)
    or (status = 'denied')
    or (status in ('revoked', 'expired') and approved_by is not null and expires_at is not null)
  )
);

comment on column public.support_grant.permitted_actions is
  'SUPPORT-001: strict subset of (view, diagnose, configure). Approval, share, export, delete, and role changes can never be granted.';

comment on column public.support_grant.patient_id is
  'SUPPORT-001: required for clinical module scopes; forbidden for the operational non-patient scopes (clinic_settings, user_management, subscription_billing, report_metadata).';

create table public.support_grant_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  grant_id uuid not null,
  event_type text not null check (event_type in (
    'requested', 'approved', 'denied', 'revoked', 'expired',
    'session_started', 'session_ended'
  )),
  actor_platform_user_id uuid references public.platform_user(id),
  detail text check (detail is null or length(detail) <= 1000),
  occurred_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, grant_id) references public.support_grant(clinic_id, id)
);

create index support_grant_clinic_status_idx
  on public.support_grant(clinic_id, status);
create index support_grant_event_grant_idx
  on public.support_grant_event(clinic_id, grant_id, occurred_at);

alter table public.support_grant enable row level security;
alter table public.support_grant force row level security;
alter table public.support_grant_event enable row level security;
alter table public.support_grant_event force row level security;

revoke all on public.support_grant from public, anon, authenticated;
revoke all on public.support_grant_event from public, anon, authenticated;

-- Grants are append-only history: the controlled functions below set the
-- session flag around their single UPDATE (approval, denial, revocation,
-- expiry); every other write — including all deletes — is rejected.
create function graftvision_private.enforce_support_grant_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if TG_OP = 'UPDATE'
    and current_setting('graftvision.support_controlled', true) = 'on' then
    return new;
  end if;
  raise exception using errcode = '22023', message = 'SUPPORT_GRANT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_support_grant_immutable()
from public, anon, authenticated;

create trigger support_grant_immutable
  before update or delete on public.support_grant
  for each row execute function graftvision_private.enforce_support_grant_immutable();

create function graftvision_private.enforce_support_grant_event_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '22023', message = 'SUPPORT_GRANT_EVENT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_support_grant_event_immutable()
from public, anon, authenticated;

create trigger support_grant_event_immutable
  before update or delete on public.support_grant_event
  for each row execute function graftvision_private.enforce_support_grant_event_immutable();

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + SUPPORT-001 entries).
-- Superset of every prior catalog plus support.grant_requested,
-- support.grant_approved, support.grant_denied, support.session_started,
-- support.session_ended, support.grant_revoked, support.grant_expired,
-- support.action_logged, support_grant, support_grant_event,
-- support_activation, support_action_log. No existing function or table is
-- otherwise modified.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed', 'ai_map.proposal_expired',
    'ai_map.proposal_submitted', 'ai_map.reconstruction_expired', 'ai_planning.decide', 'ai_planning.feedback',
    'ai_planning.import', 'ai_planning.proposal_superseded', 'ai_planning.propose', 'ai_planning.supersede',
    'ai_planning.version_pinned', 'approval.amended', 'approval.approved', 'approval.decided',
    'approval.invalidation_overridden', 'approval.material_change_detected', 'approval.pointer_updated', 'approval.rejected',
    'approval.requested', 'approval.review_requested', 'approval.submitted', 'approval.superseded',
    'audit.correct', 'audit.create', 'auth.login_failed', 'auth.login_succeeded',
    'auth.logout', 'auth.mfa_verified', 'auth.password_changed', 'auth.password_reset_completed',
    'auth.password_reset_requested', 'auth.session_revoked', 'auth.session_rotated', 'authority.cross_scope_denied',
    'authority.scope_change', 'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_updated', 'clinic.branding_view', 'clinic.create', 'clinic.created',
    'clinic.deactivated', 'clinic.inactivate', 'clinic.onboarding_attest', 'clinic.onboarding_blocked',
    'clinic.onboarding_ready', 'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.reactivated',
    'clinic.read', 'clinic.settings_conflict', 'clinic.settings_update', 'clinic.settings_updated',
    'clinic.settings_view', 'clinic.suspend', 'clinic.suspended', 'clinical_history.amendment_request',
    'clinical_history.doctor_review', 'clinical_history.material_amend', 'clinical_history.retract', 'clinical_history.submit_review',
    'clinical_history.supersede', 'clinical_history.version_create', 'clinical_rule.registered', 'clinical_rule.retired',
    'consultation.complete', 'consultation.concurrency_conflict', 'consultation.create', 'consultation.doctor_assign',
    'consultation.doctor_reassign', 'consultation.reopen', 'consultation.status_change', 'doctor.verification.expired',
    'doctor.verification.pending', 'doctor.verification.rejected', 'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create', 'doctor_private_note.retract', 'doctor_private_note.sensitive_read',
    'graft.plan_invalidated', 'graft.plan_version_created', 'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.candidates_invalidated', 'measurement.submitted', 'measurement.version_created', 'membership.create',
    'membership.deactivate', 'membership.reactivate', 'membership.read', 'membership.role_assign',
    'membership.role_remove', 'membership.suspend', 'patient.archive', 'patient.create',
    'patient.duplicate_override', 'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change', 'planning.finalized',
    'planning.invalidated', 'platform.admin', 'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create', 'presentation.manifest_created', 'presentation.manifest_version_created',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized', 'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed', 'reconstruction.job_cancelled', 'reconstruction.job_claimed',
    'reconstruction.job_created', 'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created', 'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created', 'report.approved', 'report.checklist_completed',
    'report.content_built', 'report.corrected', 'report.created', 'report.pdf_failed',
    'report.pdf_requested', 'report.pdf_retried', 'report.pdf_succeeded', 'report.share_created',
    'report.share_downloaded', 'report.share_expired', 'report.share_revoked', 'report.superseded',
    'report.version_created', 'role.assign', 'role.remove', 'scan.analyzer_handoff_claimed',
    'scan.analyzer_handoff_created', 'scan.analyzer_handoff_failed', 'scan.capture_completed', 'scan.capture_started',
    'scan.device_paired', 'scan.device_unpaired', 'scan.media_discarded', 'scan.media_replaced',
    'scan.media_uploaded', 'scan.pairing_claimed', 'scan.pairing_expired', 'scan.pairing_revoked',
    'scan.quality_assessed', 'scan.quality_overridden', 'scan.session_cancelled', 'scan.session_completed',
    'scan.session_created', 'scan_capture.asset_superseded', 'scan_capture.preview_accessed', 'scan_capture.upload_completed',
    'scan_quality.analyzer_handoff_created', 'scan_quality.override_recorded', 'scan_quality.retake_requested', 'scan_quality.validation_saved',
    'scan_session.complete', 'scan_session.create', 'scan_session.expire', 'scan_session.pair',
    'scan_session.revoke', 'scan_session.transition', 'session.create', 'session.created',
    'session.deny_inactive_user', 'session.end', 'session.expire_absolute', 'session.expire_idle',
    'session.expired', 'session.lock', 'session.logout_after_lock', 'session.reauthentication_failed',
    'session.revoke_authorization_change', 'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.revoked', 'session.unlock', 'shared_device.lock_acquired',
    'shared_device.lock_released', 'shared_device.lock_stolen', 'storage_key.validate', 'support.action_logged',
    'support.grant_approved', 'support.grant_denied', 'support.grant_expired', 'support.grant_requested',
    'support.grant_revoked', 'support.session_ended', 'support.session_started', 'surgery.episode_created',
    'surgery.episode_transitioned', 'system.migration', 'user.deactivate', 'user.reactivate'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text)
from public, anon, authenticated;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package', 'ai_planning_proposal', 'ai_planning_proposal_decision', 'ai_planning_proposal_import',
    'application_session', 'approval_pointer', 'approval_request', 'audit_event',
    'clinic', 'clinic_invitation', 'clinic_membership', 'clinic_membership_role',
    'clinical_history', 'clinical_rule', 'consultation', 'consultation_assignment',
    'consultation_lifecycle_event', 'doctor_private_note', 'doctor_verification', 'graft_plan',
    'graft_plan_version', 'hairline_design', 'hairline_design_version', 'invalidation_override',
    'material_change_event', 'measurement', 'measurement_version', 'model_annotation_package',
    'patient', 'patient_privacy_acknowledgement', 'payment_provider_settings', 'platform_user',
    'platform_user_role', 'preliminary_assessment', 'preliminary_assessment_version', 'presentation_manifest',
    'presentation_manifest_version', 'reconstruction_artifact', 'reconstruction_input_manifest', 'reconstruction_job',
    'reconstruction_output_manifest', 'reconstruction_prepared_asset', 'reconstruction_prepared_manifest', 'region',
    'region_version', 'report', 'report_builder_content', 'report_content_block',
    'report_correction', 'report_idempotency', 'report_pdf_job', 'report_pdf_job_event',
    'report_share', 'report_share_attempt', 'report_share_event', 'report_version',
    'review_notification', 'role_definition', 'scan_analyzer_handoff', 'scan_capture_asset',
    'scan_capture_quality_result', 'scan_quality_report', 'scan_quality_result', 'scan_session',
    'scan_session_participant', 'storage_key_policy', 'storage_object_key', 'support_action_log',
    'support_activation', 'support_grant', 'support_grant_event', 'system',
    'system_setting', 'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Support-access rule loader and authority assertions.
-- ---------------------------------------------------------------------------

-- Loads the effective `support-access-v1` clinical-rule payload, or NULL
-- when the support rule is not registered. Every controlled grant function
-- fails closed without it.
create function graftvision_private.support_access_rule()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payload jsonb;
begin
  select payload into v_payload
  from public.clinical_rule
  where rule_key = 'support-access-v1'
    and effective_to is null
  order by version desc
  limit 1;

  return v_payload;
end;
$$;

revoke all on function graftvision_private.support_access_rule()
from public, anon, authenticated;

-- Verified same-clinic authority for the support domain. The caller holds
-- a live clinic application session for p_clinic_id and an active
-- membership carrying one of p_allowed_roles. Returns the acting
-- platform user id.
create function graftvision_private.assert_support_clinic_authority(
  p_session_id uuid,
  p_clinic_id uuid,
  p_allowed_roles text[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := graftvision_private.current_platform_user_id();
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'SUPPORT_NOT_AUTHORIZED';
  end if;

  if not graftvision_private.validate_application_session(p_session_id) then
    raise exception using errcode = '42501', message = 'SUPPORT_NOT_AUTHORIZED';
  end if;

  perform 1
  from public.application_session s
  join public.platform_user u on u.id = s.platform_user_id
  join public.clinic c on c.id = s.clinic_id
  join public.clinic_membership m
    on m.platform_user_id = u.id
    and m.clinic_id = s.clinic_id
  join public.clinic_membership_role cmr
    on cmr.clinic_membership_id = m.id
    and cmr.role_code = any (p_allowed_roles)
  where s.id = p_session_id
    and s.platform_user_id = v_actor
    and s.authority_scope = 'clinic'
    and s.clinic_id = p_clinic_id
    and u.status = 'active'
    and c.status = 'active'
    and m.membership_status = 'active';

  if not found then
    raise exception using errcode = '42501', message = 'SUPPORT_NOT_CLINIC_AUTHORIZED';
  end if;

  return v_actor;
end;
$$;

revoke all on function graftvision_private.assert_support_clinic_authority(uuid, uuid, text[])
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled grant request: clinic-side, names the engineer and the scope.
-- ---------------------------------------------------------------------------

create function graftvision_private.request_support_grant(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_engineer_platform_user_id uuid,
  p_module_scope text,
  p_patient_id uuid,
  p_permitted_actions text[],
  p_reason text,
  p_duration_hours integer,
  p_idempotency_key uuid
) returns table (
  grant_id uuid,
  is_new boolean,
  status text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_rule jsonb;
  v_max_duration integer;
  v_max_concurrent integer;
  v_active_count integer;
  v_existing public.support_grant%rowtype;
  v_grant_id uuid;
  v_payload_hash text;
  v_actions_sorted text;
  v_patient_clinic uuid;
  v_request_id uuid := gen_random_uuid();
begin
  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  perform graftvision_private.assert_support_clinic_authority(
    p_session_id, p_clinic_id, array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR']);

  -- Fail closed without the versioned grant policy.
  v_rule := graftvision_private.support_access_rule();
  if v_rule is null then
    raise exception using errcode = '22023', message = 'SUPPORT_RULE_UNAVAILABLE';
  end if;
  v_max_duration := coalesce((v_rule ->> 'max_duration_hours')::integer, 0);
  v_max_concurrent := coalesce((v_rule ->> 'max_concurrent_active_grants_per_clinic')::integer, 0);
  if v_max_duration <= 0 or v_max_concurrent <= 0 then
    raise exception using errcode = '22023', message = 'SUPPORT_RULE_UNAVAILABLE';
  end if;

  -- The named engineer must be an active platform support engineer.
  if not exists (
    select 1 from public.platform_user pu
    where pu.id = p_engineer_platform_user_id and pu.status = 'active'
  ) then
    raise exception using errcode = '22023', message = 'SUPPORT_ENGINEER_INVALID';
  end if;
  if not graftvision_private.has_permission(
    p_engineer_platform_user_id, null, 'SUPPORT-PERM-002') then
    raise exception using errcode = '22023', message = 'SUPPORT_ENGINEER_INVALID';
  end if;

  if p_module_scope not in (
    'patients', 'consultations', 'scans', 'measurements',
    'graft_plans', 'reports', 'clinic_settings',
    'user_management', 'subscription_billing', 'report_metadata'
  ) then
    raise exception using errcode = '22023', message = 'SUPPORT_MODULE_SCOPE_INVALID';
  end if;
  -- Patient scoping (product decision 2026-09-29): patient_id is required
  -- for clinical modules; only the operational non-patient modules may
  -- omit it.
  if p_module_scope in (
    'clinic_settings', 'user_management', 'subscription_billing', 'report_metadata'
  ) then
    if p_patient_id is not null then
      raise exception using errcode = '22023', message = 'SUPPORT_SCOPE_INVALID';
    end if;
  elsif p_patient_id is null then
    raise exception using errcode = '22023', message = 'SUPPORT_SCOPE_INVALID';
  end if;
  if p_patient_id is not null then
    select clinic_id into v_patient_clinic
    from public.patient
    where id = p_patient_id;
    if not found or v_patient_clinic <> p_clinic_id then
      raise exception using errcode = '22023', message = 'SUPPORT_PATIENT_CLINIC_MISMATCH';
    end if;
  end if;

  if p_permitted_actions is null
    or array_length(p_permitted_actions, 1) is null
    or not (p_permitted_actions <@ array['view', 'diagnose', 'configure']) then
    raise exception using errcode = '22023', message = 'SUPPORT_ACTIONS_INVALID';
  end if;

  if p_reason is null or btrim(p_reason) = '' or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'SUPPORT_REASON_REQUIRED';
  end if;
  if p_duration_hours is null or p_duration_hours < 1 or p_duration_hours > v_max_duration then
    raise exception using errcode = '22023', message = 'SUPPORT_DURATION_INVALID';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'SUPPORT_IDEMPOTENCY_KEY_REQUIRED';
  end if;

  -- The payload hash covers the logical request identity only: clinic,
  -- engineer, module scope, patient, sorted actions, duration. Per-attempt
  -- values are never part of it, so a legitimate retry replays.
  select string_agg(a, ',' order by a) into v_actions_sorted
  from unnest(p_permitted_actions) as a;
  v_payload_hash := encode(
    extensions.digest(
      p_clinic_id::text || '|' || p_engineer_platform_user_id::text || '|'
        || p_module_scope || '|' || coalesce(p_patient_id::text, '') || '|'
        || v_actions_sorted || '|' || p_duration_hours::text,
      'sha256'),
    'hex');

  -- Idempotent replay before capacity/state rejection: a retry with the
  -- same key returns the existing grant even when the concurrent-grant
  -- cap has since been reached; a changed logical payload is rejected.
  select * into v_existing
  from public.support_grant
  where clinic_id = p_clinic_id
    and idempotency_key = p_idempotency_key
  for update;
  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'SUPPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.id, false, v_existing.status;
    return;
  end if;

  select count(*)::integer into v_active_count
  from public.support_grant sg
  where sg.clinic_id = p_clinic_id
    and sg.status in ('requested', 'approved');
  if v_active_count >= v_max_concurrent then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_LIMIT_REACHED';
  end if;

  -- Idempotent insert: concurrent duplicate keys collapse onto the
  -- winner; the loser replays the existing grant below.
  insert into public.support_grant (
    clinic_id, engineer_platform_user_id, requested_by,
    module_scope, patient_id, permitted_actions, reason, duration_hours,
    idempotency_key, payload_hash, created_by, updated_by
  ) values (
    p_clinic_id, p_engineer_platform_user_id, v_actor,
    p_module_scope, p_patient_id, p_permitted_actions, p_reason, p_duration_hours,
    p_idempotency_key, v_payload_hash, v_actor, v_actor
  )
  on conflict (clinic_id, idempotency_key) do nothing
  returning id into v_grant_id;

  if v_grant_id is null then
    select * into v_existing
    from public.support_grant
    where clinic_id = p_clinic_id
      and idempotency_key = p_idempotency_key;
    if not found then
      raise exception using errcode = '22023', message = 'SUPPORT_IDEMPOTENCY_MISMATCH';
    end if;
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'SUPPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.id, false, v_existing.status;
    return;
  end if;

  insert into public.support_grant_event (clinic_id, grant_id, event_type, actor_platform_user_id)
  values (p_clinic_id, v_grant_id, 'requested', v_actor);

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor, 'user',
    'support.grant_requested', 'support_grant', v_grant_id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'engineer_platform_user_id', p_engineer_platform_user_id,
      'module_scope', p_module_scope,
      'patient_id', p_patient_id,
      'duration_hours', p_duration_hours
    )
  );

  return query select v_grant_id, true, 'requested'::text;
end;
$$;

revoke all on function graftvision_private.request_support_grant(uuid, uuid, uuid, uuid, text, uuid, text[], text, integer, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled grant approval: clinic owner/administrator, or a doctor for
-- clinical patient scope. Never the named engineer; never cross-tenant.
-- ---------------------------------------------------------------------------

create function graftvision_private.approve_support_grant(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid
) returns table (
  grant_id uuid,
  is_new boolean,
  status text,
  expires_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_rule jsonb;
  v_grant public.support_grant%rowtype;
  v_roles text[];
  v_expires_at timestamptz;
  v_request_id uuid := gen_random_uuid();
begin
  select * into v_grant
  from public.support_grant
  where id = p_grant_id
  for update;

  if not found then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_FOUND';
  end if;

  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  -- Doctors may approve clinical patient scope only; owners and
  -- administrators may approve any scope. The session clinic must match
  -- the grant clinic, so cross-tenant approval is impossible.
  if v_grant.patient_id is null then
    v_roles := array['CLINIC_OWNER', 'CLINIC_ADMIN'];
  else
    v_roles := array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR'];
  end if;
  perform graftvision_private.assert_support_clinic_authority(
    p_session_id, v_grant.clinic_id, v_roles);

  -- No self-approve: the approver cannot be the named engineer.
  if v_actor = v_grant.engineer_platform_user_id then
    raise exception using errcode = '42501', message = 'SUPPORT_SELF_APPROVAL_DENIED';
  end if;

  -- Fail closed without the versioned grant policy.
  v_rule := graftvision_private.support_access_rule();
  if v_rule is null
    or coalesce((v_rule ->> 'max_duration_hours')::integer, 0) <= 0 then
    raise exception using errcode = '22023', message = 'SUPPORT_RULE_UNAVAILABLE';
  end if;

  -- Replay before state rejection: an already-approved grant returns
  -- its current state instead of erroring.
  if v_grant.status = 'approved' then
    return query select v_grant.id, false, v_grant.status, v_grant.expires_at;
    return;
  end if;
  if v_grant.status <> 'requested' then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_APPROVABLE';
  end if;

  v_expires_at := clock_timestamp() + make_interval(hours => v_grant.duration_hours);

  perform set_config('graftvision.support_controlled', 'on', true);
  update public.support_grant
  set status = 'approved',
      approved_by = v_actor,
      expires_at = v_expires_at,
      updated_at = clock_timestamp(),
      updated_by = v_actor
  where id = v_grant.id;
  insert into public.support_grant_event (clinic_id, grant_id, event_type, actor_platform_user_id)
  values (v_grant.clinic_id, v_grant.id, 'approved', v_actor);
  perform set_config('graftvision.support_controlled', 'off', true);

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_grant.clinic_id, v_actor, 'user',
    'support.grant_approved', 'support_grant', v_grant.id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'engineer_platform_user_id', v_grant.engineer_platform_user_id,
      'module_scope', v_grant.module_scope,
      'patient_id', v_grant.patient_id,
      'duration_hours', v_grant.duration_hours,
      'expires_at', v_expires_at
    )
  );

  return query select v_grant.id, true, 'approved'::text, v_expires_at;
end;
$$;

revoke all on function graftvision_private.approve_support_grant(uuid, uuid, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled grant denial with a mandatory reason.
-- ---------------------------------------------------------------------------

create function graftvision_private.deny_support_grant(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid,
  p_reason text
) returns table (
  grant_id uuid,
  is_new boolean,
  status text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_rule jsonb;
  v_grant public.support_grant%rowtype;
  v_roles text[];
  v_request_id uuid := gen_random_uuid();
begin
  select * into v_grant
  from public.support_grant
  where id = p_grant_id
  for update;

  if not found then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_FOUND';
  end if;

  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  if v_grant.patient_id is null then
    v_roles := array['CLINIC_OWNER', 'CLINIC_ADMIN'];
  else
    v_roles := array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR'];
  end if;
  perform graftvision_private.assert_support_clinic_authority(
    p_session_id, v_grant.clinic_id, v_roles);

  if p_reason is null or btrim(p_reason) = '' or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'SUPPORT_REASON_REQUIRED';
  end if;

  v_rule := graftvision_private.support_access_rule();
  if v_rule is null
    or coalesce((v_rule ->> 'max_duration_hours')::integer, 0) <= 0 then
    raise exception using errcode = '22023', message = 'SUPPORT_RULE_UNAVAILABLE';
  end if;

  -- Replay before state rejection.
  if v_grant.status = 'denied' then
    return query select v_grant.id, false, v_grant.status;
    return;
  end if;
  if v_grant.status <> 'requested' then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_DENIABLE';
  end if;

  perform set_config('graftvision.support_controlled', 'on', true);
  update public.support_grant
  set status = 'denied',
      deny_reason = p_reason,
      updated_at = clock_timestamp(),
      updated_by = v_actor
  where id = v_grant.id;
  insert into public.support_grant_event (clinic_id, grant_id, event_type, actor_platform_user_id)
  values (v_grant.clinic_id, v_grant.id, 'denied', v_actor);
  perform set_config('graftvision.support_controlled', 'off', true);

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_grant.clinic_id, v_actor, 'user',
    'support.grant_denied', 'support_grant', v_grant.id, 'success',
    v_request_id, 'database',
    jsonb_build_object('reason', p_reason)
  );

  return query select v_grant.id, true, 'denied'::text;
end;
$$;

revoke all on function graftvision_private.deny_support_grant(uuid, uuid, uuid, text)
from public, anon, authenticated;
