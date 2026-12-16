-- SUPPORT-003: support action choke point and post-access review.
--
-- The choke point every support-attributed action must call:
-- graftvision_private.assert_support_action_allowed. It verifies the
-- caller is the grant's named engineer through a live session, the
-- grant exists, is approved, is unexpired, and has an open activation,
-- then enforces the action allowlist: only 'view', 'diagnose', and
-- 'configure' are permitted, only within the grant's module scope and
-- patient scope, and only when the action is among the grant's
-- permitted_actions. The forbidden actions 'clinical_approve',
-- 'role_change', 'share', 'export', and 'delete' are denied with
-- SUPPORT_ACTION_FORBIDDEN — a support engineer can never approve
-- clinical work, change roles, share, export, or delete through this
-- path — and anything else fails closed.
--
-- Every support-attributed action is recorded in the immutable
-- public.support_action_log (grant, action, module scope, patient
-- scope, metadata-only summary, timestamp) through log_support_action,
-- which calls the choke point first. The log carries operational
-- metadata only: never patient content, images, history, private
-- notes, plans, or report bodies.
--
-- Clinic leadership reviews a grant after access through
-- get_support_grant_review, which returns the grant's event history,
-- session activations, and action log for post-access review. Patient-
-- scoped grants are additionally visible to the clinic's doctors.
-- Attempts without a usable grant fail: there is no way to log or
-- assert an action against a grant that does not exist or is not
-- currently usable.
--
-- Task: SUPPORT-003
-- graftvision:dangerous-sql-approved task=SUPPORT-003
-- graftvision:dangerous-sql-reason Forbidden-action choke point and
--   immutable support action log with clinic-visible post-access review;
--   no clinical approval, role change, share, export, or delete through
--   support access.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   The action log is append-only; review is a read projection.

-- ---------------------------------------------------------------------------
-- Support action log (immutable, metadata only).
-- ---------------------------------------------------------------------------

create table public.support_action_log (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  grant_id uuid not null,
  action text not null,
  module_scope text not null,
  patient_id uuid null,
  summary text not null check (length(btrim(summary)) > 0 and length(summary) <= 2000),
  occurred_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, grant_id) references public.support_grant(clinic_id, id)
);

comment on column public.support_action_log.summary is
  'SUPPORT-003: operational metadata only (module, record identifiers, outcome). Never patient content.';

create index support_action_log_grant_idx
  on public.support_action_log(clinic_id, grant_id, occurred_at);

alter table public.support_action_log enable row level security;
alter table public.support_action_log force row level security;

revoke all on public.support_action_log from public, anon, authenticated;

create function graftvision_private.enforce_support_action_log_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '22023', message = 'SUPPORT_ACTION_LOG_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_support_action_log_immutable()
from public, anon, authenticated;

create trigger support_action_log_immutable
  before update or delete on public.support_action_log
  for each row execute function graftvision_private.enforce_support_action_log_immutable();

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + SUPPORT-003 entries).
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
-- Forbidden-action choke point.
-- ---------------------------------------------------------------------------

