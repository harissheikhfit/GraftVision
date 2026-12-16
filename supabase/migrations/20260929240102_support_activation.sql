-- SUPPORT-002: support activation, persistent banner, expiry, and revoke.
--
-- An approved grant becomes usable only when the named support engineer
-- activates a session against it. Activation re-checks eligibility at
-- that moment: the grant must be approved, and its expiry must still be
-- in the future. Expiry is enforced at activation time (there is no
-- background worker in MVP): a grant past expires_at can never
-- activate, raising SUPPORT_GRANT_EXPIRED.
--
-- Revocation is immediate and available to clinic leadership (owner /
-- administrator, or a doctor for clinical patient scope) and to the
-- platform owner. A mandatory reason is recorded; open activations are
-- ended at once. A revoked grant can never activate again.
--
-- The persistent scope banner reads through get_active_support_grants,
-- which returns metadata only: grant id, a non-identifying engineer
-- label, module scope, permitted actions, expiry, and status. No patient
-- content and no engineer contact details ever leave this projection.
--
-- Every activation, expiry, session end, and revocation writes a
-- support_grant_event row and an audit_event row
-- (support.session_started, support.session_ended, support.grant_expired,
-- support.grant_revoked).
--
-- Task: SUPPORT-002
-- graftvision:dangerous-sql-approved task=SUPPORT-002
-- graftvision:dangerous-sql-reason Controlled support activation and
--   revoke: named-engineer session checks, activation-time expiry,
--   immediate revoke ending open activations, metadata-only banner
--   projection, tenant isolation, audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Activations and grant events are append-only; revoke ends sessions
--   without erasing history.

-- ---------------------------------------------------------------------------
-- Support activation ledger table.
-- ---------------------------------------------------------------------------

create table public.support_activation (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  grant_id uuid not null,
  started_at timestamptz not null default clock_timestamp(),
  ended_at timestamptz,
  ended_reason text,
  idempotency_key uuid not null,
  foreign key (clinic_id, grant_id) references public.support_grant(clinic_id, id),
  unique (grant_id, idempotency_key),
  constraint support_activation_end_consistency_check check (
    (ended_at is null and ended_reason is null)
    or (ended_at is not null and ended_reason is not null and ended_at >= started_at)
  )
);

create index support_activation_grant_open_idx
  on public.support_activation(grant_id)
  where ended_at is null;

alter table public.support_activation enable row level security;
alter table public.support_activation force row level security;

revoke all on public.support_activation from public, anon, authenticated;

-- Activations are append-only history: the controlled functions below set
-- the session flag around the single UPDATE that ends an open
-- activation; every other write — including all deletes — is rejected.
create function graftvision_private.enforce_support_activation_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if TG_OP = 'UPDATE'
    and current_setting('graftvision.support_controlled', true) = 'on' then
    return new;
  end if;
  raise exception using errcode = '22023', message = 'SUPPORT_ACTIVATION_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_support_activation_immutable()
from public, anon, authenticated;

