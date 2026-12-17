-- ============================================================================
-- Task: PROC-003 — Usable calculation and reconciliation
-- Created UTC: 20260929240703
--
-- graftvision:dangerous-sql-reason Controlled reconciliation ledger: security-definer functions compute the count equation from the append-only event ledger and the pinned approved plan; exceptions are doctor-signed; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=PROC-003
-- graftvision:corrective-plan Forward-fix through an additive migration; reconciliation and audit history preserved.
-- Ordering: runs after 20260929240702_procedure_count_events.sql; carries the
-- full audit-action and audit-resource-type validators forward.
--
-- Depends on PROC-002 (count events; blocks completion).
--
-- Reconciliation:
--   * Equation over the live (non-superseded) ledger:
--       usable    = extracted_total - discarded_total
--       difference = usable - implanted_total
--     Planned total is read from the pinned approved graft_plan_version
--     (approved_plan_link.resource_id -> total_estimate_grafts).
--   * States: `balanced` (difference = 0), `review` (difference != 0),
--     `exception` (doctor-signed reason allowing closure despite a mismatch).
--   * Versioned rows: every reconcile_procedure_counts call inserts a new
--     version; a mismatch never blocks recording new counts — it blocks
--     SILENT completion via the replaced procedure_completion_gate:
--       - draft/in_progress -> counts_closed requires a `balanced` latest
--         reconciliation;
--       - counts_closed -> completed requires `balanced` OR `exception`
--         (the exception must be doctor-signed with a 1-1000 char reason).
--     Without any reconciliation row, closure is refused: a mismatch can only
--     complete through the explicit doctor exception path.
--
-- Clinical safety:
--   * Mismatch blocks silent completion; the exact exception/doctor path is
--     the only way through, and it is fully audited with the signing doctor.
--   * No hidden defaults: every term of the equation is computed from
--     recorded events and the pinned plan, never assumed.
-- Corrective plan: forward-fix through an additive migration; reconciliation and audit history preserved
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
-- Versioned reconciliation ledger. One version chain per procedure; the latest
-- row (max version) is the authoritative state.
-- ---------------------------------------------------------------------------

create table public.procedure_reconciliation (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  version integer not null check (version > 0),
  planned_total integer not null check (planned_total >= 0),
  extracted_total integer not null check (extracted_total >= 0),
  discarded_total integer not null check (discarded_total >= 0),
  usable_total integer not null,
  implanted_total integer not null check (implanted_total >= 0),
  difference integer not null,
  reconcile_state text not null
    check (reconcile_state in ('balanced', 'review', 'exception')),
  exception_reason text
    check (exception_reason is null or char_length(exception_reason) between 1 and 1000),
  exception_signed_by uuid references public.platform_user(id),
  exception_signed_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  constraint procedure_reconciliation_version unique (procedure_record_id, version),
  constraint procedure_reconciliation_exception_consistent
    check ((reconcile_state = 'exception' and exception_reason is not null
            and exception_signed_by is not null and exception_signed_at is not null)
        or (reconcile_state <> 'exception' and exception_reason is null
            and exception_signed_by is null and exception_signed_at is null))
);

comment on table public.procedure_reconciliation is
  'PROC-003: usable = extracted - discarded; difference = usable - implanted. balanced (difference = 0), review (difference != 0), exception (doctor-signed closure despite mismatch).';

alter table public.procedure_reconciliation enable row level security;
alter table public.procedure_reconciliation force row level security;
revoke all on public.procedure_reconciliation from public, anon, authenticated;
create trigger procedure_reconciliation_controlled
  before insert or update or delete on public.procedure_reconciliation
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

-- graftvision:dangerous-sql-reason Controlled reconciliation ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=PROC-003

-- ---------------------------------------------------------------------------
-- Compute the equation from live events + pinned plan and append a new
-- version. Clinical team (PROC-PERM-003) may reconcile; only a doctor may
-- sign an exception (separate function).
-- ---------------------------------------------------------------------------

create function graftvision_private.reconcile_procedure_counts(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid
)
returns table (
  reconciliation_id uuid,
  version integer,
  planned_total integer,
  extracted_total integer,
  discarded_total integer,
  usable_total integer,
  implanted_total integer,
  difference integer,
  reconcile_state text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_plan_version public.graft_plan_version%rowtype;
  v_extracted integer;
  v_discarded integer;
  v_implanted integer;
  v_usable integer;
  v_difference integer;
  v_state text;
  v_version integer;
  v_reconciliation_id uuid;
  v_now timestamptz := clock_timestamp();
begin
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id for update;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_RECORD_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if v_procedure.procedure_state not in ('draft', 'in_progress', 'counts_closed') then
    raise exception using errcode = '25001', message = 'PROCEDURE_RECONCILE_STATE_INVALID';
  end if;
  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'PROC-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  -- Planned total comes from the pinned approved plan, never a caller value.
  select * into strict v_plan_version
    from public.graft_plan_version
   where id = ((v_procedure.approved_plan_link ->> 'resource_id')::uuid);

  select coalesce(sum(quantity), 0) into v_extracted
    from public.procedure_count_event
   where clinic_id = v_context.clinic_id
     and procedure_record_id = p_procedure_record_id
     and superseded = false
     and event_kind = 'extracted';
  select coalesce(sum(quantity), 0) into v_discarded
    from public.procedure_count_event
   where clinic_id = v_context.clinic_id
     and procedure_record_id = p_procedure_record_id
     and superseded = false
     and event_kind = 'discarded';
  select coalesce(sum(quantity), 0) into v_implanted
    from public.procedure_count_event
   where clinic_id = v_context.clinic_id
     and procedure_record_id = p_procedure_record_id
     and superseded = false
     and event_kind = 'implanted';

  v_usable := v_extracted - v_discarded;
  v_difference := v_usable - v_implanted;
  v_state := case when v_difference = 0 then 'balanced' else 'review' end;

  select coalesce(max(version), 0) + 1 into v_version
    from public.procedure_reconciliation
   where procedure_record_id = p_procedure_record_id;

  v_reconciliation_id := gen_random_uuid();

  perform set_config('graftvision.procedure_controlled', 'on', true);

  insert into public.procedure_reconciliation (
    id, clinic_id, procedure_record_id, version,
    planned_total, extracted_total, discarded_total,
    usable_total, implanted_total, difference,
    reconcile_state, created_by
  ) values (
    v_reconciliation_id, v_context.clinic_id, p_procedure_record_id, v_version,
    v_plan_version.total_estimate_grafts, v_extracted, v_discarded,
    v_usable, v_implanted, v_difference,
    v_state, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; reconciliation and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'clinical_team', 'procedure.reconciled',
    'procedure_reconciliation', v_reconciliation_id, 'success', gen_random_uuid(), 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'version', v_version,
      'planned_total', v_plan_version.total_estimate_grafts,
      'extracted_total', v_extracted,
      'discarded_total', v_discarded,
      'usable_total', v_usable,
      'implanted_total', v_implanted,
      'difference', v_difference,
      'reconcile_state', v_state
    )
  );

  return query select
    v_reconciliation_id, v_version,
    v_plan_version.total_estimate_grafts, v_extracted, v_discarded,
    v_usable, v_implanted, v_difference, v_state;
