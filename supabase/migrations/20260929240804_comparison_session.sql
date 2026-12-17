-- ============================================================================
-- Task: COMPARE-001 — Baseline/source selection and suitability metadata
-- Created UTC: 20260929240804
--
-- graftvision:dangerous-sql-reason Controlled comparison ledger: clinical-team security-definer functions create comparison sessions over exact media sources and assess source suitability; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=COMPARE-001
-- graftvision:corrective-plan Forward-fix through an additive migration; comparison and audit history preserved.
-- Ordering: runs after 20260929240803_followup_assessment.sql; carries the
-- full audit-action and audit-resource-type validators forward.
--
-- Depends on FOLLOW-002 (visit images), MEDIA (scan_capture_asset reuse),
-- REPORT (candidate/report path continued in COMPARE-003).
--
-- Comparison session:
--   * `comparison_session`: one session per baseline/follow-up source pair
--     bound to a completed (Doctor-reviewed) procedure record. Sources are
--     exact scan_capture_asset rows (media reuse) in the same clinic and for
--     the same patient; foreign/incompatible/stale sources are rejected.
--     The baseline must be captured before the follow-up (temporal order).
--   * `assess_comparison_suitability`: revision-guarded suitability
--     assessment stored as metadata. Suitability is about source
--     compatibility only — capture-step (angle) match, angle-group
--     fallback, current (non-superseded) sources, temporal order — never a
--     growth or outcome claim. Verdict: suitable | partial | unsuitable,
--     with an explicit reasons list.
--   * Angle groups (for standard-angle grouping in COMPARE-002):
--     frontal (front), profile (left_profile, right_profile), crown
--     (crown), donor (donor_rear, donor_left, donor_right).
--
-- Clinical safety:
--   * Comparisons reference approved/finalised records only: the procedure
--     record must be completed (sealed Doctor review snapshot).
--   * No growth claims: suitability describes source compatibility; the
--     suitability metadata can never become an outcome claim.
-- Corrective plan: forward-fix through an additive migration; comparison and audit history preserved
-- ============================================================================

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted',
    'ai_map.annotation_rejected',
    'ai_map.proposal_completed',
    'ai_map.proposal_expired',
    'ai_map.proposal_submitted',
    'ai_map.reconstruction_expired',
    'ai_planning.decide',
    'ai_planning.feedback',
    'ai_planning.import',
    'ai_planning.proposal_superseded',
    'ai_planning.propose',
    'ai_planning.version_pinned',
    'approval.amended',
    'approval.decided',
    'approval.rejected',
    'approval.requested',
    'approval.submitted',
    'approval.superseded',
    'approval.superseded',
    'audit.correct',
    'audit.create',
    'auth.login_failed',
    'auth.login_succeeded',
    'auth.logout',
    'auth.mfa_verified',
    'auth.password_changed',
    'auth.password_reset_completed',
    'auth.password_reset_requested',
    'auth.session_revoked',
    'auth.session_rotated',
    'clinic.branding_updated',
    'clinic.created',
    'clinic.deactivated',
    'clinic.reactivated',
    'clinic.settings_updated',
    'clinic.suspended',
    'clinical_history.amendment_request',
    'clinical_history.doctor_review',
    'clinical_history.material_amend',
    'clinical_history.retract',
    'clinical_history.submit_review',
    'clinical_history.supersede',
    'clinical_history.version_create',
    'clinical_rule.registered',
    'clinical_rule.retired',
    'comparison.session_created',
    'comparison.suitability_assessed',
    'consultation.complete',
    'consultation.concurrency_conflict',
    'consultation.create',
    'consultation.doctor_assign',
    'consultation.doctor_reassign',
    'consultation.reopen',
    'consultation.status_change',
    'doctor.verification.expired',
    'doctor.verification.pending',
    'doctor.verification.rejected',
    'doctor.verification.revoked',
    'doctor.verification.verified',
    'doctor_private_note.amend',
    'doctor_private_note.create',
    'doctor_private_note.retract',
    'doctor_private_note.sensitive_read',
    'followup.assessment_recorded',
    'followup.assessment_updated',
    'followup.checkpoint_config_created',
    'followup.checkpoint_config_updated',
    'followup.visit_cancelled',
    'followup.visit_completed',
    'followup.visit_created',
    'followup.visit_missed',
    'followup.visit_rescheduled',
    'followup.visit_scheduled',
    'followup.visit_updated',
    'graft.plan_invalidated',
    'graft.plan_version_created',
    'hairline.version_created',
    'hairline.version_undone',
    'invitation.accept',
    'invitation.create',
    'invitation.resend',
    'invitation.revoke',
    'measurement.candidates_invalidated',
    'measurement.submitted',
    'measurement.version_created',
    'membership.create',
    'membership.deactivate',
    'membership.reactivate',
    'membership.read',
    'membership.role_assign',
    'membership.role_remove',
    'membership.suspend',
    'patient.archive',
    'patient.create',
    'patient.duplicate_override',
    'patient.duplicate_warning',
    'patient.privacy_acknowledge',
    'patient.privacy_withdraw',
    'patient.registration_create',
    'patient.restore',
    'patient.status_change',
    'planning.finalized',
    'planning.invalidated',
    'platform.admin',
    'preliminary_assessment.doctor_review',
    'preliminary_assessment.retract',
    'preliminary_assessment.supersede',
    'preliminary_assessment.version_create',
    'presentation.manifest_created',
    'presentation.manifest_version_created',
    'procedure.count_corrected',
    'procedure.count_recorded',
    'procedure.deviation_recorded',
    'procedure.exception_signed',
    'procedure.postop_draft_saved',
    'procedure.postop_finalised',
    'procedure.reconciled',
    'procedure.record_created',
    'procedure.record_transitioned',
    'procedure.review_submitted',
    'procedure.snapshot_sealed',
    'procedure.team_updated',
    'reconstruction.artifact_recorded',
    'reconstruction.asset_normalized',
    'reconstruction.execution_failed',
    'reconstruction.execution_started',
    'reconstruction.execution_succeeded',
    'reconstruction.input_accessed',
    'reconstruction.job_cancelled',
    'reconstruction.job_claimed',
    'reconstruction.job_created',
    'reconstruction.job_failed',
    'reconstruction.job_progressed',
    'reconstruction.job_retried',
    'reconstruction.job_succeeded',
    'reconstruction.manifest_created',
    'reconstruction.output_manifest_created',
    'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created',
    'region.version_created',
    'report.approved',
    'report.checklist_completed',
    'report.content_built',
    'report.corrected',
    'report.created',
    'report.pdf_failed',
    'report.pdf_requested',
    'report.pdf_retried',
    'report.pdf_succeeded',
    'report.share_created',
    'report.share_downloaded',
    'report.share_expired',
    'report.share_revoked',
    'report.superseded',
    'report.version_created',
    'scan.analyzer_handoff_claimed',
    'scan.analyzer_handoff_created',
    'scan.analyzer_handoff_failed',
    'scan.capture_completed',
    'scan.capture_started',
    'scan.device_paired',
    'scan.device_unpaired',
    'scan.media_discarded',
    'scan.media_replaced',
    'scan.media_uploaded',
    'scan.pairing_claimed',
    'scan.pairing_expired',
    'scan.pairing_revoked',
    'scan.quality_assessed',
    'scan.quality_overridden',
    'scan.session_cancelled',
    'scan.session_completed',
    'scan.session_created',
    'session.created',
    'session.expired',
    'session.revoked',
    'shared_device.lock_acquired',
    'shared_device.lock_released',
    'shared_device.lock_stolen',
    'surgery.episode_created',
    'surgery.episode_transitioned',
    'surgery.final_allocation_recorded',
    'surgery.final_assessment_created',
    'surgery.final_assessment_submitted',
    'surgery.final_capture_recorded',
    'surgery.final_deviation_recorded',
    'surgery.final_hairline_recorded',
    'surgery.final_measurement_recorded',
    'surgery.final_region_recorded',
    'surgery.patient_acknowledged'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text)
  from public, anon, authenticated;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package',
    'ai_planning_proposal',
    'ai_planning_proposal_decision',
    'ai_planning_proposal_import',
    'application_session',
    'approval_pointer',
    'approval_request',
    'audit_event',
    'backup_event',
    'clinic',
    'clinic_backup_status',
    'clinic_invitation',
    'clinic_membership',
    'clinic_membership_role',
    'clinic_restore_request',
    'clinic_subscription',
    'clinic_usage_daily',
    'clinical_history',
    'clinical_rule',
    'comparison_idempotency',
    'comparison_session',
    'consultation',
    'consultation_assignment',
    'consultation_lifecycle_event',
    'doctor_private_note',
    'doctor_verification',
    'entitlement_override',
    'followup_checkpoint_config',
    'followup_doctor_assessment',
    'followup_assessment_idempotency',
    'followup_schedule_idempotency',
    'followup_visit',
    'followup_visit_idempotency',
    'followup_visit_schedule',
    'graft_plan',
    'graft_plan_version',
    'hairline_design',
    'hairline_design_version',
    'invalidation_override',
    'material_change_event',
    'measurement',
    'measurement_version',
    'model_annotation_package',
    'patient',
    'patient_privacy_acknowledgement',
    'payment_provider_settings',
    'payment_webhook_event',
    'platform_plan',
    'platform_user',
    'platform_user_role',
    'preliminary_assessment',
    'preliminary_assessment_version',
    'presentation_manifest',
    'presentation_manifest_version',
    'presentation_session',
    'presentation_session_event',
    'procedure_count_event',
    'procedure_deviation',
    'procedure_postop_record',
    'procedure_reconciliation',
    'procedure_record',
    'procedure_review',
    'procedure_snapshot',
    'reconstruction_artifact',
    'reconstruction_input_manifest',
    'reconstruction_job',
    'reconstruction_output_manifest',
    'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest',
    'region',
    'region_version',
    'report',
    'report_builder_content',
    'report_content_block',
    'report_correction',
    'report_idempotency',
    'report_pdf_job',
    'report_pdf_job_event',
    'report_share',
    'report_share_attempt',
    'report_share_event',
    'report_version',
    'restore_drill',
    'review_notification',
    'role_definition',
    'scan_analyzer_handoff',
    'scan_capture_asset',
    'scan_capture_quality_result',
    'scan_quality_report',
    'scan_quality_result',
    'scan_session',
    'scan_session_participant',
    'storage_key_policy',
    'storage_object_key',
    'subscription_event',
    'support_action_log',
    'support_activation',
    'support_grant',
    'support_grant_event',
    'surgery_episode',
    'surgery_final_assessment',
    'surgery_patient_acknowledgement',
    'system',
    'system_setting',
    'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Comparison permissions: COMPARE-PERM-001 (comparison write, clinical
