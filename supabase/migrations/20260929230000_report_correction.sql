-- REPORT-005 correction, supersession and history.
--
-- Task: report-005
-- graftvision:dangerous-sql-approved task=REPORT-005
-- graftvision:dangerous-sql-reason Controlled report correction with
--   verified Doctor authority, approved-only supersession carrying a
--   mandatory correction reason, re-pinned sources, idempotent creation,
--   tenant isolation, and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Corrections are append-only; superseded reports are never deleted.
--
-- Correct-to-new-draft workflow for approved reports:
--   correct_report(p_session_id, p_provider_identity_id, p_report_id,
--                  p_reason, p_idempotency_key)
--     -> (prior_report_id, new_report_id, new_version_id,
--         new_report_number, superseded)
-- Doctor-only. The approved report is superseded with the mandatory
-- correction reason; a brand-new draft report (new report number,
-- version 1) is created carrying forward the prior report's title,
-- disclosure class and sources, with sources re-validated so a source
-- revoked since approval cannot slip into the corrected draft. The
-- correction link is recorded in report_correction; delivery history
-- (shares, downloads, revocations) stays attached to the report that
-- was actually shared.
--
-- Report history timeline:
--   report_history(p_session_id, p_provider_identity_id, p_report_id)
--     -> table (event_at, event_type, report_id, report_number,
--               version_number, actor_platform_user_id, detail)
-- Doctor-only read over the whole correction chain (walks
-- report_correction in both directions). Old versions appear with
-- their superseded status and correction reason; every share /
-- download / revocation event of every report in the chain is listed
-- so superseded reports remain clearly marked and links follow policy
-- (shares resolve only while the report is the current approved
-- patient_safe version, per REPORT-004's redeem re-check).
--
-- Safety:
-- - Correction reasons are mandatory, 1..1000 chars, stored verbatim
--   on the superseded report and the correction row.
-- - Supersession honours the report-disclosure-v1 rule
--   (approved -> superseded); REPORT_RULE_UNAVAILABLE fails closed.
-- - Sources are re-pinned through validate_report_sources; a revoked
--   source fails the correction instead of leaking.
-- - Idempotency family 'correct' returns the same correction on retry
--   and mismatches on a changed payload.
-- - report_correction is append-only (update/delete rejected).
-- - No new AI content is produced: the corrected draft is a doctor's
--   new working copy; re-approval follows the existing approve_report
--   gate (REPORT-001).
--
-- pgTAP suite: supabase/tests/database/report_correction.test.sql
-- TS boundary:  packages/database/src/report-correction/
-- UI:           apps/web/src/components/report/report-history.tsx
-- Verifier:     tooling/verify-report-correction-policy.mjs

-- ---------------------------------------------------------------------------
-- report_correction ledger
-- ---------------------------------------------------------------------------

create table public.report_correction (
  id uuid primary key default extensions.gen_random_uuid(),
  clinic_id uuid not null references public.clinic (id),
  prior_report_id uuid not null references public.report (id) on delete restrict,
  new_report_id uuid not null unique references public.report (id) on delete restrict,
  reason text not null
    check (length(btrim(reason)) between 1 and 1000),
  created_by uuid not null references public.platform_user (id),
  created_at timestamptz not null default clock_timestamp(),
  check (prior_report_id <> new_report_id)
);

alter table public.report_correction enable row level security;
alter table public.report_correction force row level security;
revoke all on public.report_correction from public, anon, authenticated;

-- Corrections are append-only history: rows are created by
-- correct_report below and never updated or deleted.
create function graftvision_private.enforce_report_correction_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if TG_OP = 'INSERT'
     and current_setting('graftvision.consultation_controlled', true) = 'on' then
    return new;
  end if;
  raise exception using errcode = '22023', message = 'REPORT_CORRECTION_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_correction_immutable()
from public, anon, authenticated;

create trigger report_correction_immutable
  before insert or update or delete on public.report_correction
  for each row execute function graftvision_private.enforce_report_correction_immutable();

-- ---------------------------------------------------------------------------
-- Idempotency: 'correct' family and prior-report result column
-- ---------------------------------------------------------------------------

alter table public.report_idempotency
  add column if not exists result_prior_report_id uuid
  references public.report (id) on delete restrict;

alter table public.report_idempotency
  drop constraint if exists report_idempotency_request_family_check;
alter table public.report_idempotency
  add constraint report_idempotency_request_family_check
  check (request_family in (
    'create', 'version', 'approve', 'supersede', 'content', 'pdf',
    'share', 'correct'
  ));

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + REPORT-005 entries).
-- Superset of the REPORT-004 catalog (including report.share_expired)
-- plus report.corrected and the report_correction resource type. No
-- existing function or table is otherwise modified.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed',
    'ai_map.proposal_expired', 'ai_map.proposal_submitted', 'ai_map.reconstruction_expired',
    'ai_planning.decide', 'ai_planning.feedback', 'ai_planning.import', 'ai_planning.propose',
    'ai_planning.supersede', 'approval.amended', 'approval.approved',
    'approval.invalidation_overridden', 'approval.material_change_detected',
    'approval.pointer_updated', 'approval.rejected', 'approval.review_requested',
    'approval.submitted', 'approval.superseded', 'audit.correct', 'audit.create',
    'authority.cross_scope_denied', 'authority.scope_change', 'authorization.version_increment',
    'clinic.branding_conflict', 'clinic.branding_update', 'clinic.branding_view', 'clinic.create',
    'clinic.inactivate', 'clinic.onboarding_attest', 'clinic.onboarding_blocked',
    'clinic.onboarding_ready', 'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.read',
    'clinic.settings_conflict', 'clinic.settings_update', 'clinic.settings_view', 'clinic.suspend',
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
    'measurement.version_created', 'membership.create', 'membership.deactivate',
    'membership.reactivate', 'membership.read', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change',
    'planning.finalized', 'planning.invalidated', 'platform.admin',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create',
    'presentation.manifest_created', 'presentation.manifest_version_created',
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
    'report.share_revoked', 'report.share_expired', 'report.superseded',
    'report.version_created',
    'role.assign',
    'role.remove', 'scan_capture.asset_superseded', 'scan_capture.preview_accessed',
    'scan_capture.upload_completed', 'scan_quality.analyzer_handoff_created',
    'scan_quality.override_recorded', 'scan_quality.retake_requested',
    'scan_quality.validation_saved', 'scan_session.complete', 'scan_session.create',
    'scan_session.expire', 'scan_session.pair', 'scan_session.revoke', 'scan_session.transition',
    'session.create', 'session.deny_inactive_user', 'session.end', 'session.expire_absolute',
    'session.expire_idle', 'session.lock', 'session.logout_after_lock',
    'session.reauthentication_failed', 'session.revoke_authorization_change',
    'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.unlock', 'storage_key.validate', 'system.migration',
    'user.deactivate', 'user.reactivate'
  );