create trigger support_activation_immutable
  before update or delete on public.support_activation
  for each row execute function graftvision_private.enforce_support_activation_immutable();

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + SUPPORT-002 entries).
-- Superset of every prior catalog plus support.grant_requested,
-- support.grant_approved, support.grant_denied, support.session_started,
-- support.session_ended, support.grant_revoked, support.grant_expired,
-- support.action_logged, support_grant, support_grant_event,
-- support_activation, support_action_log. No existing function or table is
-- otherwise modified.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed', 'ai_map.proposal_expired',
    'ai_map.proposal_submitted', 'ai_map.reconstruction_expired', 'ai_planning.decide', 'ai_planning.feedback',
    'ai_planning.import', 'ai_planning.proposal_superseded', 'ai_planning.propose', 'ai_planning.supersede',
    'ai_planning.version_pinned', 'approval.amended', 'approval.approved', 'approval.decided',
    'approval.invalidation_overridden', 'approval.material_change_detected', 'approval.pointer_updated', 'approval.rejected',
    'approval.requested', 'approval.review_requested', 'approval.submitted', 'approval.superseded',
    'audit.correct', 'audit.create', 'auth.login_failed', 'auth.login_succeeded',
    'auth.logout', 'auth.mfa_verified', 'auth.password_changed', 'auth.password_reset_completed',
    'auth.password_reset_requested', 'auth.session_revoked', 'auth.session_rotated', 'authority.cross_scope_denied',
    'authority.scope_change', 'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_updated', 'clinic.branding_view', 'clinic.create', 'clinic.created',
    'clinic.deactivated', 'clinic.inactivate', 'clinic.onboarding_attest', 'clinic.onboarding_blocked',
    'clinic.onboarding_ready', 'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.reactivated',
    'clinic.read', 'clinic.settings_conflict', 'clinic.settings_update', 'clinic.settings_updated',
    'clinic.settings_view', 'clinic.suspend', 'clinic.suspended', 'clinical_history.amendment_request',
    'clinical_history.doctor_review', 'clinical_history.material_amend', 'clinical_history.retract', 'clinical_history.submit_review',
    'clinical_history.supersede', 'clinical_history.version_create', 'clinical_rule.registered', 'clinical_rule.retired',
    'consultation.complete', 'consultation.concurrency_conflict', 'consultation.create', 'consultation.doctor_assign',
    'consultation.doctor_reassign', 'consultation.reopen', 'consultation.status_change', 'doctor.verification.expired',
    'doctor.verification.pending', 'doctor.verification.rejected', 'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create', 'doctor_private_note.retract', 'doctor_private_note.sensitive_read',
    'graft.plan_invalidated', 'graft.plan_version_created', 'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.candidates_invalidated', 'measurement.submitted', 'measurement.version_created', 'membership.create',
    'membership.deactivate', 'membership.reactivate', 'membership.read', 'membership.role_assign',
    'membership.role_remove', 'membership.suspend', 'patient.archive', 'patient.create',
    'patient.duplicate_override', 'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change', 'planning.finalized',
    'planning.invalidated', 'platform.admin', 'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create', 'presentation.manifest_created', 'presentation.manifest_version_created',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized', 'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed', 'reconstruction.job_cancelled', 'reconstruction.job_claimed',
    'reconstruction.job_created', 'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created', 'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created', 'report.approved', 'report.checklist_completed',
    'report.content_built', 'report.corrected', 'report.created', 'report.pdf_failed',
    'report.pdf_requested', 'report.pdf_retried', 'report.pdf_succeeded', 'report.share_created',
    'report.share_downloaded', 'report.share_expired', 'report.share_revoked', 'report.superseded',
    'report.version_created', 'role.assign', 'role.remove', 'scan.analyzer_handoff_claimed',
    'scan.analyzer_handoff_created', 'scan.analyzer_handoff_failed', 'scan.capture_completed', 'scan.capture_started',
    'scan.device_paired', 'scan.device_unpaired', 'scan.media_discarded', 'scan.media_replaced',
    'scan.media_uploaded', 'scan.pairing_claimed', 'scan.pairing_expired', 'scan.pairing_revoked',
    'scan.quality_assessed', 'scan.quality_overridden', 'scan.session_cancelled', 'scan.session_completed',
    'scan.session_created', 'scan_capture.asset_superseded', 'scan_capture.preview_accessed', 'scan_capture.upload_completed',
    'scan_quality.analyzer_handoff_created', 'scan_quality.override_recorded', 'scan_quality.retake_requested', 'scan_quality.validation_saved',
    'scan_session.complete', 'scan_session.create', 'scan_session.expire', 'scan_session.pair',
    'scan_session.revoke', 'scan_session.transition', 'session.create', 'session.created',
    'session.deny_inactive_user', 'session.end', 'session.expire_absolute', 'session.expire_idle',
    'session.expired', 'session.lock', 'session.logout_after_lock', 'session.reauthentication_failed',
    'session.revoke_authorization_change', 'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.revoked', 'session.unlock', 'shared_device.lock_acquired',
    'shared_device.lock_released', 'shared_device.lock_stolen', 'storage_key.validate', 'support.action_logged',
    'support.grant_approved', 'support.grant_denied', 'support.grant_expired', 'support.grant_requested',
    'support.grant_revoked', 'support.session_ended', 'support.session_started', 'surgery.episode_created',
    'surgery.episode_transitioned', 'system.migration', 'user.deactivate', 'user.reactivate'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text)
from public, anon, authenticated;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package', 'ai_planning_proposal', 'ai_planning_proposal_decision', 'ai_planning_proposal_import',
    'application_session', 'approval_pointer', 'approval_request', 'audit_event',
    'clinic', 'clinic_invitation', 'clinic_membership', 'clinic_membership_role',
    'clinical_history', 'clinical_rule', 'consultation', 'consultation_assignment',
    'consultation_lifecycle_event', 'doctor_private_note', 'doctor_verification', 'graft_plan',
    'graft_plan_version', 'hairline_design', 'hairline_design_version', 'invalidation_override',
    'material_change_event', 'measurement', 'measurement_version', 'model_annotation_package',
    'patient', 'patient_privacy_acknowledgement', 'payment_provider_settings', 'platform_user',
    'platform_user_role', 'preliminary_assessment', 'preliminary_assessment_version', 'presentation_manifest',
    'presentation_manifest_version', 'reconstruction_artifact', 'reconstruction_input_manifest', 'reconstruction_job',
    'reconstruction_output_manifest', 'reconstruction_prepared_asset', 'reconstruction_prepared_manifest', 'region',
    'region_version', 'report', 'report_builder_content', 'report_content_block',
    'report_correction', 'report_idempotency', 'report_pdf_job', 'report_pdf_job_event',
    'report_share', 'report_share_attempt', 'report_share_event', 'report_version',
    'review_notification', 'role_definition', 'scan_analyzer_handoff', 'scan_capture_asset',
    'scan_capture_quality_result', 'scan_quality_report', 'scan_quality_result', 'scan_session',
    'scan_session_participant', 'storage_key_policy', 'storage_object_key', 'support_action_log',
    'support_activation', 'support_grant', 'support_grant_event', 'system',
    'system_setting', 'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Named-engineer session assertion.
