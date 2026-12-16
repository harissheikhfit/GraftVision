-- OBSERVE-004: backup monitoring, coverage status, and restore drills.
--
-- The platform owner provisions clinic tenants; backups are the platform's
-- disaster-recovery mechanism. This migration gives the owner operational
-- visibility (per-clinic backup coverage % in the owner overview, §74) and a
-- tamper-evident record of backup outcomes and synthetic restore drills.
--
-- Coverage % semantics (precise): each clinic has exactly two protected
-- datasets — the `database` snapshot dataset and the `storage` bucket
-- dataset. coverage_pct = 100 * (number of protected datasets with at
-- least one successful backup_event whose occurred_at falls inside the
-- retention window) / 2. A "verified-restorable" backup is a backup_event
-- with status 'success' recorded through the controlled record_backup_result
-- function; the retention window is now() minus retention_days from the
-- effective `observe.backup_v1` rule. Synthetic restore drills prove
-- per-clinic restorability and set last_restore_drill_at but do not change
-- coverage_pct — coverage measures backup freshness, drills measure
-- restore confidence.
--
-- Backup policy is versioned and centrally controlled through the
-- clinical-rule registry introduced by APPROVAL-004: record_backup_result
-- loads the effective `observe.backup_v1` rule payload (retention_days) and
-- fails closed with OBSERVE_RULE_UNAVAILABLE when no effective rule version
-- exists or the payload lacks a positive retention_days. No
-- clinic-specific backup policy is hardcoded.
--
-- Rule registration note: `graftvision_private.register_clinical_rule`
-- requires a live platform-owner session, so the v1 rule cannot be seeded
-- by this migration. A platform owner registers it after deploy through
-- the registry with a payload shaped like:
--
--   {
--     "description": "Backup monitoring policy v1 (OBSERVE-004).",
--     "resource_types": ["measurement_version"],
--     "material_fields": ["backup_status"],
--     "retention_days": 30
--   }
--
-- Key spelling note: the OBSERVE-004 task text names `observe-backup-v1`,
-- but the clinical_rule registry only accepts ^[a-z0-9_.]{3,80}$ (no
-- hyphens; see the presentation_sessions migration note), so the
-- hyphenated form can never be registered and would leave backup
-- recording permanently fail-closed. `observe.backup_v1` is the closest
-- registrable transliteration and is used consistently here.
--
-- Note: resource_types uses the registry's permitted vocabulary
-- (graft_plan_version | measurement_version | hairline_design_version);
-- the operative selector for this policy is the rule_key
-- `observe.backup_v1`, not the resource type.
--
-- Later policy changes are new registry versions (register/retire), never
-- edits to applied migrations.
--
-- Access model: the backup worker is a trusted operational component that
-- reports backup outcomes (session flag `graftvision.backup_worker = 'on'`,
-- audited as actor_type 'system'); the platform owner may also record
-- results, record synthetic restore drills, and request a clinic restore.
-- Every controlled function is SECURITY DEFINER with an empty search_path
-- and is revoked from public, anon, and authenticated. The ledger tables
-- have forced RLS with no ordinary policies (default deny); backup_event,
-- restore_drill, and clinic_restore_request are additionally immutable
-- after insert (append-only ledgers).
--
-- trigger_clinic_restore records a restore REQUEST only (status
-- 'requested', mandatory 1-1000 character reason, audited). Actual restore
-- execution is a production runbook activity outside this migration; the
-- ledger proves the request and its audit trail. At most one pending
-- 'requested' restore exists per clinic (logical-identity idempotency).
--
-- Task: OBSERVE-004
-- graftvision:dangerous-sql-approved task=OBSERVE-004
-- graftvision:dangerous-sql-reason Controlled backup result recording with
--   worker/owner gating, versioned backup-policy rule with fail-closed
--   semantics, recomputed per-clinic coverage %, consecutive-failure
--   tracking, synthetic restore drills with tenant-integrity attestation,
--   owner-triggered restore request ledger with mandatory reasons,
--   immutable event ledgers, forced RLS with no ordinary policies, tenant
--   isolation, and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.

-- ---------------------------------------------------------------------------
-- Backup ledger tables.
-- ---------------------------------------------------------------------------

create table public.clinic_backup_status (
  clinic_id uuid primary key references public.clinic(id),
  coverage_pct numeric not null check (coverage_pct between 0 and 100),
  last_successful_backup_at timestamptz,
  last_restore_drill_at timestamptz,
  consecutive_failures int not null default 0,
  updated_at timestamptz not null default clock_timestamp()
);