end;
$$;

revoke all on function graftvision_private.reconcile_procedure_counts(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Doctor-signed exception: the explicit path that allows completion despite
-- a mismatch. Requires the latest reconciliation to be in `review`.
-- ---------------------------------------------------------------------------

create function graftvision_private.sign_reconciliation_exception(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_reason text,
  p_idempotency_key uuid
)
returns table (
  reconciliation_id uuid,
  version integer,
  reconcile_state text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_latest public.procedure_reconciliation%rowtype;
  v_version integer;
  v_reconciliation_id uuid;
  v_now timestamptz := clock_timestamp();
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_reason is null or char_length(trim(p_reason)) = 0 or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'PROCEDURE_EXCEPTION_REASON_REQUIRED';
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
  if v_procedure.procedure_state not in ('draft', 'in_progress', 'counts_closed') then
    raise exception using errcode = '25001', message = 'PROCEDURE_RECONCILE_STATE_INVALID';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_procedure.consultation_id, 'PROC-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  select * into v_latest
    from public.procedure_reconciliation
   where procedure_record_id = p_procedure_record_id
   order by version desc
   limit 1;
  if not found then
    raise exception using errcode = '25001', message = 'PROCEDURE_NO_RECONCILIATION';
  end if;
  if v_latest.reconcile_state <> 'review' then
    raise exception using errcode = '25001', message = 'PROCEDURE_EXCEPTION_STATE_INVALID';
  end if;

  v_version := v_latest.version + 1;
  v_reconciliation_id := gen_random_uuid();

  perform set_config('graftvision.procedure_controlled', 'on', true);

  insert into public.procedure_reconciliation (
    id, clinic_id, procedure_record_id, version,
    planned_total, extracted_total, discarded_total,
    usable_total, implanted_total, difference,
    reconcile_state, exception_reason, exception_signed_by, exception_signed_at,
    created_by
  ) values (
    v_reconciliation_id, v_context.clinic_id, p_procedure_record_id, v_version,
    v_latest.planned_total, v_latest.extracted_total, v_latest.discarded_total,
    v_latest.usable_total, v_latest.implanted_total, v_latest.difference,
    'exception', p_reason, v_actor, v_now, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; reconciliation and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.exception_signed',
    'procedure_reconciliation', v_reconciliation_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'version', v_version,
      'supersedes_version', v_latest.version,
      'difference', v_latest.difference,
      'reason', p_reason
    )
  );

  return query select v_reconciliation_id, v_version, 'exception'::text;
end;
$$;

revoke all on function graftvision_private.sign_reconciliation_exception(uuid, uuid, uuid, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Completion gate, strengthened: a mismatch can never complete silently.
--   * -> counts_closed requires the latest reconciliation to be `balanced`;
--   * -> completed requires `balanced` or a doctor-signed `exception`;
--   * with no reconciliation row at all, both are refused.
-- PROC-005 will replace this function again to add the Doctor review gate.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.procedure_completion_gate(
  p_procedure_id uuid,
  p_to_state text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_latest public.procedure_reconciliation%rowtype;
begin
  if p_to_state not in ('counts_closed', 'completed', 'cancelled') then
    return;
  end if;

  select * into v_latest
    from public.procedure_reconciliation
   where procedure_record_id = p_procedure_id
   order by version desc
   limit 1;

  if not found then
    raise exception using errcode = '25001', message = 'PROCEDURE_RECONCILIATION_REQUIRED';
  end if;

  if p_to_state = 'counts_closed' and v_latest.reconcile_state <> 'balanced' then
    raise exception using errcode = '25001', message = 'PROCEDURE_RECONCILIATION_UNBALANCED';
  end if;

  if p_to_state = 'completed'
     and v_latest.reconcile_state not in ('balanced', 'exception') then
    raise exception using errcode = '25001', message = 'PROCEDURE_RECONCILIATION_UNBALANCED';
  end if;
end;
$$;

revoke all on function graftvision_private.procedure_completion_gate(uuid, text)
  from public, anon, authenticated;
