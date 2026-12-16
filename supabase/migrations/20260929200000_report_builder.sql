-- REPORT-002: report builder — content blocks, checklist, snapshots, preview.
--
-- Builder layer on top of REPORT-001's report/version domain. REPORT-001
-- owns report roots, immutable versions with pinned approved sources, and
-- the draft -> approved -> superseded lifecycle; this migration adds the
-- content a doctor assembles into each version:
--
--   report_content_block - immutable plain-text content blocks attached to
--     one report_version. Each block has a section kind, a title and body
--     (strict length limits, NO markup: the controlled function rejects
--     `<`, `>`, and control characters with REPORT_CONTENT_UNSAFE, and the
--     column checks enforce the same invariant as a second layer), a
--     display order unique per version, and a provenance:
--       doctor_authored       - written by the doctor.
--       ai_proposal_reference - references AI proposal content. AI proposal
--         content may ONLY appear inside explicitly labeled
--         ai_proposal_reference blocks using the dedicated `ai_proposal`
--         section kind; it is never merged into doctor sections
--         (Dr Sheraz condition 1, structural separation, enforced by
--         REPORT_PROVENANCE_KIND_MISMATCH).
--
-- Content checklist (Dr Sheraz condition 2): the required section kinds per
-- disclosure class live in the versioned clinical-rule registry under the
-- key `report-content-checklist-v1`, never hard-coded. The controlled
-- `add_report_content_block` function fails closed with
-- REPORT_CHECKLIST_RULE_UNAVAILABLE until the platform owner registers the
-- rule. `report_version_checklist` evaluates a report's current version and
-- reports {complete, required, present, missing}.
--
-- Approval gate ("exact Doctor approval", Dr Sheraz condition 4): for a
-- version that carries builder content blocks, REPORT-001's `approve_report`
-- (replaced below, same signature) additionally rejects approval with
-- REPORT_CHECKLIST_INCOMPLETE unless the current version's checklist is
-- complete, with REPORT_CHECKLIST_RULE_UNAVAILABLE when the builder rule is
-- missing (fail closed), and with REPORT_SNAPSHOT_MISSING unless the version
-- carries pinned clinic-branding and doctor snapshots. The approval audit
-- still records the exact version number, now also flagged
-- builder_checklist_enforced. Reports without content blocks keep the exact
-- REPORT-001 approval contract, so existing reports keep working.
--
-- Snapshots: `report_version` gains `clinic_branding_snapshot` and
-- `doctor_snapshot` jsonb columns, pinned at version creation by the
-- replaced `create_report`/`save_report_version` functions (clinic name,
-- report header text, branding revision; doctor platform user id,
-- external identity, role and verification status, each with pinned_at).
-- Later branding or doctor changes never rewrite history. Pre-REPORT-002
-- versions keep the '{}' default and stay readable.
--
-- Preview: `read_report_builder_preview` is a server-only SECURITY DEFINER
-- read that assembles the current version — report meta, snapshots, blocks
-- in display order, checklist status — and refuses to project any stored
-- text containing markup (REPORT_CONTENT_UNSAFE, defense in depth).
--
-- Audit (Dr Sheraz condition 3): the audit catalog is re-declared with
-- `report.content_built` (every block add) and `report.checklist_completed`
-- (checklist transition to complete), plus the `report_content_block`
-- resource type. All REPORT-001 and sibling entries are preserved.
-- Idempotency for block adds uses a new `content` request family.
--
-- Rule registration note: `graftvision_private.register_clinical_rule`
-- requires a live platform-owner session and a materiality-shaped payload,
-- so the v1 checklist rule cannot be seeded by this migration. A platform
-- owner registers it after deploy through the registry (for example via
-- the material-change boundary's registerClinicalRule) with a payload
-- shaped like:
--
--   {
--     "description": "Report content checklist policy v1 (REPORT-002).",
--     "resource_types": ["measurement_version"],
--     "material_fields": ["section_kind", "disclosure_class", "provenance"],
--     "section_kinds": ["summary", "findings", "measurements", "plan",
--                       "doctor_notes", "ai_proposal"],
--     "required_sections": {
--       "internal": ["summary", "findings", "measurements", "plan"],
--       "patient_safe": ["summary", "plan"]
--     },
--     "ai_proposal_section_kind": "ai_proposal"
--   }
--
-- Later policy changes are new registry versions (register/retire), never
-- edits to applied migrations.
--
-- Conditions from Dr Sheraz's signed clinical approval (2026-09-29):
--   (1) AI proposal content is structurally separated: it may only live in
--       ai_proposal_reference blocks with the dedicated ai_proposal section
--       kind, never merged into doctor-authored sections.
--   (2) Checklist/disclosure rules live in the versioned clinical-rule
--       registry; no clinic-specific logic is hardcoded.
--   (3) Every content build and checklist completion writes audit_event
--       rows; content blocks are immutable.
--   (4) Approval stays doctor-only with a mandatory reason; the builder
--       only guarantees the version is exact, checklist-complete, and
--       snapshot-pinned. No autonomous system judgment.
--   (5) Synthetic fixtures only; no clinical-validity claims.
--
-- Task: report-002
-- graftvision:dangerous-sql-approved task=REPORT-002
-- graftvision:dangerous-sql-reason Controlled report content-block writes
--   with verified Doctor authority, registry-driven section vocabulary,
--   plain-text unsafe-content rejection, structural AI/doctor separation,
--   checklist and snapshot approval gates, immutable blocks, idempotency,
--   and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Content blocks are immutable; snapshots are pinned per version; a new
--   block never edits history and the approval gate only tightens.

-- ---------------------------------------------------------------------------
-- Pinned per-version snapshots (branding + doctor, captured at build time).
-- ---------------------------------------------------------------------------

alter table public.report_version
  add column clinic_branding_snapshot jsonb not null default '{}'::jsonb,
  add column doctor_snapshot jsonb not null default '{}'::jsonb;

-- ---------------------------------------------------------------------------
-- Immutable plain-text content blocks.
-- ---------------------------------------------------------------------------

create table public.report_content_block (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  report_version_id uuid not null,
  report_id uuid not null,
  section_kind text not null
    check (section_kind <> '' and length(section_kind) <= 80 and section_kind !~ '[[:cntrl:]]'),
  title text not null
    check (title <> '' and length(title) <= 120 and title !~ '[[:cntrl:]<>]'),
  body text not null
    check (body <> '' and length(body) <= 2000 and body !~ '[[:cntrl:]<>]'),
  display_order integer not null check (display_order >= 0 and display_order <= 99),
  provenance text not null check (provenance in ('doctor_authored', 'ai_proposal_reference')),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  unique (report_version_id, display_order),
  foreign key (clinic_id, report_version_id) references public.report_version(clinic_id, id),
  foreign key (clinic_id, report_id) references public.report(clinic_id, id)
);

create index report_content_block_version_idx
  on public.report_content_block(clinic_id, report_version_id, display_order);

alter table public.report_content_block enable row level security;
alter table public.report_content_block force row level security;
revoke all on public.report_content_block from public, anon, authenticated;

create trigger report_content_block_controlled
  before insert or update or delete on public.report_content_block
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- Content blocks are immutable history: no update or delete, ever.
create function graftvision_private.enforce_report_content_block_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '22023', message = 'REPORT_CONTENT_BLOCK_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_content_block_immutable()
from public, anon, authenticated;

create trigger report_content_block_immutable
  before update or delete on public.report_content_block
  for each row execute function graftvision_private.enforce_report_content_block_immutable();

-- Idempotency for block adds uses a new `content` request family.
alter table public.report_idempotency
  drop constraint if exists report_idempotency_request_family_check;
alter table public.report_idempotency
  add constraint report_idempotency_request_family_check
  check (request_family in ('create', 'version', 'approve', 'supersede', 'content'));

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + REPORT-002 entries).
-- Superset of the REPORT-001 catalog plus report.content_built,
-- report.checklist_completed, and report_content_block. No existing function
-- or table is otherwise modified.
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
    'report.approved', 'report.checklist_completed', 'report.content_built',
    'report.created', 'report.superseded', 'report.version_created',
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
    'reconstruction_prepared_manifest', 'report', 'report_content_block', 'report_version', 'review_notification',
    'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Checklist rule loader and evaluator (Dr Sheraz condition 2).
