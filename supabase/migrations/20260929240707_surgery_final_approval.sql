-- ============================================================================
-- Task: SURGERY-003 — Final surgical plan approval and patient acknowledgement
-- Created UTC: 20260929240707
--
-- graftvision:dangerous-sql-reason Controlled acknowledgement ledger: security-definer functions record patient acknowledgements of the exact approved final surgical plan; RLS is forced on the acknowledgement and idempotency ledgers and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=SURGERY-003
-- graftvision:corrective-plan Forward-fix through an additive migration; acknowledgement and audit history preserved.
-- Ordering: runs after 20260929240706_surgery_final_assessment.sql; carries
-- the full audit-action validator forward (procedure.* actions included).
--
-- Depends on SURGERY-002 (submitted final assessment), APPROVAL (exact
-- doctor approval pattern).
--
-- Final surgical plan approval and acknowledgement:
--   * The submitted final assessment (SURGERY-002) is approved through the
--     existing APPROVAL domain: this migration extends
--     approval_request.resource_type with 'surgery_final_assessment'. The
--     approval request pins the exact assessment revision
--     (resource_root_id = resource_id = assessment_id,
--     source_revision = assessment revision at submit).
--   * Approval decisions stay doctor-only under
--     assert_approval_doctor_authority (non-doctor approve is rejected);
--     stale expected-source-revision decisions are rejected by the approval
--     domain.
--   * Separately, the patient acknowledges the APPROVED plan in
--     surgery_patient_acknowledgement, recorded by clinic staff who witness
--     it (doctor or clinical assistant, SURGERY-PERM-005). Acknowledgement
--     requires the approval to be 'approved' AND to pin the assessment's
--     current revision exactly — a plan that changed after approval cannot
--     be acknowledged.
--   * surgery_final_plan_approved_and_acknowledged(assessment_id) is the
--     policy predicate the procedure chain gates on: true only when the
--     assessment is submitted, an approved approval pins its exact
--     revision, and a patient acknowledgement exists.
-- Clinical safety:
--   * Exact doctor approval (no provisional/stale approvals); separate
--     patient acknowledgement only after approval; everything audited;
--     idempotent and concurrency-safe.
-- Corrective plan: forward-fix through an additive migration; acknowledgement and audit history preserved
-- ============================================================================

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed',
    'ai_map.proposal_expired', 'ai_map.proposal_submitted', 'ai_map.reconstruction_expired',
    'ai_planning.decide', 'ai_planning.feedback', 'ai_planning.import', 'ai_planning.propose',
    'ai_planning.proposal_superseded', 'ai_planning.version_pinned',
    'approval.amended', 'approval.decided', 'approval.rejected',
    'approval.requested', 'approval.superseded',
    'approval.submitted', 'approval.superseded', 'audit.correct', 'audit.create',
    'auth.login_failed', 'auth.login_succeeded', 'auth.logout', 'auth.mfa_verified',
    'auth.password_changed', 'auth.password_reset_completed', 'auth.password_reset_requested',
    'auth.session_revoked', 'auth.session_rotated',
    'clinic.branding_updated', 'clinic.created', 'clinic.deactivated', 'clinic.reactivated',
    'clinic.settings_updated', 'clinic.suspended',
    'clinical_history.amendment_request', 'clinical_history.doctor_review',
    'clinical_history.material_amend', 'clinical_history.retract',
    'clinical_history.submit_review', 'clinical_history.supersede',
    'clinical_history.version_create', 'clinical_rule.registered', 'clinical_rule.retired',
    'consultation.complete', 'consultation.concurrency_conflict', 'consultation.create',
    'consultation.doctor_assign', 'consultation.doctor_reassign', 'consultation.reopen',
    'consultation.status_change', 'doctor.verification.expired', 'doctor.verification.pending',
    'doctor.verification.rejected', 'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create', 'doctor_private_note.retract',
    'doctor_private_note.sensitive_read', 'graft.plan_invalidated', 'graft.plan_version_created',
    'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.candidates_invalidated', 'measurement.submitted', 'measurement.version_created',
    'membership.create', 'membership.deactivate',
    'membership.reactivate', 'membership.read', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change',
    'planning.finalized', 'planning.invalidated', 'platform.admin',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create',
    'presentation.manifest_created', 'presentation.manifest_version_created',
    'procedure.count_corrected', 'procedure.count_recorded',
    'procedure.deviation_recorded', 'procedure.exception_signed',
    'procedure.postop_draft_saved', 'procedure.postop_finalised',
    'procedure.reconciled', 'procedure.record_created',
    'procedure.record_transitioned', 'procedure.review_submitted',
    'procedure.snapshot_sealed', 'procedure.team_updated',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed', 'reconstruction.job_created',
    'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created',
    'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created',
    'report.approved', 'report.checklist_completed', 'report.content_built', 'report.corrected',
    'report.created', 'report.pdf_failed', 'report.pdf_requested', 'report.pdf_retried',
    'report.pdf_succeeded', 'report.share_created', 'report.share_downloaded',
    'report.share_expired', 'report.share_revoked', 'report.superseded', 'report.version_created',
    'scan.analyzer_handoff_claimed', 'scan.analyzer_handoff_created', 'scan.analyzer_handoff_failed',
    'scan.capture_completed', 'scan.capture_started', 'scan.device_paired', 'scan.device_unpaired',
    'scan.media_discarded', 'scan.media_replaced', 'scan.media_uploaded', 'scan.pairing_claimed',
    'scan.pairing_expired', 'scan.pairing_revoked', 'scan.quality_assessed', 'scan.quality_overridden',
    'scan.session_cancelled', 'scan.session_completed', 'scan.session_created', 'session.created',
    'session.expired', 'session.revoked', 'shared_device.lock_acquired', 'shared_device.lock_released',
    'shared_device.lock_stolen', 'surgery.episode_created', 'surgery.episode_transitioned',
    'surgery.final_allocation_recorded', 'surgery.final_assessment_created',
    'surgery.final_assessment_submitted', 'surgery.final_capture_recorded',
    'surgery.final_deviation_recorded', 'surgery.final_hairline_recorded',
    'surgery.final_measurement_recorded', 'surgery.final_region_recorded',
    'surgery.patient_acknowledged'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text)
  from public, anon, authenticated;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package', 'ai_planning_proposal', 'ai_planning_proposal_decision',
    'ai_planning_proposal_import', 'application_session', 'approval_pointer',
    'approval_request', 'audit_event', 'backup_event', 'clinic',
    'clinic_backup_status', 'clinic_invitation', 'clinic_membership',
    'clinic_membership_role', 'clinic_restore_request', 'clinic_subscription',
    'clinic_usage_daily', 'clinical_history', 'clinical_rule', 'consultation',
    'consultation_assignment', 'consultation_lifecycle_event', 'doctor_private_note',
    'doctor_verification', 'entitlement_override', 'graft_plan', 'graft_plan_version',
    'hairline_design', 'hairline_design_version', 'invalidation_override',
    'material_change_event', 'measurement', 'measurement_version',
    'model_annotation_package', 'patient', 'patient_privacy_acknowledgement',
    'payment_provider_settings', 'payment_webhook_event', 'platform_plan',
    'platform_user', 'platform_user_role', 'preliminary_assessment',
    'preliminary_assessment_version', 'presentation_manifest',
    'presentation_manifest_version', 'presentation_session',
    'presentation_session_event', 'procedure_count_event', 'procedure_deviation',
    'procedure_postop_record', 'procedure_reconciliation', 'procedure_record',
    'procedure_review', 'procedure_snapshot',
    'reconstruction_artifact',
    'reconstruction_input_manifest', 'reconstruction_job',
    'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'region', 'region_version', 'report',
    'report_builder_content', 'report_content_block', 'report_correction',
    'report_idempotency', 'report_pdf_job', 'report_pdf_job_event', 'report_share',
    'report_share_attempt', 'report_share_event', 'report_version', 'restore_drill',
    'review_notification', 'role_definition', 'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_quality_report',
    'scan_quality_result', 'scan_session', 'scan_session_participant',
    'storage_key_policy', 'storage_object_key', 'subscription_event',
    'support_action_log', 'support_activation', 'support_grant', 'support_grant_event',
    'surgery_episode', 'surgery_final_assessment', 'surgery_patient_acknowledgement',
    'system', 'system_setting', 'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;


