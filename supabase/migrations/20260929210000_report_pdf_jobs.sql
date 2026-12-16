-- REPORT-003: PDF render job ledger, watermark, and failure recovery.
--
-- A PDF is rendered only from a doctor-approved report version. The render
-- job ledger below records the request, the worker's claim/complete/fail
-- transitions, and a deterministic snapshot of exactly the content blocks
-- that were rendered — no hidden fields. The job never mutates the report
-- or its versions: success and failure both preserve the approval and the
-- pinned sources (Dr Sheraz condition C1).
--
-- Watermark (stored on the job, applied by the render worker): the report
-- number and version, the approving doctor's identity (verified Doctor role
-- + approval timestamp; the doctor snapshot pins id/role/verification
-- only, never a display name), the disclosure class, and — when the
-- rendered version contains AI-proposal content — a provisional marking.
-- AI/system content stays structurally distinct from clinician-approved
-- information (Dr Sheraz condition C1): the watermark names the AI
-- proposal section explicitly and the snapshot keeps per-block provenance.
--
-- Rendering policy is versioned and centrally controlled (Dr Sheraz
-- condition C2) through the clinical-rule registry introduced by
-- APPROVAL-004: every controlled PDF function that changes render state
-- (request/claim/complete/fail/retry) loads the effective `report-pdf-v1`
-- rule payload (max attempts, watermark requirement, preliminary marking
-- text, metadata-sanitization requirement, closed failure-code vocabulary)
-- and fails closed with REPORT_PDF_RULE_UNAVAILABLE when no effective rule
-- version exists or a required rule semantic is absent. The read projection
-- is tenant-bound and doctor-authorized but carries no render policy.
--
-- Rule registration note: `graftvision_private.register_clinical_rule`
-- requires a live platform-owner session, so the v1 rule cannot be seeded
-- by this migration. A platform owner registers it after deploy through
-- the registry with a payload shaped like:
--
--   {
--     "description": "Report PDF rendering policy v1 (REPORT-003).",
--     "resource_types": ["measurement_version"],
--     "material_fields": ["pdf_render"],
--     "max_attempts": 3,
--     "watermark_required": true,
--     "preliminary_marking": "Contains AI-assisted proposal content — provisional, not a clinical decision.",
--     "metadata_sanitization_required": true,
--     "allowed_failure_codes": ["RENDER_TIMEOUT", "WORKER_ERROR", "SNAPSHOT_MISMATCH", "STORAGE_ERROR"]
--   }
--
-- Later policy changes are new registry versions (register/retire), never
-- edits to applied migrations.
--
-- Deterministic render snapshot: the canonical snapshot text is
--
--   graftvision-report-pdf-snapshot-v1\n
--   block<US>block_id<US>display_order<US>section_kind<US>provenance<US>title<US>body\n
--   ...
--
-- one line per content block ordered by display_order, fields separated by
-- the ASCII unit separator (U+001F). Block titles and bodies are plain text
-- with control characters rejected at write time (REPORT-002), so the
-- format is unambiguous. render_snapshot_sha256 is the hex SHA-256 of that
-- text. The worker recomputes it over the blocks it actually rendered and
-- the complete function rejects any mismatch (REPORT_PDF_SNAPSHOT_MISMATCH):
-- the stored PDF can only ever attest to the exact blocks snapshotted.
--
-- PDF metadata sanitisation (producer/author fields must carry no patient
-- or operator identifiers beyond the report content itself) is performed by
-- the render worker; the complete function requires the worker's
-- attestation (metadata_sanitized = true) and refuses otherwise.
--
-- Failure recovery: a failed job keeps its attempt count; retry re-queues
-- it while attempts remain (max_attempts from the rule, pinned on the job).
-- Failure codes come from the rule's closed vocabulary and carry no
-- internal diagnostics.
--
-- Every request/claim/complete/fail/retry writes report_pdf_job_event rows
-- and audit_event rows (report.pdf_requested, report.pdf_succeeded,
-- report.pdf_failed, report.pdf_retried; Dr Sheraz condition C3). Request
-- is doctor-only with the provider-identity match used across the report
-- domain; claim/complete/fail/retry are render-worker-only, gated on the
-- `graftvision.report_pdf_worker = 'on'` session flag (Dr Sheraz condition
-- C4: no autonomous system judgment — the worker only renders what a doctor
-- approved, and approval itself stays doctor-only in REPORT-001).
--
-- Conditions from Dr Sheraz's signed clinical approval (2026-09-29):
--   (1) PDFs render only doctor-approved versions; watermark + snapshot
--       keep AI-proposal content structurally distinct and provisional.
--   (2) Render policy lives in the versioned clinical-rule registry;
--       functions fail closed without it; no clinic-specific hardcoding.
--   (3) Job events and audit rows record every transition; jobs and events
--       are immutable except through the controlled functions.
--   (4) Render requests are doctor-only; the worker never approves, edits,
--       or infers clinical content.
--   (5) Synthetic fixtures only; no clinical-validity claims.
--
-- Task: report-003
-- graftvision:dangerous-sql-approved task=REPORT-003
-- graftvision:dangerous-sql-reason Controlled PDF render jobs with verified
--   Doctor authority on request, worker-gated claim/complete/fail/retry,
--   approved-version-only rendering, deterministic snapshots with SHA-256
--   verification, watermark lines, closed failure vocabulary, retry with
--   bounded attempts, idempotency, tenant isolation, and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Jobs are append-only; a new render is a new job, never an edit.

