-- ============================================================================
-- Tasks: DELETE-002 — Implement deletion request, hold, approval and schedule
--        DELETE-003 — Implement deletion worker and backup/tombstone reconciliation
-- Created UTC: 20261013221002
--
-- graftvision:dangerous-sql-reason Controlled deletion governance: security-definer functions derive clinic/actor from the trusted session, gate request/hold/decide/schedule/cancel on clinic authority with separation of duties, validate archived-first scopes against DELETE-001 lifecycle states, keep idempotency ledgers, and write audit events for every transition. Approval, scheduling, and per-item execution are policy-gated and fail closed (DELETION_POLICY_UNDECIDED) until the versioned deletion-policy-v1 rule is registered post-DOC-010.
-- graftvision:dangerous-sql-approved task=DELETE-002
-- graftvision:corrective-plan Forward-fix through an additive migration; deletion and audit history are append-only.
-- Ordering: runs after 20261013221001_export_governance.sql; carries the
-- full audit-action and audit-resource-type validators forward.
--
-- Depends on DELETE-SEC-001 (no single-action deletion), DELETE-001
-- (archive/restore lifecycle states; archived-first scope validation),
-- DOC-010 (retention/legal decision — still open; see PENDING POLICY
-- notes), and backup foundation (SD-007; reconciliation records).
--
-- Policy-independent machinery built here:
--   * deletion request with archived-first scope manifests, reason,
--     idempotency keys, and audit trail;
--   * hold place/release (doctor-placeable, owner/admin-releasable) with
--     previous-status restore;
--   * approval/denial with separation of duties; scheduling with
--     policy-derived lead time; cancellation at every pre-execution stage;
--   * execution claim / rehearsal / fail / retry / complete worker
--     lifecycle; per-scope-unit cleanup-dimension item ledger;
--   * read-only rehearsal proving no foreign deletion before anything
--     destructive can run;
--   * backup/tombstone reconciliation records with resolved /
--     pending_decision outcomes.
--
-- Explicitly pending policy (fail closed, never fail open):
--   * DELETE-002 retention periods per data class, approval authority /
--     quorum, notice requirements (DOC-010 + qualified counsel) —
--     decide_deletion_request refuses until `deletion-policy-v1` is
--     registered.
--   * DELETE-002 minimum scheduling lead time (DOC-010) —
--     schedule_deletion_request refuses until the rule carries
--     minimum_scheduled_lead_hours.
--   * DELETE-003 per-category physical cleanup mechanics and approved
--     residual backup handling (DOC-010 / SD-007) — execute_deletion_item
--     refuses until the rule is registered; completion additionally
--     refuses while any backup_residual reconciliation is pending_decision.
--
-- Clinical safety: deletion requests are governance state machines over
-- archived (non-working) resources only; AI outputs stay provisional;
-- doctor approvals remain doctor-only elsewhere. Owner/platform views
-- carry operational metadata only — never patient clinical content.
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
    'audit.correct',
    'audit.create',
    'audit.read',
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
    'comparison.session_created',
    'comparison.suitability_assessed',
    'consultation.complete',
    'consultation.concurrency_conflict',
    'consultation.create',
    'consultation.doctor_assign',
    'consultation.doctor_reassign',
    'consultation.reopen',
    'consultation.status_change',
    'deletion.approved',
    'deletion.cancelled',
    'deletion.denied',
    'deletion.execution_claimed',
    'deletion.execution_completed',
    'deletion.execution_failed',
    'deletion.execution_item_completed',
    'deletion.execution_rehearsed',
    'deletion.execution_retried',
    'deletion.execution_started',
    'deletion.hold_placed',
    'deletion.hold_released',
    'deletion.reconciliation_recorded',
    'deletion.requested',
    'deletion.scheduled',
    'doctor.verification.expired',
    'doctor.verification.pending',
    'doctor.verification.rejected',
    'doctor.verification.revoked',
    'doctor.verification.verified',
    'doctor_private_note.amend',
    'doctor_private_note.create',
    'doctor_private_note.retract',
    'doctor_private_note.sensitive_read',
    'export.approved',
    'export.cancelled',
    'export.delivery_grant_expired',
    'export.delivery_grant_issued',
    'export.delivery_grant_revoked',
    'export.denied',
    'export.downloaded',
    'export.job_cancelled',
    'export.job_claimed',
    'export.job_created',
    'export.job_failed',
    'export.job_progressed',
    'export.job_retried',
    'export.job_succeeded',
    'export.package_purge_requested',
    'export.package_purged',
    'export.requested',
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
    'region.archive',
    'region.restore',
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
    'comparison_idempotency',
    'comparison_session',
    'consultation',
    'consultation_assignment',
    'consultation_lifecycle_event',
    'data_export_idempotency',
    'data_export_job',
    'data_export_job_event',
    'data_export_request',
    'deletion_execution',
    'deletion_execution_item',
    'deletion_idempotency',
    'deletion_reconciliation',
    'deletion_request',
    'doctor_private_note',
    'doctor_verification',
    'entitlement_override',
    'export_delivery_grant',
    'export_delivery_notification',
    'followup_assessment_idempotency',
    'followup_checkpoint_config',
    'followup_doctor_assessment',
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
    'scalp_region',
    'scalp_region_version',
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
-- ============================================================================
-- DELETE-002 + DELETE-003 policy-independent machinery
-- ============================================================================
--
-- Multi-stage deletion governance: request -> hold -> approval -> schedule
-- -> execution, with separation of duties, idempotency, and full audit.
--
-- Built (policy-independent):
--   * `deletion_request` — scope manifest, reason, requested | on_hold |
--     approved | denied | cancelled | scheduled | executing | completed;
--     hold place/release with previous-status restore; separation of
--     duties (approver must differ from the requester); idempotency keys.
--   * Archived-first scope validation (DELETE-001 hook): only resources in
--     an archived lifecycle state may enter a deletion scope; foreign
--     resources are rejected; consultations are ineligible (clinical
--     record, never archived).
--   * `deletion_execution` — claim / rehearse / fail / retry / complete
--     worker lifecycle with attempt counts and heartbeats.
--   * `deletion_execution_item` — per-scope-unit cleanup-dimension ledger
--     (derived | storage | share | session | tombstone).
--   * `rehearse_deletion_execution` — read-only proof that every scope
--     item is same-clinic, exists, and is archived: proves no foreign
--     deletion before anything destructive can run.
--   * `deletion_reconciliation` — backup/tombstone reconciliation findings
--     with resolved | pending_decision outcomes.
--   * Full audit trail for every transition.
--
-- Explicitly NOT decided here (fail closed, never fail open):
--   PENDING POLICY (DELETE-002): retention periods per data class,
--     deletion approval authority/quorum, notice requirements, and
--     minimum scheduling lead time — DOC-010 decision with qualified
--     counsel required (see SD-O3). `decide_deletion_request` and
--     `schedule_deletion_request` refuse with DELETION_POLICY_UNDECIDED
--     until the versioned `deletion-policy-v1` rule is registered
--     post-deploy. The rule is deliberately UNSEEDED here.
--   PENDING POLICY (DELETE-003): per-category physical cleanup mechanics
--     and approved residual backup handling — DOC-010 / SD-007 decision
--     required. `execute_deletion_item` refuses with
--     DELETION_POLICY_UNDECIDED until the rule is registered, and the
--     worker records a cleanup attestation reference per item so the
--     physical channel stays auditable.
--
-- DELETE-SEC-001 / SD-008: no permanent deletion occurs from one ordinary
-- action — archive, holds, separation of duties, manifests, and
-- backup/tombstone reconciliation are all structural here.
--
-- Clinical safety: deletion requests are governance state machines; only
-- archived (non-working) resources are eligible; AI outputs stay
-- provisional proposals; doctor approvals remain doctor-only elsewhere.
-- Owner/platform views carry operational metadata only — never patient
-- clinical content.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table public.deletion_request (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  requester_platform_user_id uuid not null references public.platform_user(id),
  scope_manifest jsonb not null check (jsonb_typeof(scope_manifest) = 'object'),
  reason text not null check (char_length(reason) between 1 and 1000),
  status text not null default 'requested' check (status in (
    'requested', 'on_hold', 'approved', 'denied', 'cancelled',
    'scheduled', 'executing', 'completed'
  )),
  hold_reason text,
  hold_placed_by uuid references public.platform_user(id),
  hold_placed_at timestamptz,
  hold_previous_status text check (hold_previous_status is null or hold_previous_status in (
    'requested', 'approved', 'scheduled'
  )),
  approver_platform_user_id uuid references public.platform_user(id),
  decision_reason text
    check (decision_reason is null or char_length(decision_reason) between 1 and 1000),
  decided_at timestamptz,
  scheduled_for timestamptz,
  executed_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  constraint deletion_request_hold_state_check check (
    (status = 'on_hold'
      and hold_reason is not null and char_length(hold_reason) between 1 and 1000
      and hold_placed_by is not null
      and hold_placed_at is not null
      and hold_previous_status is not null)
    or (status <> 'on_hold'
      and hold_reason is null and hold_placed_by is null
      and hold_placed_at is null and hold_previous_status is null)
  ),
  constraint deletion_request_decision_state_check check (
    (status in ('requested', 'on_hold'))
    or (status in ('approved', 'scheduled', 'executing', 'completed')
      and approver_platform_user_id is not null
      and decided_at is not null
      and decision_reason is not null)
    or (status in ('denied', 'cancelled')
      and decided_at is not null
      and decision_reason is not null)
  ),
  constraint deletion_request_separation_check check (
    approver_platform_user_id is null
    or approver_platform_user_id <> requester_platform_user_id
  ),
  constraint deletion_request_schedule_check check (
    (status in ('scheduled', 'executing', 'completed') and scheduled_for is not null)
    or (status not in ('scheduled', 'executing', 'completed') and scheduled_for is null)
  )
);