-- ---------------------------------------------------------------------------
-- The final surgical plan is approved through the APPROVAL domain with a new
-- resource type. The request pins the exact submitted assessment revision.
-- ---------------------------------------------------------------------------

alter table public.approval_request
  drop constraint approval_request_resource_type_check;

alter table public.approval_request
  add constraint approval_request_resource_type_check
  check (resource_type in (
    'graft_plan_version', 'measurement_version', 'hairline_design_version',
    'report_version', 'surgery_final_assessment'
  ));

-- ---------------------------------------------------------------------------
-- Patient acknowledgement: recorded separately, after the doctor's exact
-- approval, by staff who witness the patient (doctor or clinical assistant).
-- One acknowledgement per final assessment.
-- ---------------------------------------------------------------------------

create table public.surgery_patient_acknowledgement (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid not null references public.surgery_final_assessment(id),
  approval_request_id uuid not null references public.approval_request(id),
  acknowledgement_method text not null
    check (acknowledgement_method in ('in_person', 'video_call', 'digital_signature')),
  patient_statement text not null
    check (patient_statement <> '' and octet_length(convert_to(patient_statement, 'UTF8')) <= 1000),
  recorded_by uuid not null references public.platform_user(id),
  acknowledged_at timestamptz not null default clock_timestamp(),
  revision integer not null default 1 check (revision > 0),
  constraint surgery_patient_acknowledgement_one_per_assessment unique (assessment_id)
);