-- ---------------------------------------------------------------------------
-- Job ledger tables.
-- ---------------------------------------------------------------------------

create table public.report_pdf_job (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  report_id uuid not null,
  report_version_id uuid not null,
  report_number text not null check (report_number ~ '^GV-RPT-[0-9]{6}$'),
  version_number integer not null check (version_number > 0),
  disclosure_class text not null check (disclosure_class in ('internal', 'patient_safe')),
  status text not null default 'queued'
    check (status in ('queued', 'running', 'succeeded', 'failed')),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  max_attempts integer not null default 3 check (max_attempts between 1 and 3),
  watermark_lines text[] not null check (cardinality(watermark_lines) >= 3),
  render_snapshot jsonb not null
    check (jsonb_typeof(render_snapshot) = 'array'),
  render_snapshot_sha256 text not null check (render_snapshot_sha256 ~ '^[0-9a-f]{64}$'),
  artifact_sha256 text
    check (artifact_sha256 is null or artifact_sha256 ~ '^[0-9a-f]{64}$'),
  artifact_storage_key text
    check (artifact_storage_key is null
      or (artifact_storage_key <> '' and length(artifact_storage_key) <= 512
        and artifact_storage_key !~ '[<>]')),
  metadata_sanitized boolean not null default false,
  failure_code text
    check (failure_code is null
      or (failure_code <> '' and length(failure_code) <= 64
        and failure_code ~ '^[A-Z0-9_]+$')),
  requested_by uuid not null references public.platform_user(id),
  requested_at timestamptz not null default clock_timestamp(),
  started_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique (clinic_id, id),
  foreign key (clinic_id, report_id) references public.report(clinic_id, id),
  foreign key (clinic_id, report_version_id) references public.report_version(clinic_id, id),
  check (attempt_count <= max_attempts)
);

create table public.report_pdf_job_event (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null,
  clinic_id uuid not null,
  event_type text not null
    check (event_type in ('requested', 'claimed', 'succeeded', 'failed', 'retried')),
  prior_state text,
  new_state text not null
    check (new_state in ('queued', 'running', 'succeeded', 'failed')),
  attempt_count integer not null check (attempt_count >= 0),
  actor_platform_user_id uuid references public.platform_user(id),
  worker boolean not null default false,
  failure_code text
    check (failure_code is null
      or (failure_code <> '' and length(failure_code) <= 64
        and failure_code ~ '^[A-Z0-9_]+$')),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, job_id) references public.report_pdf_job(clinic_id, id)
);

alter table public.report_pdf_job enable row level security;
alter table public.report_pdf_job force row level security;
alter table public.report_pdf_job_event enable row level security;
alter table public.report_pdf_job_event force row level security;

revoke all on public.report_pdf_job from public, anon, authenticated;
revoke all on public.report_pdf_job_event from public, anon, authenticated;

-- Jobs and their events are append-only history: every state change goes
-- through a controlled function below.
create function graftvision_private.enforce_report_pdf_job_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Controlled state transitions (claim/complete/fail/retry) set the
  -- session flag below around their single UPDATE; every other write —
  -- including all deletes — is rejected.
  if TG_OP = 'UPDATE'
    and current_setting('graftvision.report_pdf_controlled', true) = 'on' then
    return new;
  end if;
  raise exception using errcode = '22023', message = 'REPORT_PDF_JOB_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_pdf_job_immutable()
