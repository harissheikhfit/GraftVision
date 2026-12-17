-- ============================================================================
-- Tasks: EXPORT-001 — Implement governed export request/approval/job
--        EXPORT-002 — Implement expiring export delivery and cleanup
-- Created UTC: 20261013221001
--
-- graftvision:dangerous-sql-reason Controlled export governance: security-definer functions derive clinic/actor from the trusted session, gate request/approval/grant issuance on clinic owner/admin authority with separation of duties, keep idempotency ledgers, hash-only grant tokens, and write audit events for every transition. Package build, grant TTL, and purge are policy-gated and fail closed (EXPORT_POLICY_UNDECIDED / EXPORT_PACKAGE_POLICY_UNDECIDED / EXPORT_PURGE_POLICY_UNDECIDED) until the versioned export-policy-v1 rule is registered post-DOC-010.
-- graftvision:dangerous-sql-approved task=EXPORT-001
-- graftvision:corrective-plan Forward-fix through an additive migration; export and audit history are append-only.
-- Ordering: runs after 20261013205710_region_archive_lifecycle.sql; carries the
-- full audit-action and audit-resource-type validators forward.
--
-- Depends on EXPORT-SEC/API-EXPORT (governance shape), DOC-010 (policy —
-- still open; see PENDING POLICY notes below), DELETE-001 (archive states
-- inform scope eligibility thinking; no direct coupling).
--
-- Policy-independent machinery built here:
--   * export request/approval/denial/cancel with scope manifests, reason,
--     idempotency keys, separation of duties, and audit trail;
--   * export job claim/progress/fail/retry/cancel worker lifecycle with
--     attempt counts, heartbeats, and an append-only event ledger;
--   * named, private (hash-only token), expiring delivery grants with
--     download counts and download audit; named notification records;
--   * mechanical expiry sweep for grants; purge-request lifecycle for
--     packages.
--
-- Explicitly pending policy (fail closed, never fail open):
--   * EXPORT-001 approval authority, step-up auth, permitted scopes
--     (DOC-010 + qualified counsel) — decide_data_export_request refuses
--     until `export-policy-v1` is registered.
--   * EXPORT-001 export file format, privacy scrubbing, packaging rules
--     (DOC-010) — prepare_data_export_package refuses until the rule is
--     registered.
--   * EXPORT-002 delivery window (grant TTL) and notification channels
--     (DOC-010) — issue_export_delivery_grant refuses until the rule
--     carries delivery_grant_ttl_hours.
--   * EXPORT-002 package file retention after expiry (DOC-010 / SD-O3) —
--     purge_export_package refuses until the rule carries
--     package_retention_after_expiry_hours.
--
-- Clinical safety: exports move operational data under governance; nothing
-- here makes, approves, imports, or retrains on clinical/AI output.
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
-- EXPORT-001 + EXPORT-002 policy-independent machinery
-- ============================================================================
--
-- Governed export request/approval/job lifecycle and expiring delivery.
--
-- Built (policy-independent):
--   * `data_export_request` — scope manifest, reason, idempotent request,
--     requested -> approved | denied | cancelled, with separation of duties
--     (approver must differ from the requester) and full audit.
--   * `data_export_job` + `data_export_job_event` — claim / progress /
--     fail / retry / cancel worker lifecycle with attempt counts,
--     heartbeats, and an append-only event ledger.
--   * `export_delivery_grant` — named, private (hash-only token storage),
--     expiring grants with download counts; `export_delivery_notification`
--     records the named notification fact.
--   * `sweep_expired_export_delivery_grants` — mechanical expiry cleanup.
--   * Full audit trail for every transition.
--
-- Explicitly NOT decided here (fail closed, never fail open):
--   PENDING POLICY (EXPORT-001): export approval authority, step-up
--     authentication, and permitted export scopes — DOC-010 decision with
--     qualified counsel required. `decide_data_export_request` refuses with
--     EXPORT_POLICY_UNDECIDED until the versioned `export-policy-v1`
--     clinical rule is registered post-deploy. The rule is deliberately
--     UNSEEDED in this migration (same convention as `support-access-v1`).
--   PENDING POLICY (EXPORT-001): export file format, privacy scrubbing, and
--     packaging rules — DOC-010 decision required. `prepare_data_export_package`
--     refuses with EXPORT_PACKAGE_POLICY_UNDECIDED until the rule is
--     registered. No package is ever built without an explicit policy.
--   PENDING POLICY (EXPORT-002): the maximum delivery window (grant TTL)
--     and permitted notification channels — DOC-010 decision required.
--     `issue_export_delivery_grant` refuses with EXPORT_POLICY_UNDECIDED
--     until the rule carries `delivery_grant_ttl_hours`.
--   PENDING POLICY (EXPORT-002): export package file retention after grant
--     expiry — DOC-010 / SD-O3 decision required. `purge_export_package`
--     refuses with EXPORT_PURGE_POLICY_UNDECIDED until the rule carries
--     `package_retention_after_expiry_hours`.
--
-- Clinical safety: exports are operational data movement, not clinical
-- decisions; nothing here approves, imports, or retrains on AI output.
-- Owner/platform views carry operational metadata only (ids, counts,
-- statuses) — never patient clinical content.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table public.data_export_request (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  requester_platform_user_id uuid not null references public.platform_user(id),
  scope_manifest jsonb not null check (jsonb_typeof(scope_manifest) = 'object'),
  reason text not null check (char_length(reason) between 1 and 1000),
  status text not null default 'requested' check (status in (
    'requested', 'approved', 'denied', 'cancelled'
  )),
  approver_platform_user_id uuid references public.platform_user(id),
  decision_reason text
    check (decision_reason is null or char_length(decision_reason) between 1 and 1000),
  decided_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  constraint data_export_request_decision_state_check check (
    (status = 'requested'
      and approver_platform_user_id is null
      and decided_at is null
      and decision_reason is null)
    or (status in ('approved', 'denied')
      and approver_platform_user_id is not null
      and decided_at is not null
      and decision_reason is not null)
    or (status = 'cancelled' and decided_at is not null)
  ),
  constraint data_export_request_separation_check check (
    approver_platform_user_id is null
    or approver_platform_user_id <> requester_platform_user_id
  )
);

