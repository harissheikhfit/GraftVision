-- ============================================================================
-- Task: MEASURE-002 — Measurement review lifecycle
-- Created UTC: 20260929230001
--
-- graftvision:dangerous-sql-reason Controlled review mutations: doctor-only security-definer functions advance preliminary measurements to final_candidate, mark superseded-source candidates stale, and maintain the review idempotency ledger; RLS is forced on the ledger and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=MEASURE-002
-- graftvision:corrective-plan Forward-fix through an additive migration; immutable measurement versions and audit history remain preserved.
-- Ordering: runs after 20260929230000_report_correction.sql; carries the full
-- audit-action validator forward including the report repair actions.
--
-- Depends on MEASURE-001 (measurement foundation), REGION-001 (region
-- versions), APPROVAL-004 (clinical rule registry), APPROVAL-002 (approval
-- lifecycle), CONSULTATION-003 (concurrency), PATIENT-001 (patient foundation).
--
-- Review lifecycle for preliminary measurements:
--   * Doctor-only preliminary -> final_candidate submission
--     (immutable new version, idempotent, audited);
--   * Read-only review list exposing exact source labels, calibration state,
--     and status for every version;
--   * Fail-closed staleness invalidation for candidates whose recorded source
--     region/measurement version was superseded after submission.
--
-- Clinical safety:
--   * Submit never edits or approves clinical content; it only marks the
--     current version as a final candidate. Formal approval stays in the
--     approval domain (APPROVAL-002).
--   * Stale candidates can never be submitted and are surfaced with their
--     reason; the source version is re-verified under lock at submit time.
-- Corrective plan: forward-fix through an additive migration; immutable measurement versions and audit history preserved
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
    'shared_device.lock_stolen'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Review state: final candidates and stale flags live on the version row so
-- the full lifecycle is visible in one immutable-per-version record.
-- ---------------------------------------------------------------------------

alter table public.measurement_version
  add column stale_reason text
    check (stale_reason is null or (stale_reason <> '' and octet_length(convert_to(stale_reason, 'UTF8')) <= 500));

comment on column public.measurement_version.stale_reason is
  'MEASURE-002: why a submitted final candidate is stale; null for live versions.';

-- The review lifecycle adds the final_candidate status to the version state machine.
alter table public.measurement_version
  drop constraint measurement_version_measurement_status_check;
alter table public.measurement_version
  add constraint measurement_version_measurement_status_check
  check (measurement_status in ('draft', 'preliminary', 'final_candidate'));

-- ---------------------------------------------------------------------------
-- Review idempotency ledger (one family per review operation).
-- ---------------------------------------------------------------------------

create table public.measurement_review_idempotency (
  idempotency_key uuid primary key,
  clinic_id uuid not null references public.clinic(id),
  consultation_id uuid not null references public.consultation(id),
  request_family text not null check (request_family in ('submit', 'invalidate')),
  payload_hash text not null,
  result_measurement_id uuid references public.measurement(id),
  result_measurement_version_id uuid references public.measurement_version(id),
  result_revision integer,
  result_invalidated_count integer,
  is_new boolean not null,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id)
);

alter table public.measurement_review_idempotency enable row level security;
alter table public.measurement_review_idempotency force row level security;
revoke all on public.measurement_review_idempotency from public, anon, authenticated;
create trigger measurement_review_idempotency_controlled
  before insert or update or delete on public.measurement_review_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- graftvision:dangerous-sql-reason Controlled review ledger: security-definer functions only, RLS forced, no ordinary access.
-- graftvision:dangerous-sql-approved task=MEASURE-002

