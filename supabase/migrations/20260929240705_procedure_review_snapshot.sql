-- ============================================================================
-- Task: PROC-005 — Doctor review and immutable procedure snapshot
-- Created UTC: 20260929240705
--
-- graftvision:dangerous-sql-reason Controlled review/snapshot ledger: doctor-only security-definer review seals an immutable hash-pinned snapshot of the exact counts, reconciliation, deviations and post-op version; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=PROC-005
-- graftvision:corrective-plan Forward-fix through an additive migration; review/snapshot and audit history preserved.
-- Ordering: runs after 20260929240704_procedure_postop.sql; carries the full
-- audit-action and audit-resource-type validators forward.
--
-- Depends on PROC-003 (reconciliation) and PROC-004 (post-op).
--
-- Doctor review and immutable snapshot:
--   * `submit_procedure_review` is doctor-only (assigned verified doctor,
--     PROC-PERM-001) and requires, at review time: procedure in
--     counts_closed; a latest reconciliation of `balanced` or a
--     doctor-signed `exception`; a finalised post-op record. Stale, unbalanced
--     (without exception) or non-doctor reviews are refused.
--   * Decision `approved`: the function builds the canonical snapshot payload
--     (exact live counts incl. extracted-by-type and implanted-by-zone,
--     reconciliation equation + state + exception signature, deviation list,
--     post-op instructions version + draft version + media asset ids, team,
--     pinned plan link), hashes it (sha256), inserts the immutable
--     `procedure_snapshot` row, and advances the procedure to `completed`.
--     Snapshot rows are update/delete-proof by trigger.
--   * Decision `changes_requested`: the review is recorded and the procedure
--     returns to `in_progress` for correction (revision guarded, audited);
--     no snapshot is sealed.
--
-- Clinical safety:
--   * No silent clinical changes: review is an explicit doctor-attributed
--     decision; the snapshot pins exact source versions so later readers see
--     exactly what the doctor approved; the source ledgers stay immutable.
-- Corrective plan: forward-fix through an additive migration; review/snapshot and audit history preserved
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
-- Review ledger (versioned) and the immutable sealed snapshot.
-- ---------------------------------------------------------------------------

create table public.procedure_review (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  version integer not null check (version > 0),
  reviewer_doctor_id uuid not null references public.platform_user(id),
  decision text not null check (decision in ('approved', 'changes_requested')),
  comment text check (comment is null or char_length(comment) between 1 and 2000),
  created_at timestamptz not null default clock_timestamp(),
  constraint procedure_review_version unique (procedure_record_id, version)
);

comment on table public.procedure_review is
  'PROC-005: doctor-attributed review decisions. approved seals an immutable snapshot; changes_requested reopens the procedure.';

alter table public.procedure_review enable row level security;
alter table public.procedure_review force row level security;
revoke all on public.procedure_review from public, anon, authenticated;
create trigger procedure_review_controlled
  before insert or update or delete on public.procedure_review
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

create table public.procedure_snapshot (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  review_id uuid not null references public.procedure_review(id),
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  snapshot_hash text not null check (snapshot_hash ~ '^[0-9a-f]{64}$'),
  reviewed_by uuid not null references public.platform_user(id),
  reviewed_at timestamptz not null default clock_timestamp(),
  constraint procedure_snapshot_one_per_procedure unique (procedure_record_id)
);

comment on table public.procedure_snapshot is
  'PROC-005: immutable sealed snapshot of exactly what the doctor approved: counts, reconciliation equation + state, deviations, post-op version. Hash-pinned; updates/deletes blocked.';

alter table public.procedure_snapshot enable row level security;
alter table public.procedure_snapshot force row level security;
revoke all on public.procedure_snapshot from public, anon, authenticated;
create trigger procedure_snapshot_controlled_insert
  before insert on public.procedure_snapshot
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

create function graftvision_private.prevent_procedure_snapshot_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '42501', message = 'PROCEDURE_SNAPSHOT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.prevent_procedure_snapshot_mutation()
  from public, anon, authenticated;

create trigger procedure_snapshot_immutable
  before update or delete on public.procedure_snapshot
  for each row execute function graftvision_private.prevent_procedure_snapshot_mutation();

-- graftvision:dangerous-sql-reason Controlled review/snapshot ledgers: security-definer functions only, snapshot immutable, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=PROC-005

-- ---------------------------------------------------------------------------
-- Doctor review. Completeness is verified against the live ledgers at review
-- time; on approval an immutable snapshot is sealed and the procedure moves
-- to completed. On changes_requested the procedure reopens to in_progress.
-- ---------------------------------------------------------------------------

