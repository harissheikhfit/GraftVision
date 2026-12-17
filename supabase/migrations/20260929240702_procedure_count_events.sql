-- ============================================================================
-- Task: PROC-002 — Append/correct graft count events
-- Created UTC: 20260929240702
--
-- graftvision:dangerous-sql-reason Controlled count-event ledger: append-only security-definer functions record clinical counts; corrections are new audited events, never edits; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=PROC-002
-- graftvision:corrective-plan Forward-fix through an additive migration; count and audit history preserved.
-- Ordering: runs after 20260929240701_procedure_record.sql; carries the full
-- audit-action and audit-resource-type validators forward.
--
-- Depends on PROC-001 (procedure record, team/timing domain).
--
-- Count events:
--   * Append-only ledger `public.procedure_count_event`: extracted by type
--     (fue/fut), discarded, implanted by zone. UPDATE/DELETE are blocked by
--     trigger; a correction is a NEW event with `correction_of` pointing at
--     the superseded event, a mandatory 1-1000 char reason, and doctor-only
--     authorship. Corrected events never lose their superseded predecessors.
--   * Counts are recorded only while the procedure is open
--     (draft/in_progress); idempotent per idempotency key with request-hash
--     replay protection; the procedure row is locked for concurrency.
--   * Live totals via `get_procedure_count_totals`: extracted by type,
--     discarded, implanted by zone (jsonb), and aggregate totals — superseded
--     events excluded so every count concept stays distinct and reconcilable.
--
-- Clinical safety:
--   * Doctor-attributable records: recording needs PROC-PERM-003 (clinical
--     team); corrections need PROC-PERM-001 (doctor) with a mandatory reason.
--   * No silent changes: append-only ledger, superseded chain, full audit of
--     both record and correct actions, revision-guarded replay.
-- Corrective plan: forward-fix through an additive migration; count and audit history preserved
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
-- Append-only count event ledger. UPDATE/DELETE are blocked outright; a
-- correction is a new row with correction_of set.
-- ---------------------------------------------------------------------------

create table public.procedure_count_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  event_kind text not null
    check (event_kind in ('extracted', 'discarded', 'implanted')),
  extraction_type text
    check (extraction_type in ('fue', 'fut')),
  zone text check (char_length(zone) between 1 and 64),
  quantity integer not null check (quantity > 0 and quantity <= 100000),
  correction_of uuid references public.procedure_count_event(id),
  correction_reason text check (correction_reason is null or char_length(correction_reason) between 1 and 1000),
  superseded boolean not null default false,
  occurred_at timestamptz not null default clock_timestamp(),
  procedure_revision integer not null check (procedure_revision > 0),
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  constraint procedure_count_event_idempotency unique (clinic_id, idempotency_key),
  constraint procedure_count_event_extracted_type
    check (event_kind <> 'extracted' or extraction_type is not null),
  constraint procedure_count_event_implanted_zone
    check (event_kind <> 'implanted' or zone is not null),
  constraint procedure_count_event_correction_reason
    check ((correction_of is null and correction_reason is null)
        or (correction_of is not null and correction_reason is not null)),
  constraint procedure_count_event_no_self_correction
    check (correction_of is null or correction_of <> id)
);

comment on table public.procedure_count_event is
  'PROC-002: append-only clinical count ledger. extracted (by extraction_type fue/fut), discarded, implanted (by zone). Corrections are new rows; the superseded row is never edited or deleted.';

alter table public.procedure_count_event enable row level security;
alter table public.procedure_count_event force row level security;
revoke all on public.procedure_count_event from public, anon, authenticated;

create function graftvision_private.prevent_procedure_count_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- The controlled supersede path inside correct_procedure_count is the only
  -- permitted mutation: it flips superseded false -> true while the
  -- controlled session flag is on. Everything else is a clinical-data edit
  -- and is refused, including deletes.
  if TG_OP = 'UPDATE'
     and current_setting('graftvision.procedure_controlled', true) = 'on'
     and old.superseded = false and new.superseded = true
     and old.id = new.id
     and old.clinic_id = new.clinic_id
     and old.procedure_record_id = new.procedure_record_id
     and old.event_kind = new.event_kind
     and old.extraction_type is not distinct from new.extraction_type
     and old.zone is not distinct from new.zone
     and old.quantity = new.quantity
     and old.correction_of is not distinct from new.correction_of
     and old.correction_reason is not distinct from new.correction_reason
     and old.occurred_at = new.occurred_at
     and old.procedure_revision = new.procedure_revision
     and old.idempotency_key = new.idempotency_key
     and old.created_at = new.created_at
     and old.created_by = new.created_by then
    return new;
  end if;
  raise exception using errcode = '42501', message = 'PROCEDURE_COUNT_EVENT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.prevent_procedure_count_mutation()
  from public, anon, authenticated;

