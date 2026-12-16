-- REPORT-001: internal and patient-safe report/version domains.
--
-- A report is a doctor-authored clinical document for one
-- patient/consultation. It carries a disclosure class chosen once at
-- creation and never changeable afterwards:
--
--   internal     - clinic-only; may contain full clinical detail and is
--                  never shareable with the patient.
--   patient_safe - shareable with the patient; every source it references
--                  is a doctor-approved clinical record.
--
-- The disclosure class is immutable: the report functions never accept a
-- disclosure-class change, and a dedicated trigger
-- (report_disclosure_class_immutable) rejects any UPDATE that touches the
-- column. An internal report can NEVER become patient_safe.
--
-- Versioning: every report starts at version 1; versions are immutable
-- (report_version_immutable trigger rejects UPDATE/DELETE) and each new
-- version supersedes the previous one. A version carries a sources
-- snapshot: a pinned copy of the exact approved approval_request records
-- the version was built from (approval id, resource type, resource ids,
-- source revision, deciding doctor, decided_at, decision reason). Only
-- rows with approval_status = 'approved' in the same clinic (and the same
-- patient when the approval carries a patient_id) may appear in a
-- snapshot. Unapproved, foreign-clinic, foreign-patient, and unknown
-- approvals are rejected with explicit codes. Snapshots record approved
-- records only; no unapproved or system-generated content can enter the
-- domain (Dr Sheraz condition C1).
--
-- Status lifecycle (Dr Sheraz condition C4): draft -> approved -> superseded,
-- plus draft -> superseded (abandoned draft). Approval and supersession are
-- doctor-only with a mandatory non-empty reason recorded on the report
-- row; there is no autonomous system judgment. Approved reports are
-- frozen: new versions may only be appended while status = 'draft'.
--
-- Disclosure and status policy is versioned and centrally controlled (Dr
-- Sheraz condition C2) through the clinical-rule registry introduced by
-- APPROVAL-004: every controlled report function loads the effective
-- `report-disclosure-v1` rule payload and enforces its disclosure_classes,
-- status_transitions, and reason requirements. The functions fail closed
-- with REPORT_RULE_UNAVAILABLE when no effective rule version exists.
--
-- Rule registration note: `graftvision_private.register_clinical_rule`
-- requires a live platform-owner session and a materiality-shaped payload,
-- so the v1 rule cannot be seeded by this migration. A platform owner
-- registers it after deploy through the registry (for example via the
-- material-change boundary's registerClinicalRule) with a payload shaped
-- like:
--
--   {
--     "description": "Report disclosure and status policy v1 (REPORT-001).",
--     "resource_types": ["graft_plan_version", "measurement_version",
--                        "hairline_design_version"],
--     "material_fields": ["disclosure_class", "status"],
--     "disclosure_classes": ["internal", "patient_safe"],
--     "disclosure_class_immutable": true,
--     "status_transitions": {
--       "draft": ["approved", "superseded"],
--       "approved": ["superseded"],
--       "superseded": []
--     },
--     "approval_reason_required": true,
--     "supersede_reason_required": true,
--     "sources_require_approved": true
--   }
--
-- Later policy changes are new registry versions (register/retire), never
-- edits to applied migrations. Every state change writes audit_event rows
-- (report.created, report.version_created, report.approved,
-- report.superseded; Dr Sheraz condition C3).
--
-- Report numbers are tenant-scoped and human-readable (GV-RPT-000001 per
-- clinic) via clinic_report_counter, following the patient-number pattern.
-- This is the domain foundation REPORT-002 (builder) and REPORT-003 (PDF)
-- build on; there is no rendering or builder UI here.
--
-- Conditions from Dr Sheraz's signed clinical approval (2026-09-29):
--   (1) Sources snapshots pin only doctor-approved records; the domain
--       never creates, edits, or infers clinical content and keeps
--       unapproved content structurally out.
--   (2) Disclosure/status rules live in the versioned clinical-rule
--       registry; no clinic-specific logic is hardcoded.
--   (3) Every create/version/approve/supersede writes audit_event rows;
--       versions are immutable.
--   (4) Approval and supersession are doctor-only with mandatory reasons.
--   (5) Synthetic fixtures only; no clinical-validity claims.
--
-- Task: report-001
-- graftvision:dangerous-sql-approved task=REPORT-001
-- graftvision:dangerous-sql-reason Controlled report saves with verified
--   Doctor authority, immutable disclosure classes, approved-only source
--   snapshots, registry-driven status transitions, mandatory doctor
--   reasons, revision checks, idempotency, tenant-scoped report numbers,
--   and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Report versions are immutable; disclosure classes never change; a new
--   save appends a new version and status moves only forward.

create table public.report (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  report_number text not null check (report_number ~ '^GV-RPT-[0-9]{6}$'),
  title text not null check (title <> '' and length(title) <= 160),
  disclosure_class text not null check (disclosure_class in ('internal', 'patient_safe')),
  status text not null default 'draft' check (status in ('draft', 'approved', 'superseded')),
  current_version_id uuid,
  version_count integer not null default 0 check (version_count >= 0),
  approved_by_platform_user_id uuid references public.platform_user(id),
  approved_at timestamptz,
  approval_reason text,
  superseded_by_platform_user_id uuid references public.platform_user(id),
  superseded_at timestamptz,
  supersede_reason text,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  unique (clinic_id, report_number),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  constraint report_status_reason_check check (
    (status = 'draft' and approved_by_platform_user_id is null and approved_at is null
      and approval_reason is null and superseded_by_platform_user_id is null
      and superseded_at is null and supersede_reason is null)
    or (status = 'approved' and approval_reason is not null and approval_reason <> ''
      and length(approval_reason) <= 1000
      and superseded_by_platform_user_id is null and superseded_at is null
      and supersede_reason is null)
    or (status = 'superseded' and supersede_reason is not null and supersede_reason <> ''
      and length(supersede_reason) <= 1000)
  )
);

create table public.report_version (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  report_id uuid not null,
  consultation_id uuid not null references public.consultation(id),
  version_number integer not null check (version_number > 0),
  title text not null check (title <> '' and length(title) <= 160),
  summary text not null default '' check (length(summary) <= 4000),
  sources_snapshot jsonb not null
    check (jsonb_typeof(sources_snapshot) = 'array' and jsonb_array_length(sources_snapshot) > 0),
  supersedes_version_id uuid,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  unique (report_id, version_number),
  foreign key (clinic_id, report_id) references public.report(clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  foreign key (clinic_id, supersedes_version_id) references public.report_version(clinic_id, id)
);

create table public.report_idempotency (
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in ('create', 'version', 'approve', 'supersede')),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_report_id uuid not null,
  result_version_id uuid,
  result_version_number integer check (result_version_number is null or result_version_number > 0),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

create table public.clinic_report_counter (
  clinic_id uuid primary key references public.clinic(id),
  last_value integer not null default 0 check (last_value >= 0 and last_value <= 999999),
  updated_at timestamptz not null default clock_timestamp()
);

create index report_context_idx
  on public.report(clinic_id, patient_id, consultation_id);
create index report_version_context_idx
  on public.report_version(clinic_id, report_id, version_number desc);

alter table public.report enable row level security;
alter table public.report force row level security;
alter table public.report_version enable row level security;
alter table public.report_version force row level security;
alter table public.report_idempotency enable row level security;
alter table public.report_idempotency force row level security;
alter table public.clinic_report_counter enable row level security;
alter table public.clinic_report_counter force row level security;
revoke all on public.report, public.report_version, public.report_idempotency, public.clinic_report_counter
  from public, anon, authenticated;

create trigger report_controlled
  before insert or update or delete on public.report
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger report_version_controlled
  before insert or update or delete on public.report_version
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger report_idempotency_controlled
  before insert or update or delete on public.report_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger clinic_report_counter_controlled
  before insert or update or delete on public.clinic_report_counter
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- The disclosure class is chosen once at creation and can never change: an
-- internal report can never become patient_safe (or the reverse).
create function graftvision_private.enforce_report_disclosure_class_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.disclosure_class is distinct from old.disclosure_class then
    raise exception using errcode = '22023', message = 'REPORT_DISCLOSURE_CLASS_IMMUTABLE';
  end if;
  return new;
end;
$$;

revoke all on function graftvision_private.enforce_report_disclosure_class_immutable()
from public, anon, authenticated;

create trigger report_disclosure_class_immutable
  before update on public.report
  for each row execute function graftvision_private.enforce_report_disclosure_class_immutable();

-- Report versions are immutable history: no update or delete, ever.
create function graftvision_private.enforce_report_version_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '22023', message = 'REPORT_VERSION_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_version_immutable()
from public, anon, authenticated;

create trigger report_version_immutable
  before update or delete on public.report_version
  for each row execute function graftvision_private.enforce_report_version_immutable();

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + REPORT-001 entries).
-- Superset of the PRESENT-001 catalog plus report.created,
-- report.version_created, report.approved, report.superseded, report,
-- report_version. No existing function or table is otherwise modified.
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
    'doctor_private_note.sensitive_read', 'graft.plan_invalidated', 'graft.plan_version_created',
    'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.version_created', 'membership.create', 'membership.deactivate',
    'membership.reactivate', 'membership.read', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change',
    'planning.finalized', 'planning.invalidated', 'platform.admin',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create',
    'presentation.manifest_created', 'presentation.manifest_version_created',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed', 'reconstruction.job_created',
    'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created',
    'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created',
    'report.approved', 'report.created', 'report.superseded', 'report.version_created',
    'role.assign',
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
    'graft_plan', 'graft_plan_version', 'hairline_design', 'hairline_design_version',
    'invalidation_override', 'material_change_event', 'measurement', 'measurement_version',
    'model_annotation_package', 'patient', 'patient_privacy_acknowledgement', 'platform_user',
    'platform_user_role', 'preliminary_assessment', 'presentation_manifest',
    'presentation_manifest_version', 'reconstruction_artifact', 'reconstruction_input_manifest',
    'reconstruction_job', 'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'report', 'report_version', 'review_notification',
    'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- Verified same-clinic Doctor authority for the report domain.
create function graftvision_private.assert_report_doctor_authority(
  p_session_id uuid,
  p_clinic_id uuid
)
returns table (platform_user_id uuid, clinic_membership_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := graftvision_private.current_platform_user_id();
begin
  if v_actor_id is null then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  return query
  select u.id, m.id
  from public.application_session s
  join public.platform_user u on u.id = s.platform_user_id
  join public.clinic c on c.id = s.clinic_id
  join public.clinic_membership m
    on m.platform_user_id = u.id
    and m.clinic_id = s.clinic_id
  join public.clinic_membership_role cmr
    on cmr.clinic_membership_id = m.id
    and cmr.role_code = 'DOCTOR'
  join public.doctor_verification dv
    on dv.clinic_id = m.clinic_id
    and dv.platform_user_id = m.platform_user_id
  where s.id = p_session_id
    and s.platform_user_id = v_actor_id
    and s.authority_scope = 'clinic'
    and s.clinic_id = p_clinic_id
    and u.status = 'active'
    and c.status = 'active'
    and m.membership_status = 'active'
    and dv.status = 'verified'
    and dv.expires_at > clock_timestamp();

  if not found then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_report_doctor_authority(uuid, uuid)
from public, anon, authenticated;

-- Loads the effective `report-disclosure-v1` clinical-rule payload. Fails
-- closed: without a registered effective rule the report domain refuses
-- every write, so disclosure/status policy can never drift to an
-- uncontrolled default.
create function graftvision_private.report_disclosure_rule()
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
  where rule_key = 'report-disclosure-v1'
    and effective_to is null
  order by version desc
  limit 1;

  if v_payload is null then
    raise exception using errcode = '22023', message = 'REPORT_RULE_UNAVAILABLE';
  end if;
  return v_payload;
end;
$$;

revoke all on function graftvision_private.report_disclosure_rule()
from public, anon, authenticated;

-- Validates the caller-supplied sources list and returns the pinned
-- snapshot stored on the version. Each entry must be exactly
-- {"approval_id": "<uuid>"} and must resolve to an approval_request row
-- that is in the same clinic, matches the patient when the approval
-- carries one, and has approval_status = 'approved'. Anything else is
-- rejected: unapproved records can never become report sources, for either
-- disclosure class.
create function graftvision_private.validate_report_sources(
  p_clinic_id uuid,
  p_patient_id uuid,
  p_sources jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item jsonb;
  v_approval_id text;
  v_approval public.approval_request%rowtype;
  v_pinned jsonb := '[]'::jsonb;
begin
  if p_sources is null or jsonb_typeof(p_sources) <> 'array'
     or jsonb_array_length(p_sources) = 0 then
    raise exception using errcode = '22023', message = 'REPORT_SOURCES_INVALID';
  end if;

  for v_item in select jsonb_array_elements(p_sources) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception using errcode = '22023', message = 'REPORT_SOURCES_INVALID';
    end if;
    if not (v_item ?& array['approval_id']) then
      raise exception using errcode = '22023', message = 'REPORT_SOURCES_INVALID';
    end if;
    if (select count(*) from jsonb_object_keys(v_item)) <> 1 then
      raise exception using errcode = '22023', message = 'REPORT_SOURCES_INVALID';
    end if;

    v_approval_id := v_item ->> 'approval_id';
    begin
      perform v_approval_id::uuid;
    exception when others then
      raise exception using errcode = '22023', message = 'REPORT_SOURCES_INVALID';
    end;

    select * into v_approval
    from public.approval_request
    where id = v_approval_id::uuid
    for update;
    if not found then
      raise exception using errcode = '02000', message = 'REPORT_SOURCE_UNKNOWN';
    end if;
    if v_approval.clinic_id <> p_clinic_id then
      raise exception using errcode = '42501', message = 'REPORT_SOURCE_FOREIGN';
    end if;
    if v_approval.patient_id is not null and v_approval.patient_id <> p_patient_id then
      raise exception using errcode = '42501', message = 'REPORT_SOURCE_FOREIGN';
    end if;
    if v_approval.approval_status <> 'approved' then
      raise exception using errcode = '22023', message = 'REPORT_SOURCE_UNAPPROVED';
    end if;

    v_pinned := v_pinned || jsonb_build_object(
      'approval_id', v_approval.id,
      'resource_type', v_approval.resource_type,
      'resource_root_id', v_approval.resource_root_id,
      'resource_id', v_approval.resource_id,
      'source_revision', v_approval.source_revision,
      'decided_by_platform_user_id', v_approval.decided_by_platform_user_id,
      'decided_at', v_approval.decided_at,
      'decision_reason', v_approval.decision_reason
    );
  end loop;

  return v_pinned;
end;
$$;

revoke all on function graftvision_private.validate_report_sources(uuid, uuid, jsonb)
from public, anon, authenticated;

-- Controlled create: doctor-authored report root (status 'draft') plus
-- immutable version 1 with its pinned sources snapshot. The disclosure
-- class is validated against the effective clinical rule and is never
-- changeable afterwards.
create function graftvision_private.create_report(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_title text,
  p_disclosure_class text,
  p_sources jsonb,
  p_idempotency_key uuid
) returns table (report_id uuid, version_id uuid, version_number integer, report_number text, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_rule jsonb;
  v_consultation public.consultation%rowtype;
  v_pinned jsonb;
  v_hash text;
  v_existing public.report_idempotency%rowtype;
  v_sequence integer;
  v_report_number text;
  v_report public.report%rowtype;
  v_version_id uuid;
begin
  select * into strict v_consultation
  from public.consultation
  where id = p_consultation_id;

  select platform_user_id into strict v_context
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_consultation.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  v_rule := graftvision_private.report_disclosure_rule();

  if p_title is null or p_title = '' or length(p_title) > 160 then
    raise exception using errcode = '22023', message = 'REPORT_TITLE_INVALID';
  end if;

  if p_disclosure_class is null or not (v_rule -> 'disclosure_classes' ? p_disclosure_class) then
    raise exception using errcode = '22023', message = 'REPORT_DISCLOSURE_CLASS_INVALID';
  end if;

  v_pinned := graftvision_private.validate_report_sources(
    v_consultation.clinic_id, v_consultation.patient_id, p_sources);

  v_hash := encode(extensions.digest(concat_ws(':',
    p_consultation_id::text, p_title, p_disclosure_class, p_sources::text), 'sha256'), 'hex');

  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_consultation.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'create'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'REPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select r.id, r.current_version_id, r.version_count, r.report_number, false
      from public.report r
      where r.id = v_existing.result_report_id;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  insert into public.clinic_report_counter (clinic_id, last_value)
  values (v_consultation.clinic_id, 0) on conflict (clinic_id) do nothing;
  update public.clinic_report_counter
  set last_value = last_value + 1, updated_at = clock_timestamp()
  where clinic_id = v_consultation.clinic_id and last_value < 999999
  returning last_value into v_sequence;
  if v_sequence is null then
    raise exception using errcode = '22003', message = 'REPORT_NUMBER_EXHAUSTED';
  end if;
  v_report_number := 'GV-RPT-' || lpad(v_sequence::text, 6, '0');

  insert into public.report (
    clinic_id, patient_id, consultation_id, report_number, title,
    disclosure_class, status, version_count, created_by, updated_by
  )
  values (
    v_consultation.clinic_id, v_consultation.patient_id, p_consultation_id,
    v_report_number, p_title, p_disclosure_class, 'draft', 1,
    v_context.platform_user_id, v_context.platform_user_id
  )
  returning * into v_report;

  insert into public.report_version (
    clinic_id, report_id, consultation_id, version_number, title,
    sources_snapshot, created_by
  )
  values (
    v_consultation.clinic_id, v_report.id, p_consultation_id, 1,
    p_title, v_pinned, v_context.platform_user_id
  )
  returning id into v_version_id;

  update public.report
  set current_version_id = v_version_id, updated_at = clock_timestamp(),
      updated_by = v_context.platform_user_id
  where id = v_report.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_consultation.clinic_id, v_context.platform_user_id, 'user',
    'report.created', 'report', v_report.id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'consultation_id', p_consultation_id,
      'report_number', v_report_number,
      'disclosure_class', p_disclosure_class,
      'version_number', 1,
      'source_count', jsonb_array_length(v_pinned),
      'sources_require_approved', true
    )
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_consultation.clinic_id, v_context.platform_user_id, 'user',
    'report.version_created', 'report_version', v_version_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'report_id', v_report.id,
      'report_number', v_report_number,
      'consultation_id', p_consultation_id,
      'version_number', 1,
      'source_count', jsonb_array_length(v_pinned),
      'sources_require_approved', true
    )
  );

  insert into public.report_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number
  )
  values (
    v_consultation.clinic_id, v_context.platform_user_id, 'create', p_idempotency_key,
    v_hash, v_report.id, v_version_id, 1
  );

  return query select v_report.id, v_version_id, 1, v_report_number, true;