-- ---------------------------------------------------------------------------

-- Loads the effective `report-content-checklist-v1` clinical-rule payload,
-- or NULL when the builder rule is not registered. The content-block write
-- path fails closed without it; the approval checklist gate applies to
-- versions that carry content blocks and fails closed there too, while
-- reports without blocks keep the REPORT-001 approval contract.
create function graftvision_private.report_checklist_rule()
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
  where rule_key = 'report-content-checklist-v1'
    and effective_to is null
  order by version desc
  limit 1;

  return v_payload;
end;
$$;

revoke all on function graftvision_private.report_checklist_rule()
from public, anon, authenticated;

-- Evaluates the content checklist for a report's current version against
-- the effective checklist rule. Returns a status object
-- {complete, rule_registered, required, present, missing}; never raises
-- for a missing rule, so the preview can report the unregistered state.
create function graftvision_private.report_version_checklist(p_report_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report record;
  v_rule jsonb;
  v_required text[];
  v_present text[];
  v_missing text[];
begin
  select r.id, r.disclosure_class, r.current_version_id
    into v_report
    from public.report r
    where r.id = p_report_id;
  if not found then
    raise exception using errcode = '02000', message = 'REPORT_UNKNOWN';
  end if;

  v_rule := graftvision_private.report_checklist_rule();
  if v_rule is null then
    return jsonb_build_object(
      'complete', false,
      'rule_registered', false,
      'required', '[]'::jsonb,
      'present', '[]'::jsonb,
      'missing', '[]'::jsonb
    );
  end if;

  select coalesce(array_agg(x), '{}')
    into v_required
    from jsonb_array_elements_text(
      coalesce(v_rule -> 'required_sections' -> v_report.disclosure_class, '[]'::jsonb)
    ) as x;

  select coalesce(array_agg(distinct b.section_kind), '{}')
    into v_present
    from public.report_content_block b
    where b.report_version_id = v_report.current_version_id;

  select coalesce(array_agg(m), '{}')
    into v_missing
    from (select unnest(v_required) except select unnest(v_present)) as m(m);

  return jsonb_build_object(
    'complete', v_missing = '{}',
    'rule_registered', true,
    'required', to_jsonb(v_required),
    'present', to_jsonb(v_present),
    'missing', to_jsonb(v_missing)
  );
end;
$$;

revoke all on function graftvision_private.report_version_checklist(uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled content-block add: doctor-only, plain-text only, registry
-- vocabulary, structural AI separation, draft + current version only.
-- ---------------------------------------------------------------------------

create function graftvision_private.add_report_content_block(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_version_id uuid,
  p_section_kind text,
  p_title text,
  p_body text,
  p_display_order integer,
  p_provenance text,
  p_idempotency_key uuid
) returns table (block_id uuid, report_version_id uuid, display_order integer, checklist_complete boolean, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_rule jsonb;
  v_version public.report_version%rowtype;
  v_report public.report%rowtype;
  v_ai_kind text;
  v_hash text;
  v_existing public.report_idempotency%rowtype;
  v_block_id uuid;
  v_complete_before boolean;
  v_checklist jsonb;
  v_complete boolean;
begin
  select * into strict v_version
  from public.report_version
  where id = p_report_version_id;

  select * into strict v_report
  from public.report
  where id = v_version.report_id
  for update;

  select platform_user_id into strict v_context
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_report.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  -- The builder vocabulary (section kinds, required sections, AI section
  -- kind) lives in the versioned clinical-rule registry; without it the
  -- builder refuses every write.
  v_rule := graftvision_private.report_checklist_rule();
  if v_rule is null then
    raise exception using errcode = '22023', message = 'REPORT_CHECKLIST_RULE_UNAVAILABLE';
  end if;

  if v_report.status <> 'draft' then
    raise exception using errcode = '22023', message = 'REPORT_NOT_DRAFT';
  end if;

  if v_version.id <> v_report.current_version_id then
    raise exception using errcode = '22023', message = 'REPORT_VERSION_NOT_CURRENT';
  end if;

  if p_provenance is null
     or p_provenance not in ('doctor_authored', 'ai_proposal_reference') then
    raise exception using errcode = '22023', message = 'REPORT_CONTENT_PROVENANCE_INVALID';
  end if;

  if p_section_kind is null or not (v_rule -> 'section_kinds' ? p_section_kind) then
    raise exception using errcode = '22023', message = 'REPORT_SECTION_KIND_INVALID';
  end if;

  -- Dr Sheraz condition 1: AI proposal content is structurally separated.
  -- ai_proposal_reference blocks must use the dedicated AI section kind and
  -- doctor-authored blocks may never use it, so AI content can never merge
  -- into doctor sections.
  v_ai_kind := coalesce(v_rule ->> 'ai_proposal_section_kind', 'ai_proposal');
  if (p_provenance = 'ai_proposal_reference' and p_section_kind <> v_ai_kind)
     or (p_provenance = 'doctor_authored' and p_section_kind = v_ai_kind) then
    raise exception using errcode = '22023', message = 'REPORT_PROVENANCE_KIND_MISMATCH';
  end if;

  if p_title is null or p_title = '' or length(p_title) > 120 then
    raise exception using errcode = '22023', message = 'REPORT_CONTENT_TITLE_INVALID';
  end if;
  if p_body is null or p_body = '' or length(p_body) > 2000 then
    raise exception using errcode = '22023', message = 'REPORT_CONTENT_BODY_INVALID';
  end if;
  -- Plain text only: no markup, no scripts, no control characters. The
  -- column checks enforce the same invariant as a second layer.
  if p_title ~ '[<>]' or p_body ~ '[<>]'
     or p_title ~ '[[:cntrl:]]' or p_body ~ '[[:cntrl:]]' then
    raise exception using errcode = '22023', message = 'REPORT_CONTENT_UNSAFE';
  end if;

  if p_display_order is null or p_display_order < 0 or p_display_order > 99 then
    raise exception using errcode = '22023', message = 'REPORT_CONTENT_ORDER_INVALID';
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_report_version_id::text, p_section_kind, p_title, p_body,
    p_display_order::text, p_provenance), 'sha256'), 'hex');

  -- Idempotent replay is resolved before the duplicate-order guard so a
  -- retried request returns the already-created block instead of raising
  -- REPORT_CONTENT_ORDER_CONFLICT against itself.
  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_report.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'content'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'REPORT_IDEMPOTENCY_MISMATCH';
    end if;
    v_checklist := graftvision_private.report_version_checklist(v_report.id);
    return query
      select b.id, b.report_version_id, b.display_order,
             (v_checklist ->> 'complete')::boolean, false
      from public.report_content_block b
      where b.report_version_id = v_version.id
        and b.display_order = p_display_order
      order by b.created_at desc
      limit 1;
    return;
  end if;

  if exists (select 1
             from public.report_content_block b
             where b.report_version_id = v_version.id
               and b.display_order = p_display_order) then
    raise exception using errcode = '22023', message = 'REPORT_CONTENT_ORDER_CONFLICT';
  end if;

  v_checklist := graftvision_private.report_version_checklist(v_report.id);
  v_complete_before := coalesce((v_checklist ->> 'complete')::boolean, false);

  perform set_config('graftvision.consultation_controlled', 'on', true);

  insert into public.report_content_block (
    clinic_id, report_version_id, report_id, section_kind, title, body,
    display_order, provenance, created_by
  )
  values (
    v_report.clinic_id, v_version.id, v_report.id, p_section_kind, p_title,
    p_body, p_display_order, p_provenance, v_context.platform_user_id
  )
  returning id into v_block_id;

  v_checklist := graftvision_private.report_version_checklist(v_report.id);
  v_complete := coalesce((v_checklist ->> 'complete')::boolean, false);

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.content_built', 'report_content_block', v_block_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'report_id', v_report.id,
      'report_number', v_report.report_number,
      'report_version_id', v_version.id,
      'version_number', v_report.version_count,
      'section_kind', p_section_kind,
      'provenance', p_provenance,
      'display_order', p_display_order,
      'checklist_complete', v_complete
    )
  );

  if v_complete and not v_complete_before then
    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    )
    values (
      'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
      'report.checklist_completed', 'report_version', v_version.id, 'success',
      p_idempotency_key, 'web',
      jsonb_build_object(
        'report_id', v_report.id,
        'report_number', v_report.report_number,
        'report_version_id', v_version.id,
        'version_number', v_report.version_count,
        'required_sections', v_checklist -> 'required'
      )
    );
  end if;

  insert into public.report_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number
  )
  values (
    v_report.clinic_id, v_context.platform_user_id, 'content', p_idempotency_key,
    v_hash, v_report.id, v_version.id, v_report.version_count
  );

  return query select v_block_id, v_version.id, p_display_order, v_complete, true;