-- team), COMPARE-PERM-002 (read, clinical team + reviewer).
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('COMPARE-PERM-001'),
  ('COMPARE-PERM-002')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'COMPARE-PERM-001'),
  ('CLINICAL_ASSISTANT', 'COMPARE-PERM-001'),
  ('PROCEDURE_TECHNICIAN', 'COMPARE-PERM-001'),
  ('CLINIC_ADMIN', 'COMPARE-PERM-001'),
  ('CLINIC_OWNER', 'COMPARE-PERM-001'),
  ('DOCTOR', 'COMPARE-PERM-002'),
  ('CLINICAL_ASSISTANT', 'COMPARE-PERM-002'),
  ('PROCEDURE_TECHNICIAN', 'COMPARE-PERM-002'),
  ('CLINIC_ADMIN', 'COMPARE-PERM-002'),
  ('CLINIC_OWNER', 'COMPARE-PERM-002'),
  ('REVIEWER', 'COMPARE-PERM-002')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Standard capture-step angle groups for comparison grouping.
-- ---------------------------------------------------------------------------

create function graftvision_private.comparison_angle_group(p_capture_step text)
returns text
language sql immutable set search_path = '' as $$
  select case p_capture_step
    when 'front' then 'frontal'
    when 'left_profile' then 'profile'
    when 'right_profile' then 'profile'
    when 'crown' then 'crown'
    when 'donor_rear' then 'donor'
    when 'donor_left' then 'donor'
    when 'donor_right' then 'donor'
    else 'unknown'
  end;