from public, anon, authenticated;

create trigger report_pdf_job_immutable
  before update or delete on public.report_pdf_job
  for each row execute function graftvision_private.enforce_report_pdf_job_immutable();

create function graftvision_private.enforce_report_pdf_job_event_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '22023', message = 'REPORT_PDF_JOB_EVENT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_pdf_job_event_immutable()
from public, anon, authenticated;

create trigger report_pdf_job_event_immutable
  before update or delete on public.report_pdf_job_event
  for each row execute function graftvision_private.enforce_report_pdf_job_event_immutable();

-- Idempotency for PDF requests uses a new `pdf` request family and records
-- the resulting job id for replays.
alter table public.report_idempotency
  drop constraint if exists report_idempotency_request_family_check;
alter table public.report_idempotency
  add constraint report_idempotency_request_family_check
  check (request_family in ('create', 'version', 'approve', 'supersede', 'content', 'pdf'));

alter table public.report_idempotency
  add column if not exists result_job_id uuid;

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + REPORT-003 entries).
-- Superset of the REPORT-002 catalog plus report.pdf_requested,
-- report.pdf_succeeded, report.pdf_failed, report.pdf_retried,
-- report_pdf_job, and report_pdf_job_event. No existing function or table
-- is otherwise modified.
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
    'reconstruction.job_cancelled', 'reconstruction.job_claimed',
    'reconstruction.job_created', 'reconstruction.job_failed', 'reconstruction.job_progressed',
    'reconstruction.job_retried', 'reconstruction.job_succeeded', 'reconstruction.manifest_created',
    'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created',
    'report.approved', 'report.checklist_completed', 'report.content_built',
    'report.created', 'report.pdf_failed', 'report.pdf_requested', 'report.pdf_retried',
    'report.pdf_succeeded', 'report.superseded', 'report.version_created',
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
    'reconstruction_prepared_manifest', 'report', 'report_content_block', 'report_pdf_job',
    'report_pdf_job_event', 'report_version', 'review_notification',
    'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Render-policy rule loader (Dr Sheraz condition 2).
-- ---------------------------------------------------------------------------

-- Loads the effective `report-pdf-v1` clinical-rule payload, or NULL when
-- the render rule is not registered. Every controlled PDF function fails
-- closed without it.
create function graftvision_private.report_pdf_rule()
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
  where rule_key = 'report-pdf-v1'
    and effective_to is null
  order by version desc
  limit 1;

  return v_payload;
end;
$$;

revoke all on function graftvision_private.report_pdf_rule()
from public, anon, authenticated;

-- The render worker is a trusted operational component: it may claim,
-- complete, fail, and retry jobs, but it can never request a render, edit
-- clinical content, or approve anything. Gated on the worker session flag,
-- mirroring the reconstruction worker pattern.
create function graftvision_private.require_report_pdf_worker()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if current_setting('graftvision.report_pdf_worker', true) <> 'on' then
    raise exception using errcode = '42501', message = 'REPORT_PDF_WORKER_DENIED';
  end if;
end;
$$;

revoke all on function graftvision_private.require_report_pdf_worker()
from public, anon, authenticated;

