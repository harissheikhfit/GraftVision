-- ============================================================================
-- Task: FOLLOW-003 — Doctor assessment, next follow-up and report link
-- Created UTC: 20260929240803
--
-- graftvision:dangerous-sql-reason Controlled doctor-assessment ledger: doctor-only security-definer functions record assessments on completed follow-up visits, optionally schedule the next follow-up and link a draft (unapproved) report; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=FOLLOW-003
-- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
-- Ordering: runs after 20260929240802_followup_visit.sql; carries the full
-- audit-action and audit-resource-type validators forward.
--
-- Depends on FOLLOW-002 (visit domain; assessments bind to completed
-- visits), REPORT (optional draft report link; report approval itself stays
-- in the report domain).
--
-- Doctor assessment:
--   * `followup_doctor_assessment`: one doctor-written assessment per
--     completed follow-up visit. DOCTOR-only write (FOLLOW-PERM-005);
--     staff cannot write the doctor assessment. Revision-guarded updates;
--     assessments are never deleted.
--   * The doctor may schedule the next follow-up visit inline (checkpoint
--     config + absolute time + timezone); the schedule row is created by the
--     same controlled function with the clinic's attendance window.
--   * The doctor may link one draft (unapproved) report for the same
--     patient; report approval remains a separate report-domain decision.
--   * Timeline: `get_followup_timeline` merges schedule, visit and
--     assessment events for a patient in time order — no silent state.
--
-- Clinical safety:
--   * Assessments reference approved/finalised records only: the visit must
--     be completed (itself gated on a completed Doctor-reviewed procedure).
--   * Only doctors write clinical assessments; report approval is separate.
-- Corrective plan: forward-fix through an additive migration; follow-up and audit history preserved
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
-- Doctor assessment permission: FOLLOW-PERM-005 (doctor only). Staff cannot
-- write the doctor assessment section.
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('FOLLOW-PERM-005')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'FOLLOW-PERM-005')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Doctor assessment on a completed follow-up visit. One assessment per
-- visit, revision-guarded; optional next follow-up schedule and optional
-- link to one draft (unapproved) report for the same patient. Report
-- approval stays in the report domain.
-- ---------------------------------------------------------------------------

create table public.followup_doctor_assessment (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  followup_visit_id uuid not null unique references public.followup_visit(id),
  assessment_text text not null check (char_length(assessment_text) between 1 and 8000),
  recommendations text check (recommendations is null or char_length(recommendations) between 1 and 4000),
  limitations text check (limitations is null or char_length(limitations) between 1 and 4000),
  next_checkpoint_config_id uuid references public.followup_checkpoint_config(id) on delete set null,
  next_followup_visit_schedule_id uuid references public.followup_visit_schedule(id) on delete set null,
  report_draft_id uuid references public.report(id) on delete set null,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id)
);

alter table public.followup_doctor_assessment enable row level security;
alter table public.followup_doctor_assessment force row level security;
revoke all on public.followup_doctor_assessment from public, anon, authenticated;
create trigger followup_doctor_assessment_controlled
  before insert or update or delete on public.followup_doctor_assessment
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

comment on table public.followup_doctor_assessment is
  'FOLLOW-003: doctor-only clinical assessment on completed follow-up visits, with optional next-visit schedule and draft report link.';

create table public.followup_assessment_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  followup_doctor_assessment_id uuid references public.followup_doctor_assessment(id),
  request_family text not null check (request_family in ('assessment_record', 'assessment_update')),
  request_hash text not null,
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.followup_assessment_idempotency enable row level security;
alter table public.followup_assessment_idempotency force row level security;
revoke all on public.followup_assessment_idempotency from public, anon, authenticated;
create trigger followup_assessment_idempotency_controlled
  before insert or update or delete on public.followup_assessment_idempotency
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

-- graftvision:dangerous-sql-reason Controlled doctor-assessment ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=FOLLOW-003

-- ---------------------------------------------------------------------------
-- Record (or revision-guarded update) a doctor assessment (DOCTOR only).
-- The visit must be completed. An optional next follow-up is scheduled
-- inline using the checkpoint window or the default 7-day window. An
-- optional report link must point at a draft (unapproved) report of the
-- same patient — report approval is a separate report-domain decision.
-- ---------------------------------------------------------------------------

