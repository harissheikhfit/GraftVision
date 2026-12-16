-- GraftVision migration
-- Task: AI-PLAN-001
-- Purpose: AI-assisted planning proposal ledger. Deterministic, provisional
--   AI outputs (graft estimates, donor assessments, hairline suggestions) are
--   stored as proposed suggestions with full assumptions and provenance.
--   A verified Doctor records exactly one decision (accepted / modified /
--   rejected) per proposal; accepted/modified proposals may then be imported
--   to preliminary measurements and draft curves only. Proposals may carry
--   canonical zone overlays for the 3D viewer (AI-PLAN-004). Manual edits to
--   a proposed proposal mint a superseding proposal (AI-PLAN-005).
--   Doctor corrections are captured append-only as training-data-only
--   feedback (AI-PLAN-007). AI output never becomes clinical state directly
--   (docs/AI_ASSISTED_PLANNING.md, AI-PRINCIPLE-001).
-- Created UTC: 20260928132200
-- Compatibility: Additive only. No role or permission catalogue changes. Audit
--   action and resource catalogues are extended additively for the AI planning
--   domain. No existing function or table is modified; is_valid_audit_action
--   and is_valid_audit_resource_type are replaced with superset definitions,
--   exactly as prior domain migrations do.
-- Security: propose_ai_planning requires an active clinic membership in the
--   request clinic; decide_ai_planning_proposal and
--   mark_ai_planning_proposal_imported assert verified Doctor authority in the
--   clinic (same join pattern as assert_approval_doctor_authority); tenant
--   derives from trusted session context; RLS is forced with deny-all; the
--   controlled functions are SECURITY DEFINER with a pinned empty search path
--   and revoked public execution; direct table mutation is denied by a
--   controlled trigger.
-- Transaction and locks: Proposal rows are locked FOR UPDATE before decision
--   and import; a unique constraint on ai_planning_proposal_decision.proposal_id
--   and a unique constraint on ai_planning_proposal_import.proposal_id serialize
--   exactly-one decision and exactly-one import per proposal; idempotency keys
--   make operation retries safe.
-- Tenant and RLS impact: New clinic-owned tables carry clinic_id, force RLS,
--   and grant no ordinary access. Child tables reference (clinic_id, proposal_id)
--   so rows cannot escape the proposal's clinic. Proposals can never reference
--   another clinic's consultation or patient.
-- Data impact: New tables only; no backfill; no existing rows touched.
-- Verification: supabase/tests/database/ai_planning_proposals.test.sql (pgTAP);
--   tooling/verify-ai-planning-policy.mjs; Docker execution pending on the owner MacBook.
-- graftvision:dangerous-sql-approved task=AI-PLAN-001
-- graftvision:dangerous-sql-reason Controlled proposal lifecycle transitions
--   (propose/decide/import), item inserts, and audit writes guarded by active
--   clinic membership, verified Doctor authority, proposal row locks, and
--   idempotency keys.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Decisions and imports are immutable once written; audit history is preserved.
--
-- Isolation boundary (same rule as MEASURE-001): this migration does NOT copy
-- the REGION-001 taxonomy. Regions are referenced opaquely by version id only,
-- via input_ref/source ids supplied by the caller.

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'audit.correct', 'audit.create', 'authority.cross_scope_denied', 'authority.scope_change',
    'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_view', 'clinic.create', 'clinic.inactivate', 'clinic.onboarding_attest',
    'clinic.onboarding_blocked', 'clinic.onboarding_ready', 'clinic.onboarding_reopened',
    'clinic.read', 'clinic.reactivate', 'clinic.settings_conflict', 'clinic.settings_update',
    'clinic.settings_view', 'clinic.suspend', 'consultation.concurrency_conflict',
    'consultation.create', 'consultation.doctor_assign', 'consultation.doctor_reassign',
    'consultation.status_change', 'consultation.complete', 'consultation.reopen',
    'clinical_history.version_create', 'clinical_history.material_amend',
    'clinical_history.submit_review', 'clinical_history.doctor_review',
    'clinical_history.amendment_request', 'clinical_history.supersede', 'clinical_history.retract',
    'doctor_private_note.create', 'doctor_private_note.amend', 'doctor_private_note.retract',
    'doctor_private_note.sensitive_read', 'doctor.verification.expired',
    'doctor.verification.pending', 'doctor.verification.rejected', 'doctor.verification.revoked',
    'doctor.verification.verified', 'invitation.accept', 'invitation.create', 'invitation.resend',
    'invitation.revoke', 'membership.create', 'membership.deactivate', 'membership.read',
    'membership.reactivate', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change', 'platform.admin',
    'role.assign', 'role.remove', 'session.create', 'session.deny_inactive_user', 'session.end',
    'session.expire_absolute', 'session.expire_idle', 'session.lock', 'session.logout_after_lock',
    'session.reauthentication_failed', 'session.revoke_authorization_change',
    'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.unlock', 'storage_key.validate', 'system.migration',
    'user.deactivate', 'user.reactivate', 'preliminary_assessment.version_create',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.supersede',
    'preliminary_assessment.retract', 'planning.finalized', 'planning.invalidated',
    'scan_session.create', 'scan_session.complete', 'scan_session.expire', 'scan_session.pair',
    'scan_session.revoke', 'scan_session.transition', 'scan_capture.upload_completed',
    'scan_capture.asset_superseded', 'scan_capture.preview_accessed', 'scan_quality.validation_saved',
    'scan_quality.retake_requested', 'scan_quality.override_recorded',
    'scan_quality.analyzer_handoff_created', 'reconstruction.manifest_created',
    'reconstruction.job_created', 'reconstruction.job_claimed', 'reconstruction.job_progressed',
    'reconstruction.job_retried', 'reconstruction.job_succeeded', 'reconstruction.job_failed',
    'reconstruction.job_cancelled', 'reconstruction.input_accessed',
    'reconstruction.asset_normalized', 'reconstruction.prepared_manifest_created',
    'reconstruction.preparation_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.execution_failed',
    'reconstruction.artifact_recorded', 'reconstruction.output_manifest_created',
    'region.version_created', 'ai_map.proposal_created', 'ai_map.proposal_completed',
    'ai_map.proposal_failed', 'ai_map.proposal_imported', 'ai_map.annotation_accepted',
    'ai_map.annotation_rejected',
    'approval.submitted', 'approval.approved', 'approval.rejected', 'approval.amended',
    'approval.superseded', 'measurement.version_created',
    'ai_planning.propose', 'ai_planning.decide', 'ai_planning.import',
    'ai_planning.feedback', 'ai_planning.supersede'
  );