create table public.backup_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  backup_type text not null check (backup_type in ('database', 'storage')),
  status text not null check (status in ('success', 'failed')),
  bytes bigint check (bytes is null or bytes >= 0),
  checksum text,
  duration_ms integer not null check (duration_ms >= 0),
  error_code text check (error_code is null or error_code in (
    'BACKUP_STORAGE_UNREACHABLE', 'BACKUP_CHECKSUM_MISMATCH', 'BACKUP_TIMEOUT'
  )),
  occurred_at timestamptz not null default clock_timestamp()
);

create table public.restore_drill (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  drill_type text not null check (drill_type = 'synthetic'),
  status text not null check (status in ('success', 'failed')),
  tenant_integrity_ok boolean not null,
  notes text,
  occurred_at timestamptz not null default clock_timestamp(),
  performed_by uuid not null references public.platform_user(id)
);

create table public.clinic_restore_request (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  status text not null default 'requested' check (status = 'requested'),
  reason text not null check (char_length(reason) between 1 and 1000),
  requested_by uuid not null references public.platform_user(id),
  requested_at timestamptz not null default clock_timestamp()
);

create index backup_event_clinic_occurred_idx
  on public.backup_event (clinic_id, occurred_at desc);
create index restore_drill_clinic_occurred_idx
  on public.restore_drill (clinic_id, occurred_at desc);
create index clinic_restore_request_clinic_idx
  on public.clinic_restore_request (clinic_id);

-- Forced RLS with no ordinary policies: ordinary roles cannot read or
-- write these tables at all. The SECURITY DEFINER functions below run as
-- the migration owner (BYPASSRLS), so they remain the only write path.
alter table public.clinic_backup_status enable row level security;
alter table public.clinic_backup_status force row level security;
alter table public.backup_event enable row level security;
alter table public.backup_event force row level security;
alter table public.restore_drill enable row level security;
alter table public.restore_drill force row level security;
alter table public.clinic_restore_request enable row level security;
alter table public.clinic_restore_request force row level security;

-- Explicit default-deny on top of forced RLS: revoke every privilege on the
-- new tables from the ordinary roles, matching the entitlement catalogue
-- convention. The SECURITY DEFINER functions below run as the table owner,
-- so they remain the only write path.
revoke all on table public.clinic_backup_status from public, anon, authenticated;
revoke all on table public.backup_event from public, anon, authenticated;
revoke all on table public.restore_drill from public, anon, authenticated;
revoke all on table public.clinic_restore_request from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Immutability guards (append-only ledgers).
-- ---------------------------------------------------------------------------

create function graftvision_private.enforce_backup_event_immutable()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception using errcode = '55000', message = 'OBSERVE_BACKUP_EVENT_IMMUTABLE';
  return null;
end;
$$;

revoke all on function graftvision_private.enforce_backup_event_immutable()
from public, anon, authenticated;

create trigger backup_event_immutable
  before update or delete on public.backup_event
  for each row execute function graftvision_private.enforce_backup_event_immutable();

create function graftvision_private.enforce_restore_drill_immutable()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception using errcode = '55000', message = 'OBSERVE_RESTORE_DRILL_IMMUTABLE';
  return null;
end;
$$;

revoke all on function graftvision_private.enforce_restore_drill_immutable()
from public, anon, authenticated;

create trigger restore_drill_immutable
  before update or delete on public.restore_drill
  for each row execute function graftvision_private.enforce_restore_drill_immutable();

create function graftvision_private.enforce_clinic_restore_request_immutable()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception using errcode = '55000', message = 'OBSERVE_RESTORE_REQUEST_IMMUTABLE';
  return null;
end;
$$;

revoke all on function graftvision_private.enforce_clinic_restore_request_immutable()
from public, anon, authenticated;

create trigger clinic_restore_request_immutable
  before update or delete on public.clinic_restore_request
  for each row execute function graftvision_private.enforce_clinic_restore_request_immutable();

