-- ============================================================================
-- Task: FOLLOW-002 — Follow-up visit, capture and observations
-- Created UTC: 20260929240802
--
-- graftvision:dangerous-sql-reason Controlled follow-up visit ledger: clinical-team security-definer functions create draft visits, record observations with clinic-validated media, and complete them; visits reference completed (Doctor-reviewed) procedure records only; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=FOLLOW-002
-- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
-- Ordering: runs after 20260929240801_followup_schedule.sql; carries the full
-- audit-action and audit-resource-type validators forward.
--
-- Depends on FOLLOW-001 (schedule domain), MEDIA (scan_capture_asset reuse).
--
-- Follow-up visit:
--   * `followup_visit`: one row per attended visit, created in draft by the
--     clinical team (FOLLOW-PERM-004), optionally linked to an open schedule
--     row of the same patient. Actual date, standard images (media domain
--     reuse: each asset must exist in the same clinic), donor/recipient
--     observations, conditions jsonb, patient report. Observations are
--     descriptive; no outcome claims are recorded.
--   * `record_followup_observations`: draft-only, revision-guarded, media
--     validated; `complete_followup_visit`: closes the visit and, when a
--     schedule row is linked, moves it to completed with the back-link.
--   * Adds the FOLLOW-001 `completed_visit_id` back-link column.
--
-- Clinical safety:
--   * Visits reference approved/finalised records only: creation requires
--     procedure_state = 'completed' (sealed Doctor review snapshot).
--   * No silent changes: revision guards + idempotency + controlled
--     mutations; every visit action is audited with the actor.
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
    'followup.visit_completed',
    'followup.visit_created',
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
    'followup_visit',
    'followup_visit_idempotency',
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
    'system',
    'system_setting',
    'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;
-- ---------------------------------------------------------------------------
-- Follow-up permissions: FOLLOW-PERM-004 (visit capture, clinical team).
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('FOLLOW-PERM-004')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'FOLLOW-PERM-004'),
  ('CLINICAL_ASSISTANT', 'FOLLOW-PERM-004'),
  ('PROCEDURE_TECHNICIAN', 'FOLLOW-PERM-004'),
  ('CLINIC_ADMIN', 'FOLLOW-PERM-004'),
  ('CLINIC_OWNER', 'FOLLOW-PERM-004')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Follow-up visit: the actual attended visit, captured as a draft and then
-- completed. Standard images reference scan_capture_asset rows (media
-- domain reuse); every referenced asset must belong to the same clinic.
-- Observations stay descriptive — no outcome claims are recorded here.
-- ---------------------------------------------------------------------------

create table public.followup_visit (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  followup_visit_schedule_id uuid references public.followup_visit_schedule(id) on delete set null,
  actual_at timestamptz not null,
  visit_status text not null default 'draft'
    check (visit_status in ('draft', 'completed')),
  standard_image_asset_ids uuid[] not null default '{}'::uuid[]
    check (cardinality(standard_image_asset_ids) <= 20),
  donor_observations text check (donor_observations is null or char_length(donor_observations) between 1 and 4000),
  recipient_observations text check (recipient_observations is null or char_length(recipient_observations) between 1 and 4000),
  conditions jsonb check (conditions is null or jsonb_typeof(conditions) = 'object'),
  patient_report text check (patient_report is null or char_length(patient_report) between 1 and 4000),
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id)
);

alter table public.followup_visit enable row level security;
alter table public.followup_visit force row level security;
revoke all on public.followup_visit from public, anon, authenticated;
create trigger followup_visit_controlled
  before insert or update or delete on public.followup_visit
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

comment on column public.followup_visit.standard_image_asset_ids is
  'FOLLOW-002: standard follow-up images as scan_capture_asset ids (media reuse); each asset must belong to the same clinic.';

-- The completed-visit back-link promised by FOLLOW-001.
alter table public.followup_visit_schedule
  add column completed_visit_id uuid references public.followup_visit(id);

create table public.followup_visit_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  followup_visit_id uuid references public.followup_visit(id),
  request_family text not null check (request_family in ('visit_create', 'visit_update', 'visit_complete')),
  request_hash text not null,
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.followup_visit_idempotency enable row level security;
alter table public.followup_visit_idempotency force row level security;
revoke all on public.followup_visit_idempotency from public, anon, authenticated;
create trigger followup_visit_idempotency_controlled
  before insert or update or delete on public.followup_visit_idempotency
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

-- graftvision:dangerous-sql-reason Controlled follow-up visit ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=FOLLOW-002

-- ---------------------------------------------------------------------------
-- Validate that every referenced media asset exists in the same clinic.
-- ---------------------------------------------------------------------------

create function graftvision_private.validate_followup_visit_assets(
  p_clinic_id uuid,
  p_asset_ids uuid[]
)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_asset uuid;
begin
  if p_asset_ids is null then
    return;
  end if;
  foreach v_asset in array p_asset_ids loop
    if not exists(
      select 1 from public.scan_capture_asset a
      where a.id = v_asset and a.clinic_id = p_clinic_id
    ) then
      raise exception using errcode = '22023', message = 'FOLLOWUP_VISIT_ASSET_INVALID';
    end if;
  end loop;
