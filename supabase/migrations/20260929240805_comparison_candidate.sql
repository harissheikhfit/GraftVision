-- ============================================================================
-- Task: COMPARE-003 — Patient-safe comparison candidate and progress report path
-- Created UTC: 20260929240805
--
-- graftvision:dangerous-sql-reason Controlled comparison-candidate ledger: clinical-team security-definer functions submit reviewed candidates with exact source snapshots and mandatory limitations; doctor-only review gates report use; sharing requires an approved patient-safe report; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=COMPARE-003
-- graftvision:corrective-plan Forward-fix through an additive migration; comparison and audit history preserved.
-- Ordering: runs after 20260929240804_comparison_session.sql; carries the
-- full audit-action and audit-resource-type validators forward.
--
-- Depends on COMPARE-001/002 (assessed sessions), REPORT (draft + approval
-- path; report approval itself stays in the report domain).
--
-- Comparison candidate:
--   * `comparison_candidate`: a reviewed candidate for report use. It pins
--     an exact source snapshot (asset ids, capture steps, revisions,
--     capture dates, stages, conditions) taken at submission, carries
--     mandatory limitations text, and holds review_status
--     pending_doctor_review | approved_for_report | rejected.
--   * Only assessed sessions with a non-unsuitable verdict can become
--     candidates: unsuitable sources can never reach a report.
--   * An optional report link must point at a draft, patient_safe report
--     for the same patient. Doctor review is doctor-only
--     (COMPARE-PERM-003); report approval is a separate report-domain
--     decision.
--   * Patient-safe disclosure: `validate_comparison_candidate_for_sharing`
--     gates any patient-facing use on candidate approved_for_report AND an
--     approved patient_safe report for the same patient — nothing is shared
--     without report and Doctor approval.
--
-- Clinical safety:
--   * Candidates reference approved/finalised records only (assessed
--     comparison sessions on completed procedures).
--   * No quantitative outcome claims: candidates carry exact sources and
--     explicit limitations; the workspace/report copy stays descriptive.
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
    'ai_planning.decide',
    'ai_planning.feedback',
    'ai_planning.import',
    'ai_planning.proposal_superseded',
    'ai_planning.propose',
    'ai_planning.version_pinned',
    'ai_map.reconstruction_expired',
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
    'comparison.candidate_reviewed',
    'comparison.candidate_submitted',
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
    'comparison_candidate',
    'comparison_candidate_idempotency',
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
-- Candidate review permission: COMPARE-PERM-003 (doctor only). Clinical
-- staff can submit candidates; only doctors can approve them for report
-- use.
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('COMPARE-PERM-003')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'COMPARE-PERM-003')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Comparison candidate: exact source snapshot + mandatory limitations +
-- doctor review for report use. Optional report link must be a draft,
-- patient_safe report for the same patient.
-- ---------------------------------------------------------------------------

create table public.comparison_candidate (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  comparison_session_id uuid not null references public.comparison_session(id),
  sources_snapshot jsonb not null check (jsonb_typeof(sources_snapshot) = 'object'),
  limitations text not null check (char_length(limitations) between 1 and 4000),
  review_status text not null default 'pending_doctor_review'
    check (review_status in ('pending_doctor_review', 'approved_for_report', 'rejected')),
  reviewed_by uuid references public.platform_user(id),
  reviewed_at timestamptz,
  review_note text check (review_note is null or char_length(review_note) between 1 and 2000),
  report_draft_id uuid references public.report(id) on delete set null,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id)
);

alter table public.comparison_candidate enable row level security;
alter table public.comparison_candidate force row level security;
revoke all on public.comparison_candidate from public, anon, authenticated;
create trigger comparison_candidate_controlled
  before insert or update or delete on public.comparison_candidate
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

comment on table public.comparison_candidate is
  'COMPARE-003: reviewed comparison candidate with exact source snapshot and mandatory limitations; doctor approval gates report use.';

create table public.comparison_candidate_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  comparison_candidate_id uuid references public.comparison_candidate(id),
  request_family text not null check (request_family in ('candidate_submit', 'candidate_review')),
  request_hash text not null,
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.comparison_candidate_idempotency enable row level security;
alter table public.comparison_candidate_idempotency force row level security;
revoke all on public.comparison_candidate_idempotency from public, anon, authenticated;
create trigger comparison_candidate_idempotency_controlled
  before insert or update or delete on public.comparison_candidate_idempotency
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

-- graftvision:dangerous-sql-reason Controlled comparison-candidate ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=COMPARE-003

-- ---------------------------------------------------------------------------
-- Submit a comparison candidate (clinical team, COMPARE-PERM-001). The
-- session must be assessed with a non-unsuitable verdict — unsuitable
-- sources can never become candidates. Exact sources are snapshotted and
-- limitations are mandatory. An optional report link must be a draft,
-- patient_safe report for the same patient.
-- ---------------------------------------------------------------------------

