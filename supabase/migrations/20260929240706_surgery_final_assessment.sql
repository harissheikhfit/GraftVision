-- ============================================================================
-- Task: SURGERY-002 — Surgery-day final capture/regions/measurements/
--         hairline/allocation workflow with explicit comparison/deviation
-- Created UTC: 20260929240706
--
-- graftvision:dangerous-sql-reason Controlled final-assessment mutations: doctor-only security-definer functions record the surgery-day final workflow (shaved protocol, calibration, final capture sources, regions, measurements, hairline, allocation) and explicit deviations against the preliminary plan; RLS is forced on the assessment and idempotency ledgers and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=SURGERY-002
-- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
-- Ordering: runs after 20260929240705_procedure_review_snapshot.sql; carries the full
-- audit-action validator forward (procedure.* actions included).
--
-- Depends on SURGERY-001 (surgery-day episode lifecycle), SCAN/MEDIA (final
-- capture sources are scan_capture_asset rows from a surgery-day capture),
-- APPROVAL-002 (exact approved plan link pinned at episode creation).
--
-- Surgery-day final assessment:
--   * One doctor-only final assessment per episode; the episode must be
--     in_progress. The original consultation and the approved preliminary
--     plan are never mutated here — comparison is recorded as explicit
--     deviations, not overwrites.
--   * Shaved protocol is attested (shaved_at mandatory); calibration is a
--     validated jsonb object whose required fields are versioned under the
--     `surgery-final-assessment-v1` clinical rule (fail closed when
--     unregistered — deliberately NOT seeded; the platform owner registers
--     it post-deploy).
--   * Manual path: the doctor records final regions/measurements/hairline/
--     allocation explicitly. AI-assisted content stays provisional until the
--     doctor records it here.
--   * Changes are explicit: every domain listed in the rule's
--     `required_deviation_domains` needs an explicit deviation record (a
--     "no change" confirmation or a changed value with a mandatory 1-1000
--     char reason) before the assessment can be submitted.
--   * Submission requires the rule's `mandatory_capture_angles` to be
--     covered by final capture sources and a mandatory reason; submission
--     is doctor-only, audited, idempotent, and revision guarded.
-- Clinical safety:
--   * All writes are gated by the versioned `surgery-final-assessment-v1`
--     clinical rule; missing/invalid rule payloads fail closed. Mandatory
--     reasons for assessment submission and every deviation. Full audit
--     trail on every mutation.
-- Corrective plan: forward-fix through an additive migration; final assessment and audit history preserved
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
    'surgery.final_measurement_recorded', 'surgery.final_region_recorded'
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
    'surgery_episode', 'surgery_final_assessment',
    'system', 'system_setting', 'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;


-- ---------------------------------------------------------------------------
-- Surgery-day final assessment: the doctor's manual final workflow for one
-- episode. Shaved protocol attestation and calibration are recorded at
-- creation; final values are recorded explicitly (manual path — AI outputs
-- stay provisional until a doctor records them here).
-- ---------------------------------------------------------------------------

create table public.surgery_final_assessment (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  episode_id uuid not null references public.surgery_episode(id),
  assessment_state text not null default 'draft'
    check (assessment_state in ('draft', 'submitted')),
  shaved_at timestamptz not null,
  calibration jsonb not null
    check (jsonb_typeof(calibration) = 'object'),
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  constraint surgery_final_assessment_one_per_episode unique (episode_id)
);

alter table public.surgery_final_assessment enable row level security;
alter table public.surgery_final_assessment force row level security;
revoke all on public.surgery_final_assessment from public, anon, authenticated;
create trigger surgery_final_assessment_controlled
  before insert or update or delete on public.surgery_final_assessment
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

comment on column public.surgery_final_assessment.calibration is
  'SURGERY-002: surgery-day calibration reference (e.g. reference_type, pixels_per_mm). Required fields are versioned under surgery-final-assessment-v1.';
comment on column public.surgery_final_assessment.shaved_at is
  'SURGERY-002: shaved-protocol attestation timestamp; the doctor confirms the shave happened before final capture.';

create table public.surgery_final_capture (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid not null references public.surgery_final_assessment(id),
  capture_asset_id uuid not null references public.scan_capture_asset(id),
  capture_angle text not null,
  captured_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  constraint surgery_final_capture_one_asset_per_assessment unique (assessment_id, capture_asset_id)
);