create trigger procedure_count_event_controlled_insert
  before insert on public.procedure_count_event
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

create trigger procedure_count_event_immutable
  before update or delete on public.procedure_count_event
  for each row execute function graftvision_private.prevent_procedure_count_mutation();

-- graftvision:dangerous-sql-reason Append-only count ledger: controlled inserts only, updates/deletes blocked, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=PROC-002

-- ---------------------------------------------------------------------------
-- Record a count event (clinical team, PROC-PERM-003). The procedure row is
-- locked first so concurrent recorders serialize against the same revision.
-- ---------------------------------------------------------------------------

create function graftvision_private.record_procedure_count(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_event_kind text,
  p_extraction_type text,
  p_zone text,
  p_quantity integer,
  p_idempotency_key uuid
)
returns table (count_event_id uuid, procedure_revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.procedure_count_event%rowtype;
  v_event_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_event_kind not in ('extracted', 'discarded', 'implanted') then
    raise exception using errcode = '22023', message = 'PROCEDURE_COUNT_KIND_INVALID';
  end if;
  if p_event_kind = 'extracted' and p_extraction_type not in ('fue', 'fut') then
    raise exception using errcode = '22023', message = 'PROCEDURE_COUNT_TYPE_REQUIRED';
  end if;
  if p_event_kind = 'implanted'
     and (p_zone is null or char_length(trim(p_zone)) = 0 or char_length(p_zone) > 64) then
    raise exception using errcode = '22023', message = 'PROCEDURE_COUNT_ZONE_REQUIRED';
  end if;
  if p_quantity is null or p_quantity <= 0 or p_quantity > 100000 then
    raise exception using errcode = '22023', message = 'PROCEDURE_COUNT_QUANTITY_INVALID';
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
    raise exception using errcode = '25001', message = 'PROCEDURE_COUNTS_CLOSED';
  end if;
  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'PROC-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  v_request_hash := encode(
    extensions.digest(
      'count|' || p_procedure_record_id::text || '|' || p_event_kind || '|' ||
      coalesce(p_extraction_type, '') || '|' || coalesce(p_zone, '') || '|' ||
      p_quantity::text,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.procedure_count_event
    where clinic_id = v_context.clinic_id
      and idempotency_key = p_idempotency_key;
  if found then
    if encode(extensions.digest(
         'count|' || v_existing.procedure_record_id::text || '|' || v_existing.event_kind || '|' ||
         coalesce(v_existing.extraction_type, '') || '|' || coalesce(v_existing.zone, '') || '|' ||
         v_existing.quantity::text, 'sha256'), 'hex') <> v_request_hash then
      raise exception using errcode = '23000', message = 'PROCEDURE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.id, v_existing.procedure_revision, false;
    return;
  end if;

  v_event_id := gen_random_uuid();

  perform set_config('graftvision.procedure_controlled', 'on', true);

  insert into public.procedure_count_event (
    id, clinic_id, procedure_record_id, event_kind, extraction_type, zone,
    quantity, procedure_revision, idempotency_key, created_by
  ) values (
    v_event_id, v_context.clinic_id, p_procedure_record_id, p_event_kind,
    case when p_event_kind = 'extracted' then p_extraction_type end,
    case when p_event_kind = 'implanted' then nullif(trim(p_zone), '') end,
    p_quantity, v_procedure.revision, p_idempotency_key, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; count and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'clinical_team', 'procedure.count_recorded',
    'procedure_count_event', v_event_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'event_kind', p_event_kind,
      'extraction_type', p_extraction_type,
      'zone', p_zone,
      'quantity', p_quantity,
      'procedure_revision', v_procedure.revision
    )
  );

  return query select v_event_id, v_procedure.revision, true;
end;
$$;

revoke all on function graftvision_private.record_procedure_count(uuid, uuid, uuid, text, text, text, integer, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Correct a count event (doctor-only, PROC-PERM-001). The original row is
-- never edited: it is marked superseded and the correction is a new row
-- carrying the mandatory reason. The original stays readable forever.
-- ---------------------------------------------------------------------------

create function graftvision_private.correct_procedure_count(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_count_event_id uuid,
  p_corrected_quantity integer,
  p_reason text,
  p_idempotency_key uuid
)
returns table (count_event_id uuid, procedure_revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_original public.procedure_count_event%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.procedure_count_event%rowtype;
  v_event_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_corrected_quantity is null or p_corrected_quantity <= 0 or p_corrected_quantity > 100000 then
    raise exception using errcode = '22023', message = 'PROCEDURE_COUNT_QUANTITY_INVALID';
  end if;
  if p_reason is null or char_length(trim(p_reason)) = 0 or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'PROCEDURE_CORRECTION_REASON_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_original from public.procedure_count_event where id = p_count_event_id;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_COUNT_EVENT_NOT_FOUND';
  end if;
  if v_original.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if v_original.superseded then
    raise exception using errcode = '25001', message = 'PROCEDURE_COUNT_ALREADY_CORRECTED';
  end if;

  select * into v_procedure from public.procedure_record where id = v_original.procedure_record_id for update;
  if v_procedure.procedure_state not in ('draft', 'in_progress') then
    raise exception using errcode = '25001', message = 'PROCEDURE_COUNTS_CLOSED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_procedure.consultation_id, 'PROC-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  -- Idempotent replay keyed on the correction identity: original event +
  -- corrected quantity + reason. Retries replay; key reuse with a different
  -- payload is a mismatch.
  v_request_hash := encode(
    extensions.digest(
      'correct|' || p_count_event_id::text || '|' || p_corrected_quantity::text || '|' || p_reason,
      'sha256'
    ),
    'hex'
  );

  select * into v_existing
    from public.procedure_count_event
    where clinic_id = v_context.clinic_id
      and idempotency_key = p_idempotency_key;
  if found then
    if encode(extensions.digest(
         'correct|' || v_existing.correction_of::text || '|' || v_existing.quantity::text || '|' ||
         v_existing.correction_reason, 'sha256'), 'hex') <> v_request_hash then
      raise exception using errcode = '23000', message = 'PROCEDURE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.id, v_existing.procedure_revision, false;
    return;
  end if;

  v_event_id := gen_random_uuid();

  perform set_config('graftvision.procedure_controlled', 'on', true);

  -- The supersede flip is the one mutation the immutability trigger permits
  -- (controlled flag on, superseded false -> true, all other columns equal).
  -- The superseded row itself stays readable forever.
  update public.procedure_count_event
     set superseded = true
   where id = p_count_event_id;

  insert into public.procedure_count_event (
    id, clinic_id, procedure_record_id, event_kind, extraction_type, zone,
    quantity, correction_of, correction_reason,
    procedure_revision, idempotency_key, created_by
  ) values (
    v_event_id, v_context.clinic_id, v_original.procedure_record_id,
    v_original.event_kind, v_original.extraction_type, v_original.zone,
    p_corrected_quantity, p_count_event_id, p_reason,
    v_procedure.revision, p_idempotency_key, v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; count and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.count_corrected',
    'procedure_count_event', v_event_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', v_original.procedure_record_id,
      'superseded_event_id', p_count_event_id,
      'previous_quantity', v_original.quantity,
      'corrected_quantity', p_corrected_quantity,
      'reason', p_reason
    )
  );

  return query select v_event_id, v_procedure.revision, true;
end;
$$;

revoke all on function graftvision_private.correct_procedure_count(uuid, uuid, uuid, integer, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Live totals: superseded events are excluded so extracted-by-type, discarded
-- and implanted-by-zone stay distinct and reconcilable. Read permission only.
-- ---------------------------------------------------------------------------

create function graftvision_private.get_procedure_count_totals(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid
)
returns table (
  extracted_fue integer,
  extracted_fut integer,
  extracted_total integer,
  discarded_total integer,
  implanted_by_zone jsonb,
  implanted_total integer,
  live_event_count integer,
  superseded_event_count integer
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

  return query
  with live as (
    select *
      from public.procedure_count_event
     where clinic_id = v_context.clinic_id
       and procedure_record_id = p_procedure_record_id
       and superseded = false
  ),
  dead as (
    select count(*)::integer as n
      from public.procedure_count_event
     where clinic_id = v_context.clinic_id
       and procedure_record_id = p_procedure_record_id
       and superseded = true
  )
  select
    coalesce((select sum(quantity)::integer from live where event_kind = 'extracted' and extraction_type = 'fue'), 0),
    coalesce((select sum(quantity)::integer from live where event_kind = 'extracted' and extraction_type = 'fut'), 0),
    coalesce((select sum(quantity)::integer from live where event_kind = 'extracted'), 0),
    coalesce((select sum(quantity)::integer from live where event_kind = 'discarded'), 0),
    coalesce((select jsonb_object_agg(zone, zone_total)
                from (select zone, sum(quantity)::integer as zone_total
                        from live where event_kind = 'implanted' group by zone) z), '{}'::jsonb),
    coalesce((select sum(quantity)::integer from live where event_kind = 'implanted'), 0),
    (select count(*)::integer from live),
    (select n from dead);
end;
$$;

revoke all on function graftvision_private.get_procedure_count_totals(uuid, uuid, uuid)
  from public, anon, authenticated;
