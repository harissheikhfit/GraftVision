-- HAIRLINE-001: versioned manual hairline design domain.
--
-- Manual-only: every design version records design_method = 'manual_draw'.
-- No AI hairline exists here and none is permitted (AI-PLAN-003 is separate
-- and untouched). Every version carries the illustrative label so a design
-- can never be mistaken for a prediction of outcome, and every geometry
-- revision is immutable with doctor-attributed authorship.
--
-- Undo is a first-class, audited operation: undoing creates a new version
-- that restores the geometry of the previous version; nothing is rewritten.
--
-- Task: HAIRLINE-001
-- graftvision:dangerous-sql-approved task=HAIRLINE-001
-- graftvision:dangerous-sql-reason Controlled manual hairline design saves and
--   audited undo with revision checks, idempotency, verified Doctor authority,
--   tenant-scoped sources, and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Hairline design versions are immutable; undo appends a restoring version.

create table public.hairline_design (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  design_label text not null check (design_label <> ''),
  current_version_id uuid,
  revision integer not null default 0 check (revision >= 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id)
);

create table public.hairline_design_version (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  hairline_design_id uuid not null,
  version_number integer not null check (version_number > 0),
  existing_line_points jsonb not null,
  proposed_line_points jsonb not null,
  landmarks jsonb not null,
  design_options jsonb not null,
  coordinate_frame text not null default 'hairline.design-frame-v1' check (coordinate_frame <> ''),
  design_method text not null default 'manual_draw' check (design_method = 'manual_draw'),
  source_region_version_id uuid,
  source_measurement_version_id uuid,
  illustrative_label text not null default 'Illustrative design aid — not a prediction of outcome.'
    check (illustrative_label = 'Illustrative design aid — not a prediction of outcome.'),
  supersedes_version_id uuid,
  is_undo boolean not null default false,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  unique (hairline_design_id, version_number),
  foreign key (clinic_id, hairline_design_id) references public.hairline_design(clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  foreign key (clinic_id, source_region_version_id) references public.scalp_region_version(clinic_id, id),
  foreign key (clinic_id, source_measurement_version_id) references public.measurement_version(clinic_id, id),
  foreign key (clinic_id, supersedes_version_id) references public.hairline_design_version(clinic_id, id)
);

create table public.hairline_design_idempotency (
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in ('save', 'undo')),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_resource_id uuid not null,
  result_version_id uuid not null,
  result_revision integer not null check (result_revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

create index hairline_design_context_idx
  on public.hairline_design(clinic_id, patient_id, consultation_id);
create index hairline_design_version_context_idx
  on public.hairline_design_version(clinic_id, consultation_id, hairline_design_id, version_number desc);

alter table public.hairline_design enable row level security;
alter table public.hairline_design force row level security;
alter table public.hairline_design_version enable row level security;
alter table public.hairline_design_version force row level security;
alter table public.hairline_design_idempotency enable row level security;
alter table public.hairline_design_idempotency force row level security;
revoke all on public.hairline_design, public.hairline_design_version, public.hairline_design_idempotency
  from public, anon, authenticated;

create trigger hairline_design_controlled
  before insert or update or delete on public.hairline_design
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger hairline_design_version_controlled
  before insert or update or delete on public.hairline_design_version
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger hairline_design_idempotency_controlled
  before insert or update or delete on public.hairline_design_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'audit.correct', 'audit.create', 'authority.cross_scope_denied', 'authority.scope_change',
    'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_view', 'clinic.create', 'clinic.inactivate', 'clinic.onboarding_attest',
    'clinic.onboarding_blocked', 'clinic.onboarding_ready', 'clinic.onboarding_reopened',
    'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.settings_conflict',
    'clinic.settings_update', 'clinic.settings_view', 'clinic.suspend', 'consultation.concurrency_conflict',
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
    'approval.superseded',
    'hairline.version_created', 'hairline.version_undone'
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
    'hairline_design', 'hairline_design_version'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- Verified same-clinic Doctor authority for the manual hairline domain.
create function graftvision_private.assert_hairline_doctor_authority(
  p_session_id uuid,
  p_clinic_id uuid
)
returns table (platform_user_id uuid, clinic_membership_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := graftvision_private.current_platform_user_id();
begin
  if v_actor_id is null then
    raise exception using errcode = '42501', message = 'HAIRLINE_NOT_DOCTOR_AUTHORIZED';
  end if;

  return query
  select u.id, m.id
  from public.application_session s
  join public.platform_user u on u.id = s.platform_user_id
  join public.clinic c on c.id = s.clinic_id
  join public.clinic_membership m
    on m.platform_user_id = u.id
    and m.clinic_id = s.clinic_id
  join public.clinic_membership_role cmr
    on cmr.clinic_membership_id = m.id
    and cmr.role_code = 'DOCTOR'
  join public.doctor_verification dv
    on dv.clinic_id = m.clinic_id
    and dv.platform_user_id = m.platform_user_id
  where s.id = p_session_id
    and s.platform_user_id = v_actor_id
    and s.authority_scope = 'clinic'
    and s.clinic_id = p_clinic_id
    and u.status = 'active'
    and c.status = 'active'
    and m.membership_status = 'active'
    and dv.status = 'verified'
    and dv.expires_at > clock_timestamp();

  if not found then
    raise exception using errcode = '42501', message = 'HAIRLINE_NOT_DOCTOR_AUTHORIZED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_hairline_doctor_authority(uuid, uuid)
from public, anon, authenticated;

-- Validation helpers for control-point geometry and closed vocabularies.
create function graftvision_private.hairline_points_valid(p_points jsonb, p_required boolean)
returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  v_point jsonb;
  v_x numeric;
  v_y numeric;
begin
  if p_points is null or jsonb_typeof(p_points) <> 'array' then
    return false;
  end if;
  if p_required and jsonb_array_length(p_points) = 0 then
    return false;
  end if;
  for v_point in select jsonb_array_elements(p_points) loop
    if jsonb_typeof(v_point) <> 'object' then
      return false;
    end if;
    begin
      v_x := (v_point ->> 'x')::numeric;
      v_y := (v_point ->> 'y')::numeric;
    exception when others then
      return false;
    end;
    if v_x is null or v_y is null or v_x < 0 or v_x > 1 or v_y < 0 or v_y > 1 then
      return false;
    end if;
  end loop;
  return true;
end;
$$;

create function graftvision_private.hairline_landmarks_valid(p_landmarks jsonb)
returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  v_code text;
begin
  if p_landmarks is null or jsonb_typeof(p_landmarks) <> 'array' or jsonb_array_length(p_landmarks) = 0 then
    return false;
  end if;
  for v_code in select jsonb_array_elements_text(p_landmarks) loop
    if v_code not in (
      'glabella', 'mid_frontal', 'left_frontal', 'right_frontal',
      'left_temporal_peak', 'right_temporal_peak', 'left_temple', 'right_temple'
    ) then
      return false;
    end if;
  end loop;
  return true;
end;
$$;

create function graftvision_private.hairline_options_valid(p_options jsonb)
returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  v_key text;
  v_profile text;
  v_closure text;
begin
  if p_options is null or jsonb_typeof(p_options) <> 'object' then
    return false;
  end if;
  for v_key in select jsonb_object_keys(p_options) loop
    if v_key not in ('forehead_profile', 'temple_closure', 'design_note') then
      return false;
    end if;
  end loop;
  v_profile := p_options ->> 'forehead_profile';
  if v_profile is not null and v_profile not in ('rounded', 'straight', 'm_shape') then
    return false;
  end if;
  v_closure := p_options ->> 'temple_closure';
  if v_closure is not null and v_closure not in ('conservative', 'moderate', 'full') then
    return false;
  end if;
  if p_options ? 'design_note' and (p_options ->> 'design_note' = '' or length(p_options ->> 'design_note') > 500) then
    return false;
  end if;
  return true;
end;
$$;

revoke all on function graftvision_private.hairline_points_valid(jsonb, boolean),
  graftvision_private.hairline_landmarks_valid(jsonb),
  graftvision_private.hairline_options_valid(jsonb)
from public, anon, authenticated;

create function graftvision_private.save_hairline_design(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_design_id uuid,
  p_design_label text,
  p_existing_line_points jsonb,
  p_proposed_line_points jsonb,
  p_landmarks jsonb,
  p_design_options jsonb,
  p_source_region_version_id uuid,
  p_source_measurement_version_id uuid,
  p_expected_revision integer,
  p_idempotency_key uuid
) returns table (design_id uuid, version_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
  v_design public.hairline_design%rowtype;
  v_version_id uuid;
  v_revision integer;
  v_existing public.hairline_design_idempotency%rowtype;
  v_hash text;
  v_source_clinic uuid;
begin
  select * into strict v_consultation
  from public.consultation
  where id = p_consultation_id;

  select platform_user_id into strict v_context
  from graftvision_private.assert_hairline_doctor_authority(p_session_id, v_consultation.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'HAIRLINE_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_design_label is null or p_design_label = '' or length(p_design_label) > 120 then
    raise exception using errcode = '22023', message = 'HAIRLINE_LABEL_INVALID';
  end if;
  if not graftvision_private.hairline_points_valid(p_existing_line_points, false) then
    raise exception using errcode = '22023', message = 'HAIRLINE_EXISTING_LINE_INVALID';
  end if;
  if not graftvision_private.hairline_points_valid(p_proposed_line_points, true) then
    raise exception using errcode = '22023', message = 'HAIRLINE_PROPOSED_LINE_INVALID';
  end if;
  if not graftvision_private.hairline_landmarks_valid(p_landmarks) then
    raise exception using errcode = '22023', message = 'HAIRLINE_LANDMARKS_INVALID';
  end if;
  if not graftvision_private.hairline_options_valid(p_design_options) then
    raise exception using errcode = '22023', message = 'HAIRLINE_OPTIONS_INVALID';
  end if;
  if p_source_region_version_id is not null then
    select clinic_id into v_source_clinic from public.scalp_region_version where id = p_source_region_version_id;
    if not found or v_source_clinic <> v_consultation.clinic_id then
      raise exception using errcode = '42501', message = 'HAIRLINE_SOURCE_INVALID';
    end if;
  end if;
  if p_source_measurement_version_id is not null then
    select clinic_id into v_source_clinic from public.measurement_version where id = p_source_measurement_version_id;
    if not found or v_source_clinic <> v_consultation.clinic_id then
      raise exception using errcode = '42501', message = 'HAIRLINE_SOURCE_INVALID';
    end if;
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    coalesce(p_design_id::text, 'new'), p_consultation_id::text, p_design_label,
    p_existing_line_points::text, p_proposed_line_points::text,
    p_landmarks::text, p_design_options::text,
    coalesce(p_source_region_version_id::text, ''), coalesce(p_source_measurement_version_id::text, ''),
    p_expected_revision::text), 'sha256'), 'hex');

  select * into v_existing
  from public.hairline_design_idempotency
  where clinic_id = v_consultation.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'save'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'HAIRLINE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_version_id, v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);
  if p_design_id is null then
    if p_expected_revision <> 0 then
      raise exception using errcode = '40001', message = 'HAIRLINE_REVISION_CONFLICT';
    end if;
    insert into public.hairline_design (clinic_id, patient_id, consultation_id, design_label, created_by, updated_by)
    values (v_consultation.clinic_id, v_consultation.patient_id, p_consultation_id, p_design_label, v_context.platform_user_id, v_context.platform_user_id)
    returning * into v_design;
    v_revision := 1;
  else
    select * into strict v_design
    from public.hairline_design
    where id = p_design_id
    for update;
    if v_design.clinic_id <> v_consultation.clinic_id or v_design.consultation_id <> p_consultation_id then
      raise exception using errcode = '42501', message = 'HAIRLINE_ACCESS_DENIED';
    end if;
    if v_design.revision <> p_expected_revision then
      raise exception using errcode = '40001', message = 'HAIRLINE_REVISION_CONFLICT';
    end if;
    v_revision := v_design.revision + 1;
  end if;

  insert into public.hairline_design_version (
    clinic_id, patient_id, consultation_id, hairline_design_id, version_number,
    existing_line_points, proposed_line_points, landmarks, design_options,
    source_region_version_id, source_measurement_version_id,
    supersedes_version_id, created_by
  )
  values (
    v_consultation.clinic_id, v_consultation.patient_id, p_consultation_id, v_design.id, v_revision,
    p_existing_line_points, p_proposed_line_points, p_landmarks, p_design_options,
    p_source_region_version_id, p_source_measurement_version_id,
    v_design.current_version_id, v_context.platform_user_id
  )
  returning id into v_version_id;

  update public.hairline_design
  set current_version_id = v_version_id, revision = v_revision,
      updated_at = clock_timestamp(), updated_by = v_context.platform_user_id
  where id = v_design.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_consultation.clinic_id, v_context.platform_user_id, 'user',
    'hairline.version_created', 'hairline_design', v_design.id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'version_number', v_revision,
      'design_method', 'manual_draw',
      'landmark_count', jsonb_array_length(p_landmarks),
      'proposed_point_count', jsonb_array_length(p_proposed_line_points)
    )
  );

  insert into public.hairline_design_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_version_id, result_revision
  )
  values (
    v_consultation.clinic_id, v_context.platform_user_id, 'save', p_idempotency_key,
    v_hash, v_design.id, v_version_id, v_revision
  );

  return query select v_design.id, v_version_id, v_revision, true;