end;
$$;

revoke all on function graftvision_private.create_report(uuid, uuid, uuid, text, text, jsonb, uuid)
from public, anon, authenticated;

-- Controlled version save: appends a new immutable version while the
-- report is still a draft. Approved or superseded reports are frozen;
-- corrections start from a new report after supersession.
create function graftvision_private.save_report_version(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_id uuid,
  p_title text,
  p_sources jsonb,
  p_expected_version integer,
  p_idempotency_key uuid
) returns table (report_id uuid, version_id uuid, version_number integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_rule jsonb;
  v_report public.report%rowtype;
  v_pinned jsonb;
  v_hash text;
  v_existing public.report_idempotency%rowtype;
  v_version_number integer;
  v_version_id uuid;
begin
  select * into strict v_report
  from public.report
  where id = p_report_id
  for update;

  select platform_user_id into strict v_context
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_report.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  v_rule := graftvision_private.report_disclosure_rule();

  if v_report.status <> 'draft' then
    raise exception using errcode = '22023', message = 'REPORT_NOT_DRAFT';
  end if;

  if p_expected_version is null or p_expected_version <> v_report.version_count then
    raise exception using errcode = '40001', message = 'REPORT_REVISION_CONFLICT';
  end if;

  if p_title is null or p_title = '' or length(p_title) > 160 then
    raise exception using errcode = '22023', message = 'REPORT_TITLE_INVALID';
  end if;

  v_pinned := graftvision_private.validate_report_sources(
    v_report.clinic_id, v_report.patient_id, p_sources);

  v_hash := encode(extensions.digest(concat_ws(':',
    p_report_id::text, p_title, p_sources::text, p_expected_version::text), 'sha256'), 'hex');

  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_report.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'version'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'REPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_report.id, v_existing.result_version_id, v_existing.result_version_number, false;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  v_version_number := v_report.version_count + 1;

  insert into public.report_version (
    clinic_id, report_id, consultation_id, version_number, title,
    sources_snapshot, supersedes_version_id, created_by
  )
  values (
    v_report.clinic_id, v_report.id, v_report.consultation_id, v_version_number,
    p_title, v_pinned, v_report.current_version_id, v_context.platform_user_id
  )
  returning id into v_version_id;

  update public.report
  set current_version_id = v_version_id, version_count = v_version_number,
      updated_at = clock_timestamp(), updated_by = v_context.platform_user_id
  where id = v_report.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.version_created', 'report_version', v_version_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'report_id', v_report.id,
      'report_number', v_report.report_number,
      'consultation_id', v_report.consultation_id,
      'version_number', v_version_number,
      'source_count', jsonb_array_length(v_pinned),
      'sources_require_approved', true
    )
  );

  insert into public.report_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number
  )
  values (
    v_report.clinic_id, v_context.platform_user_id, 'version', p_idempotency_key,
    v_hash, v_report.id, v_version_id, v_version_number
  );

  return query select v_report.id, v_version_id, v_version_number, true;
