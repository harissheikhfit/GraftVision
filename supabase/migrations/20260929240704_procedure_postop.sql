-- ============================================================================
-- Task: PROC-004 — Deviations and postoperative record/media
-- Created UTC: 20260929240704
--
-- graftvision:dangerous-sql-reason Controlled deviation and post-op ledgers: security-definer functions record deviations and versioned post-op drafts; finalisation is doctor-only and irreversible; RLS is forced and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=PROC-004
-- graftvision:corrective-plan Forward-fix through an additive migration; deviation/post-op and audit history preserved.
-- Ordering: runs after 20260929240703_procedure_reconciliation.sql; carries
-- the full audit-action and audit-resource-type validators forward.
--
-- Depends on PROC-001 (procedure record) and MEDIA chain (validated media
-- assets: post-op images must reference validated scan_capture_asset rows).
--
-- Deviations and postoperative record:
--   * `public.procedure_deviation`: append-only per deviation; clinical team
--     (PROC-PERM-003) may record; the row is immutable once written (trigger).
--   * `public.procedure_postop_record`: one per procedure; versioned drafts
--     (draft_payload + draft_version, clinical team writable), doctor-only
--     finalisation. Finalised records are immutable by trigger; the
--     instructions key/version pins exactly which post-op instruction
--     template version the patient received.
--   * Post-op images: `media_asset_ids` must reference validated media
--     assets of this clinic (media_validation_receipt.status = 'validated');
--     unvalidated or foreign assets are rejected. Images are never embedded
--     here — the media pipeline remains the source of truth (MEDIA chain).
--
-- Clinical safety:
--   * Field permissions: deviations and drafts by clinical team, finalisation
--     by doctor only; post-op version and sources recorded, failure modes
--     explicit (unvalidated media refused, finalise-once enforced).
-- Corrective plan: forward-fix through an additive migration; deviation/post-op and audit history preserved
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
-- Deviations: append-only, immutable once written.
-- ---------------------------------------------------------------------------

create table public.procedure_deviation (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  deviation_type text not null check (char_length(deviation_type) between 1 and 64),
  description text not null check (char_length(description) between 1 and 2000),
  recorded_at timestamptz not null default clock_timestamp(),
  recorded_by uuid not null references public.platform_user(id)
);

comment on table public.procedure_deviation is
  'PROC-004: append-only deviation log. Rows are immutable; no correction edits, only further rows.';

alter table public.procedure_deviation enable row level security;
alter table public.procedure_deviation force row level security;
revoke all on public.procedure_deviation from public, anon, authenticated;
create trigger procedure_deviation_controlled_insert
  before insert on public.procedure_deviation
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

create function graftvision_private.prevent_procedure_deviation_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '42501', message = 'PROCEDURE_DEVIATION_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.prevent_procedure_deviation_mutation()
  from public, anon, authenticated;

create trigger procedure_deviation_immutable
  before update or delete on public.procedure_deviation
  for each row execute function graftvision_private.prevent_procedure_deviation_mutation();

-- ---------------------------------------------------------------------------
-- Postoperative record: versioned drafts; finalisation is doctor-only and
-- irreversible. Post-op images reference validated media assets only.
-- ---------------------------------------------------------------------------

create table public.procedure_postop_record (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  procedure_record_id uuid not null references public.procedure_record(id),
  instructions_key text not null check (char_length(instructions_key) between 1 and 128),
  instructions_version integer not null check (instructions_version > 0),
  draft_payload jsonb not null default '{}'::jsonb
    check (jsonb_typeof(draft_payload) = 'object'),
  draft_version integer not null default 1 check (draft_version > 0),
  finalized_payload jsonb check (jsonb_typeof(finalized_payload) = 'object'),
  finalized_at timestamptz,
  finalized_by uuid references public.platform_user(id),
  media_asset_ids uuid[] not null default '{}',
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  constraint procedure_postop_record_one_per_procedure unique (procedure_record_id),
  constraint procedure_postop_record_final_consistent
    check ((finalized_at is null and finalized_payload is null and finalized_by is null)
        or (finalized_at is not null and finalized_payload is not null and finalized_by is not null))
);

comment on column public.procedure_postop_record.instructions_version is
  'PROC-004: pins the exact post-op instruction template version the patient received.';

alter table public.procedure_postop_record enable row level security;
alter table public.procedure_postop_record force row level security;
revoke all on public.procedure_postop_record from public, anon, authenticated;
create trigger procedure_postop_record_controlled
  before insert or update or delete on public.procedure_postop_record
  for each row execute function graftvision_private.enforce_controlled_procedure_mutation();