end;
$$;

revoke all on function graftvision_private.save_hairline_design(uuid, uuid, uuid, uuid, text, jsonb, jsonb, jsonb, jsonb, uuid, uuid, integer, uuid)
from public, anon, authenticated;

-- Undo appends a new version restoring the previous version's geometry.
-- The current version is never edited or deleted.
create function graftvision_private.undo_hairline_design(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_design_id uuid,
  p_idempotency_key uuid
) returns table (design_id uuid, version_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_design public.hairline_design%rowtype;
  v_current public.hairline_design_version%rowtype;
  v_previous public.hairline_design_version%rowtype;
  v_version_id uuid;
  v_revision integer;
  v_existing public.hairline_design_idempotency%rowtype;
  v_hash text;
begin
  select * into strict v_design
  from public.hairline_design
  where id = p_design_id
  for update;

  select platform_user_id into strict v_context
  from graftvision_private.assert_hairline_doctor_authority(p_session_id, v_design.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'HAIRLINE_NOT_DOCTOR_AUTHORIZED';
  end if;

  if v_design.revision < 2 or v_design.current_version_id is null then
    raise exception using errcode = '22023', message = 'HAIRLINE_NOTHING_TO_UNDO';
  end if;

  select * into strict v_current
  from public.hairline_design_version
  where id = v_design.current_version_id;

  select * into strict v_previous
  from public.hairline_design_version
  where hairline_design_id = p_design_id
    and version_number = v_current.version_number - 1;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_design_id::text, 'undo', v_design.revision::text, v_previous.id::text), 'sha256'), 'hex');

  select * into v_existing
  from public.hairline_design_idempotency
  where clinic_id = v_design.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'undo'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'HAIRLINE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_version_id, v_existing.result_revision, false;
    return;
  end if;

  v_revision := v_design.revision + 1;

  perform set_config('graftvision.consultation_controlled', 'on', true);
  insert into public.hairline_design_version (
    clinic_id, patient_id, consultation_id, hairline_design_id, version_number,
    existing_line_points, proposed_line_points, landmarks, design_options,
    coordinate_frame, design_method,
    source_region_version_id, source_measurement_version_id,
    illustrative_label, supersedes_version_id, is_undo, created_by
  )
  values (
    v_current.clinic_id, v_current.patient_id, v_current.consultation_id,
    p_design_id, v_revision,
    v_previous.existing_line_points, v_previous.proposed_line_points,
    v_previous.landmarks, v_previous.design_options,
    v_previous.coordinate_frame, v_previous.design_method,
    v_previous.source_region_version_id, v_previous.source_measurement_version_id,
    v_previous.illustrative_label, v_current.id, true, v_context.platform_user_id
  )
  returning id into v_version_id;

  update public.hairline_design
  set current_version_id = v_version_id, revision = v_revision,
      updated_at = clock_timestamp(), updated_by = v_context.platform_user_id
  where id = p_design_id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_design.clinic_id, v_context.platform_user_id, 'user',
    'hairline.version_undone', 'hairline_design', p_design_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'version_number', v_revision,
      'restored_version_number', v_previous.version_number,
      'undone_version_number', v_current.version_number
    )
  );

  insert into public.hairline_design_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_version_id, result_revision
  )
  values (
    v_design.clinic_id, v_context.platform_user_id, 'undo', p_idempotency_key,
    v_hash, p_design_id, v_version_id, v_revision
  );

  return query select p_design_id, v_version_id, v_revision, true;
end;
$$;

revoke all on function graftvision_private.undo_hairline_design(uuid, uuid, uuid, uuid)
from public, anon, authenticated;
