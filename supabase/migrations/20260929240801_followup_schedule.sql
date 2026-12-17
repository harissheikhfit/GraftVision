-- ============================================================================
-- Task: FOLLOW-001 — Configurable follow-up schedule and status
-- Created UTC: 20260929240801
--
-- graftvision:dangerous-sql-reason Controlled follow-up schedule ledger: clinical-team security-definer functions schedule, reschedule, mark-missed and cancel follow-up visits against completed (Doctor-reviewed) procedure records only; checkpoint configs are clinic data; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=FOLLOW-001
-- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
-- Ordering: runs after 20260929240707_surgery_final_approval.sql; carries the full
-- audit-action and audit-resource-type validators forward.
--
-- Depends on PROC-001..005 (procedure record domain; completed state implies
-- the PROC-005 sealed Doctor review snapshot).
--
-- Follow-up schedule:
--   * `followup_checkpoint_config`: clinic-configurable checkpoints as data
--     (code, display name, day offset from procedure, attendance window,
--     sort order, active flag) — no hard-coded medical rules. Write is
--     FOLLOW-PERM-003 (Doctor + clinic admin/owner), revision-guarded, and
--     idempotent.
--   * `followup_visit_schedule`: scheduled/rescheduled/missed/completed/
--     cancelled rows per patient bound to a completed procedure record and
--     optionally a checkpoint config; without a config the row is
--     unscheduled. Times are absolute timestamptz; clinic_timezone records
--     the scheduling timezone. due_at = scheduled_for + window_days.
--     FOLLOW-PERM-001 (clinical team) for writes; missed requires the due
--     instant to have passed; reschedule/cancel need a mandatory reason;
--     missed rows are terminal history.
--
-- Clinical safety:
--   * Follow-ups reference approved/finalised records only: scheduling
--     requires procedure_state = 'completed', which PROC-005 gates on a
--     sealed Doctor review snapshot.
--   * No silent changes: revision guards + idempotency + controlled
--     mutations; every schedule/config change is audited with the actor.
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
    'followup.checkpoint_config_created',
    'followup.checkpoint_config_updated',
    'followup.visit_cancelled',
    'followup.visit_missed',
    'followup.visit_rescheduled',
    'followup.visit_scheduled',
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
    'followup_schedule_idempotency',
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
-- Controlled follow-up mutations: only the security-definer functions below
-- may write the follow-up tables. Mirrors the procedure pattern.
-- ---------------------------------------------------------------------------

create function graftvision_private.enforce_controlled_followup_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('graftvision.followup_controlled', true) <> 'on' then
    raise exception using errcode = '42501', message = 'FOLLOWUP_CONTROLLED_MUTATION_REQUIRED';
  end if;
  return coalesce(new, old);
end;
$$;

revoke all on function graftvision_private.enforce_controlled_followup_mutation()
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Follow-up permissions: FOLLOW-PERM-001 (schedule write, clinical team),
-- FOLLOW-PERM-002 (read, clinical team + reviewer), FOLLOW-PERM-003
-- (checkpoint config write, Doctor + clinic admin/owner).
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('FOLLOW-PERM-001'),
  ('FOLLOW-PERM-002'),
  ('FOLLOW-PERM-003')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'FOLLOW-PERM-001'),
  ('CLINICAL_ASSISTANT', 'FOLLOW-PERM-001'),
  ('PROCEDURE_TECHNICIAN', 'FOLLOW-PERM-001'),
  ('CLINIC_ADMIN', 'FOLLOW-PERM-001'),
  ('CLINIC_OWNER', 'FOLLOW-PERM-001'),
  ('DOCTOR', 'FOLLOW-PERM-002'),
  ('CLINICAL_ASSISTANT', 'FOLLOW-PERM-002'),
  ('PROCEDURE_TECHNICIAN', 'FOLLOW-PERM-002'),
  ('CLINIC_ADMIN', 'FOLLOW-PERM-002'),
  ('CLINIC_OWNER', 'FOLLOW-PERM-002'),
  ('REVIEWER', 'FOLLOW-PERM-002'),
  ('DOCTOR', 'FOLLOW-PERM-003'),
  ('CLINIC_ADMIN', 'FOLLOW-PERM-003'),
  ('CLINIC_OWNER', 'FOLLOW-PERM-003')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Clinic-configurable follow-up checkpoints. Checkpoint codes are clinic