end;
$$;

revoke all on function graftvision_private.validate_followup_visit_assets(uuid, uuid[])
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Create a follow-up visit in draft state (clinical team, FOLLOW-PERM-004).
-- Clinical safety: visits reference approved/finalised records only
-- (procedure must be completed); an optional schedule row must be open and
-- belong to the same patient.
-- ---------------------------------------------------------------------------

create function graftvision_private.create_followup_visit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_followup_visit_schedule_id uuid,
  p_actual_at timestamptz,
  p_idempotency_key uuid
)
returns table (followup_visit_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_procedure public.procedure_record%rowtype;
  v_schedule public.followup_visit_schedule%rowtype;
  v_request_hash text;
  v_existing public.followup_visit_idempotency%rowtype;
  v_visit_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_actual_at is null then
    raise exception using errcode = '22023', message = 'FOLLOWUP_VISIT_TIME_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_PROCEDURE_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;
  if v_procedure.procedure_state <> 'completed' then
    raise exception using errcode = '25001', message = 'FOLLOWUP_PROCEDURE_NOT_COMPLETED';
  end if;

  if p_followup_visit_schedule_id is not null then
    select * into v_schedule from public.followup_visit_schedule
      where id = p_followup_visit_schedule_id for update;
    if not found then
      raise exception using errcode = '02000', message = 'FOLLOWUP_SCHEDULE_NOT_FOUND';
    end if;
    if v_schedule.clinic_id <> v_context.clinic_id then
      raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
    end if;
    if v_schedule.schedule_status not in ('scheduled', 'rescheduled') then
      raise exception using errcode = '25001', message = 'FOLLOWUP_SCHEDULE_NOT_OPEN';
    end if;
    if v_schedule.patient_id <> v_procedure.patient_id then
      raise exception using errcode = '25001', message = 'FOLLOWUP_SCHEDULE_PATIENT_MISMATCH';
    end if;
    if v_schedule.completed_visit_id is not null then
      raise exception using errcode = '25001', message = 'FOLLOWUP_SCHEDULE_ALREADY_COMPLETED';
    end if;
  end if;

  v_request_hash := encode(
    extensions.digest(
      'visit_create|' || p_procedure_record_id::text || '|' ||
      coalesce(p_followup_visit_schedule_id::text, '-') || '|' || p_actual_at::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.followup_visit_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.followup_visit_id, v_existing.result_revision, false;
    return;
  end if;

  v_visit_id := gen_random_uuid();

  perform set_config('graftvision.followup_controlled', 'on', true);

  insert into public.followup_visit (
    id, clinic_id, patient_id, consultation_id, procedure_record_id,
    followup_visit_schedule_id, actual_at, visit_status,
    revision, created_by, updated_by
  ) values (
    v_visit_id, v_context.clinic_id, v_procedure.patient_id, v_procedure.consultation_id,
    p_procedure_record_id, p_followup_visit_schedule_id, p_actual_at, 'draft',
    1, v_actor, v_actor
  );

  insert into public.followup_visit_idempotency (
    idempotency_key, clinic_id, followup_visit_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_visit_id, 'visit_create',
    v_request_hash, 1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.visit_created',
    'followup_visit', v_visit_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'patient_id', v_procedure.patient_id,
      'followup_visit_schedule_id', p_followup_visit_schedule_id
    )
  );

  return query select v_visit_id, 1, true;
end;
$$;

revoke all on function graftvision_private.create_followup_visit(uuid, uuid, uuid, uuid, timestamptz, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Record observations on a draft visit (clinical team). Media assets are
-- validated against the same clinic; observations are descriptive text.
-- ---------------------------------------------------------------------------

create function graftvision_private.record_followup_observations(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_id uuid,
  p_expected_revision integer,
  p_standard_image_asset_ids uuid[],
  p_donor_observations text,
  p_recipient_observations text,
  p_conditions jsonb,
  p_patient_report text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_visit public.followup_visit%rowtype;
  v_request_hash text;
  v_existing public.followup_visit_idempotency%rowtype;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_standard_image_asset_ids is not null and cardinality(p_standard_image_asset_ids) > 20 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_VISIT_ASSETS_TOO_MANY';
  end if;
  if p_donor_observations is not null and char_length(p_donor_observations) not between 1 and 4000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_OBSERVATIONS_INVALID';
  end if;
  if p_recipient_observations is not null and char_length(p_recipient_observations) not between 1 and 4000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_OBSERVATIONS_INVALID';
  end if;
  if p_conditions is not null and jsonb_typeof(p_conditions) <> 'object' then
    raise exception using errcode = '22023', message = 'FOLLOWUP_CONDITIONS_INVALID';
  end if;
  if p_patient_report is not null and char_length(p_patient_report) not between 1 and 4000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_PATIENT_REPORT_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  select * into v_visit from public.followup_visit where id = p_followup_visit_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_VISIT_NOT_FOUND';
  end if;
  if v_visit.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;
  if v_visit.visit_status <> 'draft' then
    raise exception using errcode = '25001', message = 'FOLLOWUP_VISIT_NOT_DRAFT';
  end if;
  if p_expected_revision is null or p_expected_revision <> v_visit.revision then
    raise exception using errcode = '25001', message = 'FOLLOWUP_VISIT_REVISION_CONFLICT';
  end if;

  perform graftvision_private.validate_followup_visit_assets(v_context.clinic_id, p_standard_image_asset_ids);

  v_request_hash := encode(
    extensions.digest(
      'visit_update|' || p_followup_visit_id::text || '|' || v_visit.revision::text || '|' ||
      coalesce(p_donor_observations, '') || '|' || coalesce(p_recipient_observations, '') || '|' ||
      coalesce(p_conditions::text, '') || '|' || coalesce(p_patient_report, ''),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.followup_visit_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.followup_controlled', 'on', true);

  update public.followup_visit
    set standard_image_asset_ids = coalesce(p_standard_image_asset_ids, standard_image_asset_ids),
        donor_observations = p_donor_observations,
        recipient_observations = p_recipient_observations,
        conditions = p_conditions,
        patient_report = p_patient_report,
        revision = revision + 1,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_visit.id;

  insert into public.followup_visit_idempotency (
    idempotency_key, clinic_id, followup_visit_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_visit.id, 'visit_update',
    v_request_hash, v_visit.revision + 1, false, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.visit_updated',
    'followup_visit', v_visit.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object('image_count', coalesce(cardinality(p_standard_image_asset_ids), 0))
  );

  return query select v_visit.revision + 1, false;
end;
$$;

revoke all on function graftvision_private.record_followup_observations(uuid, uuid, uuid, integer, uuid[], text, text, jsonb, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Complete a draft visit (clinical team). The linked schedule row, if any,
-- moves to completed and points back at the visit.
-- ---------------------------------------------------------------------------

create function graftvision_private.complete_followup_visit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_id uuid,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_visit public.followup_visit%rowtype;
  v_request_hash text;
  v_existing public.followup_visit_idempotency%rowtype;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  select * into v_visit from public.followup_visit where id = p_followup_visit_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_VISIT_NOT_FOUND';
  end if;
  if v_visit.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;
  if v_visit.visit_status <> 'draft' then
    raise exception using errcode = '25001', message = 'FOLLOWUP_VISIT_NOT_DRAFT';
  end if;
  if p_expected_revision is null or p_expected_revision <> v_visit.revision then
    raise exception using errcode = '25001', message = 'FOLLOWUP_VISIT_REVISION_CONFLICT';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'visit_complete|' || p_followup_visit_id::text || '|' || v_visit.revision::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.followup_visit_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.followup_controlled', 'on', true);

  update public.followup_visit
    set visit_status = 'completed',
        revision = revision + 1,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_visit.id;

  if v_visit.followup_visit_schedule_id is not null then
    update public.followup_visit_schedule
      set schedule_status = 'completed',
          completed_visit_id = v_visit.id,
          revision = revision + 1,
          updated_at = clock_timestamp(),
          updated_by = v_actor
      where id = v_visit.followup_visit_schedule_id;
  end if;

  insert into public.followup_visit_idempotency (
    idempotency_key, clinic_id, followup_visit_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_visit.id, 'visit_complete',
    v_request_hash, v_visit.revision + 1, false, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.visit_completed',
    'followup_visit', v_visit.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'patient_id', v_visit.patient_id,
      'followup_visit_schedule_id', v_visit.followup_visit_schedule_id
    )
  );

  return query select v_visit.revision + 1, false;
end;
$$;

revoke all on function graftvision_private.complete_followup_visit(uuid, uuid, uuid, integer, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only visit view (clinical team + reviewer).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_followup_visit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_id uuid
)
returns table (
  followup_visit_id uuid,
  clinic_id uuid,
  patient_id uuid,
  consultation_id uuid,
  procedure_record_id uuid,
  followup_visit_schedule_id uuid,
  actual_at timestamptz,
  visit_status text,
  standard_image_asset_ids uuid[],
  donor_observations text,
  recipient_observations text,
  conditions jsonb,
  patient_report text,
  revision integer,
  created_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_visit public.followup_visit%rowtype;
begin
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  select * into v_visit from public.followup_visit where id = p_followup_visit_id;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_VISIT_NOT_FOUND';
  end if;
  if v_visit.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  return query select
    v_visit.id, v_visit.clinic_id, v_visit.patient_id, v_visit.consultation_id,
    v_visit.procedure_record_id, v_visit.followup_visit_schedule_id,
    v_visit.actual_at, v_visit.visit_status, v_visit.standard_image_asset_ids,
    v_visit.donor_observations, v_visit.recipient_observations, v_visit.conditions,
    v_visit.patient_report, v_visit.revision, v_visit.created_at;
end;
$$;

revoke all on function graftvision_private.get_followup_visit(uuid, uuid, uuid)
  from public, anon, authenticated;