-- ---------------------------------------------------------------------------
-- Audit catalog extension (superset of the entitlement catalogue).
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected',
    'ai_map.proposal_completed', 'ai_map.proposal_expired', 'ai_map.proposal_submitted',
    'ai_map.reconstruction_expired', 'ai_planning.decide', 'ai_planning.feedback',
    'ai_planning.import', 'ai_planning.proposal_superseded', 'ai_planning.propose',
    'ai_planning.supersede', 'ai_planning.version_pinned', 'approval.amended',
    'approval.approved', 'approval.decided', 'approval.invalidation_overridden',
    'approval.material_change_detected', 'approval.pointer_updated', 'approval.rejected',
    'approval.requested', 'approval.review_requested', 'approval.submitted',
    'approval.superseded', 'audit.correct', 'audit.create', 'auth.login_failed',
    'auth.login_succeeded', 'auth.logout', 'auth.mfa_verified',
    'auth.password_changed', 'auth.password_reset_completed',
    'auth.password_reset_requested', 'auth.session_revoked', 'auth.session_rotated',
    'authority.cross_scope_denied', 'authority.scope_change',
    'authorization.version_increment', 'clinic.branding_conflict',
    'clinic.branding_update', 'clinic.branding_updated', 'clinic.branding_view',
    'clinic.create', 'clinic.created', 'clinic.deactivated', 'clinic.inactivate',
    'clinic.onboarding_attest', 'clinic.onboarding_blocked', 'clinic.onboarding_ready',
    'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.reactivated',
    'clinic.read', 'clinic.settings_conflict', 'clinic.settings_update',
    'clinic.settings_updated', 'clinic.settings_view', 'clinic.suspend',
    'clinic.suspended', 'clinical_history.amendment_request',
    'clinical_history.doctor_review', 'clinical_history.material_amend',
    'clinical_history.retract', 'clinical_history.submit_review',
    'clinical_history.supersede', 'clinical_history.version_create',
    'clinical_rule.registered', 'clinical_rule.retired', 'consultation.complete',
    'consultation.concurrency_conflict', 'consultation.create',
    'consultation.doctor_assign', 'consultation.doctor_reassign', 'consultation.reopen',
    'consultation.status_change', 'doctor.verification.expired',
    'doctor.verification.pending', 'doctor.verification.rejected',
    'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create',
    'doctor_private_note.retract', 'doctor_private_note.sensitive_read',
    'entitlement.override_granted', 'entitlement.override_revoked',
    'graft.plan_invalidated', 'graft.plan_version_created', 'hairline.version_created',
    'hairline.version_undone', 'invitation.accept', 'invitation.create',
    'invitation.resend', 'invitation.revoke', 'measurement.candidates_invalidated',
    'measurement.submitted', 'measurement.version_created', 'membership.create',
    'membership.deactivate', 'membership.reactivate', 'membership.read',
    'membership.role_assign', 'membership.role_remove', 'membership.suspend',
    'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge',
    'patient.privacy_withdraw', 'patient.registration_create', 'patient.restore',
    'patient.status_change', 'plan.created', 'plan.deactivated', 'plan.updated',
    'planning.finalized', 'planning.invalidated', 'platform.admin',
    'platform.backup_recorded', 'platform.restore_drill_recorded',
    'platform.restore_requested', 'preliminary_assessment.doctor_review',
    'preliminary_assessment.retract', 'preliminary_assessment.supersede',
    'preliminary_assessment.version_create', 'presentation.manifest_created',
    'presentation.manifest_version_created', 'presentation.session_created',
    'presentation.session_expired', 'reconstruction.artifact_recorded',
    'reconstruction.asset_normalized', 'reconstruction.execution_failed',
    'reconstruction.execution_started', 'reconstruction.execution_succeeded',
    'reconstruction.input_accessed', 'reconstruction.job_cancelled',
    'reconstruction.job_claimed', 'reconstruction.job_created',
    'reconstruction.job_failed', 'reconstruction.job_progressed',
    'reconstruction.job_retried', 'reconstruction.job_succeeded',
    'reconstruction.manifest_created', 'reconstruction.output_manifest_created',
    'reconstruction.preparation_failed', 'reconstruction.prepared_manifest_created',
    'region.version_created', 'report.approved', 'report.checklist_completed',
    'report.content_built', 'report.corrected', 'report.created', 'report.pdf_failed',
    'report.pdf_requested', 'report.pdf_retried', 'report.pdf_succeeded',
    'report.share_created', 'report.share_downloaded', 'report.share_expired',
    'report.share_revoked', 'report.superseded', 'report.version_created',
    'role.assign', 'role.remove', 'scan.analyzer_handoff_claimed',
    'scan.analyzer_handoff_created', 'scan.analyzer_handoff_failed',
    'scan.capture_completed', 'scan.capture_started', 'scan.device_paired',
    'scan.device_unpaired', 'scan.media_discarded', 'scan.media_replaced',
    'scan.media_uploaded', 'scan.pairing_claimed', 'scan.pairing_expired',
    'scan.pairing_revoked', 'scan.quality_assessed', 'scan.quality_overridden',
    'scan.session_cancelled', 'scan.session_completed', 'scan.session_created',
    'scan_capture.asset_superseded', 'scan_capture.preview_accessed',
    'scan_capture.upload_completed', 'scan_quality.analyzer_handoff_created',
    'scan_quality.override_recorded', 'scan_quality.retake_requested',
    'scan_quality.validation_saved', 'scan_session.complete', 'scan_session.create',
    'scan_session.expire', 'scan_session.pair', 'scan_session.revoke',
    'scan_session.transition', 'session.create', 'session.created',
    'session.deny_inactive_user', 'session.end', 'session.expire_absolute',
    'session.expire_idle', 'session.expired', 'session.lock',
    'session.logout_after_lock', 'session.reauthentication_failed',
    'session.revoke_authorization_change', 'session.revoke_inactive_membership',
    'session.revoke_inactive_user', 'session.revoke_other', 'session.revoke_others',
    'session.revoked', 'session.unlock', 'shared_device.lock_acquired',
    'shared_device.lock_released', 'shared_device.lock_stolen', 'storage_key.validate',
    'subscription.access_blocked', 'subscription.access_granted',
    'subscription.access_reinstated', 'subscription.access_suspended',
    'subscription.state_advanced', 'subscription.webhook_processed',
    'subscription.webhook_rejected', 'support.action_logged', 'support.grant_approved',
    'support.grant_denied', 'support.grant_expired', 'support.grant_requested',
    'support.grant_revoked', 'support.session_ended', 'support.session_started',
    'surgery.episode_created', 'surgery.episode_transitioned', 'system.migration',
    'usage.recorded', 'user.deactivate', 'user.reactivate'
  );