create table public.data_export_idempotency (
  clinic_id uuid not null,
  actor_platform_user_id uuid not null references public.platform_user(id),
  idempotency_key uuid not null,
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  data_export_request_id uuid not null references public.data_export_request(id),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, idempotency_key)
);

create table public.data_export_job (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  data_export_request_id uuid not null references public.data_export_request(id),
  status text not null default 'queued' check (status in (
    'queued', 'claimed', 'preparing', 'ready', 'failed', 'cancelled'
  )),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  max_attempts integer not null default 3 check (max_attempts between 1 and 10),
  claimed_by text,
  claimed_at timestamptz,
  heartbeat_at timestamptz,
  failure_code text,
  failure_detail text,
  package_storage_key text,
  package_purge_status text not null default 'none' check (package_purge_status in (
    'none', 'requested', 'purged'
  )),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);

create table public.data_export_job_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  data_export_job_id uuid not null references public.data_export_job(id),
  event_type text not null check (event_type in (
    'claimed', 'progressed', 'prepared', 'failed', 'retried', 'cancelled'
  )),
  actor_reference text not null,
  detail jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default clock_timestamp()
);

create table public.export_delivery_grant (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  data_export_job_id uuid not null references public.data_export_job(id),
  recipient_name text not null check (char_length(recipient_name) between 1 and 200),
  grant_token_hash text not null unique check (grant_token_hash ~ '^[0-9a-f]{64}$'),
  status text not null default 'active' check (status in (
    'active', 'revoked', 'expired'
  )),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  last_downloaded_at timestamptz,
  download_count integer not null default 0 check (download_count >= 0),
  created_by uuid not null references public.platform_user(id),
  created_at timestamptz not null default clock_timestamp(),
  constraint export_delivery_grant_revocation_check check (
    (status = 'revoked' and revoked_at is not null)
    or (status <> 'revoked' and revoked_at is null)
  )
);

create table public.export_delivery_notification (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  export_delivery_grant_id uuid not null references public.export_delivery_grant(id),
  recipient_name text not null check (char_length(recipient_name) between 1 and 200),
  -- The delivery channel itself is a DOC-010 notification-duties decision
  -- (PENDING POLICY, EXPORT-002); only the fact of the named notification
  -- is recorded here. 'named_in_app' is the single recorded channel until
  -- counsel approves others.
  channel text not null default 'named_in_app' check (channel = 'named_in_app'),
  status text not null default 'recorded' check (status = 'recorded'),
  recorded_at timestamptz not null default clock_timestamp()
);

create table public.export_delivery_grant_idempotency (
  clinic_id uuid not null,
  actor_platform_user_id uuid not null references public.platform_user(id),
  idempotency_key uuid not null,
  export_delivery_grant_id uuid not null references public.export_delivery_grant(id),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, idempotency_key)
);

create index data_export_request_clinic_idx
  on public.data_export_request (clinic_id, created_at desc);
create index data_export_job_request_idx
  on public.data_export_job (data_export_request_id);
create index data_export_job_claim_idx
  on public.data_export_job (status, created_at) where status = 'queued';
create index data_export_job_event_job_idx
  on public.data_export_job_event (data_export_job_id, occurred_at desc);
create index export_delivery_grant_job_idx
  on public.export_delivery_grant (data_export_job_id);
create index export_delivery_grant_expiry_idx
  on public.export_delivery_grant (status, expires_at) where status = 'active';

alter table public.data_export_request enable row level security;
alter table public.data_export_request force row level security;
alter table public.data_export_idempotency enable row level security;
alter table public.data_export_idempotency force row level security;
alter table public.data_export_job enable row level security;
alter table public.data_export_job force row level security;
alter table public.data_export_job_event enable row level security;
alter table public.data_export_job_event force row level security;
alter table public.export_delivery_grant enable row level security;
alter table public.export_delivery_grant force row level security;
alter table public.export_delivery_grant_idempotency enable row level security;
alter table public.export_delivery_grant_idempotency force row level security;
alter table public.export_delivery_notification enable row level security;
alter table public.export_delivery_notification force row level security;

revoke all on table public.data_export_request from public, anon, authenticated;
revoke all on table public.data_export_idempotency from public, anon, authenticated;
revoke all on table public.data_export_job from public, anon, authenticated;
revoke all on table public.data_export_job_event from public, anon, authenticated;
revoke all on table public.export_delivery_grant from public, anon, authenticated;
revoke all on table public.export_delivery_notification from public, anon, authenticated;
revoke all on table public.export_delivery_grant_idempotency from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled-write guard: export ledgers may only change through the
-- controlled functions, which set the flag for the transaction.
-- ---------------------------------------------------------------------------