-- data, never hard-coded medical rules: a clinic defines its own protocol
-- checkpoints (e.g. 1_week, 1_month, 6_months) as day offsets with an
-- attendance window. Deactivating a config never rewrites history.
-- ---------------------------------------------------------------------------

create table public.followup_checkpoint_config (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  checkpoint_code text not null check (checkpoint_code ~ '^[a-z0-9_]{1,64}$'),
  display_name text not null check (char_length(display_name) between 1 and 120),
  offset_days integer not null check (offset_days >= 0 and offset_days <= 3650),
  window_days integer not null default 7 check (window_days >= 0 and window_days <= 365),
  sort_order integer not null default 0,
  active boolean not null default true,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  constraint followup_checkpoint_config_clinic_code unique (clinic_id, checkpoint_code)
);

alter table public.followup_checkpoint_config enable row level security;
alter table public.followup_checkpoint_config force row level security;
revoke all on public.followup_checkpoint_config from public, anon, authenticated;
create trigger followup_checkpoint_config_controlled
  before insert or update or delete on public.followup_checkpoint_config
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

comment on table public.followup_checkpoint_config is
  'FOLLOW-001: clinic-configurable follow-up checkpoints (protocol data, not hard-coded medical rules).';

-- ---------------------------------------------------------------------------
-- Follow-up visit schedule: scheduled, rescheduled, missed, completed and
-- cancelled rows per patient, plus unscheduled (walk-in) rows. The completed
-- visit link is added by FOLLOW-002; until then completed_visit_id is null.
-- scheduled_for is an absolute timestamptz; clinic_timezone records the
-- IANA timezone the staff member scheduled in for audit/display.
-- ---------------------------------------------------------------------------

create table public.followup_visit_schedule (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  checkpoint_config_id uuid references public.followup_checkpoint_config(id) on delete set null,
  schedule_kind text not null default 'scheduled'
    check (schedule_kind in ('scheduled', 'unscheduled')),
  schedule_status text not null default 'scheduled'
    check (schedule_status in ('scheduled', 'rescheduled', 'missed', 'completed', 'cancelled')),
  scheduled_for timestamptz not null,
  clinic_timezone text not null default 'UTC'
    check (char_length(clinic_timezone) between 1 and 64),
  due_at timestamptz not null,
  reason text check (reason is null or char_length(reason) between 1 and 1000),
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id)
);

alter table public.followup_visit_schedule enable row level security;
alter table public.followup_visit_schedule force row level security;
revoke all on public.followup_visit_schedule from public, anon, authenticated;
create trigger followup_visit_schedule_controlled
  before insert or update or delete on public.followup_visit_schedule
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

create index followup_visit_schedule_patient_due_idx
  on public.followup_visit_schedule (patient_id, scheduled_for)
  where schedule_status in ('scheduled', 'rescheduled');

comment on column public.followup_visit_schedule.scheduled_for is
  'FOLLOW-001: absolute instant of the visit in timestamptz; the clinic_timezone column records the scheduling timezone for display.';

create table public.followup_schedule_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  followup_checkpoint_config_id uuid references public.followup_checkpoint_config(id),
  followup_visit_schedule_id uuid references public.followup_visit_schedule(id),
  request_family text not null check (request_family in ('config', 'schedule', 'reschedule', 'miss', 'cancel')),
  request_hash text not null,
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.followup_schedule_idempotency enable row level security;
alter table public.followup_schedule_idempotency force row level security;
revoke all on public.followup_schedule_idempotency from public, anon, authenticated;
create trigger followup_schedule_idempotency_controlled
  before insert or update or delete on public.followup_schedule_idempotency
  for each row execute function graftvision_private.enforce_controlled_followup_mutation();

-- graftvision:dangerous-sql-reason Controlled follow-up schedule ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=FOLLOW-001

-- ---------------------------------------------------------------------------
-- Upsert a clinic checkpoint config (FOLLOW-PERM-003). Revision-guarded;
-- deactivation (active=false) is the way to retire a checkpoint.
-- ---------------------------------------------------------------------------