-- Builds the canonical snapshot text for a version's content blocks. The
-- TypeScript boundary documents and reproduces this exact format so the
-- worker can recompute the SHA-256 independently.
create function graftvision_private.report_pdf_canonical_snapshot(p_report_version_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_text text;
begin
  select 'graftvision-report-pdf-snapshot-v1' || chr(10) || coalesce(string_agg(
    'block' || chr(31) || b.id::text || chr(31) || b.display_order::text || chr(31)
      || b.section_kind || chr(31) || b.provenance || chr(31) || b.title || chr(31) || b.body,
    chr(10) order by b.display_order, b.id::text
  ), '')
  into v_text
  from public.report_content_block b
  where b.report_version_id = p_report_version_id;

  return v_text;
end;
$$;

revoke all on function graftvision_private.report_pdf_canonical_snapshot(uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled PDF request: doctor-only, approved version only.
-- ---------------------------------------------------------------------------

create function graftvision_private.request_report_pdf(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_id uuid,
  p_idempotency_key uuid
) returns table (
  job_id uuid,
  is_new boolean,
  status text,
  watermark_lines text[],
  render_snapshot_sha256 text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_rule jsonb;
  v_report public.report%rowtype;
  v_version public.report_version%rowtype;
  v_existing public.report_idempotency%rowtype;
  v_job public.report_pdf_job%rowtype;
  v_payload_hash text;
  v_max_attempts integer;
  v_preliminary_marking text;
  v_allowed text[];
  v_canonical text;
  v_snapshot jsonb;
  v_snapshot_sha text;
  v_watermark text[];
  v_has_ai boolean;
  v_request_id uuid := gen_random_uuid();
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

  -- Render policy comes from the versioned registry; without it every
  -- request fails closed.
  v_rule := graftvision_private.report_pdf_rule();
  if v_rule is null then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;

  -- Only doctor-approved reports render. A draft, superseded, or otherwise
  -- unapproved report can never produce a PDF.
  if v_report.status <> 'approved' then
    raise exception using errcode = '22023', message = 'REPORT_PDF_NOT_APPROVED';
  end if;

  select * into strict v_version
  from public.report_version
  where id = v_report.current_version_id;

  v_payload_hash := encode(extensions.digest(p_report_id::text, 'sha256'), 'hex');

  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_report.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'pdf'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '40001', message = 'REPORT_PDF_IDEMPOTENCY_MISMATCH';
    end if;
    if v_existing.result_job_id is null then
      raise exception using errcode = '40001', message = 'REPORT_PDF_IDEMPOTENCY_MISMATCH';
    end if;
    select * into strict v_job
    from public.report_pdf_job
    where id = v_existing.result_job_id;
    return query select v_job.id, false, v_job.status, v_job.watermark_lines, v_job.render_snapshot_sha256;
    return;
  end if;

  -- The pipeline cannot operate without watermarks or the metadata
  -- sanitization attestation: a rule that disables or omits either fails
  -- closed here, before any job exists.
  if coalesce((v_rule ->> 'watermark_required')::boolean, false) is not true then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;
  if coalesce((v_rule ->> 'metadata_sanitization_required')::boolean, false) is not true then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;
  if (v_rule ->> 'max_attempts') is null or (v_rule ->> 'max_attempts') !~ '^[1-3]$' then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;
  v_max_attempts := (v_rule ->> 'max_attempts')::integer;

  -- The failure vocabulary must be a non-empty closed list: without it the
  -- worker could never report a failure through the governed codes.
  select coalesce(array_agg(x), '{}')
  into v_allowed
  from jsonb_array_elements_text(coalesce(v_rule -> 'allowed_failure_codes', '[]'::jsonb)) as x;
  if cardinality(v_allowed) = 0 then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;

  v_preliminary_marking := nullif(v_rule ->> 'preliminary_marking', '');

  -- Deterministic snapshot of exactly the blocks being rendered.
  v_canonical := graftvision_private.report_pdf_canonical_snapshot(v_version.id);
  v_snapshot_sha := encode(extensions.digest(v_canonical, 'sha256'), 'hex');

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'block_id', b.id,
      'display_order', b.display_order,
      'section_kind', b.section_kind,
      'provenance', b.provenance,
      'title', b.title,
      'body', b.body
    ) order by b.display_order, b.id::text
  ), '[]'::jsonb)
  into v_snapshot
  from public.report_content_block b
  where b.report_version_id = v_version.id;

  select exists(
    select 1 from public.report_content_block b
    where b.report_version_id = v_version.id
      and b.provenance = 'ai_proposal_reference'
  ) into v_has_ai;

  -- Watermark: report number + version, approving doctor identity, the
  -- disclosure class, and the provisional AI marking where applicable.
  v_watermark := array[
    'GraftVision report ' || v_report.report_number || ' · version ' || v_version.version_number::text,
    'Approved by verified Doctor ' || v_report.approved_by_platform_user_id::text
      || ' · ' || to_char(v_report.approved_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    case v_report.disclosure_class
      when 'internal' then 'Disclosure: INTERNAL — clinic use only'
      else 'Disclosure: PATIENT-SAFE'
    end
  ];
  -- AI-proposal content is only renderable when the rule supplies the
  -- provisional marking: the watermark must keep AI/system content
  -- structurally distinct from clinician-approved information
  -- (Dr Sheraz condition C1).
  if v_has_ai then
    if v_preliminary_marking is null then
      raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
    end if;
    v_watermark := v_watermark || v_preliminary_marking;
  end if;

  insert into public.report_pdf_job(
    clinic_id, report_id, report_version_id, report_number, version_number,
    disclosure_class, status, max_attempts, watermark_lines, render_snapshot,
    render_snapshot_sha256, requested_by
  ) values (
    v_report.clinic_id, v_report.id, v_version.id, v_report.report_number,
    v_version.version_number, v_report.disclosure_class, 'queued', v_max_attempts,
    v_watermark, v_snapshot, v_snapshot_sha, v_context.platform_user_id
  ) returning * into v_job;

  insert into public.report_pdf_job_event(
    job_id, clinic_id, event_type, prior_state, new_state, attempt_count,
    actor_platform_user_id, worker
  ) values (
    v_job.id, v_job.clinic_id, 'requested', null, 'queued', 0,
    v_context.platform_user_id, false
  );

  insert into public.report_idempotency(
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number,
    result_job_id
  ) values (
    v_report.clinic_id, v_context.platform_user_id, 'pdf', p_idempotency_key,
    v_payload_hash, v_report.id, v_version.id, v_version.version_number,
    v_job.id
  );

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.pdf_requested', 'report_pdf_job', v_job.id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'report_id', v_report.id,
      'report_version_id', v_version.id,
      'version_number', v_version.version_number,
      'has_ai_proposal_content', v_has_ai
    )
  );

  return query select v_job.id, true, v_job.status, v_job.watermark_lines, v_job.render_snapshot_sha256;