$$;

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
    'presentation_session_event', 'reconstruction_artifact',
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

revoke all on function graftvision_private.is_valid_audit_action(text),
  graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Backup-policy rule loader.
-- ---------------------------------------------------------------------------

-- Loads the effective `observe.backup_v1` rule payload, or NULL when the
-- backup rule is not registered. record_backup_result fails closed
-- without it.
create function graftvision_private.observe_backup_rule()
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
  where rule_key = 'observe.backup_v1'
    and effective_to is null
  order by version desc
  limit 1;

  return v_payload;
end;
$$;

revoke all on function graftvision_private.observe_backup_rule()
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Operator gates: backup worker or platform owner.
-- ---------------------------------------------------------------------------

-- Returns the audit actor_type for the caller: the backup worker reports as
-- 'system'; a platform owner with console authority reports as 'user'.
-- Anyone else is denied.
create function graftvision_private.backup_operator_actor_type(
  p_session_id uuid,
  p_provider_identity_id uuid
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if current_setting('graftvision.backup_worker', true) = 'on' then
    return 'system';
  end if;
  if p_session_id is null or p_provider_identity_id is null then
    raise exception using errcode = '42501', message = 'OBSERVE_BACKUP_FORBIDDEN';
  end if;
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'TENANT-ACCESS-002'
  ) then
    raise exception using errcode = '42501', message = 'OBSERVE_BACKUP_FORBIDDEN';
  end if;
  return 'user';
end;
$$;

revoke all on function graftvision_private.backup_operator_actor_type(uuid, uuid)
from public, anon, authenticated;

-- Restore drills and restore requests are owner-only: the backup worker
-- reports backup outcomes but can never trigger a restore.
create function graftvision_private.require_platform_owner_operator(
  p_session_id uuid,
  p_provider_identity_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_session_id is null or p_provider_identity_id is null then
    raise exception using errcode = '42501', message = 'OBSERVE_BACKUP_FORBIDDEN';
  end if;
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'TENANT-ACCESS-002'
  ) then
    raise exception using errcode = '42501', message = 'OBSERVE_BACKUP_FORBIDDEN';
  end if;
end;
$$;

