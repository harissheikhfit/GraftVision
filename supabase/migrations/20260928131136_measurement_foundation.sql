-- MEASURE-001: versioned, clinic-owned measurement domain.
-- Measurements reference scalp-region versions opaquely by UUID only. The region
-- taxonomy is provisional and subject to clinical review; it is never copied,
-- constrained, or branched on here. Unit codes are data-driven (reference table)
-- so the pending clinical review of methods and units is a data migration, not a
-- schema rewrite. Stages stop at draft/preliminary; final/approved transitions
-- belong to MEASURE-002 and the approval domain.
-- Task: MEASURE-001

create table public.measurement_unit (
  unit_code text primary key check (unit_code <> ''),
  requires_verified_calibration boolean not null,
  label text not null check (label <> ''),
  created_at timestamptz not null default clock_timestamp()
);

insert into public.measurement_unit (unit_code, requires_verified_calibration, label) values
  ('cm2', true, 'Square centimetres (requires verified calibration)'),
  ('mm2', true, 'Square millimetres (requires verified calibration)'),
  ('relative_unit', false, 'Relative unit (uncalibrated comparison only)'),
  ('graft_count', false, 'Graft count (unitless estimate)');

create table public.measurement (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  scalp_region_id uuid,
  current_version_id uuid,
  revision integer not null default 0 check (revision >= 0),
  lifecycle_state text not null default 'active' check (lifecycle_state in ('active', 'superseded', 'archived')),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  foreign key (clinic_id, scalp_region_id) references public.scalp_region(clinic_id, id)
);