alter table public.surgery_final_capture enable row level security;
alter table public.surgery_final_capture force row level security;
revoke all on public.surgery_final_capture from public, anon, authenticated;
create trigger surgery_final_capture_controlled
  before insert or update or delete on public.surgery_final_capture
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create table public.surgery_final_region (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid not null references public.surgery_final_assessment(id),
  region_code text not null check (region_code <> ''),
  geometry jsonb not null
    check (jsonb_typeof(geometry) = 'object'),
  area_mm2 numeric not null check (area_mm2 >= 0),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  constraint surgery_final_region_one_code_per_assessment unique (assessment_id, region_code)
);

alter table public.surgery_final_region enable row level security;
alter table public.surgery_final_region force row level security;
revoke all on public.surgery_final_region from public, anon, authenticated;
create trigger surgery_final_region_controlled
  before insert or update or delete on public.surgery_final_region
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create table public.surgery_final_measurement (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid not null references public.surgery_final_assessment(id),
  measurement_type text not null check (measurement_type <> ''),
  value_numeric numeric not null,
  unit text not null check (unit <> ''),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  constraint surgery_final_measurement_one_type_per_assessment unique (assessment_id, measurement_type)
);

alter table public.surgery_final_measurement enable row level security;
alter table public.surgery_final_measurement force row level security;
revoke all on public.surgery_final_measurement from public, anon, authenticated;
create trigger surgery_final_measurement_controlled
  before insert or update or delete on public.surgery_final_measurement
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create table public.surgery_final_hairline (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid not null references public.surgery_final_assessment(id),
  design jsonb not null
    check (jsonb_typeof(design) = 'object'),
  midline_height_mm numeric check (midline_height_mm is null or midline_height_mm >= 0),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  constraint surgery_final_hairline_one_per_assessment unique (assessment_id)
);

alter table public.surgery_final_hairline enable row level security;
alter table public.surgery_final_hairline force row level security;
revoke all on public.surgery_final_hairline from public, anon, authenticated;
create trigger surgery_final_hairline_controlled
  before insert or update or delete on public.surgery_final_hairline
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create table public.surgery_final_allocation (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid not null references public.surgery_final_assessment(id),
  region_id uuid not null references public.surgery_final_region(id),
  grafts_final integer not null check (grafts_final >= 0),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  constraint surgery_final_allocation_one_region_per_assessment unique (assessment_id, region_id)
);

alter table public.surgery_final_allocation enable row level security;
alter table public.surgery_final_allocation force row level security;
revoke all on public.surgery_final_allocation from public, anon, authenticated;
create trigger surgery_final_allocation_controlled
  before insert or update or delete on public.surgery_final_allocation
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- Explicit comparison against the preliminary plan: every recorded change is
-- a first-class deviation row with a mandatory reason. Domains without a
-- change still need an explicit "no change" confirmation before submit.
create table public.surgery_plan_deviation (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid not null references public.surgery_final_assessment(id),
  domain text not null
    check (domain in ('regions', 'measurements', 'hairline', 'allocation')),
  field_path text not null check (field_path <> ''),
  preliminary_value jsonb,
  final_value jsonb,
  deviation_reason text not null
    check (deviation_reason <> '' and octet_length(convert_to(deviation_reason, 'UTF8')) <= 1000),
  created_by uuid not null references public.platform_user(id),
  created_at timestamptz not null default clock_timestamp()
);

alter table public.surgery_plan_deviation enable row level security;
alter table public.surgery_plan_deviation force row level security;
revoke all on public.surgery_plan_deviation from public, anon, authenticated;
create trigger surgery_plan_deviation_controlled
  before insert or update or delete on public.surgery_plan_deviation
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create table public.surgery_final_assessment_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  assessment_id uuid references public.surgery_final_assessment(id),
  request_family text not null check (request_family in (
    'create', 'record_capture', 'record_region', 'record_measurement',
    'record_hairline', 'record_allocation', 'record_deviation', 'submit'
  )),
  request_hash text not null,
  result_revision integer,
  result_deviation_id uuid references public.surgery_plan_deviation(id),
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.surgery_final_assessment_idempotency enable row level security;
alter table public.surgery_final_assessment_idempotency force row level security;
revoke all on public.surgery_final_assessment_idempotency from public, anon, authenticated;
create trigger surgery_final_assessment_idempotency_controlled
  before insert or update or delete on public.surgery_final_assessment_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- graftvision:dangerous-sql-reason Controlled final-assessment ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=SURGERY-002