create function graftvision_private.prevent_finalised_postop_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- The single controlled write that finalises a record (finalized_at going
  -- null -> set while the controlled flag is on) is permitted; every other
  -- write to a finalised record is refused. Draft rows are written only by
  -- the controlled functions.
  if old.finalized_at is not null then
    raise exception using errcode = '42501', message = 'PROCEDURE_POSTOP_FINALISED';
  end if;
  if TG_OP = 'DELETE' then
    raise exception using errcode = '42501', message = 'PROCEDURE_POSTOP_FINALISED';
  end if;
  return coalesce(new, old);
end;
$$;

revoke all on function graftvision_private.prevent_finalised_postop_mutation()
  from public, anon, authenticated;

create trigger procedure_postop_record_immutable_after_finalise
  before update or delete on public.procedure_postop_record
  for each row execute function graftvision_private.prevent_finalised_postop_mutation();

-- graftvision:dangerous-sql-reason Controlled deviation/post-op ledgers: security-definer functions only, finalised rows immutable, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=PROC-004

-- ---------------------------------------------------------------------------
-- Record a deviation (clinical team, PROC-PERM-003).
-- ---------------------------------------------------------------------------

create function graftvision_private.record_procedure_deviation(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_deviation_type text,
  p_description text
)
returns table (deviation_id uuid)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_deviation_id uuid;
begin
  if p_deviation_type is null or char_length(trim(p_deviation_type)) = 0
     or char_length(p_deviation_type) > 64 then
    raise exception using errcode = '22023', message = 'PROCEDURE_DEVIATION_TYPE_INVALID';
  end if;
  if p_description is null or char_length(trim(p_description)) = 0
     or char_length(p_description) > 2000 then
    raise exception using errcode = '22023', message = 'PROCEDURE_DEVIATION_DESCRIPTION_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_RECORD_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if v_procedure.procedure_state not in ('draft', 'in_progress', 'counts_closed') then
    raise exception using errcode = '25001', message = 'PROCEDURE_DEVIATION_STATE_INVALID';
  end if;
  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'PROC-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  v_deviation_id := gen_random_uuid();

  perform set_config('graftvision.procedure_controlled', 'on', true);

  insert into public.procedure_deviation (
    id, clinic_id, procedure_record_id, deviation_type, description, recorded_by
  ) values (
    v_deviation_id, v_context.clinic_id, p_procedure_record_id,
    nullif(trim(p_deviation_type), ''), nullif(trim(p_description), ''), v_actor
  );

  -- graftvision:corrective-plan Forward-fix through an additive migration; deviation/post-op and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'clinical_team', 'procedure.deviation_recorded',
    'procedure_deviation', v_deviation_id, 'success', gen_random_uuid(), 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'deviation_type', p_deviation_type
    )
  );

  return query select v_deviation_id;
end;
$$;