create table public.deletion_idempotency (
  clinic_id uuid not null,
  actor_platform_user_id uuid not null references public.platform_user(id),
  idempotency_key uuid not null,
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  deletion_request_id uuid not null references public.deletion_request(id),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, idempotency_key)
);

create table public.deletion_execution (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  deletion_request_id uuid not null references public.deletion_request(id),
  status text not null default 'queued' check (status in (
    'queued', 'claimed', 'rehearsed', 'executing', 'completed', 'failed', 'cancelled'
  )),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  max_attempts integer not null default 3 check (max_attempts between 1 and 10),
  claimed_by text,
  claimed_at timestamptz,
  heartbeat_at timestamptz,
  failure_code text,
  failure_detail text,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);

-- Per-scope-unit cleanup-dimension ledger. One row per (scope item x
-- cleanup dimension). The physical cleanup per dimension is policy-gated;
-- this ledger records the worker's attestation reference per item.
create table public.deletion_execution_item (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  deletion_execution_id uuid not null references public.deletion_execution(id),
  scope_index integer not null check (scope_index >= 0),
  cleanup_category text not null check (cleanup_category in (
    'derived', 'storage', 'share', 'session', 'tombstone'
  )),
  target_reference jsonb not null check (jsonb_typeof(target_reference) = 'object'),
  status text not null default 'pending' check (status in (
    'pending', 'completed', 'failed'
  )),
  cleanup_attestation jsonb,
  completed_at timestamptz,
  unique (deletion_execution_id, scope_index, cleanup_category)
);

-- Backup/tombstone reconciliation findings. 'pending_decision' outcomes
-- are the counsel-gated residual-handling queue (SD-007 / SD-O3).
create table public.deletion_reconciliation (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  deletion_execution_id uuid not null references public.deletion_execution(id),
  subject_reference jsonb not null check (jsonb_typeof(subject_reference) = 'object'),
  finding text not null check (finding in (
    'tombstoned', 'backup_residual', 'share_revoked', 'derived_cleaned', 'orphan_found'
  )),
  outcome text not null check (outcome in ('resolved', 'pending_decision')),
  detail text check (detail is null or char_length(detail) <= 2000),
  recorded_by uuid not null references public.platform_user(id),
  recorded_at timestamptz not null default clock_timestamp()
);

create index deletion_request_clinic_idx
  on public.deletion_request (clinic_id, created_at desc);
create index deletion_execution_request_idx
  on public.deletion_execution (deletion_request_id);
create index deletion_execution_claim_idx
  on public.deletion_execution (status, created_at) where status = 'queued';
create index deletion_execution_item_execution_idx
  on public.deletion_execution_item (deletion_execution_id, scope_index);
create index deletion_reconciliation_execution_idx
  on public.deletion_reconciliation (deletion_execution_id);

alter table public.deletion_request enable row level security;
alter table public.deletion_request force row level security;
alter table public.deletion_idempotency enable row level security;
alter table public.deletion_idempotency force row level security;
alter table public.deletion_execution enable row level security;
alter table public.deletion_execution force row level security;
alter table public.deletion_execution_item enable row level security;
alter table public.deletion_execution_item force row level security;
alter table public.deletion_reconciliation enable row level security;
alter table public.deletion_reconciliation force row level security;