-- ---------------------------------------------------------------------------
-- Surgery final-assessment permissions: SURGERY-PERM-003 (write),
-- SURGERY-PERM-004 (read).
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('SURGERY-PERM-003'),
  ('SURGERY-PERM-004')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'SURGERY-PERM-003'),
  ('DOCTOR', 'SURGERY-PERM-004')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Versioned clinical rule gating the final assessment workflow (APPROVAL-004
-- registry). The `surgery-final-assessment-v1` rule is deliberately NOT
-- seeded: the platform owner registers it post-deploy, and every final
-- assessment write fails closed without an effective rule. The rule payload
-- versions the shaved-protocol attestation, calibration schema, mandatory
-- capture angles, and the domains that require explicit deviation records —
-- so the workflow policy itself is versioned rather than hard-coded.
-- ---------------------------------------------------------------------------

create function graftvision_private.surgery_final_assessment_rule()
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
  where rule_key = 'surgery-final-assessment-v1'
    and effective_to is null
  order by version desc
  limit 1;

  return v_payload;
end;
$$;

revoke all on function graftvision_private.surgery_final_assessment_rule()
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Shared fail-closed rule gate: every final-assessment write requires an
-- effective `surgery-final-assessment-v1` rule whose workflow policy arrays
-- are present and non-empty.
-- ---------------------------------------------------------------------------

create function graftvision_private.assert_surgery_final_assessment_rule()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rule jsonb;
begin
  v_rule := graftvision_private.surgery_final_assessment_rule();
  if v_rule is null
     or coalesce(jsonb_typeof(v_rule -> 'calibration_fields'), '') <> 'array'
     or coalesce(jsonb_array_length(v_rule -> 'calibration_fields'), 0) = 0
     or coalesce(jsonb_typeof(v_rule -> 'mandatory_capture_angles'), '') <> 'array'
     or coalesce(jsonb_array_length(v_rule -> 'mandatory_capture_angles'), 0) = 0
     or coalesce(jsonb_typeof(v_rule -> 'required_deviation_domains'), '') <> 'array'
     or coalesce(jsonb_array_length(v_rule -> 'required_deviation_domains'), 0) = 0 then
    raise exception using errcode = '22023', message = 'SURGERY_FINAL_RULE_UNAVAILABLE';
  end if;
  return v_rule;
end;
$$;

revoke all on function graftvision_private.assert_surgery_final_assessment_rule()
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Doctor-only final assessment creation: episode must be in_progress, the
-- shaved protocol is attested, and calibration satisfies the versioned rule.
-- ---------------------------------------------------------------------------