create function graftvision_private.submit_procedure_review(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_decision text,
  p_comment text,
  p_idempotency_key uuid
)
returns table (
  review_id uuid,
  review_version integer,
  decision text,
  snapshot_id uuid,
  snapshot_hash text,
  procedure_revision integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_latest_recon public.procedure_reconciliation%rowtype;
  v_postop public.procedure_postop_record%rowtype;
  v_review_id uuid;
  v_review_version integer;
  v_snapshot_id uuid;
  v_payload jsonb;
  v_hash text;
  v_revision integer;
  v_now timestamptz := clock_timestamp();
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_decision not in ('approved', 'changes_requested') then
    raise exception using errcode = '22023', message = 'PROCEDURE_REVIEW_DECISION_INVALID';
  end if;
  if p_comment is not null
     and (char_length(trim(p_comment)) = 0 or char_length(p_comment) > 2000) then
    raise exception using errcode = '22023', message = 'PROCEDURE_REVIEW_COMMENT_INVALID';
  end if;
  if p_decision = 'changes_requested'
     and (p_comment is null or char_length(trim(p_comment)) = 0) then
    raise exception using errcode = '22023', message = 'PROCEDURE_REVIEW_COMMENT_REQUIRED';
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
  if v_procedure.procedure_state <> 'counts_closed' then
    raise exception using errcode = '25001', message = 'PROCEDURE_REVIEW_STATE_INVALID';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_procedure.consultation_id, 'PROC-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  -- Completeness checks against live ledgers: latest reconciliation must be
  -- balanced or a doctor-signed exception; post-op must be finalised. A stale
  -- or unbalanced-without-exception review is refused.
  select * into v_latest_recon
    from public.procedure_reconciliation
   where procedure_record_id = p_procedure_record_id
   order by version desc
   limit 1;
  if not found or v_latest_recon.reconcile_state not in ('balanced', 'exception') then
    raise exception using errcode = '25001', message = 'PROCEDURE_REVIEW_RECONCILIATION_INCOMPLETE';
  end if;

  select * into v_postop
    from public.procedure_postop_record
   where procedure_record_id = p_procedure_record_id;
  if not found or v_postop.finalized_at is null then
    raise exception using errcode = '25001', message = 'PROCEDURE_REVIEW_POSTOP_INCOMPLETE';
  end if;

  select coalesce(max(version), 0) + 1 into v_review_version
    from public.procedure_review
   where procedure_record_id = p_procedure_record_id;

  v_review_id := gen_random_uuid();

  perform set_config('graftvision.procedure_controlled', 'on', true);

  insert into public.procedure_review (
    id, clinic_id, procedure_record_id, version, reviewer_doctor_id, decision, comment
  ) values (
    v_review_id, v_context.clinic_id, p_procedure_record_id, v_review_version,
    v_actor, p_decision, nullif(trim(coalesce(p_comment, '')), '')
  );

  if p_decision = 'approved' then
    -- Canonical snapshot payload: exact live counts, reconciliation equation
    -- and state, deviations, post-op version, team, pinned plan link. The
    -- hash pins exactly what the doctor approved. Live events are read once
    -- into the `live` derived table; scalar subqueries aggregate from it, so
    -- the query returns exactly one row even when no count events exist.
    select jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'clinic_id', v_context.clinic_id,
      'consultation_id', v_procedure.consultation_id,
      'surgery_episode_id', v_procedure.surgery_episode_id,
      'approved_plan_link', v_procedure.approved_plan_link,
      'surgeon_doctor_id', v_procedure.surgeon_doctor_id,
      'team', v_procedure.team,
      'counts', jsonb_build_object(
        'extracted_fue', coalesce((select sum(quantity) from live
                                    where event_kind = 'extracted' and extraction_type = 'fue'), 0),
        'extracted_fut', coalesce((select sum(quantity) from live
                                    where event_kind = 'extracted' and extraction_type = 'fut'), 0),
        'extracted_total', coalesce((select sum(quantity) from live
                                      where event_kind = 'extracted'), 0),
        'discarded_total', coalesce((select sum(quantity) from live
                                      where event_kind = 'discarded'), 0),
        'implanted_total', coalesce((select sum(quantity) from live
                                      where event_kind = 'implanted'), 0),
        'implanted_by_zone', coalesce((select jsonb_object_agg(zone, zone_total)
                                         from (select zone, sum(quantity)::integer as zone_total
                                                 from live
                                                where event_kind = 'implanted'
                                                group by zone) z), '{}'::jsonb)
      ),
      'reconciliation', jsonb_build_object(
        'version', v_latest_recon.version,
        'planned_total', v_latest_recon.planned_total,
        'extracted_total', v_latest_recon.extracted_total,
        'discarded_total', v_latest_recon.discarded_total,
        'usable_total', v_latest_recon.usable_total,
        'implanted_total', v_latest_recon.implanted_total,
        'difference', v_latest_recon.difference,
        'reconcile_state', v_latest_recon.reconcile_state,
        'exception_reason', v_latest_recon.exception_reason,
        'exception_signed_by', v_latest_recon.exception_signed_by,
        'exception_signed_at', v_latest_recon.exception_signed_at
      ),
      'deviations', coalesce((select jsonb_agg(jsonb_build_object(
                                              'deviation_type', deviation_type,
                                              'description', description,
                                              'recorded_at', recorded_at,
                                              'recorded_by', recorded_by)
                                              order by recorded_at)
                                from public.procedure_deviation
                               where procedure_record_id = p_procedure_record_id), '[]'::jsonb),
      'postop', jsonb_build_object(
        'postop_record_id', v_postop.id,
        'instructions_key', v_postop.instructions_key,
        'instructions_version', v_postop.instructions_version,
        'draft_version', v_postop.draft_version,
        'finalized_at', v_postop.finalized_at,
        'finalized_by', v_postop.finalized_by,
        'media_asset_ids', v_postop.media_asset_ids
      ),
      'review', jsonb_build_object(
        'review_id', v_review_id,
        'review_version', v_review_version,
        'reviewer_doctor_id', v_actor,
        'decision', 'approved',
        'reviewed_at', v_now
      )
    ) into v_payload
      from (
        select *
          from public.procedure_count_event
         where clinic_id = v_context.clinic_id
           and procedure_record_id = p_procedure_record_id
           and superseded = false
      ) live;

    v_hash := encode(extensions.digest(convert_to(v_payload::text, 'utf8'), 'sha256'), 'hex');
    v_snapshot_id := gen_random_uuid();

    insert into public.procedure_snapshot (
      id, clinic_id, procedure_record_id, review_id, payload, snapshot_hash, reviewed_by
    ) values (
      v_snapshot_id, v_context.clinic_id, p_procedure_record_id,
      v_review_id, v_payload, v_hash, v_actor
    );

    v_revision := v_procedure.revision + 1;
    update public.procedure_record
       set procedure_state = 'completed',
           revision = v_revision,
           ended_at = v_now,
           updated_at = v_now,
           updated_by = v_actor
     where id = p_procedure_record_id;
  else
    -- changes_requested reopens the procedure for correction; no snapshot.
    v_snapshot_id := null;
    v_hash := null;
    v_revision := v_procedure.revision + 1;
    update public.procedure_record
       set procedure_state = 'in_progress',
           revision = v_revision,
           updated_at = v_now,
           updated_by = v_actor
     where id = p_procedure_record_id;
  end if;

  -- graftvision:corrective-plan Forward-fix through an additive migration; review/snapshot and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.review_submitted',
    'procedure_review', v_review_id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'review_version', v_review_version,
      'decision', p_decision,
      'snapshot_id', v_snapshot_id,
      'procedure_revision', v_revision
    )
  );

  if p_decision = 'approved' then
    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    ) values (
      'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.snapshot_sealed',
      'procedure_snapshot', v_snapshot_id, 'success', p_idempotency_key, 'graftvision-web',
      jsonb_build_object(
        'procedure_record_id', p_procedure_record_id,
        'review_id', v_review_id,
        'snapshot_hash', v_hash
      )
    );
  end if;

  return query select v_review_id, v_review_version, p_decision, v_snapshot_id, v_hash, v_revision;