$$;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package', 'ai_planning_proposal', 'ai_planning_proposal_decision',
    'ai_planning_proposal_import', 'application_session', 'approval_pointer', 'approval_request',
    'audit_event', 'clinic', 'clinic_invitation', 'clinic_membership', 'clinic_membership_role',
    'clinical_history', 'clinical_rule', 'consultation', 'consultation_assignment',
    'consultation_lifecycle_event', 'doctor_private_note', 'doctor_verification',
    'graft_plan', 'graft_plan_version', 'hairline_design', 'hairline_design_version',
    'invalidation_override', 'material_change_event', 'measurement', 'measurement_version',
    'patient', 'payment_provider_settings', 'presentation_manifest',
    'presentation_manifest_version', 'preliminary_assessment', 'preliminary_assessment_version',
    'region', 'region_version', 'report', 'report_builder_content', 'report_correction',
    'report_idempotency', 'report_pdf_job', 'report_pdf_job_event', 'report_share',
    'report_share_attempt', 'report_share_event', 'report_version', 'role_definition',
    'scan_capture_asset', 'scan_quality_report', 'scan_quality_result', 'scan_session',
    'scan_session_participant', 'storage_key_policy', 'system_setting', 'user'
  );
$$;

-- ---------------------------------------------------------------------------
-- correct_report: supersede an approved report and open a new draft
-- ---------------------------------------------------------------------------