end;
$$;

revoke all on function graftvision_private.request_report_pdf(uuid, uuid, uuid, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Worker transitions: claim, complete, fail, retry.
-- ---------------------------------------------------------------------------

create function graftvision_private.claim_report_pdf_job(p_job_id uuid)
returns table (
  job_id uuid,
  attempt_count integer,
  watermark_lines text[],
  render_snapshot jsonb,
  render_snapshot_sha256 text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_job public.report_pdf_job%rowtype;
  v_request_id uuid := gen_random_uuid();
begin
  perform graftvision_private.require_report_pdf_worker();

  if graftvision_private.report_pdf_rule() is null then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;

  select * into strict v_job
  from public.report_pdf_job
  where id = p_job_id
  for update;

  if v_job.status <> 'queued' then
    raise exception using errcode = '40001', message = 'REPORT_PDF_CLAIM_DENIED';
  end if;
  if v_job.attempt_count >= v_job.max_attempts then
    raise exception using errcode = '40001', message = 'REPORT_PDF_ATTEMPTS_EXHAUSTED';
  end if;

  perform set_config('graftvision.report_pdf_controlled', 'on', true);
  update public.report_pdf_job
  set status = 'running',
      attempt_count = attempt_count + 1,
      started_at = coalesce(started_at, clock_timestamp()),
      updated_at = clock_timestamp()
  where id = v_job.id
  returning * into v_job;
  perform set_config('graftvision.report_pdf_controlled', 'off', true);

  insert into public.report_pdf_job_event(
    job_id, clinic_id, event_type, prior_state, new_state, attempt_count, worker
  ) values (
    v_job.id, v_job.clinic_id, 'claimed', 'queued', 'running', v_job.attempt_count, true
  );

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, actor_role_snapshot,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, null, 'system', 'report_pdf_worker',
    'report.pdf_requested', 'report_pdf_job', v_job.id, 'success',
    v_request_id, 'database',
    jsonb_build_object('attempt_count', v_job.attempt_count, 'transition', 'claimed')
  );

  return query select v_job.id, v_job.attempt_count, v_job.watermark_lines,
    v_job.render_snapshot, v_job.render_snapshot_sha256;
end;
$$;

revoke all on function graftvision_private.claim_report_pdf_job(uuid)
from public, anon, authenticated;

create function graftvision_private.complete_report_pdf_job(
  p_job_id uuid,
  p_render_sha256 text,
  p_artifact_sha256 text,
  p_artifact_storage_key text,
  p_metadata_sanitized boolean
) returns table (job_id uuid, status text)
language plpgsql security definer set search_path = '' as $$
declare
  v_job public.report_pdf_job%rowtype;
  v_rule jsonb;
  v_request_id uuid := gen_random_uuid();
begin
  perform graftvision_private.require_report_pdf_worker();

  -- Completion demands the worker's metadata-sanitization attestation, so
  -- the rule must require it too; otherwise the pipeline fails closed.
  v_rule := graftvision_private.report_pdf_rule();
  if v_rule is null then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;
  if coalesce((v_rule ->> 'metadata_sanitization_required')::boolean, false) is not true then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;

  select * into strict v_job
  from public.report_pdf_job
  where id = p_job_id
  for update;

  if v_job.status <> 'running' then
    raise exception using errcode = '40001', message = 'REPORT_PDF_COMPLETE_DENIED';
  end if;

  -- The worker must attest it rendered exactly the snapshotted blocks: no
  -- hidden fields, no substitutions.
  if p_render_sha256 is null or p_render_sha256 <> v_job.render_snapshot_sha256 then
    raise exception using errcode = '22023', message = 'REPORT_PDF_SNAPSHOT_MISMATCH';
  end if;
  if p_artifact_sha256 is null or p_artifact_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'REPORT_PDF_ARTIFACT_INVALID';
  end if;
  if p_artifact_storage_key is null or p_artifact_storage_key = ''
    or length(p_artifact_storage_key) > 512 or p_artifact_storage_key ~ '[<>]' then
    raise exception using errcode = '22023', message = 'REPORT_PDF_ARTIFACT_INVALID';
  end if;
  if p_metadata_sanitized is not true then
    raise exception using errcode = '22023', message = 'REPORT_PDF_METADATA_NOT_SANITIZED';
  end if;

  -- Completion records the artifact; it never touches the report or its
  -- versions, so approval and sources are preserved by construction.
  perform set_config('graftvision.report_pdf_controlled', 'on', true);
  update public.report_pdf_job
  set status = 'succeeded',
      artifact_sha256 = p_artifact_sha256,
      artifact_storage_key = p_artifact_storage_key,
      metadata_sanitized = true,
      failure_code = null,
      completed_at = clock_timestamp(),
      updated_at = clock_timestamp()
  where id = v_job.id
  returning * into v_job;
  perform set_config('graftvision.report_pdf_controlled', 'off', true);

  insert into public.report_pdf_job_event(
    job_id, clinic_id, event_type, prior_state, new_state, attempt_count, worker
  ) values (
    v_job.id, v_job.clinic_id, 'succeeded', 'running', 'succeeded', v_job.attempt_count, true
  );

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, actor_role_snapshot,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, null, 'system', 'report_pdf_worker',
    'report.pdf_succeeded', 'report_pdf_job', v_job.id, 'success',
    v_request_id, 'database',
    jsonb_build_object('artifact_sha256', p_artifact_sha256, 'attempt_count', v_job.attempt_count)
  );

  return query select v_job.id, v_job.status;