$$;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'audit_event', 'application_session', 'clinic', 'clinic_invitation',
    'clinic_membership', 'clinic_membership_role', 'consultation',
    'consultation_assignment', 'clinical_history', 'doctor_private_note',
    'doctor_verification', 'patient', 'patient_privacy_acknowledgement',
    'platform_user', 'platform_user_role', 'storage_object_key', 'system',
    'preliminary_assessment', 'consultation_lifecycle_event', 'scan_session',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_analyzer_handoff',
    'reconstruction_input_manifest', 'reconstruction_job', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'reconstruction_artifact', 'reconstruction_output_manifest',
    'ai_map_proposal_package', 'model_annotation_package', 'approval_request',
    'measurement', 'measurement_version',
    'ai_planning_proposal', 'ai_planning_proposal_decision', 'ai_planning_proposal_import'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

create table public.ai_planning_proposal (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  consultation_id uuid not null,
  patient_id uuid,
  kind text not null check (kind in ('graft_estimate', 'donor_assessment', 'hairline_suggestion')),
  status text not null default 'proposed' check (status in (
    'proposed', 'accepted', 'modified', 'rejected', 'imported', 'superseded'
  )),
  assumptions jsonb not null check (jsonb_typeof(assumptions) = 'object'),
  provenance jsonb not null check (jsonb_typeof(provenance) = 'object'),
  input_ref jsonb not null default '{}'::jsonb check (jsonb_typeof(input_ref) = 'object'),
  superseded_by_proposal_id uuid references public.ai_planning_proposal(id),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique (clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  foreign key (clinic_id, patient_id) references public.patient(clinic_id, id)
);

comment on table public.ai_planning_proposal is
  'AI-PLAN-001 provisional proposal envelope. AI output is always provisional; there is deliberately no ''approved'' status — a doctor accepting a suggestion is not a clinical approval.';

create table public.ai_planning_proposal_item (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  proposal_id uuid not null,
  item_kind text not null check (item_kind <> ''),
  label text not null check (label <> ''),
  value_min numeric,
  value_max numeric,
  unit_code text,
  curve_points jsonb check (curve_points is null or jsonb_typeof(curve_points) = 'array'),
  display_note text not null check (display_note <> ''),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, proposal_id) references public.ai_planning_proposal(clinic_id, id) on delete cascade,
  check (value_min is null or value_min >= 0),
  check (value_max is null or value_max >= 0),
  check (value_min is null or value_max is null or value_min <= value_max),
  constraint ai_planning_proposal_item_range_xor_curve check (
    ((value_min is not null or value_max is not null) and curve_points is null)
    or ((value_min is null and value_max is null) and curve_points is not null)
  )
);

comment on table public.ai_planning_proposal_item is
  'AI-PLAN-001 proposal line items: ranges (value_min/value_max) or curve variants (curve_points). Every item carries a display_note with the provisional labeling.';
create table public.ai_planning_proposal_decision (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  proposal_id uuid not null unique,
  decision text not null check (decision in ('accepted', 'rejected', 'modified')),
  decided_by_provider uuid not null references public.platform_user(id),
  decision_reason text check (
    decision_reason is null
    or (decision_reason <> '' and octet_length(convert_to(decision_reason, 'UTF8')) <= 2000)
  ),
  modified_values jsonb check (modified_values is null or jsonb_typeof(modified_values) = 'object'),
  decided_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, proposal_id) references public.ai_planning_proposal(clinic_id, id) on delete cascade
);

comment on table public.ai_planning_proposal_decision is
  'AI-PLAN-001 exactly one Doctor decision per proposal. Doctor corrections are preserved in modified_values alongside the original suggestion; silent replacement is prohibited.';

create table public.ai_planning_proposal_import (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  proposal_id uuid not null unique,
  imported_measurement_version_ids uuid[] not null default '{}'::uuid[],
  imported_curve_version_ids uuid[] not null default '{}'::uuid[],
  imported_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, proposal_id) references public.ai_planning_proposal(clinic_id, id) on delete cascade
);