revoke all on function graftvision_private.require_platform_owner_operator(uuid, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled backup operations.
-- ---------------------------------------------------------------------------

create function graftvision_private.record_backup_result(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_backup_type text,
  p_status text,
  p_bytes bigint,
  p_checksum text,
  p_duration_ms integer,
  p_error_code text
)
returns table (
  backup_event_id uuid,
  coverage_pct numeric,
  consecutive_failures integer
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_type text;
  v_actor_user_id uuid;
  v_rule jsonb;
  v_retention_days integer;
  v_event public.backup_event%rowtype;
  v_prior public.clinic_backup_status%rowtype;
  v_clinic_found integer;
  v_covered integer;
  v_coverage numeric;
  v_failures integer;
  v_request_id uuid := gen_random_uuid();
begin
  v_actor_type := graftvision_private.backup_operator_actor_type(
    p_session_id, p_provider_identity_id
  );
  v_actor_user_id := case when v_actor_type = 'system' then null else p_provider_identity_id end;

  if p_backup_type is distinct from 'database' and p_backup_type is distinct from 'storage' then
    raise exception using errcode = '22023', message = 'OBSERVE_BACKUP_TYPE_INVALID';
  end if;
  if p_status is distinct from 'success' and p_status is distinct from 'failed' then
    raise exception using errcode = '22023', message = 'OBSERVE_BACKUP_STATUS_INVALID';
  end if;
  if p_duration_ms is null or p_duration_ms < 0 then
    raise exception using errcode = '22023', message = 'OBSERVE_BACKUP_DURATION_INVALID';
  end if;
  if p_bytes is not null and p_bytes < 0 then
    raise exception using errcode = '22023', message = 'OBSERVE_BACKUP_BYTES_INVALID';
  end if;
  if p_error_code is not null and p_error_code not in (
    'BACKUP_STORAGE_UNREACHABLE', 'BACKUP_CHECKSUM_MISMATCH', 'BACKUP_TIMEOUT'
  ) then
    raise exception using errcode = '22023', message = 'OBSERVE_BACKUP_ERROR_CODE_INVALID';
  end if;
  if p_status = 'success' and p_error_code is not null then
    raise exception using errcode = '22023', message = 'OBSERVE_BACKUP_ERROR_CODE_INVALID';
  end if;

  -- Backup policy comes from the versioned registry; without it every
  -- report fails closed.
  v_rule := graftvision_private.observe_backup_rule();
  if v_rule is null
    or v_rule->>'retention_days' is null
    or v_rule->>'retention_days' !~ '^[1-9][0-9]*$'
  then
    raise exception using errcode = '22023', message = 'OBSERVE_RULE_UNAVAILABLE';
  end if;
  v_retention_days := (v_rule->>'retention_days')::integer;

  -- Serialize backup reports per clinic.
  select 1 into v_clinic_found from public.clinic where id = p_clinic_id for update;
  if not found then
    raise exception using errcode = '22023', message = 'OBSERVE_CLINIC_NOT_FOUND';
  end if;

  insert into public.backup_event(
    clinic_id, backup_type, status, bytes, checksum, duration_ms, error_code
  ) values (
    p_clinic_id, p_backup_type, p_status, p_bytes, p_checksum,
    p_duration_ms, p_error_code
  ) returning * into v_event;

  -- Re-check the status row under lock so concurrent backup reports for
  -- the same clinic serialize on the consecutive-failure counter.
  select * into v_prior
  from public.clinic_backup_status
  where clinic_id = p_clinic_id
  for update;

  select count(distinct backup_type) into v_covered
  from public.backup_event
  where clinic_id = p_clinic_id
    and status = 'success'
    and occurred_at >= clock_timestamp() - make_interval(days => v_retention_days);

  v_coverage := round(v_covered * 100.0 / 2, 2);
  v_failures := case
    when p_status = 'success' then 0
    else coalesce(v_prior.consecutive_failures, 0) + 1
  end;

  insert into public.clinic_backup_status(
    clinic_id, coverage_pct, last_successful_backup_at, consecutive_failures
  ) values (
    p_clinic_id,
    v_coverage,
    case when p_status = 'success' then v_event.occurred_at end,
    v_failures
  )
  on conflict (clinic_id) do update set
    coverage_pct = excluded.coverage_pct,
    last_successful_backup_at = case
      when p_status = 'success' then excluded.last_successful_backup_at
      else public.clinic_backup_status.last_successful_backup_at
    end,
    consecutive_failures = excluded.consecutive_failures,
    updated_at = clock_timestamp();

  -- Platform-scope audit rows carry no clinic_id (audit_event constraint);
  -- the resource_id points at the backup_event row that carries it.
  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'platform', null, v_actor_user_id, v_actor_type,
    'platform.backup_recorded', 'backup_event', v_event.id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'operation_code', p_backup_type,
      'new_status', p_status,
      'error_code', coalesce(p_error_code, 'NONE')
    )
  );

  return query select v_event.id, v_coverage, v_failures;