-- The choke point every support-attributed action must call. Verifies the
-- caller is the grant's named engineer through a live session, the grant
-- is currently usable (exists, approved, unexpired, with an open
-- activation), then enforces the action allowlist: only 'view',
-- 'diagnose', and 'configure' are permitted, only within the grant's
-- module scope and patient scope, and only when the action is among the
-- grant's permitted_actions. The forbidden actions 'clinical_approve',
-- 'role_change', 'share', 'export', and 'delete' are denied with
-- SUPPORT_ACTION_FORBIDDEN; anything unlisted fails closed.
create function graftvision_private.assert_support_action_allowed(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid,
  p_action text,
  p_module_scope text,
  p_patient_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_grant public.support_grant%rowtype;
begin
  -- Only the grant's named engineer, through a live session, may
  -- attribute actions to the grant.
  perform graftvision_private.assert_support_engineer(p_session_id, p_grant_id);

  select * into v_grant
  from public.support_grant
  where id = p_grant_id
  for update;

  if not found then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_FOUND';
  end if;
  if v_grant.status <> 'approved' then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_ACTIVE';
  end if;
  if v_grant.expires_at <= clock_timestamp() then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_EXPIRED';
  end if;

  -- An action needs a currently open activation: access outside the
  -- session window is denied.
  if not exists (
    select 1 from public.support_activation sa
    where sa.grant_id = p_grant_id
      and sa.ended_at is null
  ) then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_ACTIVE';
  end if;

  -- The five forbidden actions are rejected before anything else.
  if p_action in ('clinical_approve', 'role_change', 'share', 'export', 'delete') then
    raise exception using errcode = '22023', message = 'SUPPORT_ACTION_FORBIDDEN';
  end if;

  -- Allowlist: only view, diagnose, configure may proceed.
  if p_action not in ('view', 'diagnose', 'configure') then
    raise exception using errcode = '22023', message = 'SUPPORT_ACTION_UNKNOWN';
  end if;

  -- The action must be within this grant's scope: module, patient, and
  -- the per-grant permitted action subset.
  if p_module_scope <> v_grant.module_scope then
    raise exception using errcode = '22023', message = 'SUPPORT_ACTION_NOT_PERMITTED';
  end if;
  if v_grant.patient_id is null then
    if p_patient_id is not null then
      raise exception using errcode = '22023', message = 'SUPPORT_ACTION_NOT_PERMITTED';
    end if;
  elsif p_patient_id is distinct from v_grant.patient_id then
    raise exception using errcode = '22023', message = 'SUPPORT_ACTION_NOT_PERMITTED';
  end if;
  if not (p_action = any (v_grant.permitted_actions)) then
    raise exception using errcode = '22023', message = 'SUPPORT_ACTION_NOT_PERMITTED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_support_action_allowed(uuid, uuid, uuid, text, text, uuid)
from public, anon, authenticated;
-- ---------------------------------------------------------------------------
-- Controlled action logging: the choke point runs first.
-- ---------------------------------------------------------------------------

-- Records one support-attributed action. The choke point runs first, so
-- forbidden actions, out-of-scope actions, and anything without a live
-- activation for the named engineer never reach the log. The summary is
-- operational metadata only.
create function graftvision_private.log_support_action(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid,
  p_action text,
  p_module_scope text,
  p_patient_id uuid,
  p_summary text
) returns table (
  log_id uuid
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_grant public.support_grant%rowtype;
  v_log_id uuid;
  v_request_id uuid := gen_random_uuid();
begin
  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  -- The choke point: identity, named engineer, live session, grant
  -- usability, forbidden actions, grant scope.
  perform graftvision_private.assert_support_action_allowed(
    p_session_id, p_provider_identity_id, p_grant_id, p_action, p_module_scope, p_patient_id);

  if p_summary is null
    or btrim(p_summary) = ''
    or length(p_summary) > 2000 then
    raise exception using errcode = '22023', message = 'SUPPORT_SUMMARY_REQUIRED';
  end if;

  select * into v_grant
  from public.support_grant
  where id = p_grant_id;

  insert into public.support_action_log
    (clinic_id, grant_id, action, module_scope, patient_id, summary)
  values
    (v_grant.clinic_id, p_grant_id, p_action, p_module_scope, p_patient_id, p_summary)
  returning id into v_log_id;

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_grant.clinic_id, v_actor, 'user',
    'support.action_logged', 'support_action_log', v_log_id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'grant_id', p_grant_id,
      'action', p_action,
      'module_scope', p_module_scope
    )
  );

  return query select v_log_id;
end;
$$;

revoke all on function graftvision_private.log_support_action(uuid, uuid, uuid, text, text, uuid, text)
from public, anon, authenticated;
-- ---------------------------------------------------------------------------
-- Clinic-visible post-access review: grant events, sessions, action log.
-- ---------------------------------------------------------------------------

-- Post-access review for clinic leadership: the grant's lifecycle events,
-- session activations, and every logged action, in chronological order.
-- Clinic owners and clinic admins can review any grant for their clinic;
-- doctors can review patient-scoped grants for their clinic. Support
-- engineers can never run the review.
create function graftvision_private.get_support_grant_review(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid
) returns table (
  entry_kind text,
  entry_at timestamptz,
  actor_label text,
  entry_detail text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_grant public.support_grant%rowtype;
begin
  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  select * into v_grant
  from public.support_grant
  where id = p_grant_id;

  if not found then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_FOUND';
  end if;

  -- Leadership always; doctors only for patient-scoped grants.
  if v_grant.patient_id is not null then
    perform graftvision_private.assert_support_clinic_authority(
      p_session_id, v_grant.clinic_id, array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR']);
  else
    perform graftvision_private.assert_support_clinic_authority(
      p_session_id, v_grant.clinic_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']);
  end if;

  -- The grant-event branch excludes 'session_started': every activation
  -- writes that event row, and activations are projected from
  -- public.support_activation below with the engineer actor label, so
  -- counting both would double-count each session.
  return query
  select
    e.event_type,
    e.occurred_at,
    ('Clinic user ' || left(coalesce(e.actor_platform_user_id::text, 'system'), 8))::text,
    coalesce(e.detail, e.event_type)::text
  from public.support_grant_event e
  where e.clinic_id = v_grant.clinic_id
    and e.grant_id = p_grant_id
    and e.event_type <> 'session_started'
  union all
  select
    'session_started'::text,
    a.started_at,
    ('Support engineer ' || left(coalesce(v_grant.engineer_platform_user_id::text, 'system'), 8))::text,
    ('Session activated for module scope ' || v_grant.module_scope)::text
  from public.support_activation a
  where a.clinic_id = v_grant.clinic_id
    and a.grant_id = p_grant_id
  union all
  select
    'action_logged'::text,
    l.occurred_at,
    ('Support engineer ' || left(coalesce(v_grant.engineer_platform_user_id::text, 'system'), 8))::text,
    (l.action || ' on ' || l.module_scope || ' — ' || l.summary)::text
  from public.support_action_log l
  where l.clinic_id = v_grant.clinic_id
    and l.grant_id = p_grant_id
  order by 2, 1;
end;
$$;

revoke all on function graftvision_private.get_support_grant_review(uuid, uuid, uuid)
from public, anon, authenticated;