-- ----------------------------------------------------------------------------- ---------------------------------------------------------------------------
-- Read-only review list: every version in the consultation with exact source
-- labels, calibration state, and lifecycle status.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.get_measurement_review_list(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid
)
returns table (
  measurement_id uuid,
  version_number integer,
  kind text,
  value_numeric numeric,
  value_min numeric,
  value_max numeric,
  unit_code text,
  unit_label text,
  method_code text,
  method_version text,
  source_kind text,
  source_label text,
  calibration_state text,
  measurement_status text,
  stale_reason text,
  is_current boolean,
  created_at timestamptz,
  revision integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
begin
  select * into strict v_consultation from public.consultation where id = p_consultation_id;
  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  if v_consultation.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p_consultation_id, 'MEASURE-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED';
  end if;

  return query
    select
      v.measurement_id,
      v.version_number,
      v.kind,
      v.value_numeric,
      v.value_min,
      v.value_max,
      v.unit_code,
      u.unit_label,
      v.method_code,
      v.method_version,
      v.source_kind,
      case
        when v.source_kind = 'manual' then 'Manual entry'
        when v.source_region_version_id is not null then
          'Calculated from region ' || rv.region_code || ' v' || v.source_revision::text
        when v.source_measurement_version_id is not null then
          'Calculated from measurement ' || sm.kind || ' v' || v.source_revision::text
        else 'Calculated'
      end,
      v.calibration_state,
      v.measurement_status,
      v.stale_reason,
      v.id = m.current_version_id,
      v.created_at,
      m.revision
    from public.measurement_version v
    join public.measurement m on m.id = v.measurement_id
    join public.measurement_unit u on u.unit_code = v.unit_code
    left join public.scalp_region_version rv on rv.id = v.source_region_version_id
    left join public.measurement_version sm on sm.id = v.source_measurement_version_id
    where v.consultation_id = p_consultation_id
    order by m.created_at asc, v.version_number asc;
end;
$$;

revoke all on function graftvision_private.get_measurement_review_list(uuid, uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Doctor-only submit: preliminary -> final_candidate as an immutable new version.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.submit_measurement_for_review(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_measurement_id uuid,
  p_expected_revision integer,
  p_idempotency_key uuid
)
returns table (measurement_id uuid, measurement_version_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_measurement public.measurement%rowtype;
  v_current public.measurement_version%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.measurement_review_idempotency%rowtype;
  v_revision integer;
  v_version_id uuid;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'MEASUREMENT_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_expected_revision is null or p_expected_revision <= 0 then
    raise exception using errcode = '22023', message = 'MEASUREMENT_REVISION_INVALID';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into v_measurement from public.measurement where id = p_measurement_id;
  if not found then
    raise exception using errcode = '02000', message = 'MEASUREMENT_NOT_FOUND';
  end if;
  if v_measurement.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, v_measurement.consultation_id, 'MEASURE-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED';
  end if;

  -- The hash covers the logical request identity only: the same measurement at
  -- the same revision. Never generated attempt values (the idempotency key itself).
  v_request_hash := encode(
    extensions.digest(
      'submit|' || p_measurement_id::text || '|' || p_expected_revision::text,
      'sha256'
    ),
    'hex'
  );

  -- Idempotent replay is checked before revision/state rejection: a retry of a
  -- successful submit carries the pre-advance revision, which the revision
  -- check below would otherwise reject.
  select * into v_existing
    from public.measurement_review_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.payload_hash <> v_request_hash then
      raise exception using errcode = '40001', message = 'MEASUREMENT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_measurement_id, v_existing.result_measurement_version_id, v_existing.result_revision, false;
    return;
  end if;

  -- Re-lock and re-read under the row lock so the revision bump is atomic.
  select * into v_measurement from public.measurement where id = p_measurement_id for update;
  if v_measurement.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'MEASUREMENT_REVISION_CONFLICT';
  end if;

  select * into strict v_current from public.measurement_version where id = v_measurement.current_version_id;
  if v_current.measurement_status <> 'preliminary' or v_current.stale_reason is not null then
    raise exception using errcode = '22023', message = 'MEASUREMENT_STATUS_INVALID';
  end if;

  -- Re-verify source freshness under the row lock: a source version superseded
  -- after the preliminary measurement was recorded fails closed here.
  if v_current.source_region_version_id is not null then
    declare
      v_region public.scalp_region%rowtype;
    begin
      select * into strict v_region from public.scalp_region
        where id = (select scalp_region_id from public.scalp_region_version where id = v_current.source_region_version_id);
      if v_region.current_version_id <> v_current.source_region_version_id then
        raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_NOT_SUPERSEDED';
      end if;
    end;
  elsif v_current.source_measurement_version_id is not null then
    declare
      v_source public.measurement%rowtype;
    begin
      select * into strict v_source from public.measurement
        where id = (select measurement_id from public.measurement_version where id = v_current.source_measurement_version_id);
      if v_source.current_version_id <> v_current.source_measurement_version_id then
        raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_NOT_SUPERSEDED';
      end if;
    end;
  end if;

  v_revision := v_measurement.revision + 1;
  v_version_id := gen_random_uuid();

  -- Satisfies the controlled-mutation triggers on measurement, measurement_version,
  -- and the review idempotency ledger for the writes below.
  perform set_config('graftvision.consultation_controlled', 'on', true);

  insert into public.measurement_version (
    id, clinic_id, patient_id, consultation_id, measurement_id, version_number,
    kind, value_numeric, value_min, value_max, unit_code, method_code, method_version,
    source_kind, source_region_version_id, source_measurement_version_id, source_revision,
    calibration_state, calibration_record_id, precision_label,
    measurement_status, unavailable_reason, supersedes_version_id, created_by
  )
  select
    v_version_id, v_current.clinic_id, v_current.patient_id, v_current.consultation_id,
    v_measurement.id, v_current.version_number + 1,
    v_current.kind, v_current.value_numeric, v_current.value_min, v_current.value_max,
    v_current.unit_code, v_current.method_code, v_current.method_version,
    v_current.source_kind, v_current.source_region_version_id, v_current.source_measurement_version_id,
    v_current.source_revision,
    v_current.calibration_state, v_current.calibration_record_id, v_current.precision_label,
    'final_candidate', v_current.unavailable_reason, v_current.id, v_actor
  ;

  update public.measurement
    set current_version_id = v_version_id,
        revision = v_revision,
        updated_at = clock_timestamp(),
        updated_by = v_actor
    where id = v_measurement.id;

  begin
    insert into public.measurement_review_idempotency (
      idempotency_key, clinic_id, consultation_id, request_family, payload_hash,
      result_measurement_id, result_measurement_version_id, result_revision, is_new, created_by
    ) values (
      p_idempotency_key, v_measurement.clinic_id, v_measurement.consultation_id,
      'submit', v_request_hash, v_measurement.id, v_version_id, v_revision, true, v_actor
    );
  exception when unique_violation then
    -- A concurrent call with the same key won the race; return its stored result.
    select * into v_existing
      from public.measurement_review_idempotency
      where idempotency_key = p_idempotency_key;
    if v_existing.payload_hash <> v_request_hash then
      raise exception using errcode = '40001', message = 'MEASUREMENT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_measurement_id, v_existing.result_measurement_version_id, v_existing.result_revision, false;
    return;
  end;

  -- graftvision:corrective-plan Forward-fix through an additive migration; immutable measurement versions and audit history remain preserved.
  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_measurement.clinic_id, v_actor, 'doctor', 'measurement.submitted',
    'measurement', v_measurement.id, 'success', p_idempotency_key, 'graftvision-web',
    jsonb_build_object('revision', v_revision, 'previous_status', 'preliminary')
  );

  return query select v_measurement.id, v_version_id, v_revision, true;
end;
$$;

revoke all on function graftvision_private.submit_measurement_for_review(uuid, uuid, uuid, integer, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Staleness invalidation for final candidates whose recorded source version
-- was superseded. The caller names the superseded source version; the
-- function fails closed when that version is still current or foreign.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.invalidate_measurement_candidates(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_source_kind text,
  p_source_version_id uuid,
  p_reason text,
  p_idempotency_key uuid
)
returns table (invalidated_count integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
  v_actor uuid;
  v_request_hash text;
  v_existing public.measurement_review_idempotency%rowtype;
  v_candidate record;
  v_invalidated integer := 0;
begin
  if p_idempotency_key is null then
    raise exception using errcode = '22004', message = 'MEASUREMENT_IDEMPOTENCY_KEY_REQUIRED';
  end if;
  if p_source_kind not in ('region_version', 'measurement_version') then
    raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_KIND_INVALID';
  end if;
  if p_source_version_id is null then
    raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_VERSION_REQUIRED';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception using errcode = '22023', message = 'MEASUREMENT_REASON_REQUIRED';
  end if;

  select * into strict v_context from graftvision_private.require_session_context(p_session_id, p_provider_identity_id);
  v_actor := v_context.actor_id;

  select * into strict v_consultation from public.consultation where id = p_consultation_id;
  if v_consultation.clinic_id <> v_context.clinic_id then
    raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p_consultation_id, 'MEASURE-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED';
  end if;

  -- The hash covers the logical request identity only.
  v_request_hash := encode(
    extensions.digest(
      'invalidate|' || p_consultation_id::text || '|' || p_source_kind || '|' ||
      p_source_version_id::text || '|' || p_reason,
      'sha256'
    ),
    'hex'
  );

  -- Idempotent replay is checked before the fail-closed source gate so a retry
  -- of a successful invalidation returns the stored count.
  select * into v_existing
    from public.measurement_review_idempotency
    where idempotency_key = p_idempotency_key
    for update;
  if found then
    if v_existing.payload_hash <> v_request_hash then
      raise exception using errcode = '40001', message = 'MEASUREMENT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_invalidated_count, false;
    return;
  end if;

  -- Fail closed: the named source version must belong to this clinic and must
  -- already be superseded. A version that is still current (or foreign, or
  -- unknown) can never invalidate live candidates.
  if p_source_kind = 'region_version' then
    declare
      v_rv public.scalp_region_version%rowtype;
      v_region public.scalp_region%rowtype;
    begin
      select * into v_rv from public.scalp_region_version where id = p_source_version_id;
      if not found or v_rv.clinic_id <> v_context.clinic_id then
        raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_NOT_SUPERSEDED';
      end if;
      select * into strict v_region from public.scalp_region where id = v_rv.scalp_region_id;
      if v_region.current_version_id = v_rv.id then
        raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_NOT_SUPERSEDED';
      end if;
    end;
  else
    declare
      v_smv public.measurement_version%rowtype;
      v_sm public.measurement%rowtype;
    begin
      select * into v_smv from public.measurement_version where id = p_source_version_id;
      if not found or v_smv.clinic_id <> v_context.clinic_id then
        raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_NOT_SUPERSEDED';
      end if;
      select * into strict v_sm from public.measurement where id = v_smv.measurement_id;
      if v_sm.current_version_id = v_smv.id then
        raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_NOT_SUPERSEDED';
      end if;
    end;
  end if;

  -- Only current final candidates recorded against the superseded source
  -- version. Historical versions are never rewritten; the stale flag marks the
  -- candidate row that clinicians must no longer rely on.
  for v_candidate in
    select v.id as version_id, m.id as measurement_id
      from public.measurement_version v
      join public.measurement m on m.id = v.measurement_id
     where v.consultation_id = p_consultation_id
       and v.id = m.current_version_id
       and v.measurement_status = 'final_candidate'
       and v.stale_reason is null
       and (
         (p_source_kind = 'region_version' and v.source_region_version_id = p_source_version_id)
         or
         (p_source_kind = 'measurement_version' and v.source_measurement_version_id = p_source_version_id)
       )
     for update of v
  loop
    -- graftvision:dangerous-sql-reason Staleness marks only current final candidates whose recorded source version was verified superseded above; the stale reason is the caller-supplied clinical note.
    -- graftvision:dangerous-sql-approved task=MEASURE-002
    -- graftvision:corrective-plan Forward-fix through an additive migration; immutable measurement versions and audit history remain preserved.
    update public.measurement_version
       set stale_reason = p_reason
     where id = v_candidate.version_id;

    v_invalidated := v_invalidated + 1;

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    ) values (
      'clinic', v_context.clinic_id, v_actor, 'doctor', 'measurement.candidates_invalidated',
      'measurement', v_candidate.measurement_id, 'success', p_idempotency_key, 'graftvision-web',
      jsonb_build_object(
        'source_kind', p_source_kind,
        'source_version_id', p_source_version_id,
        'reason', p_reason
      )
    );
  end loop;

  begin
    insert into public.measurement_review_idempotency (
      idempotency_key, clinic_id, consultation_id, request_family, payload_hash,
      result_invalidated_count, is_new, created_by
    ) values (
      p_idempotency_key, v_context.clinic_id, p_consultation_id,
      'invalidate', v_request_hash, v_invalidated, true, v_actor
    );
  exception when unique_violation then
    -- A concurrent call with the same key won the race; return its stored result.
    select * into v_existing
      from public.measurement_review_idempotency
      where idempotency_key = p_idempotency_key;
    if v_existing.payload_hash <> v_request_hash then
      raise exception using errcode = '40001', message = 'MEASUREMENT_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_invalidated_count, false;
    return;
  end;

  return query select v_invalidated, true;
end;
$$;

revoke all on function graftvision_private.invalidate_measurement_candidates(uuid, uuid, uuid, text, uuid, text, uuid)
  from public, anon, authenticated;