end;
$$;

revoke all on function graftvision_private.record_backup_result(uuid, uuid, uuid, text, text, bigint, text, integer, text)
from public, anon, authenticated;

create function graftvision_private.record_restore_drill(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_drill_type text,
  p_status text,
  p_tenant_integrity_ok boolean,
  p_notes text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_drill_id uuid;
  v_clinic_found integer;
  v_request_id uuid := gen_random_uuid();
begin
  perform graftvision_private.require_platform_owner_operator(
    p_session_id, p_provider_identity_id
  );

  if p_drill_type is distinct from 'synthetic' then
    raise exception using errcode = '22023', message = 'OBSERVE_DRILL_TYPE_INVALID';
  end if;
  if p_status is distinct from 'success' and p_status is distinct from 'failed' then
    raise exception using errcode = '22023', message = 'OBSERVE_DRILL_STATUS_INVALID';
  end if;
  if p_tenant_integrity_ok is null then
    raise exception using errcode = '22023', message = 'OBSERVE_DRILL_INTEGRITY_REQUIRED';
  end if;

  select 1 into v_clinic_found from public.clinic where id = p_clinic_id for update;
  if not found then
    raise exception using errcode = '22023', message = 'OBSERVE_CLINIC_NOT_FOUND';
  end if;

  insert into public.restore_drill(
    clinic_id, drill_type, status, tenant_integrity_ok, notes, performed_by
  ) values (
    p_clinic_id, 'synthetic', p_status, p_tenant_integrity_ok,
    nullif(btrim(coalesce(p_notes, '')), ''), p_provider_identity_id
  ) returning id into v_drill_id;

  insert into public.clinic_backup_status(
    clinic_id, coverage_pct, last_restore_drill_at, consecutive_failures
  ) values (
    p_clinic_id, 0, clock_timestamp(), 0
  )
  on conflict (clinic_id) do update set
    last_restore_drill_at = clock_timestamp(),
    updated_at = clock_timestamp();

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'platform', null, p_provider_identity_id, 'user',
    'platform.restore_drill_recorded', 'restore_drill', v_drill_id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'operation_code', 'synthetic',
      'new_status', p_status,
      'outcome_code', case when p_tenant_integrity_ok then 'integrity_ok' else 'integrity_failed' end
    )
  );

  return v_drill_id;
end;
$$;

revoke all on function graftvision_private.record_restore_drill(uuid, uuid, uuid, text, text, boolean, text)
from public, anon, authenticated;

-- Owner-triggered restore REQUEST ledger. Request only: the ledger proves
-- the request and its audit trail; actual restore execution is a
-- production runbook activity and is out of scope here.
create function graftvision_private.trigger_clinic_restore(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request_id uuid;
  v_pending integer;
  v_clinic_found integer;
  v_audit_id uuid := gen_random_uuid();
begin
  perform graftvision_private.require_platform_owner_operator(
    p_session_id, p_provider_identity_id
  );

  if p_reason is null or btrim(p_reason) = '' or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'OBSERVE_RESTORE_REASON_REQUIRED';
  end if;

  select 1 into v_clinic_found from public.clinic where id = p_clinic_id for update;
  if not found then
    raise exception using errcode = '22023', message = 'OBSERVE_CLINIC_NOT_FOUND';
  end if;

  -- Logical-identity idempotency: at most one pending restore request per
  -- clinic. A second request while one is pending is rejected.
  select 1 into v_pending
  from public.clinic_restore_request
  where clinic_id = p_clinic_id and status = 'requested'
  for update;
  if found then
    raise exception using errcode = '22023', message = 'OBSERVE_RESTORE_ALREADY_REQUESTED';
  end if;

  insert into public.clinic_restore_request(clinic_id, status, reason, requested_by)
  values (p_clinic_id, 'requested', btrim(p_reason), p_provider_identity_id)
  returning id into v_request_id;

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'platform', null, p_provider_identity_id, 'user',
    'platform.restore_requested', 'clinic_restore_request', v_request_id, 'success',
    v_audit_id, 'database',
    jsonb_build_object('operation_code', 'clinic_restore', 'new_status', 'requested')
  );

  return v_request_id;
end;
$$;

revoke all on function graftvision_private.trigger_clinic_restore(uuid, uuid, uuid, text)
from public, anon, authenticated;