$$;

revoke all on function graftvision_private.comparison_angle_group(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Comparison session: exact baseline/follow-up source pair with dates,
-- stages, conditions, alignment notes and suitability metadata. Suitability
-- describes source compatibility only — never a growth or outcome claim.
-- ---------------------------------------------------------------------------

create table public.comparison_session (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  baseline_scan_capture_asset_id uuid not null references public.scan_capture_asset(id),
  baseline_capture_step text not null,
  baseline_capture_revision integer not null check (baseline_capture_revision > 0),
  baseline_captured_at timestamptz not null,
  baseline_stage text not null check (char_length(baseline_stage) between 1 and 64),
  followup_scan_capture_asset_id uuid not null references public.scan_capture_asset(id),
  followup_capture_step text not null,
  followup_capture_revision integer not null check (followup_capture_revision > 0),
  followup_captured_at timestamptz not null,
  followup_stage text not null check (char_length(followup_stage) between 1 and 64),
  conditions jsonb check (conditions is null or jsonb_typeof(conditions) = 'object'),
  alignment_notes text check (alignment_notes is null or char_length(alignment_notes) between 1 and 2000),
  suitability jsonb check (suitability is null or jsonb_typeof(suitability) = 'object'),
  suitability_assessed_at timestamptz,
  session_status text not null default 'pending_assessment'
    check (session_status in ('pending_assessment', 'assessed')),
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  constraint comparison_session_temporal check (followup_captured_at > baseline_captured_at),
  constraint comparison_session_distinct_sources check (baseline_scan_capture_asset_id <> followup_scan_capture_asset_id)
);

alter table public.comparison_session enable row level security;
alter table public.comparison_session force row level security;
revoke all on public.comparison_session from public, anon, authenticated;
create trigger comparison_session_controlled
  before insert or update or delete on public.comparison_session
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

comment on table public.comparison_session is
  'COMPARE-001: exact baseline/follow-up source pair with suitability metadata (source compatibility only, never an outcome claim).';

create table public.comparison_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  comparison_session_id uuid references public.comparison_session(id),
  request_family text not null check (request_family in ('session_create', 'suitability_assess')),
  request_hash text not null,
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.comparison_idempotency enable row level security;
alter table public.comparison_idempotency force row level security;
revoke all on public.comparison_idempotency from public, anon, authenticated;
create trigger comparison_idempotency_controlled
  before insert or update or delete on public.comparison_idempotency
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

-- graftvision:dangerous-sql-reason Controlled comparison ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=COMPARE-001

-- ---------------------------------------------------------------------------
-- Create a comparison session (clinical team, COMPARE-PERM-001). Sources
-- are exact scan_capture_asset rows in the same clinic for the same
-- patient; foreign/incompatible sources are rejected and the baseline must
-- precede the follow-up. The procedure record must be completed
-- (approved/finalised records only).
-- ---------------------------------------------------------------------------

create function graftvision_private.create_comparison_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_baseline_scan_capture_asset_id uuid,
  p_followup_scan_capture_asset_id uuid,
  p_baseline_stage text,
  p_followup_stage text,
  p_conditions jsonb,
  p_idempotency_key uuid
)
returns table (comparison_session_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_procedure public.procedure_record%rowtype;
  v_baseline public.scan_capture_asset%rowtype;
  v_followup public.scan_capture_asset%rowtype;
  v_request_hash text;
  v_existing public.comparison_idempotency%rowtype;
  v_session_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'COMPARE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_baseline_stage is null or char_length(trim(p_baseline_stage)) not between 1 and 64 then
    raise exception using errcode = '22023', message = 'COMPARE_STAGE_INVALID';
  end if;
  if p_followup_stage is null or char_length(trim(p_followup_stage)) not between 1 and 64 then
    raise exception using errcode = '22023', message = 'COMPARE_STAGE_INVALID';
  end if;
  if p_conditions is not null and jsonb_typeof(p_conditions) <> 'object' then
    raise exception using errcode = '22023', message = 'COMPARE_CONDITIONS_INVALID';
  end if;
  if p_baseline_scan_capture_asset_id = p_followup_scan_capture_asset_id then
    raise exception using errcode = '22023', message = 'COMPARE_SOURCES_IDENTICAL';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'COMPARE-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id;
  if not found then
    raise exception using errcode = '02000', message = 'COMPARE_PROCEDURE_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;
  -- Comparisons reference approved/finalised records only.
  if v_procedure.procedure_state <> 'completed' then
    raise exception using errcode = '25001', message = 'COMPARE_PROCEDURE_NOT_COMPLETED';
  end if;

  -- Foreign/incompatible sources are rejected: both assets must exist in
  -- the same clinic and belong to the same patient.
  select * into v_baseline from public.scan_capture_asset where id = p_baseline_scan_capture_asset_id;
  if not found then
    raise exception using errcode = '02000', message = 'COMPARE_SOURCE_NOT_FOUND';
  end if;
  select * into v_followup from public.scan_capture_asset where id = p_followup_scan_capture_asset_id;
  if not found then
    raise exception using errcode = '02000', message = 'COMPARE_SOURCE_NOT_FOUND';
  end if;
  if v_baseline.clinic_id <> v_context.clinic_id or v_followup.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;
  if v_baseline.patient_id <> v_procedure.patient_id or v_followup.patient_id <> v_procedure.patient_id then
    raise exception using errcode = '25001', message = 'COMPARE_SOURCE_PATIENT_MISMATCH';
  end if;
  if v_followup.created_at <= v_baseline.created_at then
    raise exception using errcode = '25001', message = 'COMPARE_TEMPORAL_ORDER_INVALID';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'session_create|' || p_procedure_record_id::text || '|' ||
      p_baseline_scan_capture_asset_id::text || '|' ||
      p_followup_scan_capture_asset_id::text || '|' ||
      p_baseline_stage || '|' || p_followup_stage || '|' ||
      coalesce(p_conditions::text, ''),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.comparison_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'COMPARE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.comparison_session_id, v_existing.result_revision, false;
    return;
  end if;

  v_session_id := gen_random_uuid();

  perform set_config('graftvision.followup_controlled', 'on', true);

  insert into public.comparison_session (
    id, clinic_id, patient_id, procedure_record_id,
    baseline_scan_capture_asset_id, baseline_capture_step, baseline_capture_revision, baseline_captured_at,
    baseline_stage,
    followup_scan_capture_asset_id, followup_capture_step, followup_capture_revision, followup_captured_at,
    followup_stage,
    conditions, session_status, revision, created_by, updated_by
  ) values (
    v_session_id, v_context.clinic_id, v_procedure.patient_id, p_procedure_record_id,
    p_baseline_scan_capture_asset_id, v_baseline.capture_step, v_baseline.capture_revision, v_baseline.created_at,
    p_baseline_stage,
    p_followup_scan_capture_asset_id, v_followup.capture_step, v_followup.capture_revision, v_followup.created_at,
    p_followup_stage,
    p_conditions, 'pending_assessment', 1, v_actor, v_actor
  );

  insert into public.comparison_idempotency (
    idempotency_key, clinic_id, comparison_session_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_session_id, 'session_create',
    v_request_hash, 1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; comparison and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'comparison.session_created',
    'comparison_session', v_session_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'patient_id', v_procedure.patient_id,
      'baseline_capture_step', v_baseline.capture_step,
      'followup_capture_step', v_followup.capture_step
    )
  );

  return query select v_session_id, 1, true;
