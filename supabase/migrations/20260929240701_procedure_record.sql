-- ============================================================================
-- Task: PROC-001 — Procedure/team/timing domain
-- Created UTC: 20260929240701
--
-- graftvision:dangerous-sql-reason Controlled procedure-record mutations: doctor-only security-definer functions create procedure records, advance their lifecycle and update the surgical team while the approved-plan link stays immutable; RLS is forced on the record and idempotency ledgers and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=PROC-001
-- graftvision:corrective-plan Forward-fix through an additive migration; procedure and audit history preserved.
-- Ordering: runs after 20260929240603_media_recovery.sql; carries the full
-- audit-action and audit-resource-type validators forward.
--
-- Depends on SURGERY-001 (surgery-day episode: doctor-only creation anchored
-- to the exact approved graft-plan revision), APPROVAL-002 (approved plan),
-- MEASURE-001 (clinical rule registry pattern).
--
-- Procedure record:
--   * One procedure record per surgery episode; created doctor-only while the
--     episode is scheduled/in_progress and bound to the episode's pinned
--     approved-plan link, copied immutably at creation. A procedure can never
--     reference an unapproved or foreign plan: the link is copied from the
--     episode, never supplied by the caller.
--   * Surgeon is the assigned verified doctor of the consultation; the team
--     is a validated JSON roster (role + display name) with doctor-only,
--     revision-guarded updates while the record is open.
--   * Lifecycle: draft -> in_progress -> counts_closed -> completed, with
--     cancellation from draft/in_progress; completed/cancelled are terminal.
--     started_at/ended_at timing is server-set at the boundary transitions.
--   * A completion gate stub (procedure_completion_gate) is defined here and
--     strengthened by later Phase 17 migrations (PROC-003 reconciliation
--     gate, PROC-005 review gate); it is replaceable by name so each layer
--     stays additive.
--
-- Clinical safety:
--   * Doctor-attributable records: every create/transition/team update is
--     doctor-only and audited with the actor; no silent changes to clinical
--     data (revision guard + idempotency + controlled mutations).
--   * The original surgery episode and consultation rows are never mutated
--     by procedure operations.
-- Corrective plan: forward-fix through an additive migration; procedure and audit history preserved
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
    'shared_device.lock_stolen', 'surgery.episode_created', 'surgery.episode_transitioned',
    'surgery.final_allocation_recorded', 'surgery.final_assessment_created',
    'surgery.final_assessment_submitted', 'surgery.final_capture_recorded',
    'surgery.final_deviation_recorded', 'surgery.final_hairline_recorded',
    'surgery.final_measurement_recorded', 'surgery.final_region_recorded',
    'surgery.patient_acknowledged'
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
    'system', 'system_setting', 'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled procedure mutations: only the security-definer functions below
-- may write the procedure tables. Mirrors the consultation/episode pattern.
-- ---------------------------------------------------------------------------

create function graftvision_private.enforce_controlled_procedure_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('graftvision.procedure_controlled', true) <> 'on' then
    raise exception using errcode = '42501', message = 'PROCEDURE_CONTROLLED_MUTATION_REQUIRED';
  end if;
  return coalesce(new, old);
end;
$$;

revoke all on function graftvision_private.enforce_controlled_procedure_mutation()
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Procedure record: one per surgery episode, pinned to the episode's approved
-- plan link. The link is copied from the episode, never caller-supplied, so a
-- procedure cannot be created against an unapproved or foreign plan.
-- ---------------------------------------------------------------------------

create table public.procedure_record (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  surgery_episode_id uuid not null references public.surgery_episode(id),
  approved_plan_link jsonb not null
    check (jsonb_typeof(approved_plan_link) = 'object'),
  surgeon_doctor_id uuid not null references public.platform_user(id),
  team jsonb not null default '[]'::jsonb
    check (jsonb_typeof(team) = 'array'),
  procedure_state text not null default 'draft'
    check (procedure_state in ('draft', 'in_progress', 'counts_closed', 'completed', 'cancelled')),
  started_at timestamptz,
  ended_at timestamptz,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  constraint procedure_record_one_per_episode unique (surgery_episode_id)
);

alter table public.procedure_record enable row level security;
alter table public.procedure_record force row level security;
revoke all on public.procedure_record from public, anon, authenticated;
create trigger procedure_record_controlled
  before insert or update or delete on public.procedure_record
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

comment on column public.procedure_record.approved_plan_link is
  'PROC-001: immutable copy of the surgery episode preliminary_plan_link (approved graft-plan approval snapshot). Copied at creation; never caller-supplied.';

create table public.procedure_record_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  procedure_record_id uuid references public.procedure_record(id),
  request_family text not null check (request_family in ('create', 'transition', 'team')),
  request_hash text not null,
  result_revision integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.procedure_record_idempotency enable row level security;