end;
$$;

revoke all on function graftvision_private.save_report_version(uuid, uuid, uuid, text, jsonb, integer, uuid)
from public, anon, authenticated;

-- Controlled approval: doctor-only, mandatory reason, only along a
-- transition allowed by the effective clinical rule. No autonomous system
-- judgment: the reason records the doctor's clinical decision.
create function graftvision_private.approve_report(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_id uuid,
  p_reason text,
  p_idempotency_key uuid
) returns table (report_id uuid, status text, version_number integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_rule jsonb;
  v_report public.report%rowtype;
  v_hash text;
  v_existing public.report_idempotency%rowtype;
begin
  select * into strict v_report
  from public.report
  where id = p_report_id
  for update;

  select platform_user_id into strict v_context
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_report.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  v_rule := graftvision_private.report_disclosure_rule();

  if not (v_rule -> 'status_transitions' -> v_report.status ? 'approved') then
    raise exception using errcode = '22023', message = 'REPORT_STATUS_TRANSITION_INVALID';
  end if;

  if p_reason is null or btrim(p_reason) = '' or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'REPORT_REASON_REQUIRED';
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_report_id::text, 'approve', p_reason), 'sha256'), 'hex');

  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_report.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'approve'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'REPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select r.id, r.status, r.version_count
      from public.report r
      where r.id = v_existing.result_report_id;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  update public.report
  set status = 'approved',
      approved_by_platform_user_id = v_context.platform_user_id,
      approved_at = clock_timestamp(),
      approval_reason = p_reason,
      updated_at = clock_timestamp(),
      updated_by = v_context.platform_user_id
  where id = v_report.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.approved', 'report', v_report.id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'report_number', v_report.report_number,
      'disclosure_class', v_report.disclosure_class,
      'version_number', v_report.version_count,
      'decision_recorded', true
    )
  );

  insert into public.report_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number
  )
  values (
    v_report.clinic_id, v_context.platform_user_id, 'approve', p_idempotency_key,
    v_hash, v_report.id, v_report.current_version_id, v_report.version_count
  );

  return query select v_report.id, 'approved'::text, v_report.version_count;