end;
$$;

revoke all on function graftvision_private.create_comparison_session(uuid, uuid, uuid, uuid, uuid, text, text, jsonb, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Assess source suitability (clinical team). Suitability is stored metadata
-- about source compatibility — exact angle match, angle-group fallback,
-- current (non-superseded) sources, temporal order — never a growth or
-- outcome claim. Verdict: suitable | partial | unsuitable with reasons.
-- ---------------------------------------------------------------------------

create function graftvision_private.assess_comparison_suitability(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_comparison_session_id uuid,
  p_expected_revision integer,
  p_alignment_notes text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_session public.comparison_session%rowtype;
  v_baseline public.scan_capture_asset%rowtype;
  v_followup public.scan_capture_asset%rowtype;
  v_reasons text[];
  v_verdict text;
  v_angle_matched boolean;
  v_group_matched boolean;
  v_days_between integer;
  v_request_hash text;
  v_existing public.comparison_idempotency%rowtype;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'COMPARE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_alignment_notes is not null and char_length(p_alignment_notes) not between 1 and 2000 then
    raise exception using errcode = '22023', message = 'COMPARE_ALIGNMENT_NOTES_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'COMPARE-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;

  select * into v_session from public.comparison_session
    where id = p_comparison_session_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'COMPARE_SESSION_NOT_FOUND';
  end if;
  if v_session.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;
  if p_expected_revision is null or p_expected_revision <> v_session.revision then
    raise exception using errcode = '25001', message = 'COMPARE_SESSION_REVISION_CONFLICT';
  end if;

  -- Re-read the sources: stale (superseded) sources are rejected.
  select * into v_baseline from public.scan_capture_asset
    where id = v_session.baseline_scan_capture_asset_id;
  select * into v_followup from public.scan_capture_asset
    where id = v_session.followup_scan_capture_asset_id;

  v_reasons := '{}';
  v_angle_matched := v_session.baseline_capture_step = v_session.followup_capture_step;
  v_group_matched :=
    graftvision_private.comparison_angle_group(v_session.baseline_capture_step) =
    graftvision_private.comparison_angle_group(v_session.followup_capture_step);

  if v_baseline.upload_status = 'superseded' then
    v_reasons := v_reasons || 'baseline source was superseded after selection';
  end if;
  if v_followup.upload_status = 'superseded' then
    v_reasons := v_reasons || 'follow-up source was superseded after selection';
  end if;
  if v_baseline.capture_revision <> v_session.baseline_capture_revision then
    v_reasons := v_reasons || 'baseline source revision changed after selection';
  end if;
  if v_followup.capture_revision <> v_session.followup_capture_revision then
    v_reasons := v_reasons || 'follow-up source revision changed after selection';
  end if;
  if not v_angle_matched then
    if v_group_matched then
      v_reasons := v_reasons || 'capture angles differ within the same angle group';
    else
      v_reasons := v_reasons || 'capture angles are from different angle groups';
    end if;
  end if;

  v_days_between :=
    (v_session.followup_captured_at::date - v_session.baseline_captured_at::date);

  if v_reasons <> '{}' and not (array_length(v_reasons, 1) = 1 and v_reasons[1] like 'capture angles differ within the same angle group%') then
    v_verdict := 'unsuitable';
  elsif v_reasons <> '{}' then
    v_verdict := 'partial';
  else
    v_verdict := 'suitable';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'suitability_assess|' || p_comparison_session_id::text || '|' ||
      v_session.revision::text || '|' || coalesce(p_alignment_notes, ''),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.comparison_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'COMPARE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.followup_controlled', 'on', true);

  update public.comparison_session
    set suitability = jsonb_build_object(
        'verdict', v_verdict,
        'angle_matched', v_angle_matched,
        'angle_group_matched', v_group_matched,
        'baseline_capture_step', v_session.baseline_capture_step,
        'followup_capture_step', v_session.followup_capture_step,
        'days_between', v_days_between,
        'reasons', to_jsonb(v_reasons)
      ),
        suitability_assessed_at = clock_timestamp(),
        alignment_notes = coalesce(p_alignment_notes, alignment_notes),
        session_status = 'assessed',
        revision = revision + 1,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_session.id;

  insert into public.comparison_idempotency (
    idempotency_key, clinic_id, comparison_session_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_session.id, 'suitability_assess',
    v_request_hash, v_session.revision + 1, false, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; comparison and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'comparison.suitability_assessed',
    'comparison_session', v_session.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object('verdict', v_verdict, 'reasons', to_jsonb(v_reasons))
  );

  return query select v_session.revision + 1, false;
end;
$$;

revoke all on function graftvision_private.assess_comparison_suitability(uuid, uuid, uuid, integer, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only comparison session (clinical team + reviewer).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_comparison_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_comparison_session_id uuid
)
returns table (
  comparison_session_id uuid,
  procedure_record_id uuid,
  baseline_scan_capture_asset_id uuid,
  baseline_capture_step text,
  baseline_capture_revision integer,
  baseline_captured_at timestamptz,
  baseline_stage text,
  followup_scan_capture_asset_id uuid,
  followup_capture_step text,
  followup_capture_revision integer,
  followup_captured_at timestamptz,
  followup_stage text,
  conditions jsonb,
  alignment_notes text,
  suitability jsonb,
  suitability_assessed_at timestamptz,
  session_status text,
  revision integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
begin
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'COMPARE-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;

  return query
    select
      s.id, s.procedure_record_id,
      s.baseline_scan_capture_asset_id, s.baseline_capture_step, s.baseline_capture_revision,
      s.baseline_captured_at, s.baseline_stage,
      s.followup_scan_capture_asset_id, s.followup_capture_step, s.followup_capture_revision,
      s.followup_captured_at, s.followup_stage,
      s.conditions, s.alignment_notes, s.suitability, s.suitability_assessed_at,
      s.session_status, s.revision
    from public.comparison_session s
    where s.clinic_id = v_context.clinic_id
      and s.id = p_comparison_session_id;
end;
$$;

revoke all on function graftvision_private.get_comparison_session(uuid, uuid, uuid)
  from public, anon, authenticated;
