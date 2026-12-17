-- ============================================================================
-- Task: DELETE-001 — Implement archive/restore across eligible resources
-- Created UTC: 20261013205710
--
-- graftvision:dangerous-sql-reason Controlled scalp-region archive/restore:
-- security-definer transition derives clinic/actor from the trusted session,
-- requires the consultation's assigned verified doctor, pins revisions,
-- records append-only history with idempotency, writes region.archive /
-- region.restore audit events, and blocks new versions on archived regions.
-- Archive never deletes: region versions and graft-plan version pins stay
-- intact and reversible. Audit validators are carried forward.
-- graftvision:dangerous-sql-approved task=DELETE-001
-- graftvision:corrective-plan Forward-fix through an additive migration;
-- region and lifecycle history remain append-only.
-- Ordering: runs after 20261013205709_audit_clinic_read_views.sql; carries the
-- full audit-action and audit-resource-type validators forward.
--
-- Depends on REGION-001 (scalp_region with archived lifecycle state),
-- DELETE-SEC-001 / API section 48 archive semantics, and the patient
-- archive convention (PATIENT-006) this mirrors.
--
-- Eligible resources and their archive posture:
--   * patient — archive/restore complete (PATIENT-006; lifecycle_state).
--   * scalp_region — this migration adds the missing controlled transition
--     for the existing 'archived' lifecycle state. Regions are clinical
--     geometry, so transitions are doctor-gated; graft plans pin immutable
--     region versions, so archiving a region never breaks plan lineage.
--   * model annotations — tombstone/supersede lifecycle, not archive.
--   * report / report_share — supersede / revoke / expire lifecycles.
--   * consultation — clinical record; completed consultations are never
--     archived (draft -> completed/cancelled only).
--   * clinic — platform-only lifecycle; 'archived' maps to 'inactive'.
-- Permanent deletion (DELETE-002/003) and export (EXPORT-001/002) are
-- explicitly out of scope for this task.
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
    'approval.superseded',
    'audit.correct',
    'audit.create', 'audit.read',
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
    'region.archive', 'region.restore', 'region.version_created',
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
    'doctor_private_note',
    'doctor_verification',
    'entitlement_override',
    'followup_checkpoint_config',
    'followup_doctor_assessment',
    'followup_assessment_idempotency',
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
    'region', 'scalp_region',
    'region_version', 'scalp_region_version',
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

-- Archive provenance columns on the region row, mirroring the patient
-- archive convention.
alter table public.scalp_region
  add column archived_at timestamptz,
  add column archive_reason_code text,
  add column archived_by uuid references public.platform_user(id),
  add constraint scalp_region_archive_state_check check (
    (lifecycle_state in ('active', 'superseded')
      and archived_at is null and archive_reason_code is null and archived_by is null)
    or
    (lifecycle_state = 'archived'
      and archived_at is not null and archive_reason_code is not null
      and archived_by is not null)
  );

-- Append-only transition history.
create table public.scalp_region_lifecycle_history (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null,
  scalp_region_id uuid not null,
  previous_state text not null check (previous_state in ('active', 'archived')),
  new_state text not null check (new_state in ('active', 'archived')),
  previous_revision integer not null check (previous_revision >= 0),
  new_revision integer not null check (new_revision = previous_revision + 1),
  reason_code text not null check (reason_code in (
    'marked_in_error', 'duplicate_region', 'excluded_from_plan',
    'administrative_cleanup', 'other_controlled',
    'archived_in_error', 'reinstated_to_plan', 'administrative_restore'
  )),
  actor_platform_user_id uuid not null references public.platform_user(id),
  occurred_at timestamptz not null default clock_timestamp(),
  audit_reference_id uuid,
  constraint scalp_region_lifecycle_history_region_fk
    foreign key (clinic_id, scalp_region_id)
    references public.scalp_region(clinic_id, id)
);

