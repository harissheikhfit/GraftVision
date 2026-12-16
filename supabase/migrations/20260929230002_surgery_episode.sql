-- ============================================================================
-- Task: SURGERY-001 — Surgery-day episode and preserved consultation reference
-- Created UTC: 20260929230002
--
-- graftvision:dangerous-sql-reason Controlled episode mutations: doctor-only security-definer functions create surgery episodes and advance their lifecycle while the consultation reference stays immutable; RLS is forced on the episode and idempotency ledgers and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=SURGERY-001
-- graftvision:corrective-plan Forward-fix through an additive migration; episode and audit history preserved.
-- Ordering: runs after 20260929230001_measurement_review.sql; carries the full
-- audit-action validator forward.
--
-- Depends on CONSULTATION-001 (consultation foundation), PATIENT-001/006
-- (patient lifecycle), APPROVAL-002 (formal plan approval with exact revision
-- pins), MEASURE-002 (review lifecycle).
--
-- Surgery-day episode:
--   * Doctor-only episode creation bound to one consultation and the exact
--     approved graft-plan revision (pinned approval snapshot);
--   * The original consultation is never mutated by episode operations;
--   * The patient must be active and non-archived at episode creation
--     (reopening an archived patient stays in the patient lifecycle domain);
--   * Episode lifecycle: scheduled -> in_progress -> completed, with
--     cancellation from scheduled/in_progress; completed/cancelled are terminal.
--
-- Clinical safety:
--   * Only an approved graft_plan_version approval may anchor an episode,
--     and the approved plan version must belong to the episode's
--     consultation lineage; unapproved or mismatched plan links fail closed.
--   * Episode transitions are doctor-only, audited, idempotent, and revision
--     guarded; they are gated by the versioned `surgery-transition-v1`
--     clinical rule (fail closed when unregistered) and require a mandatory
--     1-1000 char reason for lifecycle endings per that rule. No clinical
--     content is created or approved here.
-- Corrective plan: forward-fix through an additive migration; episode and audit history preserved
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
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed',
    'reconstruction.job_created', 'reconstruction.job_failed', 'reconstruction.job_progressed',
    'reconstruction.job_retried', 'reconstruction.job_succeeded', 'reconstruction.manifest_created',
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
    'shared_device.lock_stolen', 'surgery.episode_created', 'surgery.episode_transitioned'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Surgery episode: one episode per consultation, anchored to the exact
-- approved graft-plan revision. The consultation row is never written by
-- episode operations; its reference is preserved immutably here.
-- ---------------------------------------------------------------------------

create table public.surgery_episode (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  episode_date date not null,
  episode_state text not null default 'scheduled'
    check (episode_state in ('scheduled', 'in_progress', 'completed', 'cancelled')),
  preliminary_plan_link jsonb not null
    check (jsonb_typeof(preliminary_plan_link) = 'object'),
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  constraint surgery_episode_one_per_consultation unique (consultation_id)
);

alter table public.surgery_episode enable row level security;
alter table public.surgery_episode force row level security;
revoke all on public.surgery_episode from public, anon, authenticated;
create trigger surgery_episode_controlled
  before insert or update or delete on public.surgery_episode
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

comment on column public.surgery_episode.preliminary_plan_link is
  'SURGERY-001: pinned snapshot of the approved graft-plan approval (approval_request_id, resource_root_id, resource_id, source_revision, dependency_revisions).';

create table public.surgery_episode_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  consultation_id uuid not null references public.consultation(id),
  request_family text not null check (request_family in ('create', 'transition')),
  request_hash text not null,
  result_episode_id uuid references public.surgery_episode(id),
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.surgery_episode_idempotency enable row level security;
alter table public.surgery_episode_idempotency force row level security;
revoke all on public.surgery_episode_idempotency from public, anon, authenticated;
create trigger surgery_episode_idempotency_controlled
  before insert or update or delete on public.surgery_episode_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- graftvision:dangerous-sql-reason Controlled episode ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=SURGERY-001

-- ---------------------------------------------------------------------------
-- Surgery permissions: SURGERY-PERM-001 (episode write), SURGERY-PERM-002 (read).
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('SURGERY-PERM-001'),
  ('SURGERY-PERM-002')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'SURGERY-PERM-001'),
  ('DOCTOR', 'SURGERY-PERM-002')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Versioned clinical rule gating episode transitions (APPROVAL-004 registry).
-- The `surgery-transition-v1` rule is deliberately NOT seeded: the platform
-- owner registers it post-deploy, and every episode transition fails closed
-- without an effective rule. Dr Sheraz's condition #2: clinical rules,
-- invalidation criteria, and status transitions are centrally controlled and
-- versioned. The rule payload carries `transitions_requiring_reason`
-- (non-empty array of episode states), so even the mandatory-reason policy
-- is versioned rather than hard-coded.
-- ---------------------------------------------------------------------------

-- Loads the effective `surgery-transition-v1` clinical-rule payload, or NULL
-- when the transition rule is not registered. Every controlled episode
-- transition fails closed without it.
create function graftvision_private.surgery_transition_rule()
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
  where rule_key = 'surgery-transition-v1'
    and effective_to is null
  order by version desc
  limit 1;

  return v_payload;