create function graftvision_private.submit_comparison_candidate(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_comparison_session_id uuid,
  p_limitations text,
  p_report_draft_id uuid,
  p_idempotency_key uuid
)
returns table (comparison_candidate_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_session public.comparison_session%rowtype;
  v_report public.report%rowtype;
  v_snapshot jsonb;
  v_request_hash text;
  v_existing public.comparison_candidate_idempotency%rowtype;
  v_candidate_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'COMPARE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_limitations is null or char_length(trim(p_limitations)) not between 1 and 4000 then
    raise exception using errcode = '22023', message = 'COMPARE_LIMITATIONS_REQUIRED';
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
  if v_session.session_status <> 'assessed' or v_session.suitability is null then
    raise exception using errcode = '25001', message = 'COMPARE_SESSION_NOT_ASSESSED';
  end if;
  -- Unsuitable sources can never become report candidates.
  if v_session.suitability ->> 'verdict' = 'unsuitable' then
    raise exception using errcode = '25001', message = 'COMPARE_SOURCE_UNSUITABLE';
  end if;

  -- Optional report link: draft, patient_safe, same patient. Report
  -- approval is a separate report-domain decision.
  if p_report_draft_id is not null then
    select * into v_report from public.report where id = p_report_draft_id;
    if not found then
      raise exception using errcode = '02000', message = 'COMPARE_REPORT_NOT_FOUND';
    end if;
    if v_report.clinic_id <> v_context.clinic_id or v_report.patient_id <> v_session.patient_id then
      raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
    end if;
    if v_report.status <> 'draft' then
      raise exception using errcode = '25001', message = 'COMPARE_REPORT_NOT_DRAFT';
    end if;
    if v_report.disclosure_class <> 'patient_safe' then
      raise exception using errcode = '25001', message = 'COMPARE_REPORT_NOT_PATIENT_SAFE';
    end if;
  end if;

  v_snapshot := jsonb_build_object(
    'baseline_scan_capture_asset_id', v_session.baseline_scan_capture_asset_id,
    'baseline_capture_step', v_session.baseline_capture_step,
    'baseline_capture_revision', v_session.baseline_capture_revision,
    'baseline_captured_at', v_session.baseline_captured_at,
    'baseline_stage', v_session.baseline_stage,
    'followup_scan_capture_asset_id', v_session.followup_scan_capture_asset_id,
    'followup_capture_step', v_session.followup_capture_step,
    'followup_capture_revision', v_session.followup_capture_revision,
    'followup_captured_at', v_session.followup_captured_at,
    'followup_stage', v_session.followup_stage,
    'conditions', v_session.conditions,
    'alignment_notes', v_session.alignment_notes,
    'suitability', v_session.suitability
  );

  v_request_hash := encode(
    extensions.digest(
      'candidate_submit|' || p_comparison_session_id::text || '|' ||
      p_limitations || '|' || coalesce(p_report_draft_id::text, '-'),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.comparison_candidate_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'COMPARE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.comparison_candidate_id, v_existing.result_revision, false;
    return;
  end if;

  v_candidate_id := gen_random_uuid();

  perform set_config('graftvision.followup_controlled', 'on', true);

  insert into public.comparison_candidate (
    id, clinic_id, patient_id, comparison_session_id,
    sources_snapshot, limitations, review_status,
    report_draft_id, revision, created_by, updated_by
  ) values (
    v_candidate_id, v_context.clinic_id, v_session.patient_id, p_comparison_session_id,
    v_snapshot, p_limitations, 'pending_doctor_review',
    p_report_draft_id, 1, v_actor, v_actor
  );

  insert into public.comparison_candidate_idempotency (
    idempotency_key, clinic_id, comparison_candidate_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_candidate_id, 'candidate_submit',
    v_request_hash, 1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; comparison and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'comparison.candidate_submitted',
    'comparison_candidate', v_candidate_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'comparison_session_id', p_comparison_session_id,
      'suitability_verdict', v_session.suitability ->> 'verdict'
    )
  );

  return query select v_candidate_id, 1, true;
end;
$$;

revoke all on function graftvision_private.submit_comparison_candidate(uuid, uuid, uuid, text, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Review a comparison candidate (DOCTOR only, COMPARE-PERM-003).
-- approved_for_report gates the report path; rejected candidates stay
-- terminal. Revision-guarded.
-- ---------------------------------------------------------------------------

create function graftvision_private.review_comparison_candidate(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_comparison_candidate_id uuid,
  p_decision text,
  p_review_note text,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_candidate public.comparison_candidate%rowtype;
  v_request_hash text;
  v_existing public.comparison_candidate_idempotency%rowtype;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'COMPARE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_decision not in ('approved_for_report', 'rejected') then
    raise exception using errcode = '22023', message = 'COMPARE_REVIEW_DECISION_INVALID';
  end if;
  if p_review_note is not null and char_length(p_review_note) not between 1 and 2000 then
    raise exception using errcode = '22023', message = 'COMPARE_REVIEW_NOTE_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  -- Doctor-only clinical decision.
  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'COMPARE-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'COMPARE_REVIEW_DOCTOR_ONLY';
  end if;

  select * into v_candidate from public.comparison_candidate
    where id = p_comparison_candidate_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'COMPARE_CANDIDATE_NOT_FOUND';
  end if;
  if v_candidate.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;
  if v_candidate.review_status <> 'pending_doctor_review' then
    raise exception using errcode = '25001', message = 'COMPARE_REVIEW_STATE_INVALID';
  end if;
  if p_expected_revision is null or p_expected_revision <> v_candidate.revision then
    raise exception using errcode = '25001', message = 'COMPARE_CANDIDATE_REVISION_CONFLICT';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'candidate_review|' || p_comparison_candidate_id::text || '|' ||
      v_candidate.revision::text || '|' || p_decision || '|' ||
      coalesce(p_review_note, ''),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.comparison_candidate_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'COMPARE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.followup_controlled', 'on', true);

  update public.comparison_candidate
    set review_status = p_decision,
        reviewed_by = v_actor,
        reviewed_at = clock_timestamp(),
        review_note = p_review_note,
        revision = revision + 1,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_candidate.id;

  insert into public.comparison_candidate_idempotency (
    idempotency_key, clinic_id, comparison_candidate_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_candidate.id, 'candidate_review',
    v_request_hash, v_candidate.revision + 1, false, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; comparison and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'comparison.candidate_reviewed',
    'comparison_candidate', v_candidate.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object('decision', p_decision, 'patient_id', v_candidate.patient_id)
  );

  return query select v_candidate.revision + 1, false;
end;
$$;

revoke all on function graftvision_private.review_comparison_candidate(uuid, uuid, uuid, text, text, integer, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Patient-safe sharing gate: a comparison candidate may only reach a
-- patient when the candidate is approved_for_report AND the linked report
-- is an approved patient_safe report for the same patient. Nothing is
-- shared without report and Doctor approval.
-- ---------------------------------------------------------------------------

create function graftvision_private.validate_comparison_candidate_for_sharing(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_comparison_candidate_id uuid,
  p_report_id uuid
)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_candidate public.comparison_candidate%rowtype;
  v_report public.report%rowtype;
begin
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'COMPARE-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;

  select * into v_candidate from public.comparison_candidate where id = p_comparison_candidate_id;
  if not found then
    raise exception using errcode = '02000', message = 'COMPARE_CANDIDATE_NOT_FOUND';
  end if;
  if v_candidate.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;

  -- Doctor approval is required before anything can be shared.
  if v_candidate.review_status <> 'approved_for_report' then
    raise exception using errcode = '25001', message = 'COMPARE_CANDIDATE_NOT_APPROVED';
  end if;

  select * into v_report from public.report where id = p_report_id;
  if not found then
    raise exception using errcode = '02000', message = 'COMPARE_REPORT_NOT_FOUND';
  end if;
  if v_report.clinic_id <> v_context.clinic_id or v_report.patient_id <> v_candidate.patient_id then
    raise exception using errcode = '42501', message = 'COMPARE_ACCESS_DENIED';
  end if;
  -- Report approval is required, and the report must be patient_safe.
  if v_report.status <> 'approved' then
    raise exception using errcode = '25001', message = 'COMPARE_REPORT_NOT_APPROVED';
  end if;
  if v_report.disclosure_class <> 'patient_safe' then
    raise exception using errcode = '25001', message = 'COMPARE_REPORT_NOT_PATIENT_SAFE';
  end if;

  return true;
end;
$$;

revoke all on function graftvision_private.validate_comparison_candidate_for_sharing(uuid, uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only comparison candidate (clinical team + reviewer).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_comparison_candidate(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_comparison_candidate_id uuid
)
returns table (
  comparison_candidate_id uuid,
  comparison_session_id uuid,
  sources_snapshot jsonb,
  limitations text,
  review_status text,
  reviewed_by uuid,
  reviewed_at timestamptz,
  review_note text,
  report_draft_id uuid,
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
      c.id, c.comparison_session_id, c.sources_snapshot, c.limitations,
      c.review_status, c.reviewed_by, c.reviewed_at, c.review_note,
      c.report_draft_id, c.revision
    from public.comparison_candidate c
    where c.clinic_id = v_context.clinic_id
      and c.id = p_comparison_candidate_id;
end;
$$;

revoke all on function graftvision_private.get_comparison_candidate(uuid, uuid, uuid)
  from public, anon, authenticated;