-- Idempotency ledger for archive/restore requests.
create table public.scalp_region_lifecycle_idempotency (
  clinic_id uuid not null,
  actor_platform_user_id uuid not null references public.platform_user(id),
  idempotency_key uuid not null,
  scalp_region_id uuid not null,
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  lifecycle_history_id uuid not null references public.scalp_region_lifecycle_history(id),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, idempotency_key),
  constraint scalp_region_lifecycle_idempotency_region_fk
    foreign key (clinic_id, scalp_region_id)
    references public.scalp_region(clinic_id, id)
);

create index scalp_region_lifecycle_history_region_idx
  on public.scalp_region_lifecycle_history (clinic_id, scalp_region_id, occurred_at desc);

alter table public.scalp_region_lifecycle_history enable row level security;
alter table public.scalp_region_lifecycle_history force row level security;
alter table public.scalp_region_lifecycle_idempotency enable row level security;
alter table public.scalp_region_lifecycle_idempotency force row level security;
revoke all on table public.scalp_region_lifecycle_history from public, anon, authenticated;
revoke all on table public.scalp_region_lifecycle_idempotency from public, anon, authenticated;

-- Controlled-write guard: history and idempotency rows may only be written
-- through transition_scalp_region_lifecycle, which sets the flag.
create function graftvision_private.enforce_controlled_region_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('graftvision.region_controlled', true) <> 'on' then
    raise exception using errcode = '55000', message = 'REGION_CONTROLLED_MUTATION_REQUIRED';
  end if;
  return coalesce(new, old);
end;
$$;

revoke all on function graftvision_private.enforce_controlled_region_mutation()
  from public, anon, authenticated;

create trigger scalp_region_lifecycle_history_controlled
before insert on public.scalp_region_lifecycle_history
for each row execute function graftvision_private.enforce_controlled_region_mutation();
create trigger scalp_region_lifecycle_history_immutable
before update or delete on public.scalp_region_lifecycle_history
for each row execute function graftvision_private.prevent_clinic_history_mutation();
create trigger scalp_region_lifecycle_idempotency_controlled
before insert or update or delete on public.scalp_region_lifecycle_idempotency
for each row execute function graftvision_private.enforce_controlled_region_mutation();

-- Lifecycle columns may only change through the controlled transition; the
-- existing region save path (geometry/version writes) is untouched.
create function graftvision_private.prevent_uncontrolled_region_lifecycle_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('graftvision.region_controlled', true) <> 'on' then
    raise exception using errcode = '55000', message = 'REGION_LIFECYCLE_CONTROLLED_REQUIRED';
  end if;
  return new;
end;
$$;

revoke all on function graftvision_private.prevent_uncontrolled_region_lifecycle_change()
  from public, anon, authenticated;

create trigger scalp_region_lifecycle_controlled
before update of lifecycle_state, archived_at, archive_reason_code, archived_by
on public.scalp_region
for each row execute function graftvision_private.prevent_uncontrolled_region_lifecycle_change();

-- Archived regions accept no new geometry versions; lineage stays readable.
create function graftvision_private.deny_archived_region_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_state text;
begin
  select r.lifecycle_state into v_state
  from public.scalp_region r
  where r.clinic_id = new.clinic_id and r.id = new.scalp_region_id;
  if v_state = 'archived' then
    raise exception using errcode = '42501', message = 'REGION_ARCHIVED';
  end if;
  return new;
end;
$$;

revoke all on function graftvision_private.deny_archived_region_version()
  from public, anon, authenticated;

create trigger scalp_region_version_archive_guard
before insert on public.scalp_region_version
for each row execute function graftvision_private.deny_archived_region_version();

-- ---------------------------------------------------------------------------
-- Controlled archive/restore transition. Doctor-gated: regions are clinical
-- geometry, so only the consultation's assigned verified doctor may archive
-- or restore them. Revision-pinned, idempotent, audited, reversible.
-- ---------------------------------------------------------------------------