comment on table public.ai_planning_proposal_import is
  'AI-PLAN-001 links an imported proposal to the preliminary measurement versions and draft curve versions its import created. Exactly one import record per proposal.';

create table public.ai_planning_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in ('propose', 'decide', 'import', 'supersede', 'feedback')),
  proposal_id uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  created_at timestamptz not null default clock_timestamp()
);

comment on table public.ai_planning_idempotency is
  'AI-PLAN-001 idempotency records for propose/decide/import/supersede/feedback; replays return the recorded proposal without mutating state.';

-- AI-PLAN-004 zone overlays for the 3D scalp viewer: donor / implantation /
-- front-hairline areas as closed boundary loops in normalized coordinates.
-- Colors are canonical clinical language, pinned by the
-- ai_planning_zone_overlay_canonical_color constraint — not a free choice.
create table public.ai_planning_zone_overlay (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  proposal_id uuid not null,
  zone_kind text not null check (zone_kind in ('donor_area', 'implantation_area', 'front_hairline')),
  label text not null check (label <> ''),
  color text not null check (color ~ '^#[0-9A-Fa-f]{6}$'),
  opacity numeric not null check (opacity > 0 and opacity <= 1),
  boundary_points jsonb not null check (jsonb_typeof(boundary_points) = 'array'),
  source_note text not null check (source_note <> ''),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, proposal_id) references public.ai_planning_proposal(clinic_id, id) on delete cascade,
  constraint ai_planning_zone_overlay_canonical_color check (
    (zone_kind = 'donor_area' and color = '#2F9E44')
    or (zone_kind = 'implantation_area' and color = '#1C7ED6')
    or (zone_kind = 'front_hairline' and color = '#F08C00')
  )
);

comment on table public.ai_planning_zone_overlay is
  'AI-PLAN-004 AI-suggested scalp zone overlays (donor green #2F9E44, implantation blue #1C7ED6, front hairline amber #F08C00). Provisional like every other proposal artifact; same decision gating.';

-- AI-PLAN-007 doctor-correction feedback capture (learning loop).
-- TRAINING-DATA CAPTURE ONLY: rows in this table feed future model/formula
-- improvement work. No model, formula default, or pipeline behavior may
-- change from this table without a separate approved task. Append-only.
create table public.ai_planning_feedback (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  consultation_id uuid not null,
  proposal_id uuid not null,
  item_id uuid,
  field_name text not null check (field_name <> ''),
  ai_value jsonb not null,
  doctor_value jsonb not null,
  decided_by_provider uuid not null references public.platform_user(id),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, proposal_id) references public.ai_planning_proposal(clinic_id, id) on delete cascade,
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id)
);

comment on table public.ai_planning_feedback is
  'AI-PLAN-007 append-only doctor-correction records. Training-data capture only — no auto-retraining; no model, formula default, or pipeline behavior changes from this table without a separate approved task.';
comment on column public.ai_planning_feedback.ai_value is
  'The AI-suggested value, recorded verbatim. Training data only; never feeds back into the estimator automatically.';
comment on column public.ai_planning_feedback.doctor_value is
  'The doctor-corrected value. Training data only; never feeds back into the estimator automatically.';

alter table public.ai_planning_proposal enable row level security;
alter table public.ai_planning_proposal force row level security;
alter table public.ai_planning_proposal_item enable row level security;
alter table public.ai_planning_proposal_item force row level security;
alter table public.ai_planning_proposal_decision enable row level security;
alter table public.ai_planning_proposal_decision force row level security;
alter table public.ai_planning_proposal_import enable row level security;
alter table public.ai_planning_proposal_import force row level security;
alter table public.ai_planning_idempotency enable row level security;
alter table public.ai_planning_idempotency force row level security;
alter table public.ai_planning_zone_overlay enable row level security;
alter table public.ai_planning_zone_overlay force row level security;
alter table public.ai_planning_feedback enable row level security;
alter table public.ai_planning_feedback force row level security;

revoke all on public.ai_planning_proposal, public.ai_planning_proposal_item,
  public.ai_planning_proposal_decision, public.ai_planning_proposal_import,
  public.ai_planning_idempotency, public.ai_planning_zone_overlay,
  public.ai_planning_feedback
from public, anon, authenticated;

create trigger ai_planning_proposal_controlled
before insert or update or delete on public.ai_planning_proposal
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger ai_planning_proposal_item_controlled
before insert or update or delete on public.ai_planning_proposal_item
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger ai_planning_proposal_decision_controlled
before insert or update or delete on public.ai_planning_proposal_decision
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger ai_planning_proposal_import_controlled
before insert or update or delete on public.ai_planning_proposal_import
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger ai_planning_idempotency_controlled
before insert or update or delete on public.ai_planning_idempotency
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger ai_planning_zone_overlay_controlled
before insert or update or delete on public.ai_planning_zone_overlay
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger ai_planning_feedback_controlled
before insert or update or delete on public.ai_planning_feedback
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

-- Append-only guard: feedback rows are never updated or deleted.
create function graftvision_private.enforce_ai_planning_feedback_append_only()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '42501', message = 'AI_PLAN_FEEDBACK_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_ai_planning_feedback_append_only()
from public, anon, authenticated;

create trigger ai_planning_feedback_append_only
before update or delete on public.ai_planning_feedback
for each row execute function graftvision_private.enforce_ai_planning_feedback_append_only();