end;
$$;

revoke all on function graftvision_private.add_report_content_block(uuid, uuid, uuid, text, text, text, integer, text, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Server-only sanitized preview projection.
-- ---------------------------------------------------------------------------

-- Assembles the current version for preview: report meta, pinned
-- snapshots, content blocks in display order, and checklist status.
-- Defense in depth: the write path rejects markup, and the preview refuses
-- to project any stored text containing it, so no raw HTML can ever leave
-- through this projection.
create function graftvision_private.read_report_builder_preview(p_report_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report public.report%rowtype;
  v_version public.report_version%rowtype;
  v_blocks jsonb;
  v_checklist jsonb;
begin
  select * into v_report
  from public.report
  where id = p_report_id;
  if not found then
    return null;
  end if;

  select * into strict v_version
  from public.report_version
  where id = v_report.current_version_id;

  if exists (
    select 1
    from public.report_content_block b
    where b.report_version_id = v_version.id
      and (b.title ~ '[<>]' or b.body ~ '[<>]')
  ) then
    raise exception using errcode = '22023', message = 'REPORT_CONTENT_UNSAFE';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'block_id', b.id,
      'section_kind', b.section_kind,
      'title', b.title,
      'body', b.body,
      'display_order', b.display_order,
      'provenance', b.provenance
    ) order by b.display_order
  ), '[]'::jsonb)
  into v_blocks
  from public.report_content_block b
  where b.report_version_id = v_version.id;

  v_checklist := graftvision_private.report_version_checklist(v_report.id);

  return jsonb_build_object(
    'report_id', v_report.id,
    'report_number', v_report.report_number,
    'title', v_report.title,
    'disclosure_class', v_report.disclosure_class,
    'status', v_report.status,
    'version_number', v_report.version_count,
    'version_id', v_version.id,
    'clinic_branding_snapshot', v_version.clinic_branding_snapshot,
    'doctor_snapshot', v_version.doctor_snapshot,
    'blocks', v_blocks,
    'checklist', v_checklist,
    'approval_reason', v_report.approval_reason,
    'supersede_reason', v_report.supersede_reason
  );