alter table public.surgery_patient_acknowledgement enable row level security;
alter table public.surgery_patient_acknowledgement force row level security;
revoke all on public.surgery_patient_acknowledgement from public, anon, authenticated;
create trigger surgery_patient_acknowledgement_controlled
  before insert or update or delete on public.surgery_patient_acknowledgement
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

comment on column public.surgery_patient_acknowledgement.patient_statement is
  'SURGERY-003: the patient''s own acknowledgement statement, recorded verbatim by the witnessing staff member.';

create table public.surgery_patient_acknowledgement_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid references public.surgery_final_assessment(id),
  request_family text not null check (request_family in ('acknowledge')),
  request_hash text not null,
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.surgery_patient_acknowledgement_idempotency enable row level security;
alter table public.surgery_patient_acknowledgement_idempotency force row level security;
revoke all on public.surgery_patient_acknowledgement_idempotency from public, anon, authenticated;
create trigger surgery_patient_acknowledgement_idempotency_controlled
  before insert or update or delete on public.surgery_patient_acknowledgement_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- graftvision:dangerous-sql-reason Controlled acknowledgement ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=SURGERY-003

-- ---------------------------------------------------------------------------
-- Acknowledgement permissions: SURGERY-PERM-005 (write: doctor or clinical
-- assistant who witnesses the patient), SURGERY-PERM-006 (read).
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('SURGERY-PERM-005'),
  ('SURGERY-PERM-006')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'SURGERY-PERM-005'),
  ('CLINICAL_ASSISTANT', 'SURGERY-PERM-005'),
  ('DOCTOR', 'SURGERY-PERM-006'),
  ('CLINICAL_ASSISTANT', 'SURGERY-PERM-006')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Records the patient's acknowledgement of the final surgical plan. The
-- acknowledgement is only valid when the referenced approval request is
-- 'approved' AND pins the assessment's current revision exactly: a plan
-- that changed after the doctor's approval cannot be acknowledged.
-- ---------------------------------------------------------------------------