create index ai_planning_proposal_context_idx
  on public.ai_planning_proposal (clinic_id, consultation_id, status);

create index ai_planning_proposal_item_proposal_idx
  on public.ai_planning_proposal_item (clinic_id, proposal_id);

create index ai_planning_zone_overlay_proposal_idx
  on public.ai_planning_zone_overlay (clinic_id, proposal_id);

create index ai_planning_feedback_proposal_idx
  on public.ai_planning_feedback (clinic_id, proposal_id);

-- Doctor authority assertion for the AI planning domain: identical semantics
-- to assert_approval_doctor_authority (active user, active clinic, active
-- membership, verified non-expired Doctor verification in the request clinic).
create function graftvision_private.assert_ai_planning_doctor_authority(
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
    raise exception using errcode = '42501', message = 'AI_PLAN_NOT_DOCTOR_AUTHORIZED';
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
    raise exception using errcode = '42501', message = 'AI_PLAN_NOT_DOCTOR_AUTHORIZED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_ai_planning_doctor_authority(uuid, uuid)
from public, anon, authenticated;

-- Any active clinic member (Doctor or staff preparing) may propose; only a
-- verified Doctor may decide or import.
create function graftvision_private.assert_ai_planning_clinic_member(
  p_session_id uuid,
  p_provider_identity_id uuid,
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
    raise exception using errcode = '42501', message = 'AI_PLAN_MEMBER_DENIED';
  end if;

  return query
  select u.id, m.id
  from public.application_session s
  join public.platform_user u on u.id = s.platform_user_id
  join public.clinic c on c.id = s.clinic_id
  join public.clinic_membership m
    on m.platform_user_id = u.id
    and m.clinic_id = s.clinic_id
  where s.id = p_session_id
    and s.platform_user_id = v_actor_id
    and s.platform_user_id = p_provider_identity_id
    and s.authority_scope = 'clinic'
    and s.clinic_id = p_clinic_id
    and u.status = 'active'
    and c.status = 'active'
    and m.membership_status = 'active';

  if not found then
    raise exception using errcode = '42501', message = 'AI_PLAN_MEMBER_DENIED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_ai_planning_clinic_member(uuid, uuid, uuid)
from public, anon, authenticated;

create function graftvision_private.propose_ai_planning(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_consultation_id uuid,
  p_patient_id uuid,
  p_kind text,
  p_assumptions jsonb,
  p_provenance jsonb,
  p_input_ref jsonb,
  p_items jsonb,
  p_overlays jsonb,
  p_idempotency_key uuid
)
returns table (proposal_id uuid, proposal_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_existing public.ai_planning_idempotency%rowtype;
  v_items jsonb := coalesce(p_items, '[]'::jsonb);
  v_item jsonb;
  v_item_label text;
  v_item_note text;
  v_overlays jsonb := coalesce(p_overlays, '[]'::jsonb);
  v_overlay jsonb;
  v_zone_kind text;
  v_overlay_color text;
  v_point jsonb;
  v_payload_hash text;
  v_proposal_id uuid;
begin
  select * into v_actor
  from graftvision_private.assert_ai_planning_clinic_member(
    p_session_id, p_provider_identity_id, p_clinic_id
  );

  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_IDEMPOTENCY_REQUIRED';
  end if;

  if p_kind not in ('graft_estimate', 'donor_assessment', 'hairline_suggestion') then
    raise exception using errcode = '22023', message = 'AI_PLAN_KIND_INVALID';
  end if;

  if p_assumptions is null or jsonb_typeof(p_assumptions) <> 'object' then
    raise exception using errcode = '22023', message = 'AI_PLAN_ASSUMPTIONS_INVALID';
  end if;

  if p_provenance is null or jsonb_typeof(p_provenance) <> 'object' then
    raise exception using errcode = '22023', message = 'AI_PLAN_PROVENANCE_INVALID';
  end if;

  if p_input_ref is not null and jsonb_typeof(p_input_ref) <> 'object' then
    raise exception using errcode = '22023', message = 'AI_PLAN_INPUT_REF_INVALID';
  end if;

  if jsonb_typeof(v_items) <> 'array' or jsonb_array_length(v_items) < 1 then
    raise exception using errcode = '22023', message = 'AI_PLAN_ITEMS_INVALID';
  end if;

  for v_item in select * from jsonb_array_elements(v_items)
  loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception using errcode = '22023', message = 'AI_PLAN_ITEM_INVALID';
    end if;
    v_item_label := nullif(trim(coalesce(v_item ->> 'item_kind', '')), '');
    v_item_note := nullif(trim(coalesce(v_item ->> 'display_note', '')), '');
    if v_item_label is null
      or nullif(trim(coalesce(v_item ->> 'label', '')), '') is null
      or v_item_note is null
    then
      raise exception using errcode = '22023', message = 'AI_PLAN_ITEM_INVALID';
    end if;
    if (v_item ->> 'value_min') is not null and (v_item ->> 'value_min')::numeric < 0 then
      raise exception using errcode = '22023', message = 'AI_PLAN_ITEM_INVALID';
    end if;
    if (v_item ->> 'value_max') is not null and (v_item ->> 'value_max')::numeric < 0 then
      raise exception using errcode = '22023', message = 'AI_PLAN_ITEM_INVALID';
    end if;
    if (v_item ->> 'value_min') is not null
      and (v_item ->> 'value_max') is not null
      and (v_item ->> 'value_min')::numeric > (v_item ->> 'value_max')::numeric
    then
      raise exception using errcode = '22023', message = 'AI_PLAN_ITEM_INVALID';
    end if;
    if jsonb_typeof(v_item -> 'curve_points') not in ('array', 'null') then
      raise exception using errcode = '22023', message = 'AI_PLAN_ITEM_INVALID';
    end if;
  end loop;

  -- Zone overlays (AI-PLAN-004). Colors are canonical clinical language:
  -- derived server-side from zone_kind; a client-supplied color that does
  -- not match is rejected.
  if jsonb_typeof(v_overlays) <> 'array' then
    raise exception using errcode = '22023', message = 'AI_PLAN_OVERLAYS_INVALID';
  end if;

  for v_overlay in select * from jsonb_array_elements(v_overlays)
  loop
    if jsonb_typeof(v_overlay) <> 'object' then
      raise exception using errcode = '22023', message = 'AI_PLAN_OVERLAY_INVALID';
    end if;
    v_zone_kind := v_overlay ->> 'zone_kind';
    if v_zone_kind = 'donor_area' then
      v_overlay_color := '#2F9E44';
    elsif v_zone_kind = 'implantation_area' then
      v_overlay_color := '#1C7ED6';
    elsif v_zone_kind = 'front_hairline' then
      v_overlay_color := '#F08C00';
    else
      raise exception using errcode = '22023', message = 'AI_PLAN_OVERLAY_INVALID';
    end if;
    if nullif(trim(coalesce(v_overlay ->> 'label', '')), '') is null
      or nullif(trim(coalesce(v_overlay ->> 'source_note', '')), '') is null
    then
      raise exception using errcode = '22023', message = 'AI_PLAN_OVERLAY_INVALID';
    end if;
    if (v_overlay ->> 'color') is not null
      and upper(v_overlay ->> 'color') <> upper(v_overlay_color)
    then
      raise exception using errcode = '22023', message = 'AI_PLAN_OVERLAY_COLOR_MISMATCH';
    end if;
    if jsonb_typeof(v_overlay -> 'boundary_points') <> 'array'
      or jsonb_array_length(v_overlay -> 'boundary_points') < 3
    then
      raise exception using errcode = '22023', message = 'AI_PLAN_OVERLAY_INVALID';
    end if;
    for v_point in select * from jsonb_array_elements(v_overlay -> 'boundary_points')
    loop
      if jsonb_typeof(v_point) <> 'object'
        or (v_point ->> 'x') is null
        or (v_point ->> 'y') is null
        or (v_point ->> 'z') is null
      then
        raise exception using errcode = '22023', message = 'AI_PLAN_OVERLAY_INVALID';
      end if;
    end loop;
  end loop;

  perform 1
  from public.consultation
  where id = p_consultation_id and clinic_id = p_clinic_id;
  if not found then
    raise exception using errcode = '42501', message = 'AI_PLAN_CONSULTATION_MISMATCH';
  end if;

  if p_patient_id is not null then
    perform 1
    from public.patient
    where id = p_patient_id and clinic_id = p_clinic_id;
    if not found then
      raise exception using errcode = '42501', message = 'AI_PLAN_PATIENT_MISMATCH';
    end if;
  end if;

  v_payload_hash := encode(extensions.digest(
    p_clinic_id::text || '|' || p_consultation_id::text || '|' || coalesce(p_patient_id::text, '') || '|' ||
    p_kind || '|' || p_assumptions::text || '|' || p_provenance::text || '|' ||
    coalesce(p_input_ref::text, '{}') || '|' || v_items::text || '|' || v_overlays::text,
    'sha256'
  ), 'hex');

  select * into v_existing
  from public.ai_planning_idempotency
  where idempotency_key = p_idempotency_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query
    select v_existing.proposal_id,
           (select status from public.ai_planning_proposal where id = v_existing.proposal_id),
           false;
    return;
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  insert into public.ai_planning_proposal (
    clinic_id, consultation_id, patient_id, kind, status,
    assumptions, provenance, input_ref
  ) values (
    p_clinic_id, p_consultation_id, p_patient_id, p_kind, 'proposed',
    p_assumptions, p_provenance, coalesce(p_input_ref, '{}'::jsonb)
  )
  returning id into v_proposal_id;

  for v_item in select * from jsonb_array_elements(v_items)
  loop
    insert into public.ai_planning_proposal_item (
      clinic_id, proposal_id, item_kind, label,
      value_min, value_max, unit_code, curve_points, display_note
    ) values (
      p_clinic_id, v_proposal_id,
      v_item ->> 'item_kind',
      v_item ->> 'label',
      nullif(v_item ->> 'value_min', '')::numeric,
      nullif(v_item ->> 'value_max', '')::numeric,
      nullif(v_item ->> 'unit_code', ''),
      case
        when jsonb_typeof(v_item -> 'curve_points') = 'array'
        then v_item -> 'curve_points'
        else null
      end,
      v_item ->> 'display_note'
    );
  end loop;

  -- Overlay colors are derived server-side from zone_kind (canonical
  -- clinical language); the client-supplied color, if any, was already
  -- validated above and is never trusted here.
  for v_overlay in select * from jsonb_array_elements(v_overlays)
  loop
    v_zone_kind := v_overlay ->> 'zone_kind';
    if v_zone_kind = 'donor_area' then
      v_overlay_color := '#2F9E44';
    elsif v_zone_kind = 'implantation_area' then
      v_overlay_color := '#1C7ED6';
    else
      v_overlay_color := '#F08C00';
    end if;
    insert into public.ai_planning_zone_overlay (
      clinic_id, proposal_id, zone_kind, label, color, opacity,
      boundary_points, source_note
    ) values (
      p_clinic_id, v_proposal_id, v_zone_kind,
      v_overlay ->> 'label', v_overlay_color, 0.35,
      v_overlay -> 'boundary_points', v_overlay ->> 'source_note'
    );
  end loop;

  insert into public.ai_planning_idempotency (
    idempotency_key, clinic_id, actor_platform_user_id, request_family,
    proposal_id, payload_hash
  ) values (
    p_idempotency_key, p_clinic_id, v_actor.platform_user_id, 'propose',
    v_proposal_id, v_payload_hash
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'ai_planning.propose',
    'ai_planning_proposal', v_proposal_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'ai_planning.propose',
      'new_status', 'proposed'
    )
  );

  return query select v_proposal_id, 'proposed'::text, true;
end;
$$;

revoke all on function graftvision_private.propose_ai_planning(uuid, uuid, uuid, uuid, uuid, text, jsonb, jsonb, jsonb, jsonb, jsonb, uuid)
from public, anon, authenticated;

create function graftvision_private.decide_ai_planning_proposal(
  p_session_id uuid,
  p_clinic_id uuid,
  p_proposal_id uuid,
  p_decision text,
  p_decision_reason text,
  p_modified_values jsonb,
  p_idempotency_key uuid
)
returns table (proposal_id uuid, proposal_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_proposal public.ai_planning_proposal%rowtype;
  v_existing public.ai_planning_idempotency%rowtype;
  v_reason text := nullif(trim(coalesce(p_decision_reason, '')), '');
  v_payload_hash text;
begin
  select * into v_actor
  from graftvision_private.assert_ai_planning_doctor_authority(p_session_id, p_clinic_id);

  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_IDEMPOTENCY_REQUIRED';
  end if;

  select * into strict v_proposal
  from public.ai_planning_proposal
  where id = p_proposal_id
  for update;

  if v_proposal.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'AI_PLAN_ACCESS_DENIED';
  end if;

  if p_decision not in ('accepted', 'rejected', 'modified') then
    raise exception using errcode = '22023', message = 'AI_PLAN_DECISION_INVALID';
  end if;

  if p_modified_values is not null and jsonb_typeof(p_modified_values) <> 'object' then
    raise exception using errcode = '22023', message = 'AI_PLAN_MODIFIED_VALUES_INVALID';
  end if;

  v_payload_hash := encode(extensions.digest(
    p_proposal_id::text || '|' || p_decision || '|' || coalesce(v_reason, '') || '|' ||
    coalesce(p_modified_values::text, '{}'),
    'sha256'
  ), 'hex');

  select * into v_existing
  from public.ai_planning_idempotency
  where idempotency_key = p_idempotency_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query
    select v_existing.proposal_id,
           (select status from public.ai_planning_proposal where id = v_existing.proposal_id),
           false;
    return;
  end if;

  if v_proposal.status <> 'proposed' then
    raise exception using errcode = '22023', message = 'AI_PLAN_NOT_PROPOSED';
  end if;

  if p_decision in ('rejected', 'modified') and v_reason is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_REASON_REQUIRED';
  end if;

  if v_reason is not null and octet_length(convert_to(v_reason, 'UTF8')) > 2000 then
    raise exception using errcode = '22023', message = 'AI_PLAN_REASON_INVALID';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  insert into public.ai_planning_proposal_decision (
    clinic_id, proposal_id, decision, decided_by_provider,
    decision_reason, modified_values
  ) values (
    p_clinic_id, p_proposal_id, p_decision, v_actor.platform_user_id,
    v_reason, p_modified_values
  );

  update public.ai_planning_proposal
  set status = p_decision,
      updated_at = clock_timestamp()
  where id = p_proposal_id;

  insert into public.ai_planning_idempotency (
    idempotency_key, clinic_id, actor_platform_user_id, request_family,
    proposal_id, payload_hash
  ) values (
    p_idempotency_key, p_clinic_id, v_actor.platform_user_id, 'decide',
    p_proposal_id, v_payload_hash
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'ai_planning.decide',
    'ai_planning_proposal', p_proposal_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'ai_planning.decide',
      'previous_status', 'proposed',
      'new_status', p_decision
    )
  );

  return query select p_proposal_id, p_decision::text, true;
end;
$$;

revoke all on function graftvision_private.decide_ai_planning_proposal(uuid, uuid, uuid, text, text, jsonb, uuid)
from public, anon, authenticated;

create function graftvision_private.mark_ai_planning_proposal_imported(
  p_session_id uuid,
  p_clinic_id uuid,
  p_proposal_id uuid,
  p_imported_measurement_version_ids uuid[],
  p_imported_curve_version_ids uuid[],
  p_idempotency_key uuid
)
returns table (proposal_id uuid, proposal_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_proposal public.ai_planning_proposal%rowtype;
  v_existing public.ai_planning_idempotency%rowtype;
  v_measurement_ids uuid[] := coalesce(p_imported_measurement_version_ids, '{}'::uuid[]);
  v_curve_ids uuid[] := coalesce(p_imported_curve_version_ids, '{}'::uuid[]);
  v_payload_hash text;
begin
  select * into v_actor
  from graftvision_private.assert_ai_planning_doctor_authority(p_session_id, p_clinic_id);

  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_IDEMPOTENCY_REQUIRED';
  end if;

  select * into strict v_proposal
  from public.ai_planning_proposal
  where id = p_proposal_id
  for update;

  if v_proposal.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'AI_PLAN_ACCESS_DENIED';
  end if;

  v_payload_hash := encode(extensions.digest(
    p_proposal_id::text || '|' || v_measurement_ids::text || '|' || v_curve_ids::text,
    'sha256'
  ), 'hex');

  select * into v_existing
  from public.ai_planning_idempotency
  where idempotency_key = p_idempotency_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query
    select v_existing.proposal_id,
           (select status from public.ai_planning_proposal where id = v_existing.proposal_id),
           false;
    return;
  end if;

  -- Rejected, superseded, proposed, and already-imported proposals can never import.
  if v_proposal.status not in ('accepted', 'modified') then
    raise exception using errcode = '22023', message = 'AI_PLAN_NOT_IMPORTABLE';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  insert into public.ai_planning_proposal_import (
    clinic_id, proposal_id, imported_measurement_version_ids, imported_curve_version_ids
  ) values (
    p_clinic_id, p_proposal_id, v_measurement_ids, v_curve_ids
  );

  update public.ai_planning_proposal
  set status = 'imported',
      updated_at = clock_timestamp()
  where id = p_proposal_id;

  insert into public.ai_planning_idempotency (
    idempotency_key, clinic_id, actor_platform_user_id, request_family,
    proposal_id, payload_hash
  ) values (
    p_idempotency_key, p_clinic_id, v_actor.platform_user_id, 'import',
    p_proposal_id, v_payload_hash
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'ai_planning.import',
    'ai_planning_proposal', p_proposal_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'ai_planning.import',
      'previous_status', v_proposal.status,
      'new_status', 'imported'
    )
  );

  return query select p_proposal_id, 'imported'::text, true;
end;
$$;

revoke all on function graftvision_private.mark_ai_planning_proposal_imported(uuid, uuid, uuid, uuid[], uuid[], uuid)
from public, anon, authenticated;

-- Controlled read for the proposal review UI and the import orchestrator.
-- RLS denies ordinary reads; any active clinic member may review a proposal.
create function graftvision_private.read_ai_planning_proposal(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_proposal_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_envelope jsonb;
begin
  select * into v_actor
  from graftvision_private.assert_ai_planning_clinic_member(
    p_session_id, p_provider_identity_id, p_clinic_id
  );

  select jsonb_build_object(
    'proposal', to_jsonb(p),
    'items', coalesce((
      select jsonb_agg(to_jsonb(i) order by i.created_at, i.id)
      from public.ai_planning_proposal_item i
      where i.proposal_id = p.id
    ), '[]'::jsonb),
    'decision', (
      select to_jsonb(d)
      from public.ai_planning_proposal_decision d
      where d.proposal_id = p.id
    ),
    'import', (
      select to_jsonb(im)
      from public.ai_planning_proposal_import im
      where im.proposal_id = p.id
    ),
    'overlays', coalesce((
      select jsonb_agg(to_jsonb(o) order by o.created_at, o.id)
      from public.ai_planning_zone_overlay o
      where o.proposal_id = p.id
    ), '[]'::jsonb)
  ) into v_envelope
  from public.ai_planning_proposal p
  where p.id = p_proposal_id
    and p.clinic_id = p_clinic_id;

  if v_envelope is null then
    raise exception using errcode = '42501', message = 'AI_PLAN_ACCESS_DENIED';
  end if;

  return v_envelope;
end;
$$;

revoke all on function graftvision_private.read_ai_planning_proposal(uuid, uuid, uuid, uuid)
from public, anon, authenticated;

-- AI-PLAN-007: append-only doctor-correction feedback capture.
-- Training-data capture only: no auto-retraining; no model, formula
-- default, or pipeline behavior changes from this table without a
-- separate approved task.
create function graftvision_private.record_ai_planning_feedback(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_consultation_id uuid,
  p_proposal_id uuid,
  p_item_id uuid,
  p_field_name text,
  p_ai_value jsonb,
  p_doctor_value jsonb,
  p_idempotency_key uuid
)
returns table (feedback_id uuid, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_existing public.ai_planning_idempotency%rowtype;
  v_proposal public.ai_planning_proposal%rowtype;
  v_payload_hash text;
  v_feedback_id uuid;
  v_field_name text := nullif(trim(coalesce(p_field_name, '')), '');
begin
  select * into v_actor
  from graftvision_private.assert_ai_planning_clinic_member(
    p_session_id, p_provider_identity_id, p_clinic_id
  );

  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_IDEMPOTENCY_REQUIRED';
  end if;

  if v_field_name is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_FEEDBACK_FIELD_INVALID';
  end if;

  if p_ai_value is null or p_doctor_value is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_FEEDBACK_VALUE_INVALID';
  end if;

  select * into strict v_proposal
  from public.ai_planning_proposal
  where id = p_proposal_id;

  if v_proposal.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'AI_PLAN_ACCESS_DENIED';
  end if;

  if v_proposal.consultation_id <> p_consultation_id then
    raise exception using errcode = '42501', message = 'AI_PLAN_CONSULTATION_MISMATCH';
  end if;

  if p_item_id is not null then
    perform 1
    from public.ai_planning_proposal_item
    where id = p_item_id and proposal_id = p_proposal_id;
    if not found then
      raise exception using errcode = '22023', message = 'AI_PLAN_FEEDBACK_ITEM_MISMATCH';
    end if;
  end if;

  v_payload_hash := encode(extensions.digest(
    p_proposal_id::text || '|' || coalesce(p_item_id::text, '') || '|' || v_field_name || '|' ||
    p_ai_value::text || '|' || p_doctor_value::text,
    'sha256'
  ), 'hex');

  select * into v_existing
  from public.ai_planning_idempotency
  where idempotency_key = p_idempotency_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select v_existing.proposal_id, false;
    return;
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  insert into public.ai_planning_feedback (
    clinic_id, consultation_id, proposal_id, item_id,
    field_name, ai_value, doctor_value, decided_by_provider
  ) values (
    p_clinic_id, p_consultation_id, p_proposal_id, p_item_id,
    v_field_name, p_ai_value, p_doctor_value, v_actor.platform_user_id
  )
  returning id into v_feedback_id;

  -- Idempotency tracks the feedback row in proposal_id for replay lookup.
  insert into public.ai_planning_idempotency (
    idempotency_key, clinic_id, actor_platform_user_id, request_family,
    proposal_id, payload_hash
  ) values (
    p_idempotency_key, p_clinic_id, v_actor.platform_user_id, 'feedback',
    v_feedback_id, v_payload_hash
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'ai_planning.feedback',
    'ai_planning_proposal', p_proposal_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'ai_planning.feedback',
      'new_status', v_proposal.status
    )
  );

  return query select v_feedback_id, true;
end;
$$;

revoke all on function graftvision_private.record_ai_planning_feedback(uuid, uuid, uuid, uuid, uuid, uuid, text, jsonb, jsonb, uuid)
from public, anon, authenticated;

-- AI-PLAN-005: manual edits to a proposed proposal mint a superseding
-- proposal. The old proposal moves proposed -> superseded; history is
-- preserved via superseded_by_proposal_id.
create function graftvision_private.supersede_ai_planning_proposal(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_proposal_id uuid,
  p_superseding_proposal_id uuid,
  p_idempotency_key uuid
)
returns table (proposal_id uuid, proposal_status text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor record;
  v_proposal public.ai_planning_proposal%rowtype;
  v_superseding public.ai_planning_proposal%rowtype;
  v_existing public.ai_planning_idempotency%rowtype;
  v_payload_hash text;
begin
  select * into v_actor
  from graftvision_private.assert_ai_planning_clinic_member(
    p_session_id, p_provider_identity_id, p_clinic_id
  );

  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'AI_PLAN_IDEMPOTENCY_REQUIRED';
  end if;

  if p_proposal_id = p_superseding_proposal_id then
    raise exception using errcode = '22023', message = 'AI_PLAN_SUPERSEDE_MISMATCH';
  end if;

  select * into strict v_proposal
  from public.ai_planning_proposal
  where id = p_proposal_id
  for update;

  if v_proposal.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'AI_PLAN_ACCESS_DENIED';
  end if;

  select * into strict v_superseding
  from public.ai_planning_proposal
  where id = p_superseding_proposal_id
  for update;

  if v_superseding.clinic_id <> p_clinic_id then
    raise exception using errcode = '42501', message = 'AI_PLAN_ACCESS_DENIED';
  end if;

  if v_superseding.status <> 'proposed' then
    raise exception using errcode = '22023', message = 'AI_PLAN_SUPERSEDE_MISMATCH';
  end if;

  v_payload_hash := encode(extensions.digest(
    p_proposal_id::text || '|' || p_superseding_proposal_id::text,
    'sha256'
  ), 'hex');

  select * into v_existing
  from public.ai_planning_idempotency
  where idempotency_key = p_idempotency_key;

  if found then
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query
    select v_existing.proposal_id,
           (select status from public.ai_planning_proposal where id = v_existing.proposal_id),
           false;
    return;
  end if;

  if v_proposal.status <> 'proposed' then
    raise exception using errcode = '22023', message = 'AI_PLAN_NOT_SUPERSEDABLE';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  update public.ai_planning_proposal
  set status = 'superseded',
      superseded_by_proposal_id = p_superseding_proposal_id,
      updated_at = clock_timestamp()
  where id = p_proposal_id;

  insert into public.ai_planning_idempotency (
    idempotency_key, clinic_id, actor_platform_user_id, request_family,
    proposal_id, payload_hash
  ) values (
    p_idempotency_key, p_clinic_id, v_actor.platform_user_id, 'supersede',
    p_proposal_id, v_payload_hash
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', p_clinic_id, v_actor.platform_user_id, 'user', 'ai_planning.supersede',
    'ai_planning_proposal', p_proposal_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'operation_code', 'ai_planning.supersede',
      'previous_status', 'proposed',
      'new_status', 'superseded'
    )
  );

  return query select p_proposal_id, 'superseded'::text, true;
end;
$$;

revoke all on function graftvision_private.supersede_ai_planning_proposal(uuid, uuid, uuid, uuid, uuid, uuid)
from public, anon, authenticated;