end;
$$;

revoke all on function graftvision_private.surgery_transition_rule()
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Doctor-only episode creation anchored to the approved graft plan.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.create_surgery_episode(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_episode_date date,
  p_approval_request_id uuid,
  p_idempotency_key uuid
)
returns table (episode_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
  v_patient public.patient%rowtype;
  v_approval public.approval_request%rowtype;
  v_plan_version public.graft_plan_version%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.surgery_episode_idempotency%rowtype;
  v_episode_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_episode_date is null then
    raise exception using errcode = '22023', message = 'SURGERY_EPISODE_DATE_REQUIRED';
  end if;
  if p_approval_request_id is null then
    raise exception using errcode = '22023', message = 'SURGERY_PLAN_LINK_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into strict v_consultation from public.consultation where id = p_consultation_id for update;
  if v_consultation.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p_consultation_id, 'SURGERY-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  -- The patient must still be valid: active and non-archived. Reopening an
  -- archived patient stays in the patient lifecycle domain (PATIENT-006);
  -- the episode never reopens or mutates the patient.
  select * into strict v_patient from public.patient where id = v_consultation.patient_id;
  if v_patient.status <> 'active' or v_patient.archived_at is not null then
    raise exception using errcode = '25001', message = 'SURGERY_PATIENT_NOT_ACTIVE';
  end if;

  -- Exact preliminary plan link: only an approved graft-plan approval anchors
  -- an episode, and its revision pins are snapshotted immutably below. The
  -- approval row is locked so it cannot be amended or superseded between the
  -- check and the episode write.
  select * into strict v_approval from public.approval_request where id = p_approval_request_id for update;
  if v_approval.clinic_id <> v_context.clinic_id
     or v_approval.patient_id is distinct from v_consultation.patient_id
     or v_approval.resource_type <> 'graft_plan_version'
     or v_approval.approval_status <> 'approved' then
    raise exception using errcode = '25001', message = 'SURGERY_PLAN_LINK_INVALID';
  end if;

  -- Consultation-lineage validation: the approved plan version the episode
  -- executes must have been designed for THIS consultation, not merely the
  -- same patient. The plan row is locked so it cannot be reassigned between
  -- the check and the episode write.
  select * into strict v_plan_version
    from public.graft_plan_version
   where id = v_approval.resource_id
   for update;
  if v_plan_version.clinic_id <> v_context.clinic_id
     or v_plan_version.consultation_id <> p_consultation_id then
    raise exception using errcode = '25001', message = 'SURGERY_PLAN_LINEAGE_INVALID';
  end if;

  -- The hash covers the logical request identity only: one consultation, one
  -- episode date, one approved plan. Never the idempotency key itself.
  v_request_hash := encode(
    extensions.digest(
      'create|' || p_consultation_id::text || '|' || p_episode_date::text || '|' ||
      p_approval_request_id::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.surgery_episode_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_episode_id, v_existing.result_revision, false;
    return;
  end if;

  v_episode_id := gen_random_uuid();

  -- Satisfies the controlled-mutation triggers on surgery_episode and the
  -- episode idempotency ledger for the writes below.
  perform set_config('graftvision.consultation_controlled', 'on', true);

  insert into public.surgery_episode (
    id, clinic_id, patient_id, consultation_id, episode_date, episode_state,
    preliminary_plan_link, revision, created_by, updated_by
  ) values (
    v_episode_id, v_context.clinic_id, v_consultation.patient_id, p_consultation_id,
    p_episode_date, 'scheduled',
    jsonb_build_object(
      'approval_request_id', v_approval.id,
      'resource_root_id', v_approval.resource_root_id,
      'resource_id', v_approval.resource_id,
      'source_revision', v_approval.source_revision,
      'dependency_revisions', v_approval.dependency_revisions
    ),
    1, v_actor, v_actor
  );

  insert into public.surgery_episode_idempotency (
    idempotency_key, clinic_id, consultation_id, request_family, request_hash,
    result_episode_id, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_consultation_id,
    'create', v_request_hash, v_episode_id, 1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; episode and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'surgery.episode_created',
    'surgery_episode', v_episode_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'consultation_id', p_consultation_id,
      'episode_date', p_episode_date,
      'approval_request_id', v_approval.id,
      'plan_source_revision', v_approval.source_revision
    )
  );

  return query select v_episode_id, 1, true;
end;
$$;

revoke all on function graftvision_private.create_surgery_episode(uuid, uuid, uuid, date, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Episode lifecycle transitions (doctor-only, revision guarded, idempotent).
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.transition_surgery_episode(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_episode_id uuid,
  p_expected_revision integer,
  p_to_state text,
  p_reason text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_episode public.surgery_episode%rowtype;
  v_actor uuid;
  v_rule jsonb;
  v_reason_required boolean := false;
  v_request_hash text;
  v_existing public.surgery_episode_idempotency%rowtype;
  v_revision integer;
  v_allowed boolean := false;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'SURGERY_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'SURGERY_REVISION_INVALID';
  end if;
  if p_to_state not in ('scheduled', 'in_progress', 'completed', 'cancelled') then
    raise exception using errcode = '22023', message = 'SURGERY_STATE_INVALID';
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
    p_session_id, p_provider_identity_id, v_episode.consultation_id, 'SURGERY-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  -- Versioned clinical rule gate (APPROVAL-004 registry): episode transitions
  -- are centrally controlled under `surgery-transition-v1` and fail closed
  -- when the rule is not registered (Dr Sheraz's condition #2). The rule
  -- carries `transitions_requiring_reason`, a non-empty array of episode
  -- states, so the mandatory-reason policy itself is versioned.
  v_rule := graftvision_private.surgery_transition_rule();
  if v_rule is null
     or coalesce(jsonb_typeof(v_rule -> 'transitions_requiring_reason'), '') <> 'array'
     or coalesce(jsonb_array_length(v_rule -> 'transitions_requiring_reason'), 0) = 0 then
    raise exception using errcode = '22023', message = 'SURGERY_TRANSITION_RULE_UNAVAILABLE';
  end if;
  v_reason_required := v_rule -> 'transitions_requiring_reason' ? p_to_state;

  -- The hash covers the logical request identity only: episode, revision,
  -- target state, and the caller-supplied reason. The reason is stable across
  -- retries (unlike generated per-attempt values), so honest retries replay
  -- while key reuse with a different reason is a mismatch.
  v_request_hash := encode(
    extensions.digest(
      'transition|' || p_episode_id::text || '|' || p_expected_revision::text || '|' ||
      p_to_state || '|' || coalesce(p_reason, ''),
      'sha256'
    ),
    'hex'
  );

  -- Idempotent replay is checked BEFORE revision/state rejection: a retry of
  -- a successful transition carries the pre-advance revision and must return
  -- the stored result instead of a revision conflict.
  select * into v_existing
    from public.surgery_episode_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'SURGERY_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_episode.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'SURGERY_REVISION_CONFLICT';
  end if;

  v_allowed :=
    (v_episode.episode_state = 'scheduled' and p_to_state in ('in_progress', 'cancelled'))
    or (v_episode.episode_state = 'in_progress' and p_to_state in ('completed', 'cancelled'));
  if not v_allowed then
    raise exception using errcode = '25001', message = 'SURGERY_TRANSITION_INVALID';
  end if;

  -- Mandatory reasons for doctor-driven lifecycle endings (repo pattern:
  -- approvals, revocations, corrections). Which transitions require a reason
  -- is governed by the versioned rule above; the reason is blank-checked
  -- here in SQL and validated in the server boundary.
  if v_reason_required
     and (p_reason is null or btrim(p_reason) = ''
          or octet_length(convert_to(p_reason, 'UTF8')) > 1000) then
    raise exception using errcode = '22023', message = 'SURGERY_REASON_REQUIRED';
  end if;

  v_revision := v_episode.revision + 1;

  -- Satisfies the controlled-mutation triggers on surgery_episode and the
  -- episode idempotency ledger for the writes below.
  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- graftvision:dangerous-sql-reason Episode lifecycle writes only the episode row; the consultation reference stays immutable.
  -- graftvision:dangerous-sql-approved task=SURGERY-001
  update public.surgery_episode
     set episode_state = p_to_state,
         revision = v_revision,
         updated_at = clock_timestamp(),
         updated_by = v_actor
   where id = p_episode_id;

  insert into public.surgery_episode_idempotency (
    idempotency_key, clinic_id, consultation_id, request_family, request_hash,
    result_episode_id, result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_episode.consultation_id,
    'transition', v_request_hash, p_episode_id, v_revision, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; episode and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'surgery.episode_transitioned',
    'surgery_episode', p_episode_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'from_state', v_episode.episode_state,
      'to_state', p_to_state,
      'revision', v_revision,
      'reason', p_reason
    )
  );

  return query select v_revision, true;
end;
$$;

revoke all on function graftvision_private.transition_surgery_episode(uuid, uuid, uuid, integer, text, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only episode view for the care team.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.get_surgery_episode(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_episode_id uuid
)
returns table (
  episode_id uuid,
  consultation_id uuid,
  patient_id uuid,
  episode_date date,
  episode_state text,
  preliminary_plan_link jsonb,
  revision integer,
  created_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_episode public.surgery_episode%rowtype;
begin
  select * into strict v_episode from public.surgery_episode where id = p_episode_id;
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  if v_episode.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_episode.consultation_id, 'SURGERY-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'SURGERY_ACCESS_DENIED';
  end if;

  return query select
    v_episode.id, v_episode.consultation_id, v_episode.patient_id,
    v_episode.episode_date, v_episode.episode_state, v_episode.preliminary_plan_link,
    v_episode.revision, v_episode.created_at;
end;
$$;

revoke all on function graftvision_private.get_surgery_episode(uuid, uuid, uuid)
  from public, anon, authenticated;