end;
$$;

revoke all on function graftvision_private.submit_procedure_review(uuid, uuid, uuid, text, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Read-only snapshot view (clinical-team read permission).
-- ---------------------------------------------------------------------------

create function graftvision_private.get_procedure_snapshot(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid
)
returns table (
  snapshot_id uuid,
  review_id uuid,
  payload jsonb,
  snapshot_hash text,
  reviewed_by uuid,
  reviewed_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_snapshot public.procedure_snapshot%rowtype;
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

  select * into v_snapshot
    from public.procedure_snapshot
   where procedure_record_id = p_procedure_record_id;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_SNAPSHOT_NOT_FOUND';
  end if;

  return query select
    v_snapshot.id, v_snapshot.review_id, v_snapshot.payload,
    v_snapshot.snapshot_hash, v_snapshot.reviewed_by, v_snapshot.reviewed_at;
end;
$$;

revoke all on function graftvision_private.get_procedure_snapshot(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Completion gate, strengthened again: -> completed now additionally requires
-- a sealed snapshot (i.e. an approved Doctor review). The gate runs inside
-- transition_procedure_record, so the only way to completed is the review
-- function itself, which moves the procedure to completed atomically.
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
  v_snapshot public.procedure_snapshot%rowtype;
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

  if p_to_state = 'completed' then
    if v_latest.reconcile_state not in ('balanced', 'exception') then
      raise exception using errcode = '25001', message = 'PROCEDURE_RECONCILIATION_UNBALANCED';
    end if;
    select * into v_snapshot
      from public.procedure_snapshot
     where procedure_record_id = p_procedure_id;
    if not found then
      raise exception using errcode = '25001', message = 'PROCEDURE_REVIEW_REQUIRED';
    end if;
  end if;
end;
$$;

revoke all on function graftvision_private.procedure_completion_gate(uuid, text)
  from public, anon, authenticated;