create function graftvision_private.record_followup_doctor_assessment(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_id uuid,
  p_assessment_text text,
  p_recommendations text,
  p_limitations text,
  p_next_checkpoint_config_id uuid,
  p_next_scheduled_for timestamptz,
  p_next_clinic_timezone text,
  p_report_draft_id uuid,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (followup_doctor_assessment_id uuid, next_followup_visit_schedule_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_visit public.followup_visit%rowtype;
  v_existing public.followup_doctor_assessment%rowtype;
  v_config public.followup_checkpoint_config%rowtype;
  v_window_days integer;
  v_report public.report%rowtype;
  v_next_schedule_id uuid;
  v_request_hash text;
  v_idem public.followup_assessment_idempotency%rowtype;
  v_assessment_id uuid;
  v_revision integer;
  v_is_new boolean;
  v_action text;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_assessment_text is null or char_length(trim(p_assessment_text)) not between 1 and 8000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_ASSESSMENT_TEXT_INVALID';
  end if;
  if p_recommendations is not null and char_length(p_recommendations) not between 1 and 4000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_ASSESSMENT_TEXT_INVALID';
  end if;
  if p_limitations is not null and char_length(p_limitations) not between 1 and 4000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_ASSESSMENT_TEXT_INVALID';
  end if;
  if (p_next_scheduled_for is null) <> (p_next_clinic_timezone is null) then
    raise exception using errcode = '22023', message = 'FOLLOWUP_NEXT_VISIT_INCOMPLETE';
  end if;
  if p_next_clinic_timezone is not null
     and char_length(p_next_clinic_timezone) not between 1 and 64 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_TIMEZONE_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  -- Doctor-only clinical decision: staff cannot write the doctor assessment.
  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-005'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ASSESSMENT_DOCTOR_ONLY';
  end if;

  select * into v_visit from public.followup_visit where id = p_followup_visit_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_VISIT_NOT_FOUND';
  end if;
  if v_visit.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;
  -- Assessments reference approved/finalised records only.
  if v_visit.visit_status <> 'completed' then
    raise exception using errcode = '25001', message = 'FOLLOWUP_ASSESSMENT_VISIT_NOT_COMPLETED';
  end if;

  -- Optional next follow-up: the checkpoint config must be active in this clinic.
  v_window_days := 7;
  if p_next_checkpoint_config_id is not null then
    select * into v_config from public.followup_checkpoint_config where id = p_next_checkpoint_config_id;
    if not found then
      raise exception using errcode = '02000', message = 'FOLLOWUP_CHECKPOINT_NOT_FOUND';
    end if;
    if v_config.clinic_id <> v_context.clinic_id then
      raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
    end if;
    if not v_config.active then
      raise exception using errcode = '25001', message = 'FOLLOWUP_CHECKPOINT_INACTIVE';
    end if;
    v_window_days := v_config.window_days;
  end if;

  -- Optional report link: must be a draft (unapproved) report of the same
  -- patient. Approval is a separate report-domain decision.
  if p_report_draft_id is not null then
    select * into v_report from public.report where id = p_report_draft_id;
    if not found then
      raise exception using errcode = '02000', message = 'FOLLOWUP_REPORT_NOT_FOUND';
    end if;
    if v_report.clinic_id <> v_context.clinic_id or v_report.patient_id <> v_visit.patient_id then
      raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
    end if;
    if v_report.status <> 'draft' then
      raise exception using errcode = '25001', message = 'FOLLOWUP_REPORT_NOT_DRAFT';
    end if;
  end if;

  v_request_hash := encode(
    extensions.digest(
      'assessment|' || p_followup_visit_id::text || '|' ||
      coalesce(p_assessment_text, '') || '|' || coalesce(p_recommendations, '') || '|' ||
      coalesce(p_limitations, '') || '|' || coalesce(p_next_checkpoint_config_id::text, '-') || '|' ||
      coalesce(p_next_scheduled_for::text, '-') || '|' || coalesce(p_report_draft_id::text, '-') || '|' ||
      coalesce(p_expected_revision, 0)::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_idem from public.followup_assessment_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_idem.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select
      v_idem.followup_doctor_assessment_id,
      (select next_followup_visit_schedule_id from public.followup_doctor_assessment where id = v_idem.followup_doctor_assessment_id),
      v_idem.result_revision, false;
    return;
  end if;

  select * into v_existing from public.followup_doctor_assessment
    where followup_visit_id = p_followup_visit_id for update;

  perform set_config('graftvision.followup_controlled', 'on', true);

  if not found then
    if p_expected_revision is not null then
      raise exception using errcode = '25001', message = 'FOLLOWUP_ASSESSMENT_REVISION_CONFLICT';
    end if;
    v_assessment_id := gen_random_uuid();
    v_next_schedule_id := null;
    if p_next_scheduled_for is not null then
      v_next_schedule_id := gen_random_uuid();
      insert into public.followup_visit_schedule (
        id, clinic_id, patient_id, consultation_id, procedure_record_id,
        checkpoint_config_id, schedule_kind, schedule_status,
        scheduled_for, clinic_timezone, due_at, reason,
        revision, created_by, updated_by
      ) values (
        v_next_schedule_id, v_context.clinic_id, v_visit.patient_id, v_visit.consultation_id,
        v_visit.procedure_record_id,
        p_next_checkpoint_config_id,
        case when p_next_checkpoint_config_id is null then 'unscheduled' else 'scheduled' end,
        'scheduled',
        p_next_scheduled_for, p_next_clinic_timezone,
        p_next_scheduled_for + make_interval(days => v_window_days),
        'Scheduled from doctor assessment.',
        1, v_actor, v_actor
      );
    end if;
    insert into public.followup_doctor_assessment (
      id, clinic_id, patient_id, consultation_id, procedure_record_id,
      followup_visit_id, assessment_text, recommendations, limitations,
      next_checkpoint_config_id, next_followup_visit_schedule_id, report_draft_id,
      revision, created_by, updated_by
    ) values (
      v_assessment_id, v_context.clinic_id, v_visit.patient_id, v_visit.consultation_id,
      v_visit.procedure_record_id,
      p_followup_visit_id, p_assessment_text, p_recommendations, p_limitations,
      p_next_checkpoint_config_id, v_next_schedule_id, p_report_draft_id,
      1, v_actor, v_actor
    );
    v_revision := 1;
    v_is_new := true;
    v_action := 'followup.assessment_recorded';
  else
    if p_expected_revision is null or p_expected_revision <> v_existing.revision then
      raise exception using errcode = '25001', message = 'FOLLOWUP_ASSESSMENT_REVISION_CONFLICT';
    end if;
    update public.followup_doctor_assessment
      set assessment_text = p_assessment_text,
          recommendations = p_recommendations,
          limitations = p_limitations,
          report_draft_id = p_report_draft_id,
          revision = revision + 1,
          updated_at = clock_timestamp(),
          updated_by = v_actor
      where id = v_existing.id;
    v_assessment_id := v_existing.id;
    v_next_schedule_id := v_existing.next_followup_visit_schedule_id;
    v_revision := v_existing.revision + 1;
    v_is_new := false;
    v_action := 'followup.assessment_updated';
  end if;

  insert into public.followup_assessment_idempotency (
    idempotency_key, clinic_id, followup_doctor_assessment_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_assessment_id,
    case when v_is_new then 'assessment_record' else 'assessment_update' end,
    v_request_hash, v_revision, v_is_new, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', v_action,
    'followup_doctor_assessment', v_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'followup_visit_id', p_followup_visit_id,
      'patient_id', v_visit.patient_id,
      'next_followup_visit_schedule_id', v_next_schedule_id,
      'report_draft_id', p_report_draft_id
    )
  );

  return query select v_assessment_id, v_next_schedule_id, v_revision, v_is_new;
end;
$$;

revoke all on function graftvision_private.record_followup_doctor_assessment(uuid, uuid, uuid, text, text, text, uuid, timestamptz, text, uuid, integer, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only doctor assessment (clinical team + reviewer).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_followup_doctor_assessment(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_id uuid
)
returns table (
  followup_doctor_assessment_id uuid,
  followup_visit_id uuid,
  assessment_text text,
  recommendations text,
  limitations text,
  next_checkpoint_config_id uuid,
  next_followup_visit_schedule_id uuid,
  report_draft_id uuid,
  revision integer,
  created_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
begin
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  return query
    select
      a.id, a.followup_visit_id, a.assessment_text, a.recommendations, a.limitations,
      a.next_checkpoint_config_id, a.next_followup_visit_schedule_id, a.report_draft_id,
      a.revision, a.created_at
    from public.followup_doctor_assessment a
    where a.clinic_id = v_context.clinic_id
      and a.followup_visit_id = p_followup_visit_id;
end;
$$;

revoke all on function graftvision_private.get_followup_doctor_assessment(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Patient follow-up timeline: schedule rows, visits and doctor assessments
-- merged in time order with explicit event labels. No silent state: every
-- row carries its status.
-- ---------------------------------------------------------------------------

create function graftvision_private.get_followup_timeline(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_patient_id uuid
)
returns table (
  event_kind text,
  event_at timestamptz,
  schedule_id uuid,
  visit_id uuid,
  assessment_id uuid,
  status_label text,
  note text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
begin
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  return query
    select 'schedule'::text, s.scheduled_for, s.id, s.completed_visit_id, null::uuid,
           s.schedule_status, coalesce(s.reason, '')
    from public.followup_visit_schedule s
    where s.clinic_id = v_context.clinic_id and s.patient_id = p_patient_id
    union all
    select 'visit'::text, v.actual_at, v.followup_visit_schedule_id, v.id, null::uuid,
           v.visit_status, coalesce(v.patient_report, '')
    from public.followup_visit v
    where v.clinic_id = v_context.clinic_id and v.patient_id = p_patient_id
    union all
    select 'doctor_assessment'::text, a.created_at, a.next_followup_visit_schedule_id, a.followup_visit_id, a.id,
           'recorded', left(a.assessment_text, 160)
    from public.followup_doctor_assessment a
    where a.clinic_id = v_context.clinic_id and a.patient_id = p_patient_id
    order by 2 asc;
end;
$$;

revoke all on function graftvision_private.get_followup_timeline(uuid, uuid, uuid)
  from public, anon, authenticated;