revoke all on table public.deletion_request from public, anon, authenticated;
revoke all on table public.deletion_idempotency from public, anon, authenticated;
revoke all on table public.deletion_execution from public, anon, authenticated;
revoke all on table public.deletion_execution_item from public, anon, authenticated;
revoke all on table public.deletion_reconciliation from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled-write guard: deletion ledgers may only change through the
-- controlled functions, which set the flag for the transaction.
-- ---------------------------------------------------------------------------

create function graftvision_private.enforce_controlled_deletion_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('graftvision.deletion_controlled', true) <> 'on' then
    raise exception using errcode = '55000', message = 'DELETION_CONTROLLED_MUTATION_REQUIRED';
  end if;
  return coalesce(new, old);
end;
$$;

revoke all on function graftvision_private.enforce_controlled_deletion_mutation()
  from public, anon, authenticated;

create trigger deletion_request_controlled
before insert or update or delete on public.deletion_request
for each row execute function graftvision_private.enforce_controlled_deletion_mutation();
create trigger deletion_idempotency_controlled
before insert or update or delete on public.deletion_idempotency
for each row execute function graftvision_private.enforce_controlled_deletion_mutation();
create trigger deletion_execution_controlled
before insert or update or delete on public.deletion_execution
for each row execute function graftvision_private.enforce_controlled_deletion_mutation();
create trigger deletion_execution_item_controlled
before insert or update or delete on public.deletion_execution_item
for each row execute function graftvision_private.enforce_controlled_deletion_mutation();
create trigger deletion_reconciliation_controlled
before insert on public.deletion_reconciliation
for each row execute function graftvision_private.enforce_controlled_deletion_mutation();
create trigger deletion_reconciliation_immutable
before update or delete on public.deletion_reconciliation
for each row execute function graftvision_private.prevent_clinic_history_mutation();
-- ---------------------------------------------------------------------------
-- Deletion policy rule loader and authority assertions.
-- ---------------------------------------------------------------------------

-- Loads the effective `deletion-policy-v1` payload, or NULL when the
-- deletion policy is not registered. Every policy-gated deletion function
-- fails closed without it. Deliberately UNSEEDED: a platform owner
-- registers it post-deploy only after DOC-010 is resolved with qualified
-- counsel (retention periods per data class, approval authority/quorum,
-- notice requirements, scheduling lead time, backup-residual handling).
create function graftvision_private.deletion_policy_rule()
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
  where rule_key = 'deletion-policy-v1'
    and effective_to is null
  order by version desc
  limit 1;
  return v_payload;
end;
$$;

revoke all on function graftvision_private.deletion_policy_rule()
  from public, anon, authenticated;