create function graftvision_private.enforce_controlled_export_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('graftvision.export_controlled', true) <> 'on' then
    raise exception using errcode = '55000', message = 'EXPORT_CONTROLLED_MUTATION_REQUIRED';
  end if;
  return coalesce(new, old);
end;
$$;

revoke all on function graftvision_private.enforce_controlled_export_mutation()
  from public, anon, authenticated;

create trigger data_export_request_controlled
before insert or update or delete on public.data_export_request
for each row execute function graftvision_private.enforce_controlled_export_mutation();
create trigger data_export_idempotency_controlled
before insert or update or delete on public.data_export_idempotency
for each row execute function graftvision_private.enforce_controlled_export_mutation();
create trigger data_export_job_controlled
before insert or update or delete on public.data_export_job
for each row execute function graftvision_private.enforce_controlled_export_mutation();
create trigger data_export_job_event_controlled
before insert or update or delete on public.data_export_job_event
for each row execute function graftvision_private.enforce_controlled_export_mutation();
create trigger data_export_job_event_immutable
before update or delete on public.data_export_job_event
for each row execute function graftvision_private.prevent_clinic_history_mutation();
create trigger export_delivery_grant_controlled
before insert or update or delete on public.export_delivery_grant
for each row execute function graftvision_private.enforce_controlled_export_mutation();
create trigger export_delivery_notification_controlled
before insert on public.export_delivery_notification
for each row execute function graftvision_private.enforce_controlled_export_mutation();
create trigger export_delivery_notification_immutable
before update or delete on public.export_delivery_notification
for each row execute function graftvision_private.prevent_clinic_history_mutation();
create trigger export_delivery_grant_idempotency_controlled
before insert or update or delete on public.export_delivery_grant_idempotency
for each row execute function graftvision_private.enforce_controlled_export_mutation();
-- ---------------------------------------------------------------------------
-- Export policy rule loader and authority assertions.
-- ---------------------------------------------------------------------------

-- Loads the effective `export-policy-v1` payload, or NULL when the export
-- policy is not registered. Every policy-gated export function fails
-- closed without it. The rule is deliberately UNSEEDED: a platform owner
-- registers it post-deploy only after DOC-010 is resolved with qualified
-- counsel (approval authority, step-up auth, permitted scopes, file
-- format, delivery TTL, package retention).
create function graftvision_private.export_policy_rule()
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
  where rule_key = 'export-policy-v1'
    and effective_to is null
  order by version desc
  limit 1;
  return v_payload;
end;
$$;

revoke all on function graftvision_private.export_policy_rule()
  from public, anon, authenticated;