create function graftvision_private.create_surgery_final_assessment(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_episode_id uuid,
  p_shaved_at timestamptz,
  p_calibration jsonb,
  p_idempotency_key uuid
)
returns table (assessment_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_episode public.surgery_episode%rowtype;
  v_rule jsonb;
  v_calibration_field text;
  v_actor uuid;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_assessment_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_shaved_at is null then
    raise exception using errcode = '22023', message = 'SURGERY_SHAVED_PROTOCOL_REQUIRED';
  end if;
  if p_calibration is null or jsonb_typeof(p_calibration) <> 'object' then
    raise exception using errcode = '22023', message = 'SURGERY_CALIBRATION_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_episode from public.surgery_episode where id = p_episode_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_EPISODE_NOT_FOUND';
  end if;
  if v_episode.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_episode.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if v_episode.episode_state <> 'in_progress' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_EPISODE_STATE_INVALID';
  end if;

  v_rule := graftvision_private.assert_surgery_final_assessment_rule();

  -- The calibration object must carry every field the versioned rule
  -- requires (clinical protocol decides the schema via DOC-009; the rule
  -- versions it).
  for v_calibration_field in
    select jsonb_array_elements_text(v_rule -> 'calibration_fields')
  loop
    if not (p_calibration ? v_calibration_field) then
      raise exception using errcode = '22023', message = 'SURGERY_CALIBRATION_INVALID';
    end if;
  end loop;

  v_request_hash := encode(
    extensions.digest(
      'create_final_assessment|' || p_episode_id::text || '|' ||
      p_shaved_at::text || '|' || p_calibration::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.assessment_id, v_existing.result_revision, false;
    return;
  end if;

  -- Satisfies the controlled-mutation triggers on the final-assessment and
  -- idempotency ledgers for the writes below.
  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- One assessment per episode: a different idempotency key cannot open a
  -- second one.
  if exists (select 1 from public.surgery_final_assessment where episode_id = p_episode_id) then
    raise exception using errcode = '23000', message = 'SURGERY_FINAL_ASSESSMENT_EXISTS';
  end if;

  -- graftvision:dangerous-sql-reason Controlled final-assessment creation: one draft per episode, shaved attestation + rule-versioned calibration, doctor-only, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  insert into public.surgery_final_assessment (
    clinic_id, patient_id, consultation_id, episode_id,
    assessment_state, shaved_at, calibration, revision, created_by, updated_by
  ) values (
    v_context.clinic_id, v_episode.patient_id, v_episode.consultation_id, p_episode_id,
    'draft', p_shaved_at, p_calibration, 1, v_actor, v_actor
  )
  returning id into v_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_assessment_id, 'create', v_request_hash,
    1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_assessment_created',
    'surgery_final_assessment', v_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'episode_id', p_episode_id,
      'shaved_at', p_shaved_at,
      'calibration_fields', v_rule -> 'calibration_fields',
      'revision', 1
    )
  );

  return query select v_assessment_id, 1, true;
end;
$$;

revoke all on function graftvision_private.create_surgery_final_assessment(uuid, uuid, uuid, timestamptz, jsonb, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Revision-guarded write helper: locks the assessment row, enforces draft
-- state and the versioned rule, and bumps the revision. All record_*
-- functions share this pattern (manual path; concurrency-safe).
-- ---------------------------------------------------------------------------

-- Records a final capture source (a surgery-day scan_capture_asset) against
-- a draft assessment.
create function graftvision_private.record_surgery_final_capture(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid,
  p_capture_asset_id uuid,
  p_capture_angle text,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_asset public.scan_capture_asset%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_revision integer;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  if p_capture_angle is null or btrim(p_capture_angle) = '' then
    raise exception using errcode = '22023', message = 'SURGERY_CAPTURE_ANGLE_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  perform graftvision_private.assert_surgery_final_assessment_rule();

  select * into v_asset from public.scan_capture_asset where id = p_capture_asset_id;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_CAPTURE_ASSET_NOT_FOUND';
  end if;
  if v_asset.clinic_id <> v_context.clinic_id or v_asset.patient_id <> v_assessment.patient_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'record_capture|' || p_assessment_id::text || '|' || p_capture_asset_id::text || '|' || p_capture_angle,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_assessment.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;
  if v_assessment.assessment_state <> 'draft' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT';
  end if;

  v_revision := v_assessment.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled final-capture record: doctor-only manual capture source, revision-guarded, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  insert into public.surgery_final_capture (
    clinic_id, assessment_id, capture_asset_id, capture_angle, created_by
  ) values (
    v_context.clinic_id, p_assessment_id, p_capture_asset_id, p_capture_angle, v_actor
  )
  on conflict (assessment_id, capture_asset_id) do nothing;

  update public.surgery_final_assessment
     set revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_assessment_id, 'record_capture', v_request_hash,
    v_revision, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_capture_recorded',
    'surgery_final_assessment', p_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'capture_asset_id', p_capture_asset_id,
      'capture_angle', p_capture_angle,
      'revision', v_revision
    )
  );

  return query select v_revision, true;
end;
$$;

revoke all on function graftvision_private.record_surgery_final_capture(uuid, uuid, uuid, uuid, text, integer, uuid)
  from public, anon, authenticated;

-- Records (inserts or updates) a final region marking. Manual path: the
-- doctor re-marks regions on the shaved scalp.
create function graftvision_private.record_surgery_final_region(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid,
  p_region_code text,
  p_geometry jsonb,
  p_area_mm2 numeric,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_revision integer;
  v_inserted boolean := false;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  if p_region_code is null or btrim(p_region_code) = '' then
    raise exception using errcode = '22023', message = 'SURGERY_REGION_CODE_INVALID';
  end if;
  if p_geometry is null or jsonb_typeof(p_geometry) <> 'object' then
    raise exception using errcode = '22023', message = 'SURGERY_REGION_GEOMETRY_INVALID';
  end if;
  if p_area_mm2 is null or p_area_mm2 < 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REGION_AREA_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  perform graftvision_private.assert_surgery_final_assessment_rule();

  v_request_hash := encode(
    extensions.digest(
      'record_region|' || p_assessment_id::text || '|' || p_region_code || '|' ||
      p_geometry::text || '|' || p_area_mm2::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_assessment.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;
  if v_assessment.assessment_state <> 'draft' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT';
  end if;

  v_revision := v_assessment.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled final-region upsert: doctor-only manual region marking, revision-guarded, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  insert into public.surgery_final_region (
    clinic_id, assessment_id, region_code, geometry, area_mm2, created_by
  ) values (
    v_context.clinic_id, p_assessment_id, p_region_code, p_geometry, p_area_mm2, v_actor
  )
  on conflict (assessment_id, region_code) do update
    set geometry = excluded.geometry,
        area_mm2 = excluded.area_mm2,
        updated_at = clock_timestamp()
  returning (xmax = 0) into v_inserted;

  update public.surgery_final_assessment
     set revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_assessment_id, 'record_region', v_request_hash,
    v_revision, v_inserted, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_region_recorded',
    'surgery_final_assessment', p_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'region_code', p_region_code,
      'area_mm2', p_area_mm2,
      'revision', v_revision,
      'is_new', v_inserted
    )
  );

  return query select v_revision, v_inserted;
end;
$$;

revoke all on function graftvision_private.record_surgery_final_region(uuid, uuid, uuid, text, jsonb, numeric, integer, uuid)
  from public, anon, authenticated;

-- Records (inserts or updates) a final measurement.
create function graftvision_private.record_surgery_final_measurement(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid,
  p_measurement_type text,
  p_value_numeric numeric,
  p_unit text,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_revision integer;
  v_inserted boolean := false;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  if p_measurement_type is null or btrim(p_measurement_type) = '' then
    raise exception using errcode = '22023', message = 'SURGERY_MEASUREMENT_TYPE_INVALID';
  end if;
  if p_value_numeric is null then
    raise exception using errcode = '22023', message = 'SURGERY_MEASUREMENT_VALUE_INVALID';
  end if;
  if p_unit is null or btrim(p_unit) = '' then
    raise exception using errcode = '22023', message = 'SURGERY_MEASUREMENT_UNIT_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  perform graftvision_private.assert_surgery_final_assessment_rule();

  v_request_hash := encode(
    extensions.digest(
      'record_measurement|' || p_assessment_id::text || '|' || p_measurement_type || '|' ||
      p_value_numeric::text || '|' || p_unit,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_assessment.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;
  if v_assessment.assessment_state <> 'draft' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT';
  end if;

  v_revision := v_assessment.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled final-measurement upsert: doctor-only manual measurement, revision-guarded, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  insert into public.surgery_final_measurement (
    clinic_id, assessment_id, measurement_type, value_numeric, unit, created_by
  ) values (
    v_context.clinic_id, p_assessment_id, p_measurement_type, p_value_numeric, p_unit, v_actor
  )
  on conflict (assessment_id, measurement_type) do update
    set value_numeric = excluded.value_numeric,
        unit = excluded.unit,
        updated_at = clock_timestamp()
  returning (xmax = 0) into v_inserted;

  update public.surgery_final_assessment
     set revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_assessment_id, 'record_measurement', v_request_hash,
    v_revision, v_inserted, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_measurement_recorded',
    'surgery_final_assessment', p_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'measurement_type', p_measurement_type,
      'value_numeric', p_value_numeric,
      'unit', p_unit,
      'revision', v_revision,
      'is_new', v_inserted
    )
  );

  return query select v_revision, v_inserted;
end;
$$;

revoke all on function graftvision_private.record_surgery_final_measurement(uuid, uuid, uuid, text, numeric, text, integer, uuid)
  from public, anon, authenticated;

-- Records the final hairline design (one per assessment).
create function graftvision_private.record_surgery_final_hairline(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid,
  p_design jsonb,
  p_midline_height_mm numeric,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_revision integer;
  v_inserted boolean := false;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  if p_design is null or jsonb_typeof(p_design) <> 'object' then
    raise exception using errcode = '22023', message = 'SURGERY_HAIRLINE_DESIGN_INVALID';
  end if;
  if p_midline_height_mm is not null and p_midline_height_mm < 0 then
    raise exception using errcode = '22023', message = 'SURGERY_HAIRLINE_HEIGHT_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  perform graftvision_private.assert_surgery_final_assessment_rule();

  v_request_hash := encode(
    extensions.digest(
      'record_hairline|' || p_assessment_id::text || '|' ||
      p_design::text || '|' || coalesce(p_midline_height_mm::text, ''),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_assessment.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;
  if v_assessment.assessment_state <> 'draft' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT';
  end if;

  v_revision := v_assessment.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled final-hairline upsert: doctor-only manual hairline design, revision-guarded, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  insert into public.surgery_final_hairline (
    clinic_id, assessment_id, design, midline_height_mm, created_by
  ) values (
    v_context.clinic_id, p_assessment_id, p_design, p_midline_height_mm, v_actor
  )
  on conflict (assessment_id) do update
    set design = excluded.design,
        midline_height_mm = excluded.midline_height_mm,
        updated_at = clock_timestamp()
  returning (xmax = 0) into v_inserted;

  update public.surgery_final_assessment
     set revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_assessment_id, 'record_hairline', v_request_hash,
    v_revision, v_inserted, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_hairline_recorded',
    'surgery_final_assessment', p_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'midline_height_mm', p_midline_height_mm,
      'revision', v_revision,
      'is_new', v_inserted
    )
  );

  return query select v_revision, v_inserted;
end;
$$;

revoke all on function graftvision_private.record_surgery_final_hairline(uuid, uuid, uuid, jsonb, numeric, integer, uuid)
  from public, anon, authenticated;

-- Records the final graft allocation for one final region.
create function graftvision_private.record_surgery_final_allocation(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid,
  p_region_code text,
  p_grafts_final integer,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_region public.surgery_final_region%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_revision integer;
  v_inserted boolean := false;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  if p_region_code is null or btrim(p_region_code) = '' then
    raise exception using errcode = '22023', message = 'SURGERY_REGION_CODE_INVALID';
  end if;
  if p_grafts_final is null or p_grafts_final < 0 then
    raise exception using errcode = '22023', message = 'SURGERY_ALLOCATION_GRAFTS_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  perform graftvision_private.assert_surgery_final_assessment_rule();

  select * into v_region
    from public.surgery_final_region
    where assessment_id = p_assessment_id and region_code = p_region_code;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_REGION_UNKNOWN';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'record_allocation|' || p_assessment_id::text || '|' || p_region_code || '|' || p_grafts_final::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_assessment.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;
  if v_assessment.assessment_state <> 'draft' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT';
  end if;

  v_revision := v_assessment.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled final-allocation upsert: doctor-only manual graft allocation, revision-guarded, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  insert into public.surgery_final_allocation (
    clinic_id, assessment_id, region_id, grafts_final, created_by
  ) values (
    v_context.clinic_id, p_assessment_id, v_region.id, p_grafts_final, v_actor
  )
  on conflict (assessment_id, region_id) do update
    set grafts_final = excluded.grafts_final,
        updated_at = clock_timestamp()
  returning (xmax = 0) into v_inserted;

  update public.surgery_final_assessment
     set revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_assessment_id, 'record_allocation', v_request_hash,
    v_revision, v_inserted, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_allocation_recorded',
    'surgery_final_assessment', p_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'region_code', p_region_code,
      'grafts_final', p_grafts_final,
      'revision', v_revision,
      'is_new', v_inserted
    )
  );

  return query select v_revision, v_inserted;
end;
$$;

revoke all on function graftvision_private.record_surgery_final_allocation(uuid, uuid, uuid, text, integer, integer, uuid)
  from public, anon, authenticated;

-- Records an explicit deviation of the final workflow against the
-- preliminary plan. The reason is mandatory: silent changes are forbidden.
create function graftvision_private.record_surgery_plan_deviation(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid,
  p_domain text,
  p_field_path text,
  p_preliminary_value jsonb,
  p_final_value jsonb,
  p_reason text,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (deviation_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_actor uuid;
  v_reason text;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_revision integer;
  v_deviation_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  if p_domain not in ('regions', 'measurements', 'hairline', 'allocation') then
    raise exception using errcode = '22023', message = 'SURGERY_DEVIATION_DOMAIN_INVALID';
  end if;
  if p_field_path is null or btrim(p_field_path) = '' then
    raise exception using errcode = '22023', message = 'SURGERY_DEVIATION_FIELD_INVALID';
  end if;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or octet_length(convert_to(v_reason, 'UTF8')) > 1000 then
    raise exception using errcode = '22023', message = 'SURGERY_DEVIATION_REASON_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  perform graftvision_private.assert_surgery_final_assessment_rule();

  v_request_hash := encode(
    extensions.digest(
      'record_deviation|' || p_assessment_id::text || '|' || p_domain || '|' ||
      p_field_path || '|' || coalesce(p_preliminary_value::text, '') || '|' ||
      coalesce(p_final_value::text, '') || '|' || v_reason,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_deviation_id, v_existing.result_revision, false;
    return;
  end if;

  if v_assessment.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;
  if v_assessment.assessment_state <> 'draft' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT';
  end if;

  v_revision := v_assessment.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled deviation record: explicit change against the preliminary plan, mandatory reason, doctor-only, revision-guarded, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  insert into public.surgery_plan_deviation (
    clinic_id, assessment_id, domain, field_path,
    preliminary_value, final_value, deviation_reason, created_by
  ) values (
    v_context.clinic_id, p_assessment_id, p_domain, p_field_path,
    p_preliminary_value, p_final_value, v_reason, v_actor
  )
  returning id into v_deviation_id;

  update public.surgery_final_assessment
     set revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, result_deviation_id, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_assessment_id, 'record_deviation', v_request_hash,
    v_revision, v_deviation_id, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_deviation_recorded',
    'surgery_final_assessment', p_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'deviation_id', v_deviation_id,
      'domain', p_domain,
      'field_path', p_field_path,
      'revision', v_revision
    )
  );

  return query select v_deviation_id, v_revision, true;
end;
$$;

revoke all on function graftvision_private.record_surgery_plan_deviation(uuid, uuid, uuid, text, text, jsonb, jsonb, text, integer, uuid)
  from public, anon, authenticated;

-- Submits a draft final assessment. The assessment is complete only when
-- every mandatory capture angle is covered by final capture sources, all
-- clinical domains have final values, and every domain in the rule's
-- required_deviation_domains has an explicit deviation record — so nothing
-- differs from the preliminary plan silently. Submission requires a
-- mandatory reason (a lifecycle ending) and is doctor-only.
create function graftvision_private.submit_surgery_final_assessment(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid,
  p_expected_revision integer,
  p_reason text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
  v_rule jsonb;
  v_actor uuid;
  v_reason text;
  v_request_hash text;
  v_existing public.surgery_final_assessment_idempotency%rowtype;
  v_revision integer;
  v_missing_angle text;
  v_missing_domain text;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null or octet_length(convert_to(v_reason, 'UTF8')) > 1000 then
    raise exception using errcode = '22023', message = 'SURGERY_SUBMIT_REASON_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_assessment from public.surgery_final_assessment where id = p_assessment_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'SURGERY_FINAL_ASSESSMENT_NOT_FOUND';
  end if;
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  v_rule := graftvision_private.assert_surgery_final_assessment_rule();

  v_request_hash := encode(
    extensions.digest(
      'submit_final_assessment|' || p_assessment_id::text || '|' ||
      p_expected_revision::text || '|' || v_reason,
      'sha256'
    ),
    'hex'
  );

  -- Idempotent replay is checked BEFORE revision/state rejection: a retry of
  -- a successful submission carries the pre-advance revision and must return
  -- the stored result instead of a revision conflict.
  select * into v_existing
    from public.surgery_final_assessment_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_assessment.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;
  if v_assessment.assessment_state <> 'draft' then
    raise exception using errcode = '25001', message = 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT';
  end if;

  -- Completeness: every mandatory capture angle must be covered by a final
  -- capture source, and every clinical domain must have final values.
  select angle into v_missing_angle
    from jsonb_array_elements_text(v_rule -> 'mandatory_capture_angles') as angle
    where not exists (
      select 1 from public.surgery_final_capture c
      where c.assessment_id = p_assessment_id and c.capture_angle = angle
    )
    limit 1;
  if found then
    raise exception using errcode = '22023', message = 'SURGERY_FINAL_CAPTURE_INCOMPLETE';
  end if;

  if not exists (select 1 from public.surgery_final_region where assessment_id = p_assessment_id) then
    raise exception using errcode = '22023', message = 'SURGERY_FINAL_REGIONS_MISSING';
  end if;
  if not exists (select 1 from public.surgery_final_measurement where assessment_id = p_assessment_id) then
    raise exception using errcode = '22023', message = 'SURGERY_FINAL_MEASUREMENTS_MISSING';
  end if;
  if not exists (select 1 from public.surgery_final_hairline where assessment_id = p_assessment_id) then
    raise exception using errcode = '22023', message = 'SURGERY_FINAL_HAIRLINE_MISSING';
  end if;
  if not exists (select 1 from public.surgery_final_allocation where assessment_id = p_assessment_id) then
    raise exception using errcode = '22023', message = 'SURGERY_FINAL_ALLOCATION_MISSING';
  end if;

  -- Explicit comparison: every rule-required domain needs an explicit
  -- deviation record (a genuine change or a "no change" confirmation).
  select domain into v_missing_domain
    from jsonb_array_elements_text(v_rule -> 'required_deviation_domains') as domain
    where not exists (
      select 1 from public.surgery_plan_deviation d
      where d.assessment_id = p_assessment_id and d.domain = domain
    )
    limit 1;
  if found then
    raise exception using errcode = '22023', message = 'SURGERY_FINAL_DEVIATION_MISSING';
  end if;

  v_revision := v_assessment.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Controlled final-assessment submission: completeness + explicit deviations enforced, doctor-only, revision-guarded, idempotent.
  -- graftvision:dangerous-sql-approved task=SURGERY-002
  update public.surgery_final_assessment
     set assessment_state = 'submitted',
         revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_assessment_id;

  insert into public.surgery_final_assessment_idempotency (
    idempotency_key, clinic_id, assessment_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_assessment_id, 'submit', v_request_hash,
    v_revision, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; final assessment and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'user', 'surgery.final_assessment_submitted',
    'surgery_final_assessment', p_assessment_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'revision', v_revision,
      'reason', v_reason
    )
  );

  return query select v_revision, true;
end;
$$;

revoke all on function graftvision_private.submit_surgery_final_assessment(uuid, uuid, uuid, integer, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only final assessment view for the care team (SURGERY-PERM-004).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_surgery_final_assessment(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_assessment_id uuid
)
returns table (
  assessment_id uuid,
  episode_id uuid,
  assessment_state text,
  shaved_at timestamptz,
  calibration jsonb,
  capture_count bigint,
  region_count bigint,
  measurement_count bigint,
  hairline_present boolean,
  allocation_count bigint,
  deviation_count bigint,
  revision integer,
  created_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_assessment public.surgery_final_assessment%rowtype;
begin
  select * into strict v_assessment from public.surgery_final_assessment where id = p_assessment_id;
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  if v_assessment.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_assessment.consultation_id, 'SURGERY-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  return query select
    v_assessment.id, v_assessment.episode_id, v_assessment.assessment_state,
    v_assessment.shaved_at, v_assessment.calibration,
    (select count(*) from public.surgery_final_capture where assessment_id = v_assessment.id),
    (select count(*) from public.surgery_final_region where assessment_id = v_assessment.id),
    (select count(*) from public.surgery_final_measurement where assessment_id = v_assessment.id),
    exists (select 1 from public.surgery_final_hairline where assessment_id = v_assessment.id),
    (select count(*) from public.surgery_final_allocation where assessment_id = v_assessment.id),
    (select count(*) from public.surgery_plan_deviation where assessment_id = v_assessment.id),
    v_assessment.revision, v_assessment.created_at;
end;
$$;

revoke all on function graftvision_private.get_surgery_final_assessment(uuid, uuid, uuid)
  from public, anon, authenticated;