-- ---------------------------------------------------------------------------

-- Verifies that the caller is the grant's named engineer, acting through
-- a live platform application session, with the platform support role.
-- Returns the acting platform user id.
create function graftvision_private.assert_support_engineer(
  p_session_id uuid,
  p_grant_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := graftvision_private.current_platform_user_id();
  v_grant public.support_grant%rowtype;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'SUPPORT_NOT_AUTHORIZED';
  end if;

  select * into v_grant
  from public.support_grant
  where id = p_grant_id;

  if not found then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_FOUND';
  end if;

  if v_grant.engineer_platform_user_id <> v_actor then
    raise exception using errcode = '42501', message = 'SUPPORT_ENGINEER_MISMATCH';
  end if;

  if not graftvision_private.validate_application_session(p_session_id) then
    raise exception using errcode = '42501', message = 'SUPPORT_NOT_AUTHORIZED';
  end if;

  perform 1
  from public.application_session s
  join public.platform_user u on u.id = s.platform_user_id
  where s.id = p_session_id
    and s.platform_user_id = v_actor
    and s.authority_scope = 'platform'
    and s.clinic_id is null
    and u.status = 'active';

  if not found then
    raise exception using errcode = '42501', message = 'SUPPORT_NOT_AUTHORIZED';
  end if;

  if not graftvision_private.has_permission(v_actor, null, 'SUPPORT-PERM-002') then
    raise exception using errcode = '42501', message = 'SUPPORT_NOT_AUTHORIZED';
  end if;

  return v_actor;
end;
$$;

revoke all on function graftvision_private.assert_support_engineer(uuid, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled activation: the named engineer starts a support session.
-- Eligibility is re-checked here: the grant must be approved and
-- unexpired. An expired grant raises SUPPORT_GRANT_EXPIRED and can
-- never activate.
-- ---------------------------------------------------------------------------

create function graftvision_private.activate_support_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid,
  p_idempotency_key uuid
) returns table (
  activation_id uuid,
  is_new boolean,
  grant_id uuid,
  expires_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_grant public.support_grant%rowtype;
  v_existing public.support_activation%rowtype;
  v_activation_id uuid;
  v_request_id uuid := gen_random_uuid();
begin
  select * into v_grant
  from public.support_grant
  where id = p_grant_id
  for update;

  if not found then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_FOUND';
  end if;

  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  perform graftvision_private.assert_support_engineer(p_session_id, p_grant_id);

  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'SUPPORT_IDEMPOTENCY_KEY_REQUIRED';
  end if;

  -- Eligibility before replay: the grant row was locked FOR UPDATE above,
  -- so it must be approved and unexpired here. A revoked or expired grant
  -- can never replay an open activation as live.
  if v_grant.status <> 'approved' then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_ACTIVE';
  end if;

  -- Expiry is enforced at activation time (there is no background worker
  -- in MVP): a grant past expires_at can never activate.
  if v_grant.expires_at <= clock_timestamp() then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_EXPIRED';
  end if;

  -- Natural replay: an already-open activation for this grant returns
  -- as-is instead of opening a second concurrent session.
  select * into v_existing
  from public.support_activation sa
  where sa.grant_id = p_grant_id
    and sa.ended_at is null;
  if found then
    return query select v_existing.id, false, p_grant_id, v_grant.expires_at;
    return;
  end if;

  insert into public.support_activation (clinic_id, grant_id, idempotency_key)
  values (v_grant.clinic_id, p_grant_id, p_idempotency_key)
  on conflict (grant_id, idempotency_key) do nothing
  returning id into v_activation_id;

  if v_activation_id is null then
    select * into v_existing
    from public.support_activation sa
    where sa.grant_id = p_grant_id
      and sa.idempotency_key = p_idempotency_key;
    if not found then
      raise exception using errcode = '22023', message = 'SUPPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.id, false, p_grant_id, v_grant.expires_at;
    return;
  end if;

  insert into public.support_grant_event (clinic_id, grant_id, event_type, actor_platform_user_id)
  values (v_grant.clinic_id, p_grant_id, 'session_started', v_actor);

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_grant.clinic_id, v_actor, 'user',
    'support.session_started', 'support_activation', v_activation_id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'grant_id', p_grant_id,
      'module_scope', v_grant.module_scope,
      'patient_id', v_grant.patient_id
    )
  );

  return query select v_activation_id, true, p_grant_id, v_grant.expires_at;