revoke all on function graftvision_private.record_procedure_deviation(uuid, uuid, uuid, text, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Save a post-op draft (clinical team, PROC-PERM-003). Drafts are versioned;
-- finalised records reject further drafts.
-- ---------------------------------------------------------------------------

create function graftvision_private.save_procedure_postop_draft(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_instructions_key text,
  p_instructions_version integer,
  p_draft_payload jsonb,
  p_media_asset_ids uuid[]
)
returns table (postop_record_id uuid, draft_version integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_existing public.procedure_postop_record%rowtype;
  v_record_id uuid;
  v_draft_version integer;
  v_asset uuid;
  v_now timestamptz := clock_timestamp();
begin
  if p_instructions_key is null or char_length(trim(p_instructions_key)) = 0
     or char_length(p_instructions_key) > 128 then
    raise exception using errcode = '22023', message = 'PROCEDURE_POSTOP_INSTRUCTIONS_INVALID';
  end if;
  if p_instructions_version is null or p_instructions_version <= 0 then
    raise exception using errcode = '22023', message = 'PROCEDURE_POSTOP_INSTRUCTIONS_INVALID';
  end if;
  if p_draft_payload is null or jsonb_typeof(p_draft_payload) <> 'object' then
    raise exception using errcode = '22023', message = 'PROCEDURE_POSTOP_DRAFT_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id;
  if not found then
    raise exception using errcode = '02000', message = 'PROCEDURE_RECORD_NOT_FOUND';
  end if;
  if v_procedure.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;
  if v_procedure.procedure_state not in ('draft', 'in_progress', 'counts_closed') then
    raise exception using errcode = '25001', message = 'PROCEDURE_POSTOP_STATE_INVALID';
  end if;
  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_context.clinic_id, 'PROC-PERM-003'
  ) then
    raise exception using errcode = '42501', message = 'PROCEDURE_ACCESS_DENIED';
  end if;

  -- Post-op images must be validated media assets of this clinic. The media
  -- pipeline (MEDIA chain) stays the source of truth; this record only links.
  if p_media_asset_ids is not null then
    foreach v_asset in array p_media_asset_ids loop
      if not exists (
        select 1
          from public.scan_capture_asset a
          join public.media_validation_receipt r
            on r.scan_capture_asset_id = a.id
         where a.id = v_asset
           and a.clinic_id = v_context.clinic_id
           and r.validation_status = 'validated'
      ) then
        raise exception using errcode = '25001', message = 'PROCEDURE_POSTOP_MEDIA_INVALID';
      end if;
    end loop;
  end if;

  select * into v_existing
    from public.procedure_postop_record
   where procedure_record_id = p_procedure_record_id
   for update;
  if found and v_existing.finalized_at is not null then
    raise exception using errcode = '25001', message = 'PROCEDURE_POSTOP_FINALISED';
  end if;

  perform set_config('graftvision.procedure_controlled', 'on', true);

  if found then
    v_record_id := v_existing.id;
    v_draft_version := v_existing.draft_version + 1;
    update public.procedure_postop_record
       set instructions_key = nullif(trim(p_instructions_key), ''),
           instructions_version = p_instructions_version,
           draft_payload = p_draft_payload,
           draft_version = v_draft_version,
           media_asset_ids = coalesce(p_media_asset_ids, '{}'),
           updated_at = v_now
     where id = v_record_id;
  else
    v_record_id := gen_random_uuid();
    v_draft_version := 1;
    insert into public.procedure_postop_record (
      id, clinic_id, procedure_record_id, instructions_key, instructions_version,
      draft_payload, draft_version, media_asset_ids
    ) values (
      v_record_id, v_context.clinic_id, p_procedure_record_id,
      nullif(trim(p_instructions_key), ''), p_instructions_version,
      p_draft_payload, 1, coalesce(p_media_asset_ids, '{}')
    );
  end if;

  -- graftvision:corrective-plan Forward-fix through an additive migration; deviation/post-op and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'clinical_team', 'procedure.postop_draft_saved',
    'procedure_postop_record', v_record_id, 'success', gen_random_uuid(), 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'draft_version', v_draft_version,
      'instructions_key', p_instructions_key,
      'instructions_version', p_instructions_version,
      'media_asset_count', coalesce(array_length(p_media_asset_ids, 1), 0)
    )
  );

  return query select v_record_id, v_draft_version;
end;
$$;

revoke all on function graftvision_private.save_procedure_postop_draft(uuid, uuid, uuid, text, integer, jsonb, uuid[])
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Finalise the post-op record (doctor-only). One-way: the immutability
-- trigger refuses every later write to a finalised record.
-- ---------------------------------------------------------------------------

create function graftvision_private.finalise_procedure_postop(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_procedure_record_id uuid,
  p_idempotency_key uuid
)
returns table (postop_record_id uuid, finalized_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_procedure public.procedure_record%rowtype;
  v_actor uuid;
  v_existing public.procedure_postop_record%rowtype;
  v_now timestamptz := clock_timestamp();
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'PROCEDURE_IDEMPOTENCY_KEY_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_procedure from public.procedure_record where id = p_procedure_record_id;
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

  select * into v_existing
    from public.procedure_postop_record
   where procedure_record_id = p_procedure_record_id
   for update;
  if not found then
    raise exception using errcode = '25001', message = 'PROCEDURE_POSTOP_DRAFT_REQUIRED';
  end if;
  if v_existing.finalized_at is not null then
    -- Idempotent finalise: same key returns the stored finalisation.
    return query select v_existing.id, v_existing.finalized_at;
    return;
  end if;

  perform set_config('graftvision.procedure_controlled', 'on', true);

  update public.procedure_postop_record
     set finalized_payload = draft_payload,
         finalized_at = v_now,
         finalized_by = v_actor,
         updated_at = v_now
   where id = v_existing.id;

  -- graftvision:corrective-plan Forward-fix through an additive migration; deviation/post-op and audit history preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_context.clinic_id, v_actor, 'doctor', 'procedure.postop_finalised',
    'procedure_postop_record', v_existing.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object(
      'procedure_record_id', p_procedure_record_id,
      'draft_version', v_existing.draft_version,
      'instructions_key', v_existing.instructions_key,
      'instructions_version', v_existing.instructions_version
    )
  );

  return query select v_existing.id, v_now;
end;
$$;

revoke all on function graftvision_private.finalise_procedure_postop(uuid, uuid, uuid, uuid)
  from public, anon, authenticated;