create function graftvision_private.acknowledge_surgery_plan(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_approval_request_id uuid,
  p_method text,
  p_patient_statement text,
  p_idempotency_key uuid
)
returns table (acknowledgement_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_approval public.approval_request%rowtype;
  v_assessment public.surgery_final_assessment%rowtype;
  v_actor uuid;
  v_statement text;
  v_request_hash text;
  v_existing public.surgery_patient_acknowledgement_idempotency%rowtype;
  v_ack_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_method not in ('in_person', 'video_call', 'digital_signature') then
    raise exception using errcode = '22023', message = 'SURGERY_ACK_METHOD_INVALID';
  end if;
  v_statement := nullif(btrim(coalesce(p_patient_statement, '')), '');
  if v_statement is null or octet_length(convert_to(v_statement, 'UTF8')) > 1000 then
    raise exception using errcode = '22023', message = 'SURGERY_ACK_STATEMENT_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_approval from public.approval_request where id = p_approval_request_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_ACK_APPROVAL_NOT_FOUND';
  end if;
  if v_approval.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if v_approval.resource_type <> 'surgery_final_assessment' then
    raise exception using errcode = '22023', message = 'SURGERY_ACK_RESOURCE_INVALID';
  end if;
  if v_approval.approval_status <> 'approved' then
    raise exception using errcode = '22023', message = 'SURGERY_ACK_REQUIRES_APPROVED_PLAN';
  end if;

  select * into v_assessment
    from public.surgery_final_assessment
    where id = v_approval.resource_root_id
    for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.assessment_state <> 'submitted' then
    raise exception using errcode = '25001', message = 'SURGERY_ACK_ASSESSMENT_NOT_SUBMITTED';
  end if;
  -- Exact approval: the approval must pin the assessment's current
  -- revision. A changed-after-approval plan cannot be acknowledged.
  if v_approval.source_revision <> v_assessment.revision then
    raise exception using errcode = '40001', message = 'SURGERY_ACK_STALE_ASSESSMENT';
  end if;

  -- The recorder is clinic staff who witnesses the patient (doctor or
  -- clinical assistant); the approval decision itself stays doctor-only in
  -- the APPROVAL domain.
  if not graftvision_private.has_application_session_permission(
    p_session_id, v_actor, 'clinic', v_context.clinic_id, 'SURGERY-PERM-005'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'acknowledge_surgery_plan|' || p_approval_request_id::text || '|' ||
      p_method || '|' || v_statement,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_patient_acknowledgement_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    select id into v_ack_id
      from public.surgery_patient_acknowledgement
      where clinic_id = v_context.clinic_id and assessment_id = v_existing.assessment_id;
    return query select v_ack_id, v_existing.result_revision, false;
    return;
  end if;

  -- One acknowledgement per final assessment.
  if exists (
    select 1 from public.surgery_patient_acknowledgement
    where assessment_id = v_assessment.id
  ) then
    raise exception using errcode = '23000', message = 'SURGERY_ACK_ALREADY_RECORDED';
  end if;

  -- Satisfies the controlled-mutation triggers on the acknowledgement and
  -- idempotency ledgers for the writes below.
  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled patient acknowledgement: exact approved plan only, witnessed by permitted staff, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-003
  insert into public.surgery_patient_acknowledgement (
    clinic_id, assessment_id, approval_request_id, acknowledgement_method,
    patient_statement, recorded_by
  ) values (
    v_context.clinic_id, v_assessment.id, p_approval_request_id, p_method,
    v_statement, v_actor
  )
  returning id into v_ack_id;

  insert into public.surgery_patient_acknowledgement_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_assessment.id, 'acknowledge', v_request_hash,
    1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; acknowledgement and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.patient_acknowledged',
    'surgery_final_assessment', v_assessment.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'acknowledgement_id', v_ack_id,
      'approval_request_id', p_approval_request_id,
      'acknowledgement_method', p_method,
      'revision', 1
    )
  );

  return query select v_ack_id, 1, true;
end;
$$;

revoke all on function graftvision_private.acknowledge_surgery_plan(uuid, uuid, uuid, text, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Policy predicate for the procedure chain: the final plan is ready only
-- when the assessment is submitted, an approval pins its exact revision,
-- and the patient has acknowledged it.
-- ---------------------------------------------------------------------------

create function graftvision_private.surgery_final_plan_approved_and_acknowledged(
  p_assessment_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_assessment public.surgery_final_assessment%rowtype;
begin
  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id;
  if not found then
    return false;
  end if;
  if v_assessment.assessment_state <> 'submitted' then
    return false;
  end if;
  if not exists (
    select 1 from public.approval_request a
    where a.resource_type = 'surgery_final_assessment'
      and a.resource_root_id = p_assessment_id
      and a.approval_status = 'approved'
      and a.source_revision = v_assessment.revision
  ) then
    return false;
  end if;
  if not exists (
    select 1 from public.surgery_patient_acknowledgement ack
    where ack.assessment_id = p_assessment_id
  ) then
    return false;
  end if;
  return true;
end;
$$;

revoke all on function graftvision_private.surgery_final_plan_approved_and_acknowledged(uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only acknowledgement view for the care team (SURGERY-PERM-006).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_surgery_patient_acknowledgement(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid
)
returns table (
  acknowledgement_id uuid,
  approval_request_id uuid,
  acknowledgement_method text,
  patient_statement text,
  recorded_by uuid,
  acknowledged_at timestamptz,
  revision integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_ack public.surgery_patient_acknowledgement%rowtype;
begin
  select * into strict v_assessment from public.surgery_final_assessment where id = p_assessment_id;
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.has_application_session_permission(
    p_session_id, v_context.actor_id, 'clinic', v_context.clinic_id, 'SURGERY-PERM-006'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  select * into v_ack
    from public.surgery_patient_acknowledgement
    where assessment_id = p_assessment_id;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_ACK_NOT_RECORDED';
  end if;

  return query select
    v_ack.id, v_ack.approval_request_id, v_ack.acknowledgement_method,
    v_ack.patient_statement, v_ack.recorded_by, v_ack.acknowledged_at, v_ack.revision;
end;
$$;

revoke all on function graftvision_private.get_surgery_patient_acknowledgement(uuid, uuid, uuid)
  from public, anon, authenticated;