create function graftvision_private.assert_deletion_clinic_authority(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_allowed_roles text[]
)
returns table(clinic_id uuid, actor_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
begin
  if p_session_id is null or p_provider_identity_id is null then
    raise exception using errcode = '42501', message = 'DELETION_NOT_AUTHORIZED';
  end if;

  select s.clinic_id, s.platform_user_id into v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id;
  if not found
    or v_actor_id is distinct from p_provider_identity_id
    or v_clinic_id is null then
    raise exception using errcode = '42501', message = 'DELETION_NOT_AUTHORIZED';
  end if;

  if not graftvision_private.validate_application_session(p_session_id) then
    raise exception using errcode = '42501', message = 'DELETION_NOT_AUTHORIZED';
  end if;

  perform 1
  from public.platform_user u
  join public.clinic c on c.id = v_clinic_id
  join public.clinic_membership m
    on m.platform_user_id = u.id
    and m.clinic_id = v_clinic_id
  join public.clinic_membership_role cmr
    on cmr.clinic_membership_id = m.id
    and cmr.role_code = any (p_allowed_roles)
  where u.id = v_actor_id
    and u.status = 'active'
    and c.status = 'active'
    and m.membership_status = 'active';
  if not found then
    raise exception using errcode = '42501', message = 'DELETION_NOT_CLINIC_AUTHORIZED';
  end if;

  return query select v_clinic_id, v_actor_id;
end;
$$;

revoke all on function graftvision_private.assert_deletion_clinic_authority(uuid, uuid, text[])
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- DELETE-002: archived-first scope validation (DELETE-001 hook).
--
-- Only resources in an archived lifecycle state may enter a deletion
-- scope: archive is the reversible pre-stage (DELETE-001); deletion is
-- never the first lifecycle event. Consultations are clinical records and
-- are never archived, so they are ineligible for deletion outright.
-- ---------------------------------------------------------------------------

create function graftvision_private.validate_deletion_scope_manifest(
  p_clinic_id uuid,
  p_scope_manifest jsonb
)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_items jsonb;
  v_item jsonb;
  v_domain text;
  v_resource_id uuid;
  v_resource_text text;
  v_state text;
begin
  v_items := p_scope_manifest -> 'scope_items';
  if v_items is null or jsonb_typeof(v_items) <> 'array'
    or jsonb_array_length(v_items) = 0 then
    raise exception using errcode = '22023', message = 'DELETION_SCOPE_INVALID';
  end if;
  for v_item in select * from jsonb_array_elements(v_items) loop
    v_domain := v_item ->> 'domain';
    if v_domain = 'consultation' then
      raise exception using errcode = '22023', message = 'DELETION_SCOPE_INELIGIBLE';
    end if;
    if v_domain not in ('patient', 'scalp_region') then
      raise exception using errcode = '22023', message = 'DELETION_SCOPE_INVALID';
    end if;
    v_resource_text := v_item ->> 'resource_id';
    if v_resource_text is null then
      raise exception using errcode = '22023', message = 'DELETION_SCOPE_INVALID';
    end if;
    begin
      v_resource_id := v_resource_text::uuid;
    exception when invalid_text_representation then
      raise exception using errcode = '22023', message = 'DELETION_SCOPE_INVALID';
    end;

    -- Same-clinic proof first (cross-tenant rejection), then the
    -- archived-first hook into the DELETE-001 lifecycle states.
    if v_domain = 'patient' then
      select p.lifecycle_state into v_state
      from public.patient p
      where p.id = v_resource_id and p.clinic_id = p_clinic_id;
      if not found then
        raise exception using errcode = '42501', message = 'DELETION_SCOPE_FOREIGN';
      end if;
      if v_state <> 'archived' then
        raise exception using errcode = '22023', message = 'DELETION_SCOPE_NOT_ARCHIVED';
      end if;
    else
      select r.lifecycle_state into v_state
      from public.scalp_region r
      where r.id = v_resource_id and r.clinic_id = p_clinic_id;
      if not found then
        raise exception using errcode = '42501', message = 'DELETION_SCOPE_FOREIGN';
      end if;
      if v_state <> 'archived' then
        raise exception using errcode = '22023', message = 'DELETION_SCOPE_NOT_ARCHIVED';
      end if;
    end if;
  end loop;
end;
$$;

revoke all on function graftvision_private.validate_deletion_scope_manifest(uuid, jsonb)
  from public, anon, authenticated;

comment on function graftvision_private.validate_deletion_scope_manifest(uuid, jsonb)
  is 'DELETE-002 archived-first scope validation. Only archived patients/scalp regions are eligible; consultations are ineligible; foreign resources rejected.';

-- ---------------------------------------------------------------------------
-- DELETE-002: deletion request.
-- ---------------------------------------------------------------------------

create function graftvision_private.request_deletion(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_scope_manifest jsonb,
  p_reason text,
  p_idempotency_key uuid
)
returns table(request_id uuid, is_new boolean, status text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_request_hash text;
  v_existing public.deletion_idempotency%rowtype;
  v_request_id uuid := gen_random_uuid();
begin
  if p_scope_manifest is null or jsonb_typeof(p_scope_manifest) <> 'object'
    or p_reason is null or char_length(p_reason) = 0
    or char_length(p_reason) > 1000
    or p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_REQUEST';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  perform graftvision_private.validate_deletion_scope_manifest(
    v_auth.clinic_id, p_scope_manifest
  );

  v_request_hash := encode(extensions.digest(
    convert_to(p_scope_manifest::text || '|' || p_reason, 'UTF8'), 'sha256'
  ), 'hex');

  select * into v_existing
  from public.deletion_idempotency i
  where i.clinic_id = v_auth.clinic_id
    and i.actor_platform_user_id = v_auth.actor_id
    and i.idempotency_key = p_idempotency_key;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '22023', message = 'DELETION_IDEMPOTENCY_MISMATCH';
    end if;
    return query select r.id, false, r.status
      from public.deletion_request r
      where r.id = v_existing.deletion_request_id;
    return;
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  insert into public.deletion_request (
    id, clinic_id, requester_platform_user_id, scope_manifest, reason
  ) values (
    v_request_id, v_auth.clinic_id, v_auth.actor_id, p_scope_manifest, p_reason
  );

  insert into public.deletion_idempotency (
    clinic_id, actor_platform_user_id, idempotency_key, request_hash,
    deletion_request_id
  ) values (
    v_auth.clinic_id, v_auth.actor_id, p_idempotency_key, v_request_hash,
    v_request_id
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.requested',
    'deletion_request', v_request_id, 'success', v_request_id, 'database',
    jsonb_build_object('affected_count',
      jsonb_array_length(p_scope_manifest -> 'scope_items'))
  );

  return query select r.id, true, r.status
    from public.deletion_request r where r.id = v_request_id;
end;
$$;

revoke all on function graftvision_private.request_deletion(uuid, uuid, jsonb, text, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.request_deletion(uuid, uuid, jsonb, text, uuid)
  is 'DELETE-002 deletion request. Owner/admin; archived-first scope validation with cross-tenant proof; idempotent; audited. Approval and scheduling are policy-gated.';

-- ---------------------------------------------------------------------------
-- DELETE-002: hold place / release. A hold is the safety brake: any clinic
-- authority (owner, admin, or doctor) may place one; only owner/admin may
-- release it, restoring the previous status.
-- ---------------------------------------------------------------------------

create function graftvision_private.place_deletion_hold(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_request_id uuid,
  p_hold_reason text
)
returns table(request_id uuid, status text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_request public.deletion_request%rowtype;
begin
  if p_request_id is null
    or p_hold_reason is null or char_length(p_hold_reason) = 0
    or char_length(p_hold_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_HOLD';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id,
    array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR']
  );

  select * into v_request
  from public.deletion_request r
  where r.clinic_id = v_auth.clinic_id and r.id = p_request_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_REQUEST_NOT_FOUND';
  end if;
  if v_request.status not in ('requested', 'approved', 'scheduled') then
    raise exception using errcode = '22023', message = 'DELETION_HOLD_NOT_ALLOWED';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_request r set
    status = 'on_hold',
    hold_reason = p_hold_reason,
    hold_placed_by = v_auth.actor_id,
    hold_placed_at = clock_timestamp(),
    hold_previous_status = v_request.status,
    updated_at = clock_timestamp()
  where r.id = v_request.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.hold_placed',
    'deletion_request', v_request.id, 'success', 'database',
    jsonb_build_object('previous_status', v_request.status)
  );

  return query select r.id, r.status
    from public.deletion_request r where r.id = v_request.id;
end;
$$;

revoke all on function graftvision_private.place_deletion_hold(uuid, uuid, uuid, text)
  from public, anon, authenticated;

create function graftvision_private.release_deletion_hold(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_request_id uuid
)
returns table(request_id uuid, status text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_request public.deletion_request%rowtype;
begin
  if p_request_id is null then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_HOLD_RELEASE';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_request
  from public.deletion_request r
  where r.clinic_id = v_auth.clinic_id and r.id = p_request_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_REQUEST_NOT_FOUND';
  end if;
  if v_request.status <> 'on_hold' then
    raise exception using errcode = '22023', message = 'DELETION_NOT_ON_HOLD';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_request r set
    status = v_request.hold_previous_status,
    hold_reason = null,
    hold_placed_by = null,
    hold_placed_at = null,
    hold_previous_status = null,
    updated_at = clock_timestamp()
  where r.id = v_request.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.hold_released',
    'deletion_request', v_request.id, 'success', 'database',
    jsonb_build_object('new_status', v_request.hold_previous_status)
  );

  return query select r.id, r.status
    from public.deletion_request r where r.id = v_request.id;
end;
$$;

revoke all on function graftvision_private.release_deletion_hold(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- DELETE-002: deletion approval / denial.
--
-- PENDING POLICY (DELETE-002): retention periods per data class, deletion
-- approval authority/quorum, and notice requirements are DOC-010 decisions
-- requiring qualified counsel. This function refuses to execute until the
-- versioned `deletion-policy-v1` rule is registered post-deploy
-- (DELETION_POLICY_UNDECIDED) — it never assumes a default.
-- ---------------------------------------------------------------------------

create function graftvision_private.decide_deletion_request(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_request_id uuid,
  p_decision text,
  p_decision_reason text
)
returns table(request_id uuid, status text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_request public.deletion_request%rowtype;
  v_rule jsonb;
  v_execution_id uuid := gen_random_uuid();
begin
  if p_request_id is null
    or p_decision not in ('approve', 'deny')
    or p_decision_reason is null or char_length(p_decision_reason) = 0
    or char_length(p_decision_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_DECISION';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_request
  from public.deletion_request r
  where r.clinic_id = v_auth.clinic_id and r.id = p_request_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_REQUEST_NOT_FOUND';
  end if;
  if v_request.status <> 'requested' then
    raise exception using errcode = '22023', message = 'DELETION_REQUEST_ALREADY_DECIDED';
  end if;

  -- Separation of duties: the approver can never be the requester.
  if v_auth.actor_id = v_request.requester_platform_user_id then
    raise exception using errcode = '42501', message = 'DELETION_SEPARATION_VIOLATED';
  end if;

  -- PENDING POLICY (DELETE-002): retention periods, approval
  -- authority/quorum, and notice requirements are undecided. Fail closed.
  v_rule := graftvision_private.deletion_policy_rule();
  if v_rule is null then
    raise exception using errcode = '42501', message = 'DELETION_POLICY_UNDECIDED';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  if p_decision = 'approve' then
    update public.deletion_request r set
      status = 'approved',
      approver_platform_user_id = v_auth.actor_id,
      decision_reason = p_decision_reason,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
    where r.id = v_request.id;

    -- The execution record is created approved-but-unscheduled: nothing
    -- can be claimed until schedule_deletion_request sets a policy-valid
    -- scheduled_for.
    insert into public.deletion_execution (
      id, clinic_id, deletion_request_id
    ) values (
      v_execution_id, v_auth.clinic_id, v_request.id
    );

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, source_application, metadata
    ) values (
      'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.approved',
      'deletion_request', v_request.id, 'success', v_execution_id, 'database',
      '{}'::jsonb
    );
  else
    update public.deletion_request r set
      status = 'denied',
      approver_platform_user_id = v_auth.actor_id,
      decision_reason = p_decision_reason,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
    where r.id = v_request.id;

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, source_application, metadata
    ) values (
      'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.denied',
      'deletion_request', v_request.id, 'success', 'database', '{}'::jsonb
    );
  end if;

  return query select r.id, r.status
    from public.deletion_request r where r.id = v_request.id;
end;
$$;

revoke all on function graftvision_private.decide_deletion_request(uuid, uuid, uuid, text, text)
  from public, anon, authenticated;

comment on function graftvision_private.decide_deletion_request(uuid, uuid, uuid, text, text)
  is 'DELETE-002 deletion approval. Separation of duties enforced. PENDING POLICY: refuses with DELETION_POLICY_UNDECIDED until deletion-policy-v1 is registered post-DOC-010.';

-- ---------------------------------------------------------------------------
-- DELETE-002: schedule an approved request.
--
-- PENDING POLICY (DELETE-002): the minimum scheduling lead time is a
-- DOC-010 decision requiring qualified counsel. Scheduling refuses with
-- DELETION_POLICY_UNDECIDED until `deletion-policy-v1` carries
-- `minimum_scheduled_lead_hours`.
-- ---------------------------------------------------------------------------

create function graftvision_private.schedule_deletion_request(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_request_id uuid,
  p_scheduled_for timestamptz
)
returns table(request_id uuid, status text, scheduled_for timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_request public.deletion_request%rowtype;
  v_rule jsonb;
  v_lead_text text;
  v_lead_hours integer;
begin
  if p_request_id is null or p_scheduled_for is null then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_SCHEDULE';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_request
  from public.deletion_request r
  where r.clinic_id = v_auth.clinic_id and r.id = p_request_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_REQUEST_NOT_FOUND';
  end if;
  if v_request.status <> 'approved' then
    raise exception using errcode = '22023', message = 'DELETION_SCHEDULE_NOT_ALLOWED';
  end if;

  -- PENDING POLICY (DELETE-002): the minimum lead time is undecided.
  -- Fail closed — never invent a notice window.
  v_rule := graftvision_private.deletion_policy_rule();
  if v_rule is null then
    raise exception using errcode = '42501', message = 'DELETION_POLICY_UNDECIDED';
  end if;
  v_lead_text := v_rule ->> 'minimum_scheduled_lead_hours';
  -- The floor is the policy's call: a counsel-approved rule may set a zero
  -- lead (no notice window). The machinery only requires a non-negative
  -- integer and never invents a default.
  if v_lead_text is null or v_lead_text !~ '^[0-9]+$' then
    raise exception using errcode = '42501', message = 'DELETION_POLICY_UNDECIDED';
  end if;
  v_lead_hours := v_lead_text::integer;

  -- A one-minute clock-skew tolerance keeps the boundary stable when the
  -- caller and the database disagree by moments; the policy lead itself
  -- (hours) is unaffected.
  if p_scheduled_for < clock_timestamp() + make_interval(hours => v_lead_hours)
    - interval '1 minute' then
    raise exception using errcode = '22023', message = 'DELETION_SCHEDULE_TOO_SOON';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_request r set
    status = 'scheduled',
    scheduled_for = p_scheduled_for,
    updated_at = clock_timestamp()
  where r.id = v_request.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.scheduled',
    'deletion_request', v_request.id, 'success', 'database',
    '{}'::jsonb
  );

  return query select r.id, r.status, r.scheduled_for
    from public.deletion_request r where r.id = v_request.id;
end;
$$;

revoke all on function graftvision_private.schedule_deletion_request(uuid, uuid, uuid, timestamptz)
  from public, anon, authenticated;

comment on function graftvision_private.schedule_deletion_request(uuid, uuid, uuid, timestamptz)
  is 'DELETE-002 deletion scheduling. PENDING POLICY: refuses with DELETION_POLICY_UNDECIDED until deletion-policy-v1 carries minimum_scheduled_lead_hours.';

create function graftvision_private.cancel_deletion_request(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_request_id uuid,
  p_reason text
)
returns table(request_id uuid, status text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_request public.deletion_request%rowtype;
begin
  if p_request_id is null
    or p_reason is null or char_length(p_reason) = 0
    or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_CANCEL';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_request
  from public.deletion_request r
  where r.clinic_id = v_auth.clinic_id and r.id = p_request_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_REQUEST_NOT_FOUND';
  end if;
  if v_request.status not in ('requested', 'on_hold', 'approved', 'scheduled') then
    raise exception using errcode = '22023', message = 'DELETION_REQUEST_NOT_CANCELLABLE';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_request r set
    status = 'cancelled',
    decided_at = clock_timestamp(),
    decision_reason = p_reason,
    scheduled_for = null,
    hold_reason = null,
    hold_placed_by = null,
    hold_placed_at = null,
    hold_previous_status = null,
    updated_at = clock_timestamp()
  where r.id = v_request.id;

  -- A queued execution for the request is cancelled alongside it; a
  -- claimed/executing one must be failed explicitly by the worker.
  update public.deletion_execution e set
    status = 'cancelled',
    updated_at = clock_timestamp()
  where e.deletion_request_id = v_request.id
    and e.status = 'queued';

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.cancelled',
    'deletion_request', v_request.id, 'success', 'database',
    jsonb_build_object('previous_status', v_request.status)
  );

  return query select r.id, r.status
    from public.deletion_request r where r.id = v_request.id;
end;
$$;

revoke all on function graftvision_private.cancel_deletion_request(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- DELETE-003: deletion worker lifecycle.
-- ---------------------------------------------------------------------------

-- Claims the oldest due execution (request scheduled and scheduled_for
-- reached) and expands the scope manifest into the per-dimension item
-- ledger. Patient scopes expand to derived | storage | share | session |
-- tombstone; region scopes to derived | tombstone. The ledger rows are the
-- work units the (policy-gated) cleanup step later attests against.
create function graftvision_private.claim_deletion_execution(
  p_worker_identity text
)
returns table(execution_id uuid, clinic_id uuid, request_id uuid, item_count integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_execution public.deletion_execution%rowtype;
  v_request public.deletion_request%rowtype;
  v_item jsonb;
  v_scope_index integer := 0;
  v_domain text;
  v_resource_id text;
  v_categories text[];
  v_category text;
  v_item_count integer := 0;
begin
  if p_worker_identity is null or char_length(p_worker_identity) = 0
    or char_length(p_worker_identity) > 120 then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_WORKER';
  end if;

  select e.* into v_execution
  from public.deletion_execution e
  join public.deletion_request r on r.id = e.deletion_request_id
  where e.status = 'queued'
    and e.attempt_count < e.max_attempts
    and r.status in ('scheduled', 'executing')
    and r.scheduled_for <= clock_timestamp()
  order by r.scheduled_for asc, e.created_at asc
  limit 1
  for update of e skip locked;
  if not found then
    return;
  end if;

  select * into v_request
  from public.deletion_request r
  where r.id = v_execution.deletion_request_id;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  -- Expand the scoped manifest into the cleanup-dimension ledger.
  for v_item in
    select * from jsonb_array_elements(v_request.scope_manifest -> 'scope_items')
  loop
    v_domain := v_item ->> 'domain';
    v_resource_id := v_item ->> 'resource_id';
    if v_domain = 'patient' then
      v_categories := array['derived', 'storage', 'share', 'session', 'tombstone'];
    else
      v_categories := array['derived', 'tombstone'];
    end if;
    foreach v_category in array v_categories loop
      -- Idempotent: a reclaim after retry must not duplicate ledger rows.
      insert into public.deletion_execution_item (
        clinic_id, deletion_execution_id, scope_index, cleanup_category,
        target_reference
      ) values (
        v_execution.clinic_id, v_execution.id, v_scope_index, v_category,
        jsonb_build_object('domain', v_domain, 'resource_id', v_resource_id)
      )
      on conflict (deletion_execution_id, scope_index, cleanup_category)
      do nothing;
      v_item_count := v_item_count + 1;
    end loop;
    v_scope_index := v_scope_index + 1;
  end loop;

  update public.deletion_execution e set
    status = 'claimed',
    claimed_by = p_worker_identity,
    claimed_at = clock_timestamp(),
    heartbeat_at = clock_timestamp(),
    updated_at = clock_timestamp()
  where e.id = v_execution.id;

  update public.deletion_request r set
    status = 'executing',
    updated_at = clock_timestamp()
  where r.id = v_request.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_execution.clinic_id, 'system', 'deletion.execution_claimed',
    'deletion_execution', v_execution.id, 'success', v_execution.id, 'database',
    jsonb_build_object('affected_count', v_item_count)
  ), (
    'clinic', v_execution.clinic_id, 'system', 'deletion.execution_started',
    'deletion_request', v_request.id, 'success', v_execution.id, 'database',
    '{}'::jsonb
  );

  return query select v_execution.id, v_execution.clinic_id,
    v_execution.deletion_request_id, v_item_count;
end;
$$;

revoke all on function graftvision_private.claim_deletion_execution(text)
  from public, anon, authenticated;

-- Read-only rehearsal: proves every scope item is same-clinic, exists, and
-- is still archived before anything destructive can run. Raises
-- DELETION_REHEARSAL_FAILED on any non-ok verdict — the execution cannot
-- proceed past rehearsal with a foreign, missing, or unarchived item.
create function graftvision_private.rehearse_deletion_execution(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_execution_id uuid
)
returns table(
  scope_index integer,
  domain text,
  resource_id text,
  verdict text,
  notes text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_execution public.deletion_execution%rowtype;
  v_item public.deletion_execution_item%rowtype;
  v_domain text;
  v_resource_id text;
  v_resource_uuid uuid;
  v_uuid_ok boolean;
  v_state text;
  v_verdict text;
  v_notes text;
  v_verified integer := 0;
  v_failed integer := 0;
begin
  if p_execution_id is null then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_REHEARSAL';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_execution
  from public.deletion_execution e
  where e.clinic_id = v_auth.clinic_id and e.id = p_execution_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_EXECUTION_NOT_FOUND';
  end if;
  if v_execution.status <> 'claimed' then
    raise exception using errcode = '22023', message = 'DELETION_REHEARSAL_NOT_ALLOWED';
  end if;

  -- One verdict per distinct scope unit (items share scope_index per
  -- cleanup dimension).
  for v_item in
    select distinct on (i.scope_index) i.*
    from public.deletion_execution_item i
    where i.deletion_execution_id = v_execution.id
    order by i.scope_index, i.cleanup_category
  loop
    v_domain := v_item.target_reference ->> 'domain';
    v_resource_id := v_item.target_reference ->> 'resource_id';
    v_verdict := 'ok';
    v_notes := 'same-clinic archived resource';
    begin
      v_resource_uuid := v_resource_id::uuid;
      v_uuid_ok := true;
    exception when invalid_text_representation then
      v_uuid_ok := false;
    end;
    if not v_uuid_ok then
      v_verdict := 'invalid';
      v_notes := 'resource_id is not a uuid';
      v_failed := v_failed + 1;
    else
      if v_domain = 'patient' then
        select p.lifecycle_state into v_state
        from public.patient p
        where p.id = v_resource_uuid and p.clinic_id = v_auth.clinic_id;
      else
        select r.lifecycle_state into v_state
        from public.scalp_region r
        where r.id = v_resource_uuid and r.clinic_id = v_auth.clinic_id;
      end if;
      if not found then
        v_verdict := 'foreign';
        v_notes := 'resource not found in this clinic';
        v_failed := v_failed + 1;
      elsif v_state <> 'archived' then
        v_verdict := 'not_archived';
        v_notes := 'resource left the archived state since the request';
        v_failed := v_failed + 1;
      else
        v_verified := v_verified + 1;
      end if;
    end if;
    scope_index := v_item.scope_index;
    domain := v_domain;
    resource_id := v_resource_id;
    verdict := v_verdict;
    notes := v_notes;
    return next;
  end loop;

  if v_failed > 0 then
    raise exception using errcode = '42501', message = 'DELETION_REHEARSAL_FAILED';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_execution e set
    status = 'rehearsed',
    heartbeat_at = clock_timestamp(),
    updated_at = clock_timestamp()
  where e.id = v_execution.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.execution_rehearsed',
    'deletion_execution', v_execution.id, 'success', 'database',
    jsonb_build_object('affected_count', v_verified)
  );
end;
$$;

revoke all on function graftvision_private.rehearse_deletion_execution(uuid, uuid, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.rehearse_deletion_execution(uuid, uuid, uuid)
  is 'DELETE-003 rehearsal. Read-only proof that every scope unit is same-clinic, exists, and is archived; raises DELETION_REHEARSAL_FAILED otherwise. Nothing destructive runs without a passing rehearsal.';

-- ---------------------------------------------------------------------------
-- DELETE-003: per-item execution.
--
-- PENDING POLICY (DELETE-003): per-category physical cleanup mechanics and
-- approved residual backup handling are DOC-010 / SD-007 decisions
-- requiring qualified counsel. This function refuses with
-- DELETION_POLICY_UNDECIDED until `deletion-policy-v1` is registered — it
-- never deletes on an assumed policy. Once the policy exists, the worker
-- performs the physical cleanup through the approved channel and records
-- its attestation reference here; the ledger transition stays auditable.
-- ---------------------------------------------------------------------------

create function graftvision_private.execute_deletion_item(
  p_worker_identity text,
  p_execution_id uuid,
  p_scope_index integer,
  p_cleanup_category text,
  p_cleanup_attestation jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_execution public.deletion_execution%rowtype;
  v_item public.deletion_execution_item%rowtype;
  v_rule jsonb;
begin
  if p_worker_identity is null or p_execution_id is null
    or p_scope_index is null or p_scope_index < 0
    or p_cleanup_category not in ('derived', 'storage', 'share', 'session', 'tombstone')
    or p_cleanup_attestation is null
    or jsonb_typeof(p_cleanup_attestation) <> 'object' then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_ITEM_EXECUTION';
  end if;
  if nullif(p_cleanup_attestation ->> 'cleanup_channel', '') is null
    or nullif(p_cleanup_attestation ->> 'cleanup_reference', '') is null then
    raise exception using errcode = '22023', message = 'DELETION_ATTESTATION_INVALID';
  end if;

  select * into v_execution
  from public.deletion_execution e
  where e.id = p_execution_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_EXECUTION_NOT_FOUND';
  end if;
  if v_execution.status not in ('rehearsed', 'executing')
    or v_execution.claimed_by is distinct from p_worker_identity then
    raise exception using errcode = '42501', message = 'DELETION_EXECUTION_NOT_CLAIMED';
  end if;

  -- PENDING POLICY (DELETE-003): physical cleanup mechanics and residual
  -- backup handling are undecided. Fail closed — never delete without the
  -- registered policy.
  v_rule := graftvision_private.deletion_policy_rule();
  if v_rule is null then
    raise exception using errcode = '42501', message = 'DELETION_POLICY_UNDECIDED';
  end if;

  select * into v_item
  from public.deletion_execution_item i
  where i.deletion_execution_id = v_execution.id
    and i.scope_index = p_scope_index
    and i.cleanup_category = p_cleanup_category
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_ITEM_NOT_FOUND';
  end if;
  if v_item.status <> 'pending' then
    raise exception using errcode = '22023', message = 'DELETION_ITEM_NOT_PENDING';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_execution_item i set
    status = 'completed',
    cleanup_attestation = p_cleanup_attestation,
    completed_at = clock_timestamp()
  where i.id = v_item.id;

  update public.deletion_execution e set
    status = 'executing',
    heartbeat_at = clock_timestamp(),
    updated_at = clock_timestamp()
  where e.id = v_execution.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_execution.clinic_id, 'system', 'deletion.execution_item_completed',
    'deletion_execution_item', v_item.id, 'success', 'database',
    jsonb_build_object('operation_code', p_cleanup_category)
  );
end;
$$;

revoke all on function graftvision_private.execute_deletion_item(text, uuid, integer, text, jsonb)
  from public, anon, authenticated;

comment on function graftvision_private.execute_deletion_item(text, uuid, integer, text, jsonb)
  is 'DELETE-003 per-item execution ledger. PENDING POLICY: refuses with DELETION_POLICY_UNDECIDED until deletion-policy-v1 is registered; the worker attests the physical cleanup channel per item.';

create function graftvision_private.fail_deletion_execution(
  p_worker_identity text,
  p_execution_id uuid,
  p_failure_code text,
  p_failure_detail text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_execution public.deletion_execution%rowtype;
begin
  if p_worker_identity is null or p_execution_id is null
    or p_failure_code is null or char_length(p_failure_code) = 0
    or char_length(p_failure_code) > 64 then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_EXECUTION_FAILURE';
  end if;

  select * into v_execution
  from public.deletion_execution e
  where e.id = p_execution_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_EXECUTION_NOT_FOUND';
  end if;
  if v_execution.status not in ('claimed', 'rehearsed', 'executing')
    or v_execution.claimed_by is distinct from p_worker_identity then
    raise exception using errcode = '42501', message = 'DELETION_EXECUTION_NOT_CLAIMED';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_execution e set
    status = 'failed',
    attempt_count = e.attempt_count + 1,
    failure_code = p_failure_code,
    failure_detail = nullif(p_failure_detail, ''),
    claimed_by = null,
    updated_at = clock_timestamp()
  where e.id = v_execution.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, reason_code, source_application, metadata
  ) values (
    'clinic', v_execution.clinic_id, 'system', 'deletion.execution_failed',
    'deletion_execution', v_execution.id, 'success', p_failure_code, 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.fail_deletion_execution(text, uuid, text, text)
  from public, anon, authenticated;

create function graftvision_private.retry_deletion_execution(
  p_worker_identity text,
  p_execution_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_execution public.deletion_execution%rowtype;
begin
  if p_worker_identity is null or p_execution_id is null then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_EXECUTION_RETRY';
  end if;

  select * into v_execution
  from public.deletion_execution e
  where e.id = p_execution_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_EXECUTION_NOT_FOUND';
  end if;
  if v_execution.status <> 'failed' then
    raise exception using errcode = '22023', message = 'DELETION_EXECUTION_NOT_RETRYABLE';
  end if;
  if v_execution.attempt_count >= v_execution.max_attempts then
    raise exception using errcode = '22023', message = 'DELETION_EXECUTION_ATTEMPTS_EXHAUSTED';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  -- Failed items return to pending; completed items keep their ledger
  -- state (physical cleanup is not re-run blindly).
  update public.deletion_execution_item i set
    status = 'pending',
    cleanup_attestation = null,
    completed_at = null
  where i.deletion_execution_id = v_execution.id
    and i.status = 'failed';

  update public.deletion_execution e set
    status = 'queued',
    failure_code = null,
    failure_detail = null,
    updated_at = clock_timestamp()
  where e.id = v_execution.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_execution.clinic_id, 'system', 'deletion.execution_retried',
    'deletion_execution', v_execution.id, 'success', 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.retry_deletion_execution(text, uuid)
  from public, anon, authenticated;

-- Terminal completion: every ledger item must be completed and no
-- backup-residual reconciliation may be left undecided. The request
-- carries the executed_at timestamp for the retention evidence trail.
create function graftvision_private.complete_deletion_execution(
  p_worker_identity text,
  p_execution_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_execution public.deletion_execution%rowtype;
  v_open_items integer;
  v_undecided_residuals integer;
begin
  if p_worker_identity is null or p_execution_id is null then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_EXECUTION_COMPLETE';
  end if;

  select * into v_execution
  from public.deletion_execution e
  where e.id = p_execution_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_EXECUTION_NOT_FOUND';
  end if;
  if v_execution.status <> 'executing'
    or v_execution.claimed_by is distinct from p_worker_identity then
    raise exception using errcode = '42501', message = 'DELETION_EXECUTION_NOT_CLAIMED';
  end if;

  select count(*)::integer into v_open_items
  from public.deletion_execution_item i
  where i.deletion_execution_id = v_execution.id
    and i.status <> 'completed';
  if v_open_items > 0 then
    raise exception using errcode = '22023', message = 'DELETION_ITEMS_INCOMPLETE';
  end if;

  -- Backup residuals need an explicit counsel decision before the
  -- execution can close (SD-007 / SD-O3).
  select count(*)::integer into v_undecided_residuals
  from public.deletion_reconciliation r
  where r.deletion_execution_id = v_execution.id
    and r.finding = 'backup_residual'
    and r.outcome = 'pending_decision';
  if v_undecided_residuals > 0 then
    raise exception using errcode = '42501', message = 'DELETION_BACKUP_RESIDUAL_UNDECIDED';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  update public.deletion_execution e set
    status = 'completed',
    updated_at = clock_timestamp()
  where e.id = v_execution.id;

  update public.deletion_request r set
    status = 'completed',
    executed_at = clock_timestamp(),
    updated_at = clock_timestamp()
  where r.id = v_execution.deletion_request_id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_execution.clinic_id, 'system', 'deletion.execution_completed',
    'deletion_execution', v_execution.id, 'success', 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.complete_deletion_execution(text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- DELETE-003: backup/tombstone reconciliation records. Findings are
-- recorded by clinic authority; 'pending_decision' outcomes are the
-- counsel-gated queue for approved residual backup handling (SD-007).
-- ---------------------------------------------------------------------------

create function graftvision_private.record_deletion_reconciliation(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_execution_id uuid,
  p_subject_reference jsonb,
  p_finding text,
  p_outcome text,
  p_detail text
)
returns table(reconciliation_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_execution public.deletion_execution%rowtype;
  v_reconciliation_id uuid := gen_random_uuid();
begin
  if p_execution_id is null
    or p_subject_reference is null
    or jsonb_typeof(p_subject_reference) <> 'object'
    or p_finding not in ('tombstoned', 'backup_residual', 'share_revoked',
      'derived_cleaned', 'orphan_found')
    or p_outcome not in ('resolved', 'pending_decision')
    or (p_detail is not null and char_length(p_detail) > 2000) then
    raise exception using errcode = '22023', message = 'INVALID_DELETION_RECONCILIATION';
  end if;

  select * into v_auth
  from graftvision_private.assert_deletion_clinic_authority(
    p_session_id, p_provider_identity_id,
    array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR']
  );

  select * into v_execution
  from public.deletion_execution e
  where e.clinic_id = v_auth.clinic_id and e.id = p_execution_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'DELETION_EXECUTION_NOT_FOUND';
  end if;

  perform set_config('graftvision.deletion_controlled', 'on', true);

  insert into public.deletion_reconciliation (
    id, clinic_id, deletion_execution_id, subject_reference, finding,
    outcome, detail, recorded_by
  ) values (
    v_reconciliation_id, v_auth.clinic_id, v_execution.id, p_subject_reference,
    p_finding, p_outcome, nullif(p_detail, ''), v_auth.actor_id
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'deletion.reconciliation_recorded',
    'deletion_reconciliation', v_reconciliation_id, 'success', v_execution.id, 'database',
    jsonb_build_object('operation_code', p_finding, 'outcome_code', p_outcome)
  );

  return query select v_reconciliation_id;
end;
$$;

revoke all on function graftvision_private.record_deletion_reconciliation(uuid, uuid, uuid, jsonb, text, text, text)
  from public, anon, authenticated;