alter table public.procedure_record_idempotency force row level security;
revoke all on public.procedure_record_idempotency from public, anon, authenticated;
create trigger procedure_record_idempotency_controlled
  before insert or update or delete on public.procedure_record_idempotency
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

-- graftvision:dangerous-sql-reason Controlled procedure ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=PROC-001

-- ---------------------------------------------------------------------------
-- Procedure permissions: PROC-PERM-001 (record write, Doctor),
-- PROC-PERM-002 (read, clinical team + reviewer), PROC-PERM-003 (count
-- events, Doctor + clinical assistant + procedure technician; the row is
-- seeded here so PROC-002 grants it next migration — see note below).
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values
  ('PROC-PERM-001'),
  ('PROC-PERM-002'),
  ('PROC-PERM-003')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values
  ('DOCTOR', 'PROC-PERM-001'),
  ('DOCTOR', 'PROC-PERM-002'),
  ('CLINIC_ADMIN', 'PROC-PERM-002'),
  ('CLINIC_OWNER', 'PROC-PERM-002'),
  ('CLINICAL_ASSISTANT', 'PROC-PERM-002'),
  ('PROCEDURE_TECHNICIAN', 'PROC-PERM-002'),
  ('REVIEWER', 'PROC-PERM-002'),
  ('DOCTOR', 'PROC-PERM-003'),
  ('CLINICAL_ASSISTANT', 'PROC-PERM-003'),
  ('PROCEDURE_TECHNICIAN', 'PROC-PERM-003')
on conflict do nothing;

-- ---------------------------------------------------------------------------
-- Completion gate stub. PROC-001 allows the lifecycle; later migrations
-- strengthen it by name: PROC-003 replaces it with the reconciliation gate,
-- PROC-005 with the review gate. The transition function always calls it.
-- ---------------------------------------------------------------------------