create function graftvision_private.transition_scalp_region_lifecycle(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_region_id uuid,
  p_expected_revision integer,
  p_target_state text,
  p_reason_code text,
  p_idempotency_key uuid
)
returns table(region_id uuid, lifecycle_state text, revision integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
  v_region public.scalp_region%rowtype;
  v_request_hash text;
  v_existing public.scalp_region_lifecycle_idempotency%rowtype;
  v_history_id uuid := gen_random_uuid();
  v_action text;
  v_audit_id uuid;
begin
  if p_region_id is null
    or p_expected_revision is null or p_expected_revision < 0
    or p_idempotency_key is null
    or p_target_state not in ('active', 'archived')
    or (
      p_target_state = 'archived' and p_reason_code not in (
        'marked_in_error', 'duplicate_region', 'excluded_from_plan',
        'administrative_cleanup', 'other_controlled'
      )
    )
    or (
      p_target_state = 'active' and p_reason_code not in (
        'archived_in_error', 'reinstated_to_plan', 'administrative_restore'
      )
    ) then
    raise exception using errcode = '22023', message = 'INVALID_REGION_LIFECYCLE_REQUEST';
  end if;

  select s.clinic_id, s.platform_user_id into v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id;
  if not found
    or v_actor_id is distinct from p_provider_identity_id
    or v_clinic_id is null then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  select * into v_region
  from public.scalp_region r
  where r.clinic_id = v_clinic_id and r.id = p_region_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'REGION_NOT_FOUND';
  end if;

  -- Clinical authority: the consultation's assigned verified doctor.
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_region.consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'REGION_ARCHIVE_DENIED';
  end if;

  -- Relationship rule: regions of an archived patient stay frozen.
  if not graftvision_private.is_patient_workflow_available(v_clinic_id, v_region.patient_id) then
    raise exception using errcode = '42501', message = 'REGION_PATIENT_ARCHIVED';
  end if;

  -- Idempotency: a replayed key returns the current state instead of
  -- duplicating history; a reused key with a different payload is rejected.
  v_request_hash := encode(extensions.digest(concat_ws(
    '|', p_region_id::text, p_expected_revision::text, p_target_state, p_reason_code
  ), 'sha256'), 'hex');

  select * into v_existing
  from public.scalp_region_lifecycle_idempotency i
  where i.clinic_id = v_clinic_id
    and i.actor_platform_user_id = v_actor_id
    and i.idempotency_key = p_idempotency_key;
  if found then
    if v_existing.request_hash <> v_request_hash then
      raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select r.id, r.lifecycle_state, r.revision
      from public.scalp_region r
      where r.clinic_id = v_clinic_id and r.id = v_existing.scalp_region_id;
    return;
  end if;

  if v_region.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'REGION_LIFECYCLE_CONFLICT';
  end if;
  -- Only active <-> archived transitions; superseded regions are lineage,
  -- not working geometry.
  if v_region.lifecycle_state not in ('active', 'archived')
    or v_region.lifecycle_state = p_target_state then
    raise exception using errcode = '22023', message = 'INVALID_REGION_LIFECYCLE_TRANSITION';
  end if;

  -- Both controlled flags: the region row itself is guarded by the
  -- consultation controlled-mutation trigger, while the lifecycle columns
  -- and the new history/idempotency ledgers use the region flag.
  perform set_config('graftvision.consultation_controlled', 'on', true);
  perform set_config('graftvision.region_controlled', 'on', true);
  update public.scalp_region r set
    lifecycle_state = p_target_state,
    revision = r.revision + 1,
    archived_at = case when p_target_state = 'archived' then clock_timestamp() else null end,
    archive_reason_code = case when p_target_state = 'archived' then p_reason_code else null end,
    archived_by = case when p_target_state = 'archived' then v_actor_id else null end,
    updated_at = clock_timestamp(),
    updated_by = v_actor_id
  where r.clinic_id = v_clinic_id and r.id = p_region_id;

  insert into public.scalp_region_lifecycle_history (
    id, clinic_id, scalp_region_id, previous_state, new_state, previous_revision,
    new_revision, reason_code, actor_platform_user_id
  ) values (
    v_history_id, v_clinic_id, p_region_id, v_region.lifecycle_state,
    p_target_state, p_expected_revision, p_expected_revision + 1,
    p_reason_code, v_actor_id
  );
  insert into public.scalp_region_lifecycle_idempotency (
    clinic_id, actor_platform_user_id, idempotency_key, scalp_region_id,
    request_hash, lifecycle_history_id
  ) values (
    v_clinic_id, v_actor_id, p_idempotency_key, p_region_id,
    v_request_hash, v_history_id
  );

  v_action := case when p_target_state = 'archived' then 'region.archive' else 'region.restore' end;
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, reason_code, source_application, metadata
  ) values (
    'clinic', v_clinic_id, p_provider_identity_id, 'user', v_action,
    'region', p_region_id, 'success', p_reason_code, 'database',
    jsonb_build_object(
      'previous_status', v_region.lifecycle_state,
      'new_status', p_target_state,
      'affected_count', p_expected_revision + 1
    )
  ) returning id into v_audit_id;

  update public.scalp_region_lifecycle_history h
  set audit_reference_id = v_audit_id
  where h.id = v_history_id;

  return query select r.id, r.lifecycle_state, r.revision
    from public.scalp_region r
    where r.clinic_id = v_clinic_id and r.id = p_region_id;
