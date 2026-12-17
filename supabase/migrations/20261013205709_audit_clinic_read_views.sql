-- ============================================================================
-- Task: AUDIT-002 — Domain audit catalogue and role-based read views
-- Created UTC: 20261013205709
--
-- graftvision:dangerous-sql-reason Clinic-scoped audit reads: security-definer
-- read projections derive clinic and actor from the trusted application
-- session, enforce AUDIT-PERM-002 (Clinic Owner / Clinic Administrator) or
-- own-event scoping, mask actor identity, and log every read as an
-- 'audit.read' event. Audit validators are carried forward with the new
-- 'audit.read', 'region.archive' and 'region.restore' actions, plus the
-- 'scalp_region' / 'scalp_region_version' resource types that
-- save_scalp_region audits with (dropped by a later hand-trimmed catalogue;
-- without them every region save fails the audit resource check).
-- graftvision:dangerous-sql-approved task=AUDIT-002
-- graftvision:corrective-plan Forward-fix through an additive migration; audit
-- history remains append-only.
-- Ordering: runs after 20260929240804_comparison_session.sql; carries the
-- full audit-action and audit-resource-type validators forward.
--
-- Depends on AUDIT-001 (append-only audit_event foundation; blocks governance gate).
--
-- Read views (ROLE_PERMISSIONS.md "View audit logs"):
--   * read_filtered_clinic_audit — AUDIT-PERM-002 holders (Clinic Owner,
--     Clinic Administrator): full clinic-scope events with tenant (from the
--     trusted session only), patient, action, and date filters plus cursor
--     pagination and masked actor references.
--   * read_own_clinic_audit — active clinic members in staff roles may list
--     only events they authored. Doctors and read-only reviewers are denied
--     pending the explicit-approval workflow their matrix entry requires
--     (AUDIT_READ_APPROVAL_REQUIRED); patients, presentation users, and
--     platform-scope sessions are denied outright.
-- Every successful read writes a clinic-scope 'audit.read' event
-- (reason CLINIC_AUDIT_VIEWED / OWN_AUDIT_VIEWED) so audit access is itself
-- audited, per UX section 73.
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

-- ---------------------------------------------------------------------------
-- Clinic leadership read view: tenant / patient / action / date filters,
-- masked actor references, cursor pagination. Access is itself audited.
-- ---------------------------------------------------------------------------

create function graftvision_private.read_filtered_clinic_audit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_patient_id uuid default null,
  p_action text default null,
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_before_occurred_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 25
)
returns table(
  id uuid,
  occurred_at timestamptz,
  actor_reference text,
  actor_role_snapshot text,
  action text,
  resource_type text,
  resource_id uuid,
  outcome text,
  reason_code text,
  metadata jsonb
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
  v_limit integer := coalesce(p_limit, 25);
begin
  select s.clinic_id, s.platform_user_id into v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id;
  if not found
    or v_actor_id is distinct from p_provider_identity_id
    or v_clinic_id is null then
    raise exception using errcode = '42501', message = 'AUDIT_READ_DENIED';
  end if;

  if not graftvision_private.has_application_session_permission(
    p_session_id, p_provider_identity_id, 'clinic', v_clinic_id, 'AUDIT-PERM-002'
  ) then
    raise exception using errcode = '42501', message = 'AUDIT_READ_DENIED';
  end if;

  if v_limit not between 1 and 50
    or (p_from is not null and p_to is not null and p_from > p_to)
    or (p_action is not null and not graftvision_private.is_valid_audit_action(p_action))
  then
    raise exception using errcode = '22023', message = 'INVALID_AUDIT_FILTER';
  end if;

  -- Audit access is itself recorded: the read event is written before the
  -- projection so it is visible to the next page, exactly like the platform
  -- read view.
  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, outcome, reason_code, source_application, metadata
  ) values (
    'clinic', v_clinic_id, p_provider_identity_id, 'user', 'audit.read',
    'audit_event', 'success', 'CLINIC_AUDIT_VIEWED', 'database',
    jsonb_build_object('affected_count', v_limit)
  );

  return query
  select a.id, a.occurred_at,
    ('Clinic user ' || left(a.actor_platform_user_id::text, 8))::text,
    a.actor_role_snapshot, a.action, a.resource_type, a.resource_id,
    a.outcome, a.reason_code, a.metadata
  from public.audit_event a
  where a.audit_scope = 'clinic'
    and a.clinic_id = v_clinic_id
    and (
      p_patient_id is null
      or (a.resource_type = 'patient' and a.resource_id = p_patient_id)
    )
    and (p_action is null or a.action = p_action)
    and (p_from is null or a.occurred_at >= p_from)
    and (p_to is null or a.occurred_at <= p_to)
    and (
      p_before_occurred_at is null
      or (a.occurred_at, a.id) < (
        p_before_occurred_at,
        coalesce(p_before_id, 'ffffffff-ffff-4fff-8fff-ffffffffffff'::uuid)
      )
    )
  order by a.occurred_at desc, a.id desc
  limit v_limit;