create function graftvision_private.correct_report(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_id uuid,
  p_reason text,
  p_idempotency_key uuid
)
returns table (
  prior_report_id uuid,
  new_report_id uuid,
  new_version_id uuid,
  new_report_number text,
  superseded boolean
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_rule jsonb;
  v_report public.report%rowtype;
  v_version public.report_version%rowtype;
  v_sources jsonb;
  v_pinned jsonb;
  v_sequence integer;
  v_report_number text;
  v_new_report public.report%rowtype;
  v_new_version_id uuid;
  v_correction_id uuid;
  v_hash text;
  v_existing public.report_idempotency%rowtype;
begin
  select * into strict v_report
  from public.report
  where id = p_report_id
  for update;

  select platform_user_id into strict v_context
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_report.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  -- The disclosure rule governs the supersession of the prior report.
  v_rule := graftvision_private.report_disclosure_rule();

  if p_reason is null or btrim(p_reason) = '' or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'REPORT_CORRECTION_REASON_REQUIRED';
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_report_id::text, 'correct', btrim(p_reason)), 'sha256'), 'hex');

  -- Idempotency is checked before the status gate: replaying a completed
  -- correction returns it, and a changed payload mismatches, regardless
  -- of the report's current status.
  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_report.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'correct'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'REPORT_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select v_existing.result_prior_report_id, v_existing.result_report_id,
             v_existing.result_version_id, r.report_number, true
      from public.report r
      where r.id = v_existing.result_report_id;
    return;
  end if;

  if v_report.status <> 'approved' then
    raise exception using errcode = '22023', message = 'REPORT_STATUS_TRANSITION_INVALID';
  end if;

  if not (v_rule -> 'status_transitions' -> v_report.status ? 'superseded') then
    raise exception using errcode = '22023', message = 'REPORT_STATUS_TRANSITION_INVALID';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  -- Re-pin sources from the approved version: a source revoked since
  -- approval fails the correction instead of leaking into the draft.
  select * into strict v_version
  from public.report_version
  where id = v_report.current_version_id;

  select jsonb_agg(jsonb_build_object('approval_id', item ->> 'approval_id'))
  into v_sources
  from jsonb_array_elements(v_version.sources_snapshot) as item;

  v_pinned := graftvision_private.validate_report_sources(
    v_report.clinic_id, v_report.patient_id, v_sources);

  -- Supersede the approved report with the correction reason.
  update public.report
  set status = 'superseded',
      superseded_by_platform_user_id = v_context.platform_user_id,
      superseded_at = clock_timestamp(),
      supersede_reason = btrim(p_reason),
      updated_at = clock_timestamp(),
      updated_by = v_context.platform_user_id
  where id = v_report.id;

  insert into public.clinic_report_counter (clinic_id, last_value)
  values (v_report.clinic_id, 0) on conflict (clinic_id) do nothing;
  update public.clinic_report_counter
  set last_value = last_value + 1, updated_at = clock_timestamp()
  where clinic_id = v_report.clinic_id and last_value < 999999
  returning last_value into v_sequence;
  if v_sequence is null then
    raise exception using errcode = '22003', message = 'REPORT_NUMBER_EXHAUSTED';
  end if;
  v_report_number := 'GV-RPT-' || lpad(v_sequence::text, 6, '0');

  insert into public.report (
    clinic_id, patient_id, consultation_id, report_number, title,
    disclosure_class, status, version_count, created_by, updated_by
  )
  values (
    v_report.clinic_id, v_report.patient_id, v_report.consultation_id,
    v_report_number, v_version.title,
    v_report.disclosure_class, 'draft', 1,
    v_context.platform_user_id, v_context.platform_user_id
  )
  returning * into v_new_report;

  insert into public.report_version (
    clinic_id, report_id, consultation_id, version_number, title,
    sources_snapshot, created_by
  )
  values (
    v_report.clinic_id, v_new_report.id, v_report.consultation_id, 1,
    v_version.title, v_pinned, v_context.platform_user_id
  )
  returning id into v_new_version_id;

  update public.report
  set current_version_id = v_new_version_id, updated_at = clock_timestamp(),
      updated_by = v_context.platform_user_id
  where id = v_new_report.id;

  insert into public.report_correction (
    clinic_id, prior_report_id, new_report_id, reason, created_by
  )
  values (
    v_report.clinic_id, v_report.id, v_new_report.id,
    btrim(p_reason), v_context.platform_user_id
  )
  returning id into v_correction_id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.superseded', 'report', v_report.id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'report_number', v_report.report_number,
      'disclosure_class', v_report.disclosure_class,
      'version_number', v_report.version_count,
      'correction_of', true,
      'new_report_number', v_report_number
    )
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.created', 'report', v_new_report.id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'report_number', v_report_number,
      'disclosure_class', v_report.disclosure_class,
      'version_number', 1,
      'corrects_report_id', v_report.id,
      'corrects_report_number', v_report.report_number
    )
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_report.clinic_id, v_context.platform_user_id, 'user',
    'report.corrected', 'report_correction', v_correction_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'prior_report_id', v_report.id,
      'prior_report_number', v_report.report_number,
      'new_report_id', v_new_report.id,
      'new_report_number', v_report_number,
      'reason', btrim(p_reason)
    )
  );

  insert into public.report_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number,
    result_prior_report_id
  )
  values (
    v_report.clinic_id, v_context.platform_user_id, 'correct', p_idempotency_key,
    v_hash, v_new_report.id, v_new_version_id, 1, v_report.id
  );

  return query
    select v_report.id, v_new_report.id, v_new_version_id, v_report_number, true;