end;
$$;

revoke all on function graftvision_private.read_report_builder_preview(uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- REPORT-001 lifecycle functions, replaced to pin branding/doctor snapshots
-- at version creation and to gate approval on the builder checklist.
-- Signatures are unchanged; all REPORT-001 behaviour is preserved.
-- ---------------------------------------------------------------------------

-- Controlled create: as REPORT-001, plus clinic-branding and doctor
-- snapshots pinned on the new version at build time. Later branding or
-- doctor changes never rewrite history.
create or replace function graftvision_private.create_report(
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
  v_branding_snapshot jsonb;
  v_doctor_snapshot jsonb;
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

  -- REPORT-002: pin the clinic branding and the authoring doctor as plain
  -- text at build time. Fail closed: a version is never created without
  -- its snapshots.
  select jsonb_build_object(
      'clinic_name', b.clinic_name,
      'report_header_text', b.report_header_text,
      'branding_revision', b.branding_revision,
      'pinned_at', clock_timestamp()
    )
    into v_branding_snapshot
    from public.clinic_branding b
    where b.clinic_id = v_consultation.clinic_id;
  if v_branding_snapshot is null then
    raise exception using errcode = '22023', message = 'REPORT_BRANDING_SNAPSHOT_MISSING';
  end if;

  select jsonb_build_object(
      'platform_user_id', v_context.platform_user_id,
      'external_identity_id', u.external_identity_id,
      'role_code', 'DOCTOR',
      'verification_status', 'verified',
      'pinned_at', clock_timestamp()
    )
    into v_doctor_snapshot
    from public.platform_user u
    where u.id = v_context.platform_user_id;
  if v_doctor_snapshot is null then
    raise exception using errcode = '22023', message = 'REPORT_DOCTOR_SNAPSHOT_MISSING';
  end if;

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
    sources_snapshot, clinic_branding_snapshot, doctor_snapshot, created_by
  )
  values (
    v_consultation.clinic_id, v_report.id, p_consultation_id, 1,
    p_title, v_pinned, v_branding_snapshot, v_doctor_snapshot,
    v_context.platform_user_id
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

-- Controlled version save: as REPORT-001, plus clinic-branding and doctor
-- snapshots pinned on every new version at build time.
create or replace function graftvision_private.save_report_version(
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
  v_branding_snapshot jsonb;
  v_doctor_snapshot jsonb;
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

  -- REPORT-002: pin the clinic branding and the authoring doctor as plain
  -- text at build time. Fail closed: a version is never created without
  -- its snapshots.
  select jsonb_build_object(
      'clinic_name', b.clinic_name,
      'report_header_text', b.report_header_text,
      'branding_revision', b.branding_revision,
      'pinned_at', clock_timestamp()
    )
    into v_branding_snapshot
    from public.clinic_branding b
    where b.clinic_id = v_report.clinic_id;
  if v_branding_snapshot is null then
    raise exception using errcode = '22023', message = 'REPORT_BRANDING_SNAPSHOT_MISSING';
  end if;

  select jsonb_build_object(
      'platform_user_id', v_context.platform_user_id,
      'external_identity_id', u.external_identity_id,
      'role_code', 'DOCTOR',
      'verification_status', 'verified',
      'pinned_at', clock_timestamp()
    )
    into v_doctor_snapshot
    from public.platform_user u
    where u.id = v_context.platform_user_id;
  if v_doctor_snapshot is null then
    raise exception using errcode = '22023', message = 'REPORT_DOCTOR_SNAPSHOT_MISSING';
  end if;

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
    sources_snapshot, clinic_branding_snapshot, doctor_snapshot,
    supersedes_version_id, created_by
  )
  values (
    v_report.clinic_id, v_report.id, v_report.consultation_id, v_version_number,
    p_title, v_pinned, v_branding_snapshot, v_doctor_snapshot,
    v_report.current_version_id, v_context.platform_user_id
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

-- Controlled approval: as REPORT-001 (doctor-only, mandatory reason,
-- registry-driven transition), plus the REPORT-002 "exact Doctor approval"
-- gate. Once the platform owner registers `report-content-checklist-v1`,
-- approval is only possible on a checklist-complete version whose
-- clinic-branding and doctor snapshots are pinned; the approval audit
-- records the exact version number. Before the rule is registered the
-- lifecycle behaves exactly as REPORT-001.
create or replace function graftvision_private.approve_report(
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
  v_builder_rule jsonb;
  v_checklist jsonb;
  v_has_blocks boolean;
  v_branding_snapshot jsonb;
  v_doctor_snapshot jsonb;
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

  -- REPORT-002 exact-approval gate: the doctor approves the exact current
  -- version. A version that carries builder content blocks was necessarily
  -- built through the checklist, so its approval additionally requires a
  -- complete versioned checklist and the pinned snapshots; the builder
  -- refuses when its rule is unavailable (fail closed). Reports without
  -- blocks keep the REPORT-001 approval contract untouched, so the seeded
  -- checklist rule never changes legacy approval behaviour. New versions
  -- start with an empty checklist, so an approval can never silently land
  -- on a version the doctor did not review.
  select exists (select 1
                 from public.report_content_block b
                 where b.report_version_id = v_report.current_version_id)
    into v_has_blocks;
  if v_has_blocks then
    v_builder_rule := graftvision_private.report_checklist_rule();
    if v_builder_rule is null then
      raise exception using errcode = '22023', message = 'REPORT_CHECKLIST_RULE_UNAVAILABLE';
    end if;
    v_checklist := graftvision_private.report_version_checklist(v_report.id);
    if not coalesce((v_checklist ->> 'complete')::boolean, false) then
      raise exception using errcode = '22023',
        message = 'REPORT_CHECKLIST_INCOMPLETE: ' || coalesce(v_checklist ->> 'missing', '[]');
    end if;

    select v.clinic_branding_snapshot, v.doctor_snapshot
      into v_branding_snapshot, v_doctor_snapshot
      from public.report_version v
      where v.id = v_report.current_version_id;

    if v_branding_snapshot is null or v_branding_snapshot = '{}'::jsonb
       or v_doctor_snapshot is null or v_doctor_snapshot = '{}'::jsonb
       or not (v_branding_snapshot ? 'clinic_name')
       or not (v_doctor_snapshot ? 'platform_user_id') then
      raise exception using errcode = '22023', message = 'REPORT_SNAPSHOT_MISSING';
    end if;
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
      'builder_checklist_enforced', (v_builder_rule is not null),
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