create function graftvision_private.upsert_followup_checkpoint_config(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_checkpoint_code text,
  p_display_name text,
  p_offset_days integer,
  p_window_days integer,
  p_sort_order integer,
  p_active boolean,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (checkpoint_config_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_existing public.followup_checkpoint_config%rowtype;
  v_request_hash text;
  v_idem public.followup_schedule_idempotency%rowtype;
  v_config_id uuid;
  v_revision integer;
  v_is_new boolean;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_checkpoint_code is null or p_checkpoint_code !~ '^[a-z0-9_]{1,64}$' then
    raise exception using errcode = '22023', message = 'FOLLOWUP_CHECKPOINT_CODE_INVALID';
  end if;
  if p_display_name is null or char_length(p_display_name) not between 1 and 120 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_CHECKPOINT_NAME_INVALID';
  end if;
  if p_offset_days is null or p_offset_days < 0 or p_offset_days > 3650 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_CHECKPOINT_OFFSET_INVALID';
  end if;
  if p_window_days is null or p_window_days < 0 or p_window_days > 365 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_CHECKPOINT_WINDOW_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'config|' || p_checkpoint_code || '|' || p_display_name || '|' ||
      p_offset_days::text || '|' || p_window_days::text || '|' ||
      coalesce(p_sort_order, 0)::text || '|' || coalesce(p_active, true)::text || '|' ||
      coalesce(p_expected_revision, 0)::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_idem from public.followup_schedule_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_idem.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_idem.followup_checkpoint_config_id, v_idem.result_revision, false;
    return;
  end if;

  select * into v_existing from public.followup_checkpoint_config
    where clinic_id = v_context.clinic_id and checkpoint_code = p_checkpoint_code
    for update;

  perform set_config('graftvision.followup_controlled', 'on', true);

  if not found then
    if p_expected_revision is not null then
      raise exception using errcode = '25001', message = 'FOLLOWUP_CONFIG_REVISION_CONFLICT';
    end if;
    v_config_id := gen_random_uuid();
    insert into public.followup_checkpoint_config (
      id, clinic_id, checkpoint_code, display_name, offset_days, window_days,
      sort_order, active, revision, created_by, updated_by
    ) values (
      v_config_id, v_context.clinic_id, p_checkpoint_code, p_display_name,
      p_offset_days, p_window_days, coalesce(p_sort_order, 0), coalesce(p_active, true),
      1, v_actor, v_actor
    );
    v_revision := 1;
    v_is_new := true;
    -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    ) values (
      'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.checkpoint_config_created',
      'followup_checkpoint_config', v_config_id, 'success', p_idempotency_key, 'graftvision-web',
      jsonb_build_object('checkpoint_code', p_checkpoint_code, 'offset_days', p_offset_days)
    );
  else
    if p_expected_revision is null or p_expected_revision <> v_existing.revision then
      raise exception using errcode = '25001', message = 'FOLLOWUP_CONFIG_REVISION_CONFLICT';
    end if;
    update public.followup_checkpoint_config
      set display_name = p_display_name,
          offset_days = p_offset_days,
          window_days = p_window_days,
          sort_order = coalesce(p_sort_order, sort_order),
          active = coalesce(p_active, active),
          revision = revision + 1,
          updated_at = clock_timestamp(),
          updated_by = v_actor
      where id = v_existing.id;
    v_config_id := v_existing.id;
    v_revision := v_existing.revision + 1;
    v_is_new := false;
    -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    ) values (
      'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.checkpoint_config_updated',
      'followup_checkpoint_config', v_config_id, 'success', p_idempotency_key, 'graftvision-web',
      jsonb_build_object('checkpoint_code', p_checkpoint_code, 'active', coalesce(p_active, v_existing.active))
    );
  end if;

  insert into public.followup_schedule_idempotency (
    idempotency_key, clinic_id, followup_checkpoint_config_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_config_id, 'config',
    v_request_hash, v_revision, v_is_new, v_actor
  );

  return query select v_config_id, v_revision, v_is_new;
end;
$$;