end;
$$;

revoke all on function graftvision_private.complete_report_pdf_job(uuid, text, text, text, boolean)
from public, anon, authenticated;

create function graftvision_private.fail_report_pdf_job(
  p_job_id uuid,
  p_failure_code text
) returns table (job_id uuid, status text, retry_eligible boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_job public.report_pdf_job%rowtype;
  v_rule jsonb;
  v_allowed text[];
  v_request_id uuid := gen_random_uuid();
begin
  perform graftvision_private.require_report_pdf_worker();

  select * into strict v_job
  from public.report_pdf_job
  where id = p_job_id
  for update;

  if v_job.status <> 'running' then
    raise exception using errcode = '40001', message = 'REPORT_PDF_FAIL_DENIED';
  end if;

  v_rule := graftvision_private.report_pdf_rule();
  if v_rule is null then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;
  select coalesce(array_agg(x), '{}')
  into v_allowed
  from jsonb_array_elements_text(coalesce(v_rule -> 'allowed_failure_codes', '[]'::jsonb)) as x;
  if p_failure_code is null or not (p_failure_code = any (v_allowed)) then
    raise exception using errcode = '22023', message = 'REPORT_PDF_FAILURE_CODE_INVALID';
  end if;

  -- Failure closes the attempt without touching the report: approval and
  -- sources are preserved; only the job moves.
  perform set_config('graftvision.report_pdf_controlled', 'on', true);
  update public.report_pdf_job
  set status = 'failed',
      failure_code = p_failure_code,
      completed_at = clock_timestamp(),
      updated_at = clock_timestamp()
  where id = v_job.id
  returning * into v_job;
  perform set_config('graftvision.report_pdf_controlled', 'off', true);

  insert into public.report_pdf_job_event(
    job_id, clinic_id, event_type, prior_state, new_state, attempt_count,
    worker, failure_code
  ) values (
    v_job.id, v_job.clinic_id, 'failed', 'running', 'failed', v_job.attempt_count,
    true, p_failure_code
  );

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, actor_role_snapshot,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, null, 'system', 'report_pdf_worker',
    'report.pdf_failed', 'report_pdf_job', v_job.id, 'success',
    v_request_id, 'database',
    jsonb_build_object('failure_code', p_failure_code, 'attempt_count', v_job.attempt_count)
  );

  return query select v_job.id, v_job.status, (v_job.attempt_count < v_job.max_attempts);