create function graftvision_private.procedure_completion_gate(
  p_procedure_id uuid,
  p_to_state text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- PROC-001: no additional gate; strengthened by PROC-003/PROC-005.
  return;
end;
$$;

revoke all on function graftvision_private.procedure_completion_gate(uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Team roster validation: array of {role_code, display_name, platform_user_id?}.
-- ---------------------------------------------------------------------------

create function graftvision_private.validate_procedure_team(p_team jsonb)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_member jsonb;
  v_role text;
  v_name text;
begin
  if p_team is null or jsonb_typeof(p_team) <> 'array' then
    raise exception using errcode = '22023', message = 'PROCEDURE_TEAM_INVALID';
  end if;
  if jsonb_array_length(p_team) > 20 then
    raise exception using errcode = '22023', message = 'PROCEDURE_TEAM_TOO_LARGE';
  end if;
  for v_member in select * from jsonb_array_elements(p_team) loop
    if jsonb_typeof(v_member) <> 'object' then
      raise exception using errcode = '22023', message = 'PROCEDURE_TEAM_INVALID';
    end if;
    v_role := v_member ->> 'role_code';
    v_name := v_member ->> 'display_name';
    if v_role not in ('DOCTOR', 'CLINICAL_ASSISTANT', 'PROCEDURE_TECHNICIAN') then
      raise exception using errcode = '22023', message = 'PROCEDURE_TEAM_ROLE_INVALID';
    end if;
    if v_name is null or char_length(trim(v_name)) = 0 or char_length(v_name) > 120 then
      raise exception using errcode = '22023', message = 'PROCEDURE_TEAM_NAME_INVALID';
    end if;
    if v_member ? 'platform_user_id'
       and (v_member ->> 'platform_user_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
      raise exception using errcode = '22023', message = 'PROCEDURE_TEAM_MEMBER_INVALID';
    end if;
  end loop;
end;
$$;

revoke all on function graftvision_private.validate_procedure_team(jsonb)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Doctor-only procedure creation bound to one surgery episode.
-- ---------------------------------------------------------------------------

create function graftvision_private.create_procedure_record(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_surgery_episode_id uuid,
  p_surgeon_doctor_id uuid,
  p_team jsonb,
  p_idempotency_key uuid
)
returns table (procedure_record_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_episode public.surgery_episode%rowtype;
  v_actor uuid;
  v_surgeon_membership record;
  v_request_hash text;
  v_existing public.procedure_record_idempotency%rowtype;
  v_procedure_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_surgery_episode_id is null or p_surgeon_doctor_id is null then
    raise exception using errcode = '22023', message = 'PROCEDURE_CREATE_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_episode from public.surgery_episode where id = p_surgery_episode_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_EPISODE_NOT_FOUND';
  end if;
  if v_episode.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if v_episode.episode_state not in ('scheduled', 'in_progress') then
    raise exception using errcode = '25001', message = 'PROCEDURE_EPISODE_STATE_INVALID';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_episode.consultation_id, 'PROC-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  -- The surgeon must be a verified doctor of this clinic. The actor himself
  -- is the assigned verified doctor (checked above); the named surgeon may
  -- be the actor or another verified doctor on the same clinic team.
  select m.id into v_surgeon_membership
    from public.clinic_membership m
    join public.clinic_membership_role mr on mr.clinic_membership_id = m.id
    join public.doctor_verification dv
      on dv.clinic_id = m.clinic_id and dv.platform_user_id = m.platform_user_id
   where m.clinic_id = v_context.clinic_id
     and m.platform_user_id = p_surgeon_doctor_id
     and m.membership_status = 'active'
     and mr.role_code = 'DOCTOR'
     and dv.status = 'verified' and dv.expires_at > clock_timestamp()
   limit 1;
  if not found then
    raise exception using errcode = '22023', message = 'PROCEDURE_SURGEON_NOT_VERIFIED';
  end if;

  perform graftvision_private.validate_procedure_team(coalesce(p_team, '[]'::jsonb));

  -- The hash covers the logical request identity only: episode, surgeon and
  -- the canonical team roster. Never the idempotency key itself.
  v_request_hash := encode(
    extensions.digest(
      'create|' || p_surgery_episode_id::text || '|' || p_surgeon_doctor_id::text || '|' ||
      coalesce(p_team, '[]'::jsonb)::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.procedure_record_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'PROCEDURE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.procedure_record_id, v_existing.result_revision, false;
    return;
  end if;

  v_procedure_id := gen_random_uuid();

  -- Satisfies the controlled-mutation triggers on procedure_record and the
  -- idempotency ledger for the writes below.
  perform set_config('graftvision.procedure_controlled', 'on', true);

  begin
    insert into public.procedure_record (
      id, clinic_id, patient_id, consultation_id, surgery_episode_id,
      approved_plan_link, surgeon_doctor_id, team,
      procedure_state, revision, created_by, updated_by
    ) values (
      v_procedure_id, v_context.clinic_id, v_episode.patient_id, v_episode.consultation_id,
      p_surgery_episode_id,
      v_episode.preliminary_plan_link,
      p_surgeon_doctor_id, coalesce(p_team, '[]'::jsonb),
      'draft', 1, v_actor, v_actor
    );
  exception when unique_violation then
    raise exception using errcode = '23000', message = 'PROCEDURE_ALREADY_EXISTS';
  end;

  insert into public.procedure_record_idempotency (
    idempotency_key, clinic_id, procedure_record_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, v_procedure_id,
    'create', v_request_hash, 1, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; procedure and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.record_created',
    'procedure_record', v_procedure_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'surgery_episode_id', p_surgery_episode_id,
      'consultation_id', v_episode.consultation_id,
      'surgeon_doctor_id', p_surgeon_doctor_id,
      'approval_request_id', v_episode.preliminary_plan_link ->> 'approval_request_id'
    )
  );

  return query select v_procedure_id, 1, true;
end;
$$;

revoke all on function graftvision_private.create_procedure_record(uuid, uuid, uuid, uuid, jsonb, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Procedure lifecycle transitions (doctor-only, revision guarded, idempotent).
-- ---------------------------------------------------------------------------

create function graftvision_private.transition_procedure_record(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_expected_revision integer,
  p_to_state text,
  p_reason text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.procedure_record_idempotency%rowtype;
  v_revision integer;
  v_allowed boolean := false;
  v_now timestamptz := clock_timestamp();
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'PROCEDURE_REVISION_INVALID';
  end if;
  if p_to_state not in ('draft', 'in_progress', 'counts_closed', 'completed', 'cancelled') then
    raise exception using errcode = '22023', message = 'PROCEDURE_STATE_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_RECORD_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_procedure.consultation_id, 'PROC-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  -- Idempotent replay is checked BEFORE revision/state rejection: a retry of
  -- a successful transition carries the pre-advance revision and must return
  -- the stored result instead of a revision conflict.
  v_request_hash := encode(
    extensions.digest(
      'transition|' || p_procedure_record_id::text || '|' || p_expected_revision::text || '|' ||
      p_to_state || '|' || coalesce(p_reason, ''),
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.procedure_record_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'PROCEDURE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_procedure.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'PROCEDURE_REVISION_CONFLICT';
  end if;

  case v_procedure.procedure_state
    when 'draft' then
      v_allowed := p_to_state in ('in_progress', 'cancelled');
    when 'in_progress' then
      v_allowed := p_to_state in ('counts_closed', 'cancelled');
    when 'counts_closed' then
      v_allowed := p_to_state = 'completed';
    else
      v_allowed := false;
  end case;
  if not v_allowed then
    raise exception using errcode = '25001', message = 'PROCEDURE_TRANSITION_INVALID';
  end if;

  -- Lifecycle endings require a mandatory 1-1000 char reason. Completion
  -- gates (reconciliation, Doctor review) are enforced by the replaceable
  -- completion gate so later Phase 17 layers stay additive.
  if p_to_state in ('counts_closed', 'completed', 'cancelled') then
    if p_reason is null or char_length(trim(p_reason)) = 0 or char_length(p_reason) > 1000 then
      raise exception using errcode = '22023', message = 'PROCEDURE_REASON_REQUIRED';
    end if;
    perform graftvision_private.procedure_completion_gate(p_procedure_record_id, p_to_state);
  end if;

  v_revision := v_procedure.revision + 1;

  perform set_config('graftvision.procedure_controlled', 'on', true);

  update public.procedure_record
     set procedure_state = p_to_state,
         revision = v_revision,
         started_at = case when p_to_state = 'in_progress' then v_now else started_at end,
         ended_at = case when p_to_state in ('completed', 'cancelled') then v_now else ended_at end,
         updated_at = v_now,
         updated_by = v_actor
   where id = p_procedure_record_id;

  insert into public.procedure_record_idempotency (
    idempotency_key, clinic_id, procedure_record_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_procedure_record_id,
    'transition', v_request_hash, v_revision, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; procedure and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.record_transitioned',
    'procedure_record', p_procedure_record_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'from_state', v_procedure.procedure_state,
      'to_state', p_to_state,
      'revision', v_revision,
      'reason', p_reason
    )
  );

  return query select v_revision, true;
end;
$$;

revoke all on function graftvision_private.transition_procedure_record(uuid, uuid, uuid, integer, text, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Doctor-only team roster update while the record is open (revision guarded,
-- idempotent, audited). The surgeon attribution itself never changes here.
-- ---------------------------------------------------------------------------

create function graftvision_private.update_procedure_team(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_expected_revision integer,
  p_team jsonb,
  p_reason text,
  p_idempotency_key uuid
)
returns table (revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.procedure_record_idempotency%rowtype;
  v_revision integer;
  v_now timestamptz := clock_timestamp();
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'PROCEDURE_REVISION_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_RECORD_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if v_procedure.procedure_state not in ('draft', 'in_progress') then
    raise exception using errcode = '25001', message = 'PROCEDURE_TEAM_LOCKED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_procedure.consultation_id, 'PROC-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  perform graftvision_private.validate_procedure_team(p_team);
  if p_reason is null or char_length(trim(p_reason)) = 0 or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'PROCEDURE_REASON_REQUIRED';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'team|' || p_procedure_record_id::text || '|' || p_expected_revision::text || '|' ||
      p_team::text || '|' || p_reason,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.procedure_record_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '23000', message = 'PROCEDURE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_revision, false;
    return;
  end if;

  if v_procedure.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'PROCEDURE_REVISION_CONFLICT';
  end if;

  v_revision := v_procedure.revision + 1;

  perform set_config('graftvision.procedure_controlled', 'on', true);

  update public.procedure_record
     set team = p_team,
         revision = v_revision,
         updated_at = v_now,
         updated_by = v_actor
   where id = p_procedure_record_id;

  insert into public.procedure_record_idempotency (
    idempotency_key, clinic_id, procedure_record_id, request_family, request_hash,
    result_revision, is_new, created_by
  ) values (
    p_idempotency_key, v_context.clinic_id, p_procedure_record_id,
    'team', v_request_hash, v_revision, true, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; procedure and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.team_updated',
    'procedure_record', p_procedure_record_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'revision', v_revision,
      'team_size', jsonb_array_length(p_team),
      'reason', p_reason
    )
  );

  return query select v_revision, true;
end;
$$;

revoke all on function graftvision_private.update_procedure_team(uuid, uuid, uuid, integer, jsonb, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only procedure view (clinical-team read permission).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_procedure_record(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid
)
returns table (
  procedure_record_id uuid,
  clinic_id uuid,
  patient_id uuid,
  consultation_id uuid,
  surgery_episode_id uuid,
  approved_plan_link jsonb,
  surgeon_doctor_id uuid,
  team jsonb,
  procedure_state text,
  started_at timestamptz,
  ended_at timestamptz,
  revision integer,
  created_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
begin
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_RECORD_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'PROC-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  return query select
    v_procedure.id, v_procedure.clinic_id, v_procedure.patient_id,
    v_procedure.consultation_id, v_procedure.surgery_episode_id,
    v_procedure.approved_plan_link, v_procedure.surgeon_doctor_id,
    v_procedure.team, v_procedure.procedure_state,
    v_procedure.started_at, v_procedure.ended_at,
    v_procedure.revision, v_procedure.created_at;
end;
$$;

revoke all on function graftvision_private.get_procedure_record(uuid, uuid, uuid)
  from public, anon, authenticated;