revoke all on function graftvision_private.upsert_followup_checkpoint_config(uuid, uuid, text, text, integer, integer, integer, boolean, integer, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Schedule a follow-up visit (clinical team, FOLLOW-PERM-001). Clinical
-- safety: the procedure record must be completed (which PROC-005 gates on a
-- sealed Doctor review snapshot), so follow-ups can only reference
-- approved/finalised records. An optional active checkpoint config supplies
-- the attendance window; without one the row is unscheduled.
-- ---------------------------------------------------------------------------

create function graftvision_private.schedule_followup_visit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_checkpoint_config_id uuid,
  p_scheduled_for timestamptz,
  p_clinic_timezone text,
  p_reason text,
  p_idempotency_key uuid
)
returns table (followup_visit_schedule_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_procedure public.procedure_record%rowtype;
  v_config public.followup_checkpoint_config%rowtype;
  v_window_days integer;
  v_request_hash text;
  v_existing public.followup_schedule_idempotency%rowtype;
  v_schedule_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_scheduled_for is null then
    raise exception using errcode = '22023', message = 'FOLLOWUP_SCHEDULE_TIME_REQUIRED';
  end if;
  if p_clinic_timezone is null or char_length(p_clinic_timezone) not between 1 and 64 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_TIMEZONE_INVALID';
  end if;
  if p_reason is not null and char_length(p_reason) not between 1 and 1000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_REASON_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-001'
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
  -- Follow-ups only reference approved/finalised records: completed implies a
  -- sealed Doctor review snapshot (PROC-005 gate).
  if v_procedure.procedure_state <> 'completed' then
    raise exception using errcode = '25001', message = 'FOLLOWUP_PROCEDURE_NOT_COMPLETED';
  end if;

  v_window_days := 7;
  if p_checkpoint_config_id is not null then
    select * into v_config from public.followup_checkpoint_config where id = p_checkpoint_config_id;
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

  v_request_hash := encode(
    extensions.digest(
      'schedule|' || p_procedure_record_id::text || '|' ||
      coalesce(p_checkpoint_config_id::text, '-') || '|' ||
      p_scheduled_for::text || '|' || p_clinic_timezone || '|' ||
      coalesce(p_reason, ''),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.followup_schedule_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.followup_visit_schedule_id, v_existing.result_revision, false;
    return;
  end if;

  v_schedule_id := gen_random_uuid();

  perform set_config('graftvision.followup_controlled', 'on', true);

  insert into public.followup_visit_schedule (
    id, clinic_id, patient_id, consultation_id, procedure_record_id,
    checkpoint_config_id, schedule_kind, schedule_status,
    scheduled_for, clinic_timezone, due_at, reason,
    revision, created_by, updated_by
  ) values (
    v_schedule_id, v_context.clinic_id, v_procedure.patient_id, v_procedure.consultation_id,
    p_procedure_record_id,
    case when p_checkpoint_config_id is null then null else p_checkpoint_config_id end,
    case when p_checkpoint_config_id is null then 'unscheduled' else 'scheduled' end,
    'scheduled',
    p_scheduled_for, p_clinic_timezone,
    p_scheduled_for + make_interval(days => v_window_days),
    p_reason,
    1, v_actor, v_actor
  );

  insert into public.followup_schedule_idempotency (
    idempotency_key, clinic_id, followup_visit_schedule_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_schedule_id, 'schedule',
    v_request_hash, 1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.visit_scheduled',
    'followup_visit_schedule', v_schedule_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'patient_id', v_procedure.patient_id,
      'checkpoint_config_id', p_checkpoint_config_id,
      'scheduled_for', p_scheduled_for,
      'clinic_timezone', p_clinic_timezone
    )
  );

  return query select v_schedule_id, 1, true;
end;
$$;

revoke all on function graftvision_private.schedule_followup_visit(uuid, uuid, uuid, uuid, timestamptz, text, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Reschedule a visit (revision-guarded, mandatory reason). Only open rows
-- (scheduled/rescheduled) move; missed rows are terminal history and get a
-- fresh schedule row instead.
-- ---------------------------------------------------------------------------

create function graftvision_private.reschedule_followup_visit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_schedule_id uuid,
  p_expected_revision integer,
  p_new_scheduled_for timestamptz,
  p_reason text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_schedule public.followup_visit_schedule%rowtype;
  v_config public.followup_checkpoint_config%rowtype;
  v_window_days integer;
  v_request_hash text;
  v_existing public.followup_schedule_idempotency%rowtype;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_new_scheduled_for is null then
    raise exception using errcode = '22023', message = 'FOLLOWUP_SCHEDULE_TIME_REQUIRED';
  end if;
  if p_reason is null or char_length(trim(p_reason)) not between 1 and 1000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_REASON_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  select * into v_schedule from public.followup_visit_schedule
    where id = p_followup_visit_schedule_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_SCHEDULE_NOT_FOUND';
  end if;
  if v_schedule.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;
  if v_schedule.schedule_status not in ('scheduled', 'rescheduled') then
    raise exception using errcode = '25001', message = 'FOLLOWUP_RESCHEDULE_STATE_INVALID';
  end if;
  if p_expected_revision is null or p_expected_revision <> v_schedule.revision then
    raise exception using errcode = '25001', message = 'FOLLOWUP_SCHEDULE_REVISION_CONFLICT';
  end if;

  v_window_days := 7;
  if v_schedule.checkpoint_config_id is not null then
    select * into v_config from public.followup_checkpoint_config
      where id = v_schedule.checkpoint_config_id;
    if found then
      v_window_days := v_config.window_days;
    end if;
  end if;

  v_request_hash := encode(
    extensions.digest(
      'reschedule|' || p_followup_visit_schedule_id::text || '|' ||
      v_schedule.revision::text || '|' || p_new_scheduled_for::text || '|' || p_reason,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.followup_schedule_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.followup_controlled', 'on', true);

  update public.followup_visit_schedule
    set schedule_status = 'rescheduled',
        scheduled_for = p_new_scheduled_for,
        due_at = p_new_scheduled_for + make_interval(days => v_window_days),
        reason = p_reason,
        revision = revision + 1,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_schedule.id;

  insert into public.followup_schedule_idempotency (
    idempotency_key, clinic_id, followup_visit_schedule_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_schedule.id, 'reschedule',
    v_request_hash, v_schedule.revision + 1, false, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.visit_rescheduled',
    'followup_visit_schedule', v_schedule.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object('new_scheduled_for', p_new_scheduled_for, 'reason', p_reason)
  );

  return query select v_schedule.revision + 1, false;
end;
$$;

revoke all on function graftvision_private.reschedule_followup_visit(uuid, uuid, uuid, integer, timestamptz, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Mark a visit missed once its due instant has passed (clinical team).
-- ---------------------------------------------------------------------------

create function graftvision_private.mark_followup_visit_missed(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_schedule_id uuid,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_schedule public.followup_visit_schedule%rowtype;
  v_request_hash text;
  v_existing public.followup_schedule_idempotency%rowtype;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  select * into v_schedule from public.followup_visit_schedule
    where id = p_followup_visit_schedule_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_SCHEDULE_NOT_FOUND';
  end if;
  if v_schedule.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;
  if v_schedule.schedule_status not in ('scheduled', 'rescheduled') then
    raise exception using errcode = '25001', message = 'FOLLOWUP_MISS_STATE_INVALID';
  end if;
  if v_schedule.due_at > clock_timestamp() then
    raise exception using errcode = '25001', message = 'FOLLOWUP_VISIT_NOT_YET_DUE';
  end if;
  if p_expected_revision is null or p_expected_revision <> v_schedule.revision then
    raise exception using errcode = '25001', message = 'FOLLOWUP_SCHEDULE_REVISION_CONFLICT';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'miss|' || p_followup_visit_schedule_id::text || '|' || v_schedule.revision::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.followup_schedule_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.followup_controlled', 'on', true);

  update public.followup_visit_schedule
    set schedule_status = 'missed',
        revision = revision + 1,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_schedule.id;

  insert into public.followup_schedule_idempotency (
    idempotency_key, clinic_id, followup_visit_schedule_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_schedule.id, 'miss',
    v_request_hash, v_schedule.revision + 1, false, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.visit_missed',
    'followup_visit_schedule', v_schedule.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object('due_at', v_schedule.due_at, 'patient_id', v_schedule.patient_id)
  );

  return query select v_schedule.revision + 1, false;
end;
$$;

revoke all on function graftvision_private.mark_followup_visit_missed(uuid, uuid, uuid, integer, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Cancel a visit (revision-guarded, mandatory reason).
-- ---------------------------------------------------------------------------

create function graftvision_private.cancel_followup_visit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_followup_visit_schedule_id uuid,
  p_expected_revision integer,
  p_reason text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_actor uuid;
  v_schedule public.followup_visit_schedule%rowtype;
  v_request_hash text;
  v_existing public.followup_schedule_idempotency%rowtype;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'FOLLOWUP_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_reason is null or char_length(trim(p_reason)) not between 1 and 1000 then
    raise exception using errcode = '22023', message = 'FOLLOWUP_REASON_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'FOLLOW-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;

  select * into v_schedule from public.followup_visit_schedule
    where id = p_followup_visit_schedule_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'FOLLOWUP_SCHEDULE_NOT_FOUND';
  end if;
  if v_schedule.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'FOLLOWUP_ACCESS_DENIED';
  end if;
  if v_schedule.schedule_status not in ('scheduled', 'rescheduled') then
    raise exception using errcode = '25001', message = 'FOLLOWUP_CANCEL_STATE_INVALID';
  end if;
  if p_expected_revision is null or p_expected_revision <> v_schedule.revision then
    raise exception using errcode = '25001', message = 'FOLLOWUP_SCHEDULE_REVISION_CONFLICT';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'cancel|' || p_followup_visit_schedule_id::text || '|' ||
      v_schedule.revision::text || '|' || p_reason,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing from public.followup_schedule_idempotency
    where idempotency_key = p_idempotency_key for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'FOLLOWUP_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.followup_controlled', 'on', true);

  update public.followup_visit_schedule
    set schedule_status = 'cancelled',
        reason = p_reason,
        revision = revision + 1,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_schedule.id;

  insert into public.followup_schedule_idempotency (
    idempotency_key, clinic_id, followup_visit_schedule_id, request_family,
    request_hash, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_schedule.id, 'cancel',
    v_request_hash, v_schedule.revision + 1, false, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; follow-up and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'staff', 'followup.visit_cancelled',
    'followup_visit_schedule', v_schedule.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object('reason', p_reason, 'patient_id', v_schedule.patient_id)
  );

  return query select v_schedule.revision + 1, false;
end;
$$;

revoke all on function graftvision_private.cancel_followup_visit(uuid, uuid, uuid, integer, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only schedule view for a patient (clinical team + reviewer). Rows are
-- ordered by scheduled_for; is_overdue is computed server-side so clients
-- cannot misread timezone handling.
-- ---------------------------------------------------------------------------

create function graftvision_private.get_followup_schedule(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_patient_id uuid
)
returns table (
  followup_visit_schedule_id uuid,
  procedure_record_id uuid,
  checkpoint_config_id uuid,
  checkpoint_code text,
  checkpoint_display_name text,
  schedule_kind text,
  schedule_status text,
  scheduled_for timestamptz,
  clinic_timezone text,
  due_at timestamptz,
  is_overdue boolean,
  reason text,
  revision integer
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
      s.id,
      s.procedure_record_id,
      s.checkpoint_config_id,
      c.checkpoint_code,
      c.display_name,
      s.schedule_kind,
      s.schedule_status,
      s.scheduled_for,
      s.clinic_timezone,
      s.due_at,
      (s.schedule_status in ('scheduled', 'rescheduled') and s.due_at < clock_timestamp()),
      s.reason,
      s.revision
    from public.followup_visit_schedule s
    left join public.followup_checkpoint_config c on c.id = s.checkpoint_config_id
    where s.clinic_id = v_context.clinic_id
      and s.patient_id = p_patient_id
    order by s.scheduled_for asc, s.created_at asc;
end;
$$;

revoke all on function graftvision_private.get_followup_schedule(uuid, uuid, uuid)
  from public, anon, authenticated;