end;
$$;

revoke all on function graftvision_private.fail_report_pdf_job(uuid, text)
from public, anon, authenticated;

create function graftvision_private.retry_report_pdf_job(p_job_id uuid)
returns table (job_id uuid, status text)
language plpgsql security definer set search_path = '' as $$
declare
  v_job public.report_pdf_job%rowtype;
  v_request_id uuid := gen_random_uuid();
begin
  perform graftvision_private.require_report_pdf_worker();

  if graftvision_private.report_pdf_rule() is null then
    raise exception using errcode = '22023', message = 'REPORT_PDF_RULE_UNAVAILABLE';
  end if;

  select * into strict v_job
  from public.report_pdf_job
  where id = p_job_id
  for update;

  if v_job.status <> 'failed' then
    raise exception using errcode = '40001', message = 'REPORT_PDF_RETRY_DENIED';
  end if;
  if v_job.attempt_count >= v_job.max_attempts then
    raise exception using errcode = '40001', message = 'REPORT_PDF_ATTEMPTS_EXHAUSTED';
  end if;

  perform set_config('graftvision.report_pdf_controlled', 'on', true);
  update public.report_pdf_job
  set status = 'queued',
      failure_code = null,
      completed_at = null,
      updated_at = clock_timestamp()
  where id = v_job.id
  returning * into v_job;
  perform set_config('graftvision.report_pdf_controlled', 'off', true);

  insert into public.report_pdf_job_event(
    job_id, clinic_id, event_type, prior_state, new_state, attempt_count, worker
  ) values (
    v_job.id, v_job.clinic_id, 'retried', 'failed', 'queued', v_job.attempt_count, true
  );

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, actor_role_snapshot,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, null, 'system', 'report_pdf_worker',
    'report.pdf_retried', 'report_pdf_job', v_job.id, 'success',
    v_request_id, 'database',
    jsonb_build_object('attempt_count', v_job.attempt_count, 'max_attempts', v_job.max_attempts)
  );

  return query select v_job.id, v_job.status;
end;
$$;

revoke all on function graftvision_private.retry_report_pdf_job(uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled job read: doctor-authorized, tenant-bound.
-- ---------------------------------------------------------------------------

create function graftvision_private.read_report_pdf_job(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_job_id uuid
) returns table (
  job_id uuid,
  report_id uuid,
  report_version_id uuid,
  report_number text,
  version_number integer,
  disclosure_class text,
  status text,
  attempt_count integer,
  max_attempts integer,
  watermark_lines text[],
  artifact_sha256 text,
  artifact_storage_key text,
  metadata_sanitized boolean,
  failure_code text,
  retry_eligible boolean,
  report_superseded boolean,
  requested_at timestamptz,
  completed_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_job public.report_pdf_job%rowtype;
  v_report public.report%rowtype;
begin
  select * into strict v_job
  from public.report_pdf_job
  where id = p_job_id;

  select platform_user_id into strict v_context
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_job.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  select * into strict v_report
  from public.report
  where id = v_job.report_id;

  return query select
    v_job.id, v_job.report_id, v_job.report_version_id, v_job.report_number,
    v_job.version_number, v_job.disclosure_class, v_job.status, v_job.attempt_count,
    v_job.max_attempts, v_job.watermark_lines, v_job.artifact_sha256,
    v_job.artifact_storage_key, v_job.metadata_sanitized, v_job.failure_code,
    (v_job.status = 'failed' and v_job.attempt_count < v_job.max_attempts),
    (v_report.status = 'superseded' or v_report.current_version_id <> v_job.report_version_id),
    v_job.requested_at, v_job.completed_at;
end;
$$;

revoke all on function graftvision_private.read_report_pdf_job(uuid, uuid, uuid)
from public, anon, authenticated;