end;
$$;

revoke all on function graftvision_private.correct_report(uuid, uuid, uuid, text, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- report_history: full timeline over a correction chain
-- ---------------------------------------------------------------------------

create function graftvision_private.report_history(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_id uuid
)
returns table (
  event_at timestamptz,
  event_type text,
  report_id uuid,
  report_number text,
  version_number integer,
  actor_platform_user_id uuid,
  detail text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_report public.report%rowtype;
begin
  select * into strict v_report
  from public.report
  where id = p_report_id;

  select platform_user_id into strict v_actor
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_report.clinic_id);

  if v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  return query
  with recursive chain(id) as (
    select v_report.id
    union
    select c.new_report_id from public.report_correction c join chain on chain.id = c.prior_report_id
    union
    select c.prior_report_id from public.report_correction c join chain on chain.id = c.new_report_id
  )
  select x.event_at, x.event_type, x.report_id, x.report_number,
         x.version_number, x.actor_platform_user_id, x.detail
  from (
    select r.created_at as event_at, 'report.created'::text as event_type,
           r.id as report_id, r.report_number, null::integer as version_number,
           r.created_by as actor_platform_user_id,
           'Report ' || r.report_number || ' created as ' || r.status as detail
    from public.report r join chain on chain.id = r.id

    union all
    select a.created_at, 'report.approved'::text,
           a.resource_id, r.report_number,
           (a.metadata ->> 'version_number')::integer,
           a.actor_platform_user_id,
           'Approved version ' || (a.metadata ->> 'version_number')
    from public.audit_event a
    join public.report r on r.id = a.resource_id
    join chain on chain.id = a.resource_id
    where a.action = 'report.approved'
      and a.resource_type = 'report'

    union all
    select r.superseded_at, 'report.superseded'::text,
           r.id, r.report_number, r.version_count,
           r.superseded_by_platform_user_id,
           'Superseded: ' || coalesce(r.supersede_reason, '(no reason recorded)')
    from public.report r join chain on chain.id = r.id
    where r.status = 'superseded'

    union all
    select a.created_at, 'report.corrected'::text,
           c.new_report_id, rn.report_number, null::integer,
           a.actor_platform_user_id,
           'Corrected ' || rp.report_number || ' -> ' || rn.report_number ||
             ': ' || (a.metadata ->> 'reason')
    from public.report_correction c
    join chain on chain.id = c.new_report_id
    join public.report rp on rp.id = c.prior_report_id
    join public.report rn on rn.id = c.new_report_id
    join public.audit_event a
      on a.action = 'report.corrected'
     and a.resource_id = c.id

    union all
    select e.created_at, ('report.share_' || e.event_type)::text,
           s.report_id, r.report_number, null::integer,
           s.created_by,
           case e.event_type
             when 'created'
               then 'Share created, expires ' || s.expires_at::text ||
                    ', max downloads ' || s.max_downloads::text
             when 'downloaded'
               then 'Share downloaded (count ' || e.download_count::text || ')'
             when 'revoked'
               then 'Share revoked: ' || coalesce(s.revoke_reason, '(no reason recorded)')
             when 'expired'
               then 'Share expired'
             else 'Share event: ' || e.event_type
           end
    from public.report_share_event e
    join public.report_share s on s.id = e.share_id
    join public.report r on r.id = s.report_id
    join chain on chain.id = s.report_id
  ) as x
  order by x.event_at, x.report_number, x.event_type;
end;
$$;

revoke all on function graftvision_private.report_history(uuid, uuid, uuid)
from public, anon, authenticated;

comment on table public.report_correction is
  'REPORT-005: append-only correction links from a superseded approved report to its new draft.';