end;
$$;

revoke all on function graftvision_private.transition_scalp_region_lifecycle(
  uuid, uuid, uuid, integer, text, text, uuid
) from public, anon, authenticated;

comment on function graftvision_private.transition_scalp_region_lifecycle(
  uuid, uuid, uuid, integer, text, text, uuid
) is
  'DELETE-001 controlled region archive/restore. Assigned-verified-doctor gate; revision-pinned; idempotent; append-only history; region.archive/region.restore audit.';

-- ---------------------------------------------------------------------------
-- Lifecycle history projection for the archive/restore timeline.
-- ---------------------------------------------------------------------------

create function graftvision_private.list_scalp_region_lifecycle_events(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_region_id uuid
)
returns table(
  history_id uuid,
  previous_state text,
  new_state text,
  previous_revision integer,
  new_revision integer,
  reason_code text,
  actor_reference text,
  occurred_at timestamptz,
  audit_reference_id uuid
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_region public.scalp_region%rowtype;
begin
  if p_region_id is null then
    raise exception using errcode = '22023', message = 'INVALID_REGION_LIFECYCLE_REQUEST';
  end if;
  select s.clinic_id into v_clinic_id
  from public.application_session s
  where s.id = p_session_id and s.platform_user_id = p_provider_identity_id;
  if not found or v_clinic_id is null then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;
  select * into v_region
  from public.scalp_region r
  where r.clinic_id = v_clinic_id and r.id = p_region_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'REGION_NOT_FOUND';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_region.consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'REGION_ARCHIVE_DENIED';
  end if;
  return query
  select h.id, h.previous_state, h.new_state, h.previous_revision, h.new_revision,
    h.reason_code,
    ('Clinic user ' || left(h.actor_platform_user_id::text, 8))::text,
    h.occurred_at, h.audit_reference_id
  from public.scalp_region_lifecycle_history h
  where h.clinic_id = v_clinic_id and h.scalp_region_id = p_region_id
  order by h.occurred_at desc, h.id desc;
end;
$$;

revoke all on function graftvision_private.list_scalp_region_lifecycle_events(
  uuid, uuid, uuid
) from public, anon, authenticated;

comment on function graftvision_private.list_scalp_region_lifecycle_events(
  uuid, uuid, uuid
) is
  'DELETE-001 region archive/restore timeline. Same assigned-verified-doctor gate as the transition; actor identity masked.';