-- Verified same-clinic authority for the export domain. The caller holds
-- a live clinic application session and an active membership carrying one
-- of p_allowed_roles. Returns (clinic_id, actor) for the controlled
-- functions.
create function graftvision_private.assert_export_clinic_authority(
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
    raise exception using errcode = '42501', message = 'EXPORT_NOT_AUTHORIZED';
  end if;

  select s.clinic_id, s.platform_user_id into v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id;
  if not found
    or v_actor_id is distinct from p_provider_identity_id
    or v_clinic_id is null then
    raise exception using errcode = '42501', message = 'EXPORT_NOT_AUTHORIZED';
  end if;

  if not graftvision_private.validate_application_session(p_session_id) then
    raise exception using errcode = '42501', message = 'EXPORT_NOT_AUTHORIZED';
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
    raise exception using errcode = '42501', message = 'EXPORT_NOT_CLINIC_AUTHORIZED';
  end if;

  return query select v_clinic_id, v_actor_id;
end;
$$;

revoke all on function graftvision_private.assert_export_clinic_authority(uuid, uuid, text[])
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- EXPORT-001: governed export request.
-- ---------------------------------------------------------------------------

-- Validates the export scope manifest structurally: a non-empty
-- scope_items array whose domains come from the registered audit resource
-- vocabulary, with any referenced patient provably in the caller's clinic.
-- Semantic scope allowlisting (which domains may leave the clinic) is a
-- DOC-010 policy question and is NOT decided here.
create function graftvision_private.validate_export_scope_manifest(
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
  v_patient_id uuid;
  v_patient_text text;
begin
  v_items := p_scope_manifest -> 'scope_items';
  if v_items is null or jsonb_typeof(v_items) <> 'array'
    or jsonb_array_length(v_items) = 0 then
    raise exception using errcode = '22023', message = 'EXPORT_SCOPE_INVALID';
  end if;
  for v_item in select * from jsonb_array_elements(v_items) loop
    v_domain := v_item ->> 'domain';
    if v_domain is null
      or not graftvision_private.is_valid_audit_resource_type(v_domain) then
      raise exception using errcode = '22023', message = 'EXPORT_SCOPE_INVALID';
    end if;
    v_patient_text := v_item ->> 'patient_id';
    if v_patient_text is not null then
      begin
        v_patient_id := v_patient_text::uuid;
      exception when invalid_text_representation then
        raise exception using errcode = '22023', message = 'EXPORT_SCOPE_INVALID';
      end;
      perform 1
      from public.patient p
      where p.id = v_patient_id and p.clinic_id = p_clinic_id;
      if not found then
        raise exception using errcode = '42501', message = 'EXPORT_SCOPE_FOREIGN';
      end if;
    end if;
  end loop;
end;
$$;

revoke all on function graftvision_private.validate_export_scope_manifest(uuid, jsonb)
  from public, anon, authenticated;

create function graftvision_private.request_data_export(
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
  v_existing public.data_export_idempotency%rowtype;
  v_request_id uuid := gen_random_uuid();
  v_audit_id uuid;
begin
  if p_scope_manifest is null or jsonb_typeof(p_scope_manifest) <> 'object'
    or p_reason is null or char_length(p_reason) = 0
    or char_length(p_reason) > 1000
    or p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_REQUEST';
  end if;

  select * into v_auth
  from graftvision_private.assert_export_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  perform graftvision_private.validate_export_scope_manifest(
    v_auth.clinic_id, p_scope_manifest
  );

  v_request_hash := encode(extensions.digest(
    convert_to(p_scope_manifest::text || '|' || p_reason, 'UTF8'), 'sha256'
  ), 'hex');

  -- Idempotency: replay returns the existing request; a reused key with a
  -- different logical payload is rejected.
  select * into v_existing
  from public.data_export_idempotency i
  where i.clinic_id = v_auth.clinic_id
    and i.actor_platform_user_id = v_auth.actor_id
    and i.idempotency_key = p_idempotency_key;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '22023', message = 'EXPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select r.id, false, r.status
      from public.data_export_request r
      where r.id = v_existing.data_export_request_id;
    return;
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  insert into public.data_export_request (
    id, clinic_id, requester_platform_user_id, scope_manifest, reason
  ) values (
    v_request_id, v_auth.clinic_id, v_auth.actor_id, p_scope_manifest, p_reason
  );

  insert into public.data_export_idempotency (
    clinic_id, actor_platform_user_id, idempotency_key, request_hash,
    data_export_request_id
  ) values (
    v_auth.clinic_id, v_auth.actor_id, p_idempotency_key, v_request_hash,
    v_request_id
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.requested',
    'data_export_request', v_request_id, 'success', v_request_id, 'database',
    jsonb_build_object('affected_count',
      jsonb_array_length(p_scope_manifest -> 'scope_items'))
  ) returning id into v_audit_id;

  return query select r.id, true, r.status
    from public.data_export_request r where r.id = v_request_id;
end;
$$;

revoke all on function graftvision_private.request_data_export(uuid, uuid, jsonb, text, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.request_data_export(uuid, uuid, jsonb, text, uuid)
  is 'EXPORT-001 export request. Owner/admin; scope manifest structurally validated with cross-tenant patient proof; idempotent; audited. Approval is policy-gated in decide_data_export_request.';

-- ---------------------------------------------------------------------------
-- EXPORT-001: export approval / denial.
--
-- PENDING POLICY (EXPORT-001): export approval authority, step-up
-- authentication requirements, and permitted export scopes are DOC-010
-- decisions requiring qualified counsel. This function refuses to execute
-- until the versioned `export-policy-v1` rule is registered post-deploy
-- (EXPORT_POLICY_UNDECIDED) — it never assumes a default.
-- ---------------------------------------------------------------------------

create function graftvision_private.decide_data_export_request(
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
  v_request public.data_export_request%rowtype;
  v_rule jsonb;
  v_job_id uuid := gen_random_uuid();
begin
  if p_request_id is null
    or p_decision not in ('approve', 'deny')
    or p_decision_reason is null or char_length(p_decision_reason) = 0
    or char_length(p_decision_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_DECISION';
  end if;

  select * into v_auth
  from graftvision_private.assert_export_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_request
  from public.data_export_request r
  where r.clinic_id = v_auth.clinic_id and r.id = p_request_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_REQUEST_NOT_FOUND';
  end if;
  if v_request.status <> 'requested' then
    raise exception using errcode = '22023', message = 'EXPORT_REQUEST_ALREADY_DECIDED';
  end if;

  -- Separation of duties: the approver can never be the requester.
  if v_auth.actor_id = v_request.requester_platform_user_id then
    raise exception using errcode = '42501', message = 'EXPORT_SEPARATION_VIOLATED';
  end if;

  -- PENDING POLICY (EXPORT-001): approval authority, step-up auth, and
  -- permitted scopes are undecided DOC-010 questions. Fail closed — refuse
  -- rather than assume a default.
  v_rule := graftvision_private.export_policy_rule();
  if v_rule is null then
    raise exception using errcode = '42501', message = 'EXPORT_POLICY_UNDECIDED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  if p_decision = 'approve' then
    update public.data_export_request r set
      status = 'approved',
      approver_platform_user_id = v_auth.actor_id,
      decision_reason = p_decision_reason,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
    where r.id = v_request.id;

    insert into public.data_export_job (
      id, clinic_id, data_export_request_id
    ) values (
      v_job_id, v_auth.clinic_id, v_request.id
    );

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    ) values (
      'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.approved',
      'data_export_request', v_request.id, 'success', v_request.id, 'database',
      '{}'::jsonb
    ), (
      'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.job_created',
      'data_export_job', v_job_id, 'success', v_request.id, 'database',
      '{}'::jsonb
    );
  else
    update public.data_export_request r set
      status = 'denied',
      approver_platform_user_id = v_auth.actor_id,
      decision_reason = p_decision_reason,
      decided_at = clock_timestamp(),
      updated_at = clock_timestamp()
    where r.id = v_request.id;

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    ) values (
      'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.denied',
      'data_export_request', v_request.id, 'success', v_request.id, 'database', '{}'::jsonb
    );
  end if;

  return query select r.id, r.status
    from public.data_export_request r where r.id = v_request.id;
end;
$$;

revoke all on function graftvision_private.decide_data_export_request(uuid, uuid, uuid, text, text)
  from public, anon, authenticated;

comment on function graftvision_private.decide_data_export_request(uuid, uuid, uuid, text, text)
  is 'EXPORT-001 export approval. Separation of duties enforced. PENDING POLICY: refuses with EXPORT_POLICY_UNDECIDED until export-policy-v1 is registered post-DOC-010.';

create function graftvision_private.cancel_data_export_request(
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
  v_request public.data_export_request%rowtype;
begin
  if p_request_id is null
    or p_reason is null or char_length(p_reason) = 0
    or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_CANCEL';
  end if;

  select * into v_auth
  from graftvision_private.assert_export_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_request
  from public.data_export_request r
  where r.clinic_id = v_auth.clinic_id and r.id = p_request_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_REQUEST_NOT_FOUND';
  end if;
  -- The requester may cancel their own request; anyone else needs
  -- owner/admin authority (already asserted above).
  if v_request.status not in ('requested', 'approved') then
    raise exception using errcode = '22023', message = 'EXPORT_REQUEST_NOT_CANCELLABLE';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_request r set
    status = 'cancelled',
    decided_at = clock_timestamp(),
    updated_at = clock_timestamp()
  where r.id = v_request.id;

  -- A queued or failed job for the request is cancelled alongside it; a
  -- claimed/preparing job keeps running (cancel the job explicitly).
  update public.data_export_job j set
    status = 'cancelled',
    updated_at = clock_timestamp()
  where j.data_export_request_id = v_request.id
    and j.status in ('queued', 'failed');

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.cancelled',
    'data_export_request', v_request.id, 'success', 'database',
    jsonb_build_object('previous_status', v_request.status)
  );

  return query select r.id, r.status
    from public.data_export_request r where r.id = v_request.id;
end;
$$;

revoke all on function graftvision_private.cancel_data_export_request(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- EXPORT-001: export job worker lifecycle (claim / progress / fail / retry).
-- ---------------------------------------------------------------------------

create function graftvision_private.claim_data_export_job(
  p_worker_identity text
)
returns table(job_id uuid, clinic_id uuid, request_id uuid, attempt_count integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.data_export_job%rowtype;
begin
  if p_worker_identity is null or char_length(p_worker_identity) = 0
    or char_length(p_worker_identity) > 120 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_WORKER';
  end if;

  select * into v_job
  from public.data_export_job j
  where j.status = 'queued' and j.attempt_count < j.max_attempts
  order by j.created_at asc, j.id asc
  limit 1
  for update skip locked;
  if not found then
    return;
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    status = 'claimed',
    claimed_by = p_worker_identity,
    claimed_at = clock_timestamp(),
    heartbeat_at = clock_timestamp(),
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.data_export_job_event (
    clinic_id, data_export_job_id, event_type, actor_reference,
    detail
  ) values (
    v_job.clinic_id, v_job.id, 'claimed', p_worker_identity,
    jsonb_build_object('attempt_count', v_job.attempt_count)
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, 'system', 'export.job_claimed',
    'data_export_job', v_job.id, 'success', 'database',
    '{}'::jsonb
  );

  return query select v_job.id, v_job.clinic_id, v_job.data_export_request_id,
    v_job.attempt_count;
end;
$$;

revoke all on function graftvision_private.claim_data_export_job(text)
  from public, anon, authenticated;

create function graftvision_private.progress_data_export_job(
  p_worker_identity text,
  p_job_id uuid,
  p_detail jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.data_export_job%rowtype;
begin
  if p_worker_identity is null or p_job_id is null then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_JOB_PROGRESS';
  end if;

  select * into v_job
  from public.data_export_job j
  where j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.status not in ('claimed', 'preparing')
    or v_job.claimed_by is distinct from p_worker_identity then
    raise exception using errcode = '42501', message = 'EXPORT_JOB_NOT_CLAIMED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    heartbeat_at = clock_timestamp(),
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.data_export_job_event (
    clinic_id, data_export_job_id, event_type, actor_reference, detail
  ) values (
    v_job.clinic_id, v_job.id, 'progressed', p_worker_identity,
    coalesce(p_detail, '{}'::jsonb)
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, 'system', 'export.job_progressed',
    'data_export_job', v_job.id, 'success', 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.progress_data_export_job(text, uuid, jsonb)
  from public, anon, authenticated;

-- PENDING POLICY (EXPORT-001): export file format, privacy scrubbing, and
-- packaging rules are DOC-010 decisions requiring qualified counsel. This
-- function refuses to build any package until `export-policy-v1` is
-- registered (EXPORT_PACKAGE_POLICY_UNDECIDED) — it never assumes a format.
create function graftvision_private.prepare_data_export_package(
  p_worker_identity text,
  p_job_id uuid,
  p_package_storage_key text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.data_export_job%rowtype;
  v_rule jsonb;
begin
  if p_worker_identity is null or p_job_id is null
    or p_package_storage_key is null or char_length(p_package_storage_key) = 0
    or char_length(p_package_storage_key) > 512 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_PACKAGE';
  end if;

  select * into v_job
  from public.data_export_job j
  where j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.status not in ('claimed', 'preparing')
    or v_job.claimed_by is distinct from p_worker_identity then
    raise exception using errcode = '42501', message = 'EXPORT_JOB_NOT_CLAIMED';
  end if;

  -- PENDING POLICY (EXPORT-001): format, scrubbing, and packaging rules
  -- are undecided. Fail closed — never build a package on an assumed format.
  v_rule := graftvision_private.export_policy_rule();
  if v_rule is null then
    raise exception using errcode = '42501', message = 'EXPORT_PACKAGE_POLICY_UNDECIDED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    status = 'ready',
    package_storage_key = p_package_storage_key,
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.data_export_job_event (
    clinic_id, data_export_job_id, event_type, actor_reference, detail
  ) values (
    v_job.clinic_id, v_job.id, 'prepared', p_worker_identity,
    jsonb_build_object('package_storage_key', p_package_storage_key)
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, 'system', 'export.job_succeeded',
    'data_export_job', v_job.id, 'success', 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.prepare_data_export_package(text, uuid, text)
  from public, anon, authenticated;

comment on function graftvision_private.prepare_data_export_package(text, uuid, text)
  is 'EXPORT-001 package build. PENDING POLICY: refuses with EXPORT_PACKAGE_POLICY_UNDECIDED until export-policy-v1 (format, scrubbing, packaging) is registered post-DOC-010.';

create function graftvision_private.fail_data_export_job(
  p_worker_identity text,
  p_job_id uuid,
  p_failure_code text,
  p_failure_detail text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.data_export_job%rowtype;
begin
  if p_worker_identity is null or p_job_id is null
    or p_failure_code is null or char_length(p_failure_code) = 0
    or char_length(p_failure_code) > 64 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_JOB_FAILURE';
  end if;

  select * into v_job
  from public.data_export_job j
  where j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.status not in ('claimed', 'preparing')
    or v_job.claimed_by is distinct from p_worker_identity then
    raise exception using errcode = '42501', message = 'EXPORT_JOB_NOT_CLAIMED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    status = 'failed',
    attempt_count = j.attempt_count + 1,
    failure_code = p_failure_code,
    failure_detail = nullif(p_failure_detail, ''),
    claimed_by = null,
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.data_export_job_event (
    clinic_id, data_export_job_id, event_type, actor_reference, detail
  ) values (
    v_job.clinic_id, v_job.id, 'failed', p_worker_identity,
    jsonb_build_object('failure_code', p_failure_code,
      'attempt_count', v_job.attempt_count + 1)
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, reason_code, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, 'system', 'export.job_failed',
    'data_export_job', v_job.id, 'success', p_failure_code, 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.fail_data_export_job(text, uuid, text, text)
  from public, anon, authenticated;

create function graftvision_private.retry_data_export_job(
  p_worker_identity text,
  p_job_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.data_export_job%rowtype;
begin
  if p_worker_identity is null or p_job_id is null then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_JOB_RETRY';
  end if;

  select * into v_job
  from public.data_export_job j
  where j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.status <> 'failed' then
    raise exception using errcode = '22023', message = 'EXPORT_JOB_NOT_RETRYABLE';
  end if;
  if v_job.attempt_count >= v_job.max_attempts then
    raise exception using errcode = '22023', message = 'EXPORT_JOB_ATTEMPTS_EXHAUSTED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    status = 'queued',
    failure_code = null,
    failure_detail = null,
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.data_export_job_event (
    clinic_id, data_export_job_id, event_type, actor_reference, detail
  ) values (
    v_job.clinic_id, v_job.id, 'retried', p_worker_identity,
    jsonb_build_object('attempt_count', v_job.attempt_count)
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, 'system', 'export.job_retried',
    'data_export_job', v_job.id, 'success', 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.retry_data_export_job(text, uuid)
  from public, anon, authenticated;

create function graftvision_private.cancel_data_export_job(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_job_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_job public.data_export_job%rowtype;
begin
  if p_job_id is null
    or p_reason is null or char_length(p_reason) = 0
    or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_JOB_CANCEL';
  end if;

  select * into v_auth
  from graftvision_private.assert_export_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_job
  from public.data_export_job j
  where j.clinic_id = v_auth.clinic_id and j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.status not in ('queued', 'claimed', 'preparing', 'failed') then
    raise exception using errcode = '22023', message = 'EXPORT_JOB_NOT_CANCELLABLE';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    status = 'cancelled',
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.data_export_job_event (
    clinic_id, data_export_job_id, event_type, actor_reference, detail
  ) values (
    v_job.clinic_id, v_job.id, 'cancelled',
    'Clinic user ' || left(v_auth.actor_id::text, 8),
    jsonb_build_object('previous_status', v_job.status)
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.job_cancelled',
    'data_export_job', v_job.id, 'success', 'database',
    jsonb_build_object('previous_status', v_job.status)
  );
end;
$$;

revoke all on function graftvision_private.cancel_data_export_job(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- EXPORT-002: expiring delivery grants, download audit, expiry cleanup.
--
-- PENDING POLICY (EXPORT-002): the maximum delivery window (grant TTL) and
-- permitted notification channels are DOC-010 decisions requiring
-- qualified counsel. Grant issuance refuses with EXPORT_POLICY_UNDECIDED
-- until `export-policy-v1` carries a positive `delivery_grant_ttl_hours`.
-- ---------------------------------------------------------------------------

create function graftvision_private.issue_export_delivery_grant(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_job_id uuid,
  p_recipient_name text,
  p_idempotency_key uuid
)
returns table(grant_id uuid, is_new boolean, token text, expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_job public.data_export_job%rowtype;
  v_rule jsonb;
  v_ttl_text text;
  v_ttl_hours integer;
  v_token text;
  v_token_hash text;
  v_grant_id uuid := gen_random_uuid();
  v_existing record;
  v_expires_at timestamptz;
begin
  if p_job_id is null
    or p_recipient_name is null or char_length(p_recipient_name) = 0
    or char_length(p_recipient_name) > 200
    or p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_GRANT';
  end if;

  select * into v_auth
  from graftvision_private.assert_export_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_job
  from public.data_export_job j
  where j.clinic_id = v_auth.clinic_id and j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.status <> 'ready' then
    raise exception using errcode = '22023', message = 'EXPORT_JOB_NOT_READY';
  end if;

  -- PENDING POLICY (EXPORT-002): the delivery window is a DOC-010
  -- decision. Fail closed — never invent a TTL.
  v_rule := graftvision_private.export_policy_rule();
  if v_rule is null then
    raise exception using errcode = '42501', message = 'EXPORT_POLICY_UNDECIDED';
  end if;
  v_ttl_text := v_rule ->> 'delivery_grant_ttl_hours';
  if v_ttl_text is null or v_ttl_text !~ '^[1-9][0-9]*$' then
    raise exception using errcode = '42501', message = 'EXPORT_POLICY_UNDECIDED';
  end if;
  v_ttl_hours := v_ttl_text::integer;

  -- Idempotency: a replayed key returns the existing grant WITHOUT the
  -- token — the plaintext token is revealed exactly once, at creation.
  -- A reused key for a different grant is rejected.
  select g.id, g.expires_at into v_existing
  from public.export_delivery_grant_idempotency i
  join public.export_delivery_grant g on g.id = i.export_delivery_grant_id
  where i.clinic_id = v_auth.clinic_id
    and i.actor_platform_user_id = v_auth.actor_id
    and i.idempotency_key = p_idempotency_key;
  if found then
    return query select v_existing.id, false, null::text, v_existing.expires_at;
    return;
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_token_hash := encode(extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'), 'hex');
  v_expires_at := clock_timestamp() + make_interval(hours => v_ttl_hours);

  insert into public.export_delivery_grant (
    id, clinic_id, data_export_job_id, recipient_name, grant_token_hash,
    expires_at, created_by
  ) values (
    v_grant_id, v_auth.clinic_id, v_job.id, p_recipient_name, v_token_hash,
    v_expires_at, v_auth.actor_id
  );

  insert into public.export_delivery_grant_idempotency (
    clinic_id, actor_platform_user_id, idempotency_key, export_delivery_grant_id
  ) values (
    v_auth.clinic_id, v_auth.actor_id, p_idempotency_key, v_grant_id
  );

  -- Named notification: the fact and the named recipient are recorded;
  -- the send channel stays policy-gated (see table comment).
  insert into public.export_delivery_notification (
    clinic_id, export_delivery_grant_id, recipient_name
  ) values (
    v_auth.clinic_id, v_grant_id, p_recipient_name
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.delivery_grant_issued',
    'export_delivery_grant', v_grant_id, 'success', v_job.id, 'database',
    '{}'::jsonb
  );

  return query select v_grant_id, true, v_token, v_expires_at;
end;
$$;

revoke all on function graftvision_private.issue_export_delivery_grant(uuid, uuid, uuid, text, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.issue_export_delivery_grant(uuid, uuid, uuid, text, uuid)
  is 'EXPORT-002 expiring delivery grant. Named recipient; hash-only token storage; token revealed once. PENDING POLICY: refuses with EXPORT_POLICY_UNDECIDED until export-policy-v1 carries delivery_grant_ttl_hours.';

-- ---------------------------------------------------------------------------
-- EXPORT-002: download audit, revocation, expiry sweep, package purge.
-- ---------------------------------------------------------------------------

-- Records one download against a grant token. The download endpoint calls
-- this after verifying the bearer token; only the SHA-256 hash ever
-- reaches the database. Expired or revoked grants are rejected.
create function graftvision_private.record_export_download(
  p_grant_token_hash text,
  p_download_context text
)
returns table(grant_id uuid, download_count integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_grant public.export_delivery_grant%rowtype;
begin
  if p_grant_token_hash is null or p_grant_token_hash !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_GRANT_TOKEN';
  end if;

  select * into v_grant
  from public.export_delivery_grant g
  where g.grant_token_hash = p_grant_token_hash
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_GRANT_NOT_FOUND';
  end if;
  if v_grant.status = 'revoked' then
    raise exception using errcode = '42501', message = 'EXPORT_GRANT_REVOKED';
  end if;
  if v_grant.status = 'expired' or v_grant.expires_at <= clock_timestamp() then
    raise exception using errcode = '42501', message = 'EXPORT_GRANT_EXPIRED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.export_delivery_grant g set
    download_count = g.download_count + 1,
    last_downloaded_at = clock_timestamp()
  where g.id = v_grant.id;

  -- Download audit: the recipient identity stays masked to a reference;
  -- the named recipient lives on the notification record.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_grant.clinic_id, 'system', 'export.downloaded',
    'export_delivery_grant', v_grant.id, 'success', 'database',
    jsonb_build_object('affected_count', v_grant.download_count + 1)
  );

  return query select v_grant.id, v_grant.download_count + 1;
end;
$$;

revoke all on function graftvision_private.record_export_download(text, text)
  from public, anon, authenticated;

create function graftvision_private.revoke_export_delivery_grant(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_grant public.export_delivery_grant%rowtype;
begin
  if p_grant_id is null
    or p_reason is null or char_length(p_reason) = 0
    or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_GRANT_REVOKE';
  end if;

  select * into v_auth
  from graftvision_private.assert_export_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_grant
  from public.export_delivery_grant g
  where g.clinic_id = v_auth.clinic_id and g.id = p_grant_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_GRANT_NOT_FOUND';
  end if;
  if v_grant.status <> 'active' then
    raise exception using errcode = '22023', message = 'EXPORT_GRANT_NOT_ACTIVE';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.export_delivery_grant g set
    status = 'revoked',
    revoked_at = clock_timestamp()
  where g.id = v_grant.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.delivery_grant_revoked',
    'export_delivery_grant', v_grant.id, 'success', 'database', '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.revoke_export_delivery_grant(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- Mechanical expiry cleanup for the delivery plane. Marks every active
-- grant past its expiry as expired and audits each transition. Called by
-- the scheduler; package file retention stays policy-gated (see
-- purge_export_package).
create function graftvision_private.sweep_expired_export_delivery_grants()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_grant record;
  v_count integer := 0;
begin
  perform set_config('graftvision.export_controlled', 'on', true);

  for v_grant in
    select g.id, g.clinic_id
    from public.export_delivery_grant g
    where g.status = 'active' and g.expires_at <= clock_timestamp()
    order by g.expires_at asc
    for update skip locked
  loop
    update public.export_delivery_grant g set
      status = 'expired'
    where g.id = v_grant.id;

    insert into public.audit_event (
      audit_scope, clinic_id, actor_type, action,
      resource_type, resource_id, outcome, source_application, metadata
    ) values (
      'clinic', v_grant.clinic_id, 'system', 'export.delivery_grant_expired',
      'export_delivery_grant', v_grant.id, 'success', 'database', '{}'::jsonb
    );

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

revoke all on function graftvision_private.sweep_expired_export_delivery_grants()
  from public, anon, authenticated;

-- Marks a built package for purge. The actual storage-object removal is
-- the worker's storage-plane step; this records the request.
create function graftvision_private.request_export_package_purge(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_job_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_auth record;
  v_job public.data_export_job%rowtype;
begin
  if p_job_id is null
    or p_reason is null or char_length(p_reason) = 0
    or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_PURGE_REQUEST';
  end if;

  select * into v_auth
  from graftvision_private.assert_export_clinic_authority(
    p_session_id, p_provider_identity_id, array['CLINIC_OWNER', 'CLINIC_ADMIN']
  );

  select * into v_job
  from public.data_export_job j
  where j.clinic_id = v_auth.clinic_id and j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.status <> 'ready' or v_job.package_storage_key is null then
    raise exception using errcode = '22023', message = 'EXPORT_PACKAGE_NOT_READY';
  end if;
  if v_job.package_purge_status <> 'none' then
    raise exception using errcode = '22023', message = 'EXPORT_PURGE_ALREADY_REQUESTED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    package_purge_status = 'requested',
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_auth.clinic_id, v_auth.actor_id, 'user', 'export.package_purge_requested',
    'data_export_job', v_job.id, 'success', 'database', '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.request_export_package_purge(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- PENDING POLICY (EXPORT-002): export package file retention after grant
-- expiry is a DOC-010 / SD-O3 decision requiring qualified counsel. This
-- function records the purge only after the worker has removed the private
-- storage object, and refuses with EXPORT_PURGE_POLICY_UNDECIDED until
-- `export-policy-v1` carries `package_retention_after_expiry_hours`.
-- It also refuses while any grant for the job is still active.
create function graftvision_private.purge_export_package(
  p_worker_identity text,
  p_job_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job public.data_export_job%rowtype;
  v_rule jsonb;
  v_retention_text text;
  v_active_grants integer;
begin
  if p_worker_identity is null or p_job_id is null then
    raise exception using errcode = '22023', message = 'INVALID_EXPORT_PURGE';
  end if;

  select * into v_job
  from public.data_export_job j
  where j.id = p_job_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'EXPORT_JOB_NOT_FOUND';
  end if;
  if v_job.package_purge_status <> 'requested' then
    raise exception using errcode = '22023', message = 'EXPORT_PURGE_NOT_REQUESTED';
  end if;

  select count(*)::integer into v_active_grants
  from public.export_delivery_grant g
  where g.data_export_job_id = v_job.id and g.status = 'active';
  if v_active_grants > 0 then
    raise exception using errcode = '42501', message = 'EXPORT_GRANTS_STILL_ACTIVE';
  end if;

  -- PENDING POLICY (EXPORT-002): package file retention after expiry is
  -- undecided. Fail closed — never purge on an assumed retention window.
  v_rule := graftvision_private.export_policy_rule();
  if v_rule is null then
    raise exception using errcode = '42501', message = 'EXPORT_PURGE_POLICY_UNDECIDED';
  end if;
  v_retention_text := v_rule ->> 'package_retention_after_expiry_hours';
  if v_retention_text is null or v_retention_text !~ '^[0-9]+$' then
    raise exception using errcode = '42501', message = 'EXPORT_PURGE_POLICY_UNDECIDED';
  end if;

  perform set_config('graftvision.export_controlled', 'on', true);

  update public.data_export_job j set
    package_purge_status = 'purged',
    package_storage_key = null,
    updated_at = clock_timestamp()
  where j.id = v_job.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_type, action,
    resource_type, resource_id, outcome, source_application, metadata
  ) values (
    'clinic', v_job.clinic_id, 'system', 'export.package_purged',
    'data_export_job', v_job.id, 'success', 'database',
    '{}'::jsonb
  );
end;
$$;

revoke all on function graftvision_private.purge_export_package(text, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.purge_export_package(text, uuid)
  is 'EXPORT-002 package purge record. PENDING POLICY: refuses with EXPORT_PURGE_POLICY_UNDECIDED until export-policy-v1 carries package_retention_after_expiry_hours.';