end;
$$;

revoke all on function graftvision_private.approve_report(uuid, uuid, uuid, text, uuid)
from public, anon, authenticated;

-- Controlled supersession: doctor-only, mandatory reason, only along a
-- transition allowed by the effective clinical rule. Superseded reports
-- keep their immutable version history; the disclosure class still cannot
-- change.
create function graftvision_private.supersede_report(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_id uuid,
  p_reason text,
  p_idempotency_key uuid
) returns table (report_id uuid, status text, version_number integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_rule jsonb;
  v_report public.report%rowtype;
  v_hash text;
  v_existing public.report_idempotency%rowtype;
begin
  select * into strict v_report
  from public.report
  where id = p_report_id
  for update;

  select platform_user_id into strict v_context
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_report.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  v_rule := graftvision_private.report_disclosure_rule();

  if not (v_rule -> 'status_transitions' -> v_report.status ? 'superseded') then
    raise exception using errcode = '22023', message = 'REPORT_STATUS_TRANSITION_INVALID';
  end if;

  if p_reason is null or btrim(p_reason) = '' or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'REPORT_REASON_REQUIRED';
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_report_id::text, 'supersede', p_reason), 'sha256'), 'hex');

  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_report.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'supersede'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'REPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select r.id, r.status, r.version_count
      from public.report r
      where r.id = v_existing.result_report_id;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  update public.report
  set status = 'superseded',
      superseded_by_platform_user_id = v_context.platform_user_id,
      superseded_at = clock_timestamp(),
      supersede_reason = p_reason,
      updated_at = clock_timestamp(),
      updated_by = v_context.platform_user_id
  where id = v_report.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.superseded', 'report', v_report.id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'report_number', v_report.report_number,
      'disclosure_class', v_report.disclosure_class,
      'version_number', v_report.version_count,
      'decision_recorded', true
    )
  );

  insert into public.report_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number
  )
  values (
    v_report.clinic_id, v_context.platform_user_id, 'supersede', p_idempotency_key,
    v_hash, v_report.id, v_report.current_version_id, v_report.version_count
  );

  return query select v_report.id, 'superseded'::text, v_report.version_count;
end;
$$;

revoke all on function graftvision_private.supersede_report(uuid, uuid, uuid, text, uuid)
from public, anon, authenticated;