create table public.measurement_version (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  measurement_id uuid not null,
  version_number integer not null check (version_number > 0),
  kind text not null check (kind <> ''),
  value_numeric numeric,
  value_min numeric,
  value_max numeric,
  unit_code text not null references public.measurement_unit(unit_code),
  method_code text not null check (method_code <> ''),
  method_version text,
  source_kind text not null check (source_kind in ('manual', 'calculated')),
  source_region_version_id uuid,
  source_measurement_version_id uuid,
  source_revision integer check (source_revision is null or source_revision > 0),
  calibration_state text not null check (calibration_state in ('verified', 'unverified', 'not_applicable')),
  calibration_record_id uuid,
  precision_label text,
  measurement_status text not null check (measurement_status in ('draft', 'preliminary')),
  unavailable_reason text,
  supersedes_version_id uuid,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  unique (measurement_id, version_number),
  foreign key (clinic_id, measurement_id) references public.measurement(clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  foreign key (clinic_id, source_region_version_id) references public.scalp_region_version(clinic_id, id),
  foreign key (clinic_id, source_measurement_version_id) references public.measurement_version(clinic_id, id),
  foreign key (clinic_id, supersedes_version_id) references public.measurement_version(clinic_id, id),
  check ((value_numeric is null and unavailable_reason is not null and unavailable_reason <> '') or (value_numeric is not null)),
  check (value_numeric is null or value_numeric >= 0),
  check (value_min is null or value_min >= 0),
  check (value_max is null or value_max >= 0),
  check (value_min is null or value_max is null or value_min <= value_max),
  check (value_numeric is null or value_min is null or value_numeric >= value_min),
  check (value_numeric is null or value_max is null or value_numeric <= value_max)
);

create table public.measurement_idempotency (
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family = 'save'),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_resource_id uuid not null,
  result_version_id uuid not null,
  result_revision integer not null check (result_revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

create index measurement_context_idx on public.measurement(clinic_id, patient_id, consultation_id);
create index measurement_version_context_idx on public.measurement_version(clinic_id, consultation_id, measurement_id, version_number desc);

alter table public.measurement enable row level security;
alter table public.measurement force row level security;
alter table public.measurement_version enable row level security;
alter table public.measurement_version force row level security;
alter table public.measurement_idempotency enable row level security;
alter table public.measurement_idempotency force row level security;
alter table public.measurement_unit enable row level security;
alter table public.measurement_unit force row level security;
revoke all on public.measurement, public.measurement_version, public.measurement_idempotency, public.measurement_unit from public, anon, authenticated;

create trigger measurement_controlled before insert or update or delete on public.measurement for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger measurement_version_controlled before insert or update or delete on public.measurement_version for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger measurement_idempotency_controlled before insert or update or delete on public.measurement_idempotency for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'audit.correct', 'audit.create', 'authority.cross_scope_denied', 'authority.scope_change',
    'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_view', 'clinic.create', 'clinic.inactivate', 'clinic.onboarding_attest',
    'clinic.onboarding_blocked', 'clinic.onboarding_ready', 'clinic.onboarding_reopened',
    'clinic.read', 'clinic.reactivate', 'clinic.settings_conflict', 'clinic.settings_update',
    'clinic.settings_view', 'clinic.suspend', 'consultation.concurrency_conflict',
    'consultation.create', 'consultation.doctor_assign', 'consultation.doctor_reassign',
    'consultation.status_change', 'consultation.complete', 'consultation.reopen',
    'clinical_history.version_create', 'clinical_history.material_amend',
    'clinical_history.submit_review', 'clinical_history.doctor_review',
    'clinical_history.amendment_request', 'clinical_history.supersede', 'clinical_history.retract',
    'doctor_private_note.create', 'doctor_private_note.amend', 'doctor_private_note.retract',
    'doctor_private_note.sensitive_read', 'doctor.verification.expired',
    'doctor.verification.pending', 'doctor.verification.rejected', 'doctor.verification.revoked',
    'doctor.verification.verified', 'invitation.accept', 'invitation.create', 'invitation.resend',
    'invitation.revoke', 'membership.create', 'membership.deactivate', 'membership.read',
    'membership.reactivate', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change', 'platform.admin',
    'role.assign', 'role.remove', 'session.create', 'session.deny_inactive_user', 'session.end',
    'session.expire_absolute', 'session.expire_idle', 'session.lock', 'session.logout_after_lock',
    'session.reauthentication_failed', 'session.revoke_authorization_change',
    'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.unlock', 'storage_key.validate', 'system.migration',
    'user.deactivate', 'user.reactivate', 'preliminary_assessment.version_create',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.supersede',
    'preliminary_assessment.retract', 'planning.finalized', 'planning.invalidated',
    'scan_session.create', 'scan_session.complete', 'scan_session.expire', 'scan_session.pair',
    'scan_session.revoke', 'scan_session.transition', 'scan_capture.upload_completed',
    'scan_capture.asset_superseded', 'scan_capture.preview_accessed', 'scan_quality.validation_saved',
    'scan_quality.retake_requested', 'scan_quality.override_recorded',
    'scan_quality.analyzer_handoff_created', 'reconstruction.manifest_created',
    'reconstruction.job_created', 'reconstruction.job_claimed', 'reconstruction.job_progressed',
    'reconstruction.job_retried', 'reconstruction.job_succeeded', 'reconstruction.job_failed',
    'reconstruction.job_cancelled', 'reconstruction.input_accessed',
    'reconstruction.asset_normalized', 'reconstruction.prepared_manifest_created',
    'reconstruction.preparation_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.execution_failed',
    'reconstruction.artifact_recorded', 'reconstruction.output_manifest_created',
    'region.version_created', 'ai_map.proposal_created', 'ai_map.proposal_completed',
    'ai_map.proposal_failed', 'ai_map.proposal_imported', 'ai_map.annotation_accepted',
    'ai_map.annotation_rejected',
    'approval.submitted', 'approval.approved', 'approval.rejected', 'approval.amended',
    'approval.superseded', 'measurement.version_created'
  );
$$;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'audit_event', 'application_session', 'clinic', 'clinic_invitation',
    'clinic_membership', 'clinic_membership_role', 'consultation',
    'consultation_assignment', 'clinical_history', 'doctor_private_note',
    'doctor_verification', 'patient', 'patient_privacy_acknowledgement',
    'platform_user', 'platform_user_role', 'storage_object_key', 'system',
    'preliminary_assessment', 'consultation_lifecycle_event', 'scan_session',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_analyzer_handoff',
    'reconstruction_input_manifest', 'reconstruction_job', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'reconstruction_artifact', 'reconstruction_output_manifest',
    'ai_map_proposal_package', 'model_annotation_package', 'approval_request',
    'measurement', 'measurement_version'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;

create or replace function graftvision_private.save_measurement(
  p_session_id uuid, p_provider_identity_id uuid, p_consultation_id uuid, p_measurement_id uuid,
  p_scalp_region_id uuid, p_kind text, p_value_numeric numeric, p_value_min numeric, p_value_max numeric,
  p_unit_code text, p_method_code text, p_method_version text, p_source_kind text,
  p_source_region_version_id uuid, p_source_measurement_version_id uuid, p_source_revision integer,
  p_calibration_state text, p_calibration_record_id uuid, p_precision_label text,
  p_measurement_status text, p_unavailable_reason text, p_expected_revision integer, p_idempotency_key uuid
) returns table (measurement_id uuid, measurement_version_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
  v_measurement public.measurement%rowtype;
  v_existing public.measurement_idempotency%rowtype;
  v_version_id uuid;
  v_hash text;
  v_revision integer;
  v_needs_calibration boolean;
  v_source_clinic uuid;
begin
  select * into strict v_context from graftvision_private.require_active_application_session(p_session_id, p_provider_identity_id);
  select * into strict v_consultation from public.consultation where id = p_consultation_id and clinic_id = v_context.clinic_id;
  if not graftvision_private.is_assigned_verified_doctor(p_session_id, p_provider_identity_id, p_consultation_id, 'MEASURE-PERM-001') then
    raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED';
  end if;
  if p_idempotency_key is null then raise exception using errcode = '22023', message = 'MEASUREMENT_IDEMPOTENCY_REQUIRED'; end if;
  if p_source_kind not in ('manual', 'calculated')
    or p_measurement_status not in ('draft', 'preliminary')
    or p_calibration_state not in ('verified', 'unverified', 'not_applicable')
    or p_kind is null or p_kind = ''
    or p_method_code is null or p_method_code = '' then
    raise exception using errcode = '22023', message = 'MEASUREMENT_INVALID';
  end if;
  select requires_verified_calibration into v_needs_calibration from public.measurement_unit where unit_code = p_unit_code;
  if not found then raise exception using errcode = '22023', message = 'MEASUREMENT_UNIT_UNKNOWN'; end if;
  if v_needs_calibration and p_calibration_state <> 'verified' then
    raise exception using errcode = '22023', message = 'MEASUREMENT_CALIBRATION_REQUIRED';
  end if;
  if p_value_numeric is null and (p_unavailable_reason is null or p_unavailable_reason = '') then
    raise exception using errcode = '22023', message = 'MEASUREMENT_VALUE_REQUIRED';
  end if;
  if p_value_numeric is not null and p_value_numeric < 0 then
    raise exception using errcode = '22023', message = 'MEASUREMENT_INVALID';
  end if;
  if p_value_min is not null and p_value_max is not null and p_value_min > p_value_max then
    raise exception using errcode = '22023', message = 'MEASUREMENT_INVALID';
  end if;
  if p_value_numeric is not null
    and ((p_value_min is not null and p_value_numeric < p_value_min)
      or (p_value_max is not null and p_value_numeric > p_value_max)) then
    raise exception using errcode = '22023', message = 'MEASUREMENT_INVALID';
  end if;
  if p_source_kind = 'calculated'
    and p_source_region_version_id is null
    and p_source_measurement_version_id is null then
    raise exception using errcode = '22023', message = 'MEASUREMENT_SOURCE_REQUIRED';
  end if;
  if p_source_region_version_id is not null then
    select clinic_id into v_source_clinic from public.scalp_region_version where id = p_source_region_version_id;
    if not found or v_source_clinic <> v_context.clinic_id then
      raise exception using errcode = '42501', message = 'MEASUREMENT_SOURCE_INVALID';
    end if;
  end if;
  if p_source_measurement_version_id is not null then
    select clinic_id into v_source_clinic from public.measurement_version where id = p_source_measurement_version_id;
    if not found or v_source_clinic <> v_context.clinic_id then
      raise exception using errcode = '42501', message = 'MEASUREMENT_SOURCE_INVALID';
    end if;
  end if;
  if p_scalp_region_id is not null then
    perform 1 from public.scalp_region
    where id = p_scalp_region_id and clinic_id = v_context.clinic_id and consultation_id = p_consultation_id;
    if not found then raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED'; end if;
  end if;
  v_hash := encode(extensions.digest(concat_ws(':',
    coalesce(p_measurement_id::text, 'new'), p_consultation_id::text, coalesce(p_scalp_region_id::text, ''),
    p_kind, coalesce(p_value_numeric::text, 'null'), coalesce(p_value_min::text, ''), coalesce(p_value_max::text, ''),
    p_unit_code, p_method_code, coalesce(p_method_version, ''), p_source_kind,
    coalesce(p_source_region_version_id::text, ''), coalesce(p_source_measurement_version_id::text, ''),
    coalesce(p_source_revision::text, ''), p_calibration_state, coalesce(p_calibration_record_id::text, ''),
    coalesce(p_precision_label, ''), p_measurement_status, coalesce(p_unavailable_reason, ''),
    p_expected_revision::text), 'sha256'), 'hex');
  select * into v_existing from public.measurement_idempotency where clinic_id = v_context.clinic_id and actor_platform_user_id = v_context.actor_id and request_family = 'save' and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then raise exception using errcode = '40001', message = 'MEASUREMENT_IDEMPOTENCY_MISMATCH'; end if;
    return query select v_existing.result_resource_id, v_existing.result_version_id, v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);
  if p_measurement_id is null then
    if p_expected_revision <> 0 then raise exception using errcode = '40001', message = 'MEASUREMENT_REVISION_CONFLICT'; end if;
    insert into public.measurement (clinic_id, patient_id, consultation_id, scalp_region_id, created_by, updated_by)
    values (v_context.clinic_id, v_consultation.patient_id, p_consultation_id, p_scalp_region_id, v_context.actor_id, v_context.actor_id)
    returning * into v_measurement;
    v_revision := 1;
  else
    select * into strict v_measurement from public.measurement where id = p_measurement_id for update;
    if v_measurement.clinic_id <> v_context.clinic_id or v_measurement.consultation_id <> p_consultation_id then raise exception using errcode = '42501', message = 'MEASUREMENT_ACCESS_DENIED'; end if;
    if v_measurement.revision <> p_expected_revision then raise exception using errcode = '40001', message = 'MEASUREMENT_REVISION_CONFLICT'; end if;
    v_revision := v_measurement.revision + 1;
  end if;

  insert into public.measurement_version (clinic_id, patient_id, consultation_id, measurement_id, version_number, kind, value_numeric, value_min, value_max, unit_code, method_code, method_version, source_kind, source_region_version_id, source_measurement_version_id, source_revision, calibration_state, calibration_record_id, precision_label, measurement_status, unavailable_reason, supersedes_version_id, created_by)
  values (v_context.clinic_id, v_measurement.patient_id, p_consultation_id, v_measurement.id, v_revision, p_kind, p_value_numeric, p_value_min, p_value_max, p_unit_code, p_method_code, p_method_version, p_source_kind, p_source_region_version_id, p_source_measurement_version_id, p_source_revision, p_calibration_state, p_calibration_record_id, p_precision_label, p_measurement_status, nullif(p_unavailable_reason, ''), v_measurement.current_version_id, v_context.actor_id)
  returning id into v_version_id;
-- graftvision:dangerous-sql-approved task=MEASURE-001
-- graftvision:dangerous-sql-reason Controlled row lock and exact revision update prevent silent last-write-wins for clinical measurement lineage.
-- graftvision:corrective-plan Forward-fix through an additive migration; immutable measurement versions and audit history remain preserved.
  update public.measurement set current_version_id = v_version_id, revision = v_revision, updated_at = clock_timestamp(), updated_by = v_context.actor_id where id = v_measurement.id;
  insert into public.audit_event (audit_scope, clinic_id, actor_platform_user_id, actor_type, action, resource_type, resource_id, outcome, request_id, source_application, metadata)
  values ('clinic', v_context.clinic_id, v_context.actor_id, 'user', 'measurement.version_created', 'measurement', v_measurement.id, 'success', p_idempotency_key, 'web', jsonb_build_object('kind', p_kind, 'unit_code', p_unit_code, 'measurement_status', p_measurement_status, 'source_kind', p_source_kind));
  insert into public.measurement_idempotency (clinic_id, actor_platform_user_id, request_family, idempotency_key, payload_hash, result_resource_id, result_version_id, result_revision)
  values (v_context.clinic_id, v_context.actor_id, 'save', p_idempotency_key, v_hash, v_measurement.id, v_version_id, v_revision);
  return query select v_measurement.id, v_version_id, v_revision, true;
end;
$$;

revoke all on function graftvision_private.save_measurement(uuid, uuid, uuid, uuid, uuid, text, numeric, numeric, numeric, text, text, text, text, uuid, uuid, integer, text, uuid, text, text, text, integer, uuid) from public, anon, authenticated;