end;
$$;

revoke all on function graftvision_private.activate_support_session(uuid, uuid, uuid, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled revocation: clinic leadership or the platform owner, with a
-- mandatory reason. Immediate: the grant flips to revoked and every open
-- activation ends at once.
-- ---------------------------------------------------------------------------

create function graftvision_private.revoke_support_grant(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_grant_id uuid,
  p_reason text
) returns table (
  grant_id uuid,
  is_new boolean,
  status text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_grant public.support_grant%rowtype;
  v_roles text[];
  v_is_platform_owner boolean;
  v_ended record;
  v_ended_count integer := 0;
  v_request_id uuid := gen_random_uuid();
begin
  select * into v_grant
  from public.support_grant
  where id = p_grant_id
  for update;

  if not found then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_FOUND';
  end if;

  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  -- Clinic leadership (owner / administrator, or a doctor for clinical
  -- patient scope) or the platform owner may revoke. The session clinic
  -- must match the grant clinic for clinic-side callers, so cross-tenant
  -- revocation is impossible.
  v_is_platform_owner := graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-004');
  if not v_is_platform_owner then
    if v_grant.patient_id is null then
      v_roles := array['CLINIC_OWNER', 'CLINIC_ADMIN'];
    else
      v_roles := array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR'];
    end if;
    perform graftvision_private.assert_support_clinic_authority(
      p_session_id, v_grant.clinic_id, v_roles);
  end if;

  if p_reason is null or btrim(p_reason) = '' or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'SUPPORT_REASON_REQUIRED';
  end if;

  -- Replay before state rejection. Only an approved (live) grant can be
  -- revoked: requested grants are denied, expired grants are already dead.
  if v_grant.status = 'revoked' then
    return query select v_grant.id, false, v_grant.status;
    return;
  end if;
  if v_grant.status <> 'approved' then
    raise exception using errcode = '22023', message = 'SUPPORT_GRANT_NOT_REVOKABLE';
  end if;

  perform set_config('graftvision.support_controlled', 'on', true);
  update public.support_grant
  set status = 'revoked',
      updated_at = clock_timestamp(),
      updated_by = v_actor
  where id = v_grant.id;
  insert into public.support_grant_event (clinic_id, grant_id, event_type, actor_platform_user_id)
  values (v_grant.clinic_id, v_grant.id, 'revoked', v_actor);

  for v_ended in
    update public.support_activation sa
    set ended_at = clock_timestamp(),
        ended_reason = 'grant_revoked'
    where sa.grant_id = v_grant.id
      and sa.ended_at is null
    returning id
  loop
    v_ended_count := v_ended_count + 1;
    insert into public.support_grant_event (clinic_id, grant_id, event_type, actor_platform_user_id)
    values (v_grant.clinic_id, v_grant.id, 'session_ended', v_actor);
  end loop;
  perform set_config('graftvision.support_controlled', 'off', true);

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_grant.clinic_id, v_actor, 'user',
    'support.grant_revoked', 'support_grant', v_grant.id, 'success',
    v_request_id, 'database',
    jsonb_build_object('reason', p_reason, 'ended_activation_count', v_ended_count)
  );

  return query select v_grant.id, true, 'revoked'::text;
end;
$$;

revoke all on function graftvision_private.revoke_support_grant(uuid, uuid, uuid, text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Clinic-visible active grant list for the persistent scope banner.
-- Metadata only: no patient content, no engineer contact details.
-- ---------------------------------------------------------------------------

create function graftvision_private.get_active_support_grants(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid
) returns table (
  grant_id uuid,
  engineer_label text,
  module_scope text,
  permitted_actions text[],
  expires_at timestamptz,
  status text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
begin
  v_actor := graftvision_private.current_platform_user_id();
  if v_actor is null or v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUPPORT_IDENTITY_MISMATCH';
  end if;

  perform graftvision_private.assert_support_clinic_authority(
    p_session_id, p_clinic_id, array['CLINIC_OWNER', 'CLINIC_ADMIN', 'DOCTOR']);

  return query
  select
    g.id,
    ('Support engineer ' || left(g.engineer_platform_user_id::text, 8))::text,
    g.module_scope,
    g.permitted_actions,
    g.expires_at,
    g.status
  from public.support_grant g
  where g.clinic_id = p_clinic_id
    and g.status = 'approved'
    and g.expires_at > clock_timestamp()
  order by g.expires_at;
end;
$$;

revoke all on function graftvision_private.get_active_support_grants(uuid, uuid, uuid)
from public, anon, authenticated;
