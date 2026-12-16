-- APPROVAL-003: doctor review notifications and the review queue read model.
--
-- Tables:
--   public.review_notification
--     Durable "review requested" ledger: one row per approval request. When a
--     doctor submits a clinical approval (APPROVAL-002), the app records a
--     review notification so the clinic's doctors have a durable,
--     auditable signal that a review is pending. Delivery channels (email,
--     push) are out of scope: this ledger is the notification record, and the
--     live review queue is read from approval_request itself.
--
-- Controlled functions (SECURITY DEFINER, empty search path, revoked public):
--   request_review_notification
--     Verified-Doctor-in-clinic records the review request for a submitted
--     approval. Exactly one notification per approval (unique constraint +
--     ON CONFLICT convergence); the idempotency key feeds the audit trail.
--   read_review_queue
--     Doctor-scoped read model: submitted approvals in the clinic, oldest
--     first, each annotated with whether a review was requested.
--
-- Audit: notification requests are audited (approval.review_requested). The
-- audit catalog is replaced with a strict superset of the APPROVAL-004
-- catalog plus the new action/resource. No existing function or table is
-- otherwise modified.
--
-- Tenant and RLS impact: review_notification carries clinic_id, forces RLS,
-- and grants no ordinary access; rows reference the approval's clinic so they
-- cannot escape it.
--
-- Data impact: new table only; no backfill; no existing rows touched.
--
-- Verification: supabase/tests/database/approval_review.test.sql (pgTAP);
-- tooling/verify-approval-review-policy.mjs; Docker execution pending on the
-- owner MacBook.
--
-- graftvision:dangerous-sql-approved task=APPROVAL-003
-- graftvision:dangerous-sql-reason Controlled review-notification writes
--   guarded by verified Doctor authority, approval row locks, and
--   exactly-once convergence on the approval id.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Notification rows are immutable once written; audit history is preserved.

create table public.review_notification (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  approval_request_id uuid not null references public.approval_request(id),
  requested_by_platform_user_id uuid not null references public.platform_user(id),
  requested_at timestamptz not null default clock_timestamp(),
  constraint review_notification_approval_unique unique (approval_request_id)
);

create index review_notification_queue_idx
  on public.review_notification (clinic_id, requested_at);

alter table public.review_notification enable row level security;
alter table public.review_notification force row level security;
revoke all on public.review_notification from public, anon, authenticated;

create trigger review_notification_controlled
  before insert or update or delete on public.review_notification
  for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create function graftvision_private.request_review_notification(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_approval_id uuid,
  p_idempotency_key uuid
)
returns table (notification_id uuid, already_requested boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_context record;
  v_approval record;
  v_notification_id uuid := null;
begin
  select * into v_context
    from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);
  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'APPROVAL_IDENTITY_MISMATCH';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  select ar.id, ar.clinic_id, ar.approval_status
    into v_approval
    from public.approval_request ar
    where ar.id = p_approval_id
    for update;
  if not found or v_approval.clinic_id <> p_clinic_id then
    raise exception using errcode = '02000', message = 'REVIEW_NOTIFICATION_APPROVAL_NOT_FOUND';
  end if;
  if v_approval.approval_status <> 'submitted' then
    raise exception using errcode = '22023', message = 'REVIEW_NOTIFICATION_NOT_SUBMITTED';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  -- Exactly one notification per approval: concurrent requesters converge on
  -- the first committed row.
  insert into public.review_notification (
    clinic_id, approval_request_id, requested_by_platform_user_id
  )
  values (p_clinic_id, p_approval_id, p_provider_identity_id)
  on conflict (approval_request_id) do nothing
  returning id into v_notification_id;

  if v_notification_id is null then
    select rn.id into v_notification_id
      from public.review_notification rn
      where rn.approval_request_id = p_approval_id;
    return query select v_notification_id, true;
    return;
  end if;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', p_clinic_id, p_provider_identity_id, 'user',
    'approval.review_requested', 'review_notification', v_notification_id,
    'success', p_idempotency_key, 'database',
    jsonb_build_object('approval_request_id', p_approval_id)
  );

  return query select v_notification_id, false;
end;
$$;
revoke all on function graftvision_private.request_review_notification(uuid, uuid, uuid, uuid, uuid)
  from public, anon, authenticated;