end;
$$;

revoke all on function graftvision_private.read_filtered_clinic_audit(
  uuid, uuid, uuid, text, timestamptz, timestamptz, timestamptz, uuid, integer
) from public, anon, authenticated;

comment on function graftvision_private.read_filtered_clinic_audit(
  uuid, uuid, uuid, text, timestamptz, timestamptz, timestamptz, uuid, integer
) is
  'AUDIT-002 clinic leadership view. Clinic and actor come from the trusted session; AUDIT-PERM-002 required; actor identity is masked; every read writes an audit.read event.';

-- ---------------------------------------------------------------------------
-- Own-event read view for staff roles (matrix "R own"). Doctors and read-only
-- reviewers require explicit approval (matrix "X") and are denied with a
-- dedicated code until that workflow exists; patients, presentation users,
-- and platform sessions are denied outright.
-- ---------------------------------------------------------------------------

create function graftvision_private.read_own_clinic_audit(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_action text default null,
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_before_occurred_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 25
)
returns table(
  id uuid,
  occurred_at timestamptz,
  action text,
  resource_type text,
  resource_id uuid,
  outcome text,
  reason_code text,
  metadata jsonb
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
  v_limit integer := coalesce(p_limit, 25);
  v_needs_approval boolean;
  v_disallowed boolean;
begin
  select s.clinic_id, s.platform_user_id into v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id;
  if not found
    or v_actor_id is distinct from p_provider_identity_id
    or v_clinic_id is null then
    raise exception using errcode = '42501', message = 'AUDIT_READ_DENIED';
  end if;

  if not graftvision_private.has_active_clinic_membership(v_clinic_id) then
    raise exception using errcode = '42501', message = 'AUDIT_READ_DENIED';
  end if;

  -- Matrix enforcement: doctors and read-only reviewers need explicit
  -- approval for audit reads; patients and presentation users have none.
  select exists (
    select 1
    from public.clinic_membership m
    join public.clinic_membership_role mr on mr.clinic_membership_id = m.id
    where m.clinic_id = v_clinic_id
      and m.platform_user_id = v_actor_id
      and mr.role_code in ('DOCTOR', 'REVIEWER')
  ) into v_needs_approval;
  if v_needs_approval then
    raise exception using errcode = '42501', message = 'AUDIT_READ_APPROVAL_REQUIRED';
  end if;

  select exists (
    select 1
    from public.clinic_membership m
    join public.clinic_membership_role mr on mr.clinic_membership_id = m.id
    where m.clinic_id = v_clinic_id
      and m.platform_user_id = v_actor_id
      and mr.role_code in ('PRESENTATION', 'PATIENT')
  ) into v_disallowed;
  if v_disallowed then
    raise exception using errcode = '42501', message = 'AUDIT_READ_DENIED';
  end if;

  if v_limit not between 1 and 50
    or (p_from is not null and p_to is not null and p_from > p_to)
    or (p_action is not null and not graftvision_private.is_valid_audit_action(p_action))
  then
    raise exception using errcode = '22023', message = 'INVALID_AUDIT_FILTER';
  end if;

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, outcome, reason_code, source_application, metadata
  ) values (
    'clinic', v_clinic_id, p_provider_identity_id, 'user', 'audit.read',
    'audit_event', 'success', 'OWN_AUDIT_VIEWED', 'database',
    jsonb_build_object('affected_count', v_limit)
  );

  return query
  select a.id, a.occurred_at, a.action, a.resource_type, a.resource_id,
    a.outcome, a.reason_code, a.metadata
  from public.audit_event a
  where a.audit_scope = 'clinic'
    and a.clinic_id = v_clinic_id
    and a.actor_platform_user_id = v_actor_id
    and (p_action is null or a.action = p_action)
    and (p_from is null or a.occurred_at >= p_from)
    and (p_to is null or a.occurred_at <= p_to)
    and (
      p_before_occurred_at is null
      or (a.occurred_at, a.id) < (
        p_before_occurred_at,
        coalesce(p_before_id, 'ffffffff-ffff-4fff-8fff-ffffffffffff'::uuid)
      )
    )
  order by a.occurred_at desc, a.id desc
  limit v_limit;
end;
$$;

revoke all on function graftvision_private.read_own_clinic_audit(
  uuid, uuid, text, timestamptz, timestamptz, timestamptz, uuid, integer
) from public, anon, authenticated;

comment on function graftvision_private.read_own_clinic_audit(
  uuid, uuid, text, timestamptz, timestamptz, timestamptz, uuid, integer
) is
  'AUDIT-002 own-event view for staff roles. Projects only events authored by the caller; doctors/reviewers need explicit approval; every read writes an audit.read event.';