create function graftvision_private.read_review_queue(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_context record;
  v_actor_id uuid := graftvision_private.current_platform_user_id();
begin
  if v_actor_id is null or v_actor_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REVIEW_QUEUE_IDENTITY_MISMATCH';
  end if;
  select * into v_context
    from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);

  return coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'approval_id', ar.id,
        'resource_type', ar.resource_type,
        'resource_root_id', ar.resource_root_id,
        'resource_id', ar.resource_id,
        'source_revision', ar.source_revision,
        'dependency_revisions', ar.dependency_revisions,
        'patient_id', ar.patient_id,
        'requested_by_platform_user_id', ar.requested_by_platform_user_id,
        'created_at', ar.created_at,
        'notification_requested', rn.id is not null,
        'notification_requested_at', rn.requested_at
      )
      order by ar.created_at
    )
    from public.approval_request ar
    left join public.review_notification rn on rn.approval_request_id = ar.id
    where ar.clinic_id = p_clinic_id
      and ar.approval_status = 'submitted'
  ), '[]'::jsonb);
end;
$$;
revoke all on function graftvision_private.read_review_queue(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + APPROVAL-003 entries).
-- Superset of the APPROVAL-004 catalog plus approval.review_requested and
-- review_notification. No existing function or table is otherwise modified.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed',
    'ai_map.proposal_created', 'ai_map.proposal_failed', 'ai_map.proposal_imported',
    'ai_planning.decide', 'ai_planning.feedback', 'ai_planning.import', 'ai_planning.propose',
    'ai_planning.supersede', 'approval.amended', 'approval.approved',
    'approval.invalidation_overridden', 'approval.material_change_detected',
    'approval.pointer_updated', 'approval.rejected', 'approval.review_requested',
    'approval.submitted', 'approval.superseded', 'audit.correct', 'audit.create',
    'authority.cross_scope_denied', 'authority.scope_change', 'authorization.version_increment',
    'clinic.branding_conflict', 'clinic.branding_update', 'clinic.branding_view', 'clinic.create',
    'clinic.inactivate', 'clinic.onboarding_attest', 'clinic.onboarding_blocked',
    'clinic.onboarding_ready', 'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.read',
    'clinic.settings_conflict', 'clinic.settings_update', 'clinic.settings_view', 'clinic.suspend',
    'clinical_history.amendment_request', 'clinical_history.doctor_review',
    'clinical_history.material_amend', 'clinical_history.retract',
    'clinical_history.submit_review', 'clinical_history.supersede',
    'clinical_history.version_create', 'clinical_rule.registered', 'clinical_rule.retired',
    'consultation.complete', 'consultation.concurrency_conflict', 'consultation.create',
    'consultation.doctor_assign', 'consultation.doctor_reassign', 'consultation.reopen',
    'consultation.status_change', 'doctor.verification.expired', 'doctor.verification.pending',
    'doctor.verification.rejected', 'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create', 'doctor_private_note.retract',
    'doctor_private_note.sensitive_read', 'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.version_created', 'membership.create', 'membership.deactivate',
    'membership.reactivate', 'membership.read', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change',
    'planning.finalized', 'planning.invalidated', 'platform.admin',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed', 'reconstruction.job_created',
    'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created',
    'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created', 'role.assign',
    'role.remove', 'scan_capture.asset_superseded', 'scan_capture.preview_accessed',
    'scan_capture.upload_completed', 'scan_quality.analyzer_handoff_created',
    'scan_quality.override_recorded', 'scan_quality.retake_requested',
    'scan_quality.validation_saved', 'scan_session.complete', 'scan_session.create',
    'scan_session.expire', 'scan_session.pair', 'scan_session.revoke', 'scan_session.transition',
    'session.create', 'session.deny_inactive_user', 'session.end', 'session.expire_absolute',
    'session.expire_idle', 'session.lock', 'session.logout_after_lock',
    'session.reauthentication_failed', 'session.revoke_authorization_change',
    'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.unlock', 'storage_key.validate', 'system.migration',
    'user.deactivate', 'user.reactivate'
  );
$$;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package', 'ai_planning_proposal', 'ai_planning_proposal_decision',
    'ai_planning_proposal_import', 'application_session', 'approval_pointer', 'approval_request',
    'audit_event', 'clinic', 'clinic_invitation', 'clinic_membership', 'clinic_membership_role',
    'clinical_history', 'clinical_rule', 'consultation', 'consultation_assignment',
    'consultation_lifecycle_event', 'doctor_private_note', 'doctor_verification',
    'hairline_design', 'hairline_design_version', 'invalidation_override', 'material_change_event',
    'measurement', 'measurement_version', 'model_annotation_package', 'patient',
    'patient_privacy_acknowledgement', 'platform_user', 'platform_user_role',
    'preliminary_assessment', 'reconstruction_artifact', 'reconstruction_input_manifest',
    'reconstruction_job', 'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'review_notification', 'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;
