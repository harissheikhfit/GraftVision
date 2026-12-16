-- GRAFT-001: versioned doctor-authored graft-plan domain.
--
-- Manual/authored only: every plan version is authored by a verified Doctor.
-- The AI graft estimator (AI-PLAN-001) is a separate prototype and is
-- untouched here; no AI estimate may enter this domain.
--
-- Transparency: every zone allocation records area (cm²), density (grafts/cm²),
-- the disclosed calculation formula, the server-computed estimate, the
-- doctor-supplied range, and any doctor adjustment with a mandatory reason.
-- There are no hidden defaults: area, density, formula, and range are all
-- required inputs, and the estimate is recomputed deterministically by the
-- controlled function (estimate = round(area_cm2 * density_per_cm2)).
--
-- Every version carries the preliminary label so a plan can never be mistaken
-- for an approved clinical decision; formal approval flows through
-- APPROVAL-002 (resource type 'graft_plan_version'). Staleness is a new
-- version (PLAN-002 wiring): invalidating a plan appends a 'stale' version
-- that records the triggering change; nothing is rewritten.
--
-- Task: GRAFT-001
-- graftvision:dangerous-sql-approved task=GRAFT-001
-- graftvision:dangerous-sql-reason Controlled doctor-authored graft-plan saves
--   and audited invalidation with revision checks, idempotency, verified
--   Doctor authority, tenant-scoped region/measurement/hairline sources, and
--   audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Graft-plan versions are immutable; invalidation appends a stale version.

create table public.graft_plan (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  plan_label text not null check (plan_label <> '' and length(plan_label) <= 120),
  current_version_id uuid,
  revision integer not null default 0 check (revision >= 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id)
);

create table public.graft_plan_version (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  graft_plan_id uuid not null,
  version_number integer not null check (version_number > 0),
  zones jsonb not null,
  donor jsonb not null,
  total_estimate_grafts integer not null check (total_estimate_grafts >= 0),
  total_range_low_grafts integer not null check (total_range_low_grafts >= 0),
  total_range_high_grafts integer not null check (total_range_high_grafts >= 0),
  plan_state text not null check (plan_state in ('draft', 'final_candidate', 'stale')),
  stale_trigger jsonb,
  source_hairline_design_version_id uuid,
  preliminary_label text not null default 'Preliminary graft plan — requires formal doctor approval.'
    check (preliminary_label = 'Preliminary graft plan — requires formal doctor approval.'),
  supersedes_version_id uuid,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  check (
    (plan_state = 'stale' and stale_trigger is not null)
    or (plan_state <> 'stale' and stale_trigger is null)
  ),
  check (total_range_low_grafts <= total_range_high_grafts),
  unique (clinic_id, id),
  unique (graft_plan_id, version_number),
  foreign key (clinic_id, graft_plan_id) references public.graft_plan(clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  foreign key (clinic_id, source_hairline_design_version_id)
    references public.hairline_design_version(clinic_id, id),
  foreign key (clinic_id, supersedes_version_id) references public.graft_plan_version(clinic_id, id)
);

create table public.graft_plan_idempotency (
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in ('save', 'invalidate')),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_resource_id uuid not null,
  result_version_id uuid not null,
  result_revision integer not null check (result_revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

create index graft_plan_context_idx
  on public.graft_plan(clinic_id, patient_id, consultation_id);
create index graft_plan_version_context_idx
  on public.graft_plan_version(clinic_id, consultation_id, graft_plan_id, version_number desc);

alter table public.graft_plan enable row level security;
alter table public.graft_plan force row level security;
alter table public.graft_plan_version enable row level security;
alter table public.graft_plan_version force row level security;
alter table public.graft_plan_idempotency enable row level security;
alter table public.graft_plan_idempotency force row level security;
revoke all on public.graft_plan, public.graft_plan_version, public.graft_plan_idempotency
  from public, anon, authenticated;

create trigger graft_plan_controlled
  before insert or update or delete on public.graft_plan
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger graft_plan_version_controlled
  before insert or update or delete on public.graft_plan_version
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger graft_plan_idempotency_controlled
  before insert or update or delete on public.graft_plan_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed',
    'ai_map.proposal_created', 'ai_map.proposal_failed', 'ai_map.proposal_imported',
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
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed', 'reconstruction.job_created',
    'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created',
    'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created', 'role.assign',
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
    'invalidation_override', 'material_change_event',
    'measurement', 'measurement_version', 'model_annotation_package', 'patient',
    'patient_privacy_acknowledgement', 'platform_user', 'platform_user_role',
    'preliminary_assessment', 'reconstruction_artifact', 'reconstruction_input_manifest',
    'reconstruction_job', 'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'review_notification', 'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- Verified same-clinic Doctor authority for the graft-plan domain.
create function graftvision_private.assert_graft_plan_doctor_authority(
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
    raise exception using errcode = '42501', message = 'GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED';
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
    raise exception using errcode = '42501', message = 'GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_graft_plan_doctor_authority(uuid, uuid)
from public, anon, authenticated;

-- Zone allocation validation: every numeric input is required (no hidden
-- defaults), the formula must name a versioned calculation, and a doctor
-- adjustment is only valid with a written reason.
create function graftvision_private.graft_plan_zones_valid(p_zones jsonb)
returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  v_zone jsonb;
  v_label text;
  v_area numeric;
  v_density numeric;
  v_low bigint;
  v_high bigint;
  v_adjusted bigint;
  v_reason text;
begin
  if p_zones is null or jsonb_typeof(p_zones) <> 'array' then
    return false;
  end if;
  if jsonb_array_length(p_zones) = 0 or jsonb_array_length(p_zones) > 50 then
    return false;
  end if;
  for v_zone in select jsonb_array_elements(p_zones) loop
    if jsonb_typeof(v_zone) <> 'object' then
      return false;
    end if;
    if not (
      v_zone ? 'region_version_id'
      and v_zone ? 'zone_label'
      and v_zone ? 'area_cm2'
      and v_zone ? 'density_per_cm2'
      and v_zone ? 'formula'
      and v_zone ? 'range_low_grafts'
      and v_zone ? 'range_high_grafts'
    ) then
      return false;
    end if;
    v_label := v_zone ->> 'zone_label';
    if v_label is null or v_label = '' or length(v_label) > 80 then
      return false;
    end if;
    begin
      v_area := (v_zone ->> 'area_cm2')::numeric;
      v_density := (v_zone ->> 'density_per_cm2')::numeric;
      v_low := (v_zone ->> 'range_low_grafts')::bigint;
      v_high := (v_zone ->> 'range_high_grafts')::bigint;
    exception when others then
      return false;
    end;
    if v_area is null or v_area <= 0 or v_area > 10000 then
      return false;
    end if;
    if v_density is null or v_density <= 0 or v_density > 1000 then
      return false;
    end if;
    if v_low is null or v_low < 0 or v_high is null or v_high < 0 or v_low > v_high then
      return false;
    end if;
    if (v_zone ->> 'formula') <> 'area_times_density_v1' then
      return false;
    end if;
    if (v_zone ->> 'doctor_adjusted_grafts') is not null then
      begin
        v_adjusted := (v_zone ->> 'doctor_adjusted_grafts')::bigint;
      exception when others then
        return false;
      end;
      if v_adjusted is null or v_adjusted < 0 then
        return false;
      end if;
      v_reason := v_zone ->> 'adjustment_reason';
      if v_reason is null or v_reason = '' or length(v_reason) > 1000 then
        return false;
      end if;
    end if;
  end loop;
  return true;
end;
$$;

-- Donor assessment validation: the donor note is required; capacity is
-- optional but, when present, must be a non-negative integer.
create function graftvision_private.graft_plan_donor_valid(p_donor jsonb)
returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  v_note text;
  v_capacity bigint;
  v_region_id text;
begin
  if p_donor is null or jsonb_typeof(p_donor) <> 'object' then
    return false;
  end if;
  v_note := p_donor ->> 'donor_note';
  if v_note is null or v_note = '' or length(v_note) > 2000 then
    return false;
  end if;
  if (p_donor ->> 'donor_region_version_ids') is not null then
    if jsonb_typeof(p_donor -> 'donor_region_version_ids') <> 'array' then
      return false;
    end if;
    for v_region_id in select jsonb_array_elements_text(p_donor -> 'donor_region_version_ids') loop
      if v_region_id is null or v_region_id = '' then
        return false;
      end if;
    end loop;
  end if;
  if (p_donor ->> 'estimated_capacity_grafts') is not null then
    begin
      v_capacity := (p_donor ->> 'estimated_capacity_grafts')::bigint;
    exception when others then
      return false;
    end;
    if v_capacity is null or v_capacity < 0 then
      return false;
    end if;
  end if;
  return true;
end;
$$;

revoke all on function graftvision_private.graft_plan_zones_valid(jsonb),
  graftvision_private.graft_plan_donor_valid(jsonb)
from public, anon, authenticated;

-- Controlled save: creates a plan or appends a new immutable version.
-- The estimate per zone is recomputed here (round(area * density)); a doctor
-- adjustment overrides the computed estimate only with a written reason.
create function graftvision_private.save_graft_plan(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_plan_id uuid,
  p_plan_label text,
  p_zones jsonb,
  p_donor jsonb,
  p_plan_state text,
  p_source_hairline_design_version_id uuid,
  p_expected_revision integer,
  p_idempotency_key uuid
) returns table (
  plan_id uuid,
  version_id uuid,
  revision integer,
  is_new boolean,
  total_estimate_grafts integer,
  total_range_low_grafts integer,
  total_range_high_grafts integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
  v_plan public.graft_plan%rowtype;
  v_current public.graft_plan_version%rowtype;
  v_version_id uuid;
  v_revision integer;
  v_existing public.graft_plan_idempotency%rowtype;
  v_hash text;
  v_source_clinic uuid;
  v_zone jsonb;
  v_zones_out jsonb := '[]'::jsonb;
  v_estimate integer;
  v_effective integer;
  v_total_estimate integer := 0;
  v_total_low integer := 0;
  v_total_high integer := 0;
  v_zone_count integer := 0;
begin
  select * into strict v_consultation
  from public.consultation
  where id = p_consultation_id;

  select platform_user_id into strict v_context
  from graftvision_private.assert_graft_plan_doctor_authority(p_session_id, v_consultation.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_plan_label is null or p_plan_label = '' or length(p_plan_label) > 120 then
    raise exception using errcode = '22023', message = 'GRAFT_PLAN_LABEL_INVALID';
  end if;
  if p_plan_state not in ('draft', 'final_candidate') then
    raise exception using errcode = '22023', message = 'GRAFT_PLAN_STATE_INVALID';
  end if;
  if not graftvision_private.graft_plan_zones_valid(p_zones) then
    raise exception using errcode = '22023', message = 'GRAFT_PLAN_ZONES_INVALID';
  end if;
  if not graftvision_private.graft_plan_donor_valid(p_donor) then
    raise exception using errcode = '22023', message = 'GRAFT_PLAN_DONOR_INVALID';
  end if;

  -- Tenant-scoped source versions: every referenced region, measurement, and
  -- hairline version must belong to the same clinic.
  for v_zone in select jsonb_array_elements(p_zones) loop
    select clinic_id into v_source_clinic
    from public.scalp_region_version
    where id = (v_zone ->> 'region_version_id')::uuid;
    if not found or v_source_clinic <> v_consultation.clinic_id then
      raise exception using errcode = '42501', message = 'GRAFT_PLAN_REGION_INVALID';
    end if;
    if (v_zone ->> 'area_measurement_version_id') is not null then
      select clinic_id into v_source_clinic
      from public.measurement_version
      where id = (v_zone ->> 'area_measurement_version_id')::uuid;
      if not found or v_source_clinic <> v_consultation.clinic_id then
        raise exception using errcode = '42501', message = 'GRAFT_PLAN_MEASUREMENT_INVALID';
      end if;
    end if;
  end loop;
  if p_source_hairline_design_version_id is not null then
    select clinic_id into v_source_clinic
    from public.hairline_design_version
    where id = p_source_hairline_design_version_id;
    if not found or v_source_clinic <> v_consultation.clinic_id then
      raise exception using errcode = '42501', message = 'GRAFT_PLAN_HAIRLINE_INVALID';
    end if;
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    coalesce(p_plan_id::text, 'new'), p_consultation_id::text, p_plan_label,
    p_zones::text, p_donor::text, p_plan_state,
    coalesce(p_source_hairline_design_version_id::text, ''),
    p_expected_revision::text), 'sha256'), 'hex');

  select * into v_existing
  from public.graft_plan_idempotency
  where clinic_id = v_consultation.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'save'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'GRAFT_PLAN_IDEMPOTENCY_MISMATCH';
    end if;
    select total_estimate_grafts, total_range_low_grafts, total_range_high_grafts
    into v_total_estimate, v_total_low, v_total_high
    from public.graft_plan_version
    where id = v_existing.result_version_id;
    return query select v_existing.result_resource_id, v_existing.result_version_id,
      v_existing.result_revision, false, v_total_estimate, v_total_low, v_total_high;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);
  if p_plan_id is null then
    if p_expected_revision <> 0 then
      raise exception using errcode = '40001', message = 'GRAFT_PLAN_REVISION_CONFLICT';
    end if;
    insert into public.graft_plan (clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by)
    values (v_consultation.clinic_id, v_consultation.patient_id, p_consultation_id, p_plan_label,
      v_context.platform_user_id, v_context.platform_user_id)
    returning * into v_plan;
    v_revision := 1;
  else
    select * into strict v_plan
    from public.graft_plan
    where id = p_plan_id
    for update;
    if v_plan.clinic_id <> v_consultation.clinic_id or v_plan.consultation_id <> p_consultation_id then
      raise exception using errcode = '42501', message = 'GRAFT_PLAN_ACCESS_DENIED';
    end if;
    if v_plan.revision <> p_expected_revision then
      raise exception using errcode = '40001', message = 'GRAFT_PLAN_REVISION_CONFLICT';
    end if;
    select * into v_current
    from public.graft_plan_version
    where id = v_plan.current_version_id;
    if v_current.plan_state = 'stale' then
      raise exception using errcode = '22023', message = 'GRAFT_PLAN_STALE';
    end if;
    v_revision := v_plan.revision + 1;
  end if;

  -- Deterministic per-zone estimate; doctor adjustments override with reason.
  for v_zone in select jsonb_array_elements(p_zones) loop
    v_estimate := round(((v_zone ->> 'area_cm2')::numeric * (v_zone ->> 'density_per_cm2')::numeric))::integer;
    if (v_zone ->> 'doctor_adjusted_grafts') is not null then
      v_effective := (v_zone ->> 'doctor_adjusted_grafts')::integer;
    else
      v_effective := v_estimate;
    end if;
    v_zones_out := v_zones_out || jsonb_build_object(
      'region_version_id', v_zone ->> 'region_version_id',
      'zone_label', v_zone ->> 'zone_label',
      'area_cm2', (v_zone ->> 'area_cm2')::numeric,
      'area_measurement_version_id', v_zone ->> 'area_measurement_version_id',
      'density_per_cm2', (v_zone ->> 'density_per_cm2')::numeric,
      'formula', v_zone ->> 'formula',
      'estimate_grafts', v_estimate,
      'range_low_grafts', (v_zone ->> 'range_low_grafts')::integer,
      'range_high_grafts', (v_zone ->> 'range_high_grafts')::integer,
      'effective_grafts', v_effective,
      'doctor_adjusted_grafts', v_zone ->> 'doctor_adjusted_grafts',
      'adjustment_reason', v_zone ->> 'adjustment_reason'
    );
    v_total_estimate := v_total_estimate + v_effective;
    v_total_low := v_total_low + (v_zone ->> 'range_low_grafts')::integer;
    v_total_high := v_total_high + (v_zone ->> 'range_high_grafts')::integer;
    v_zone_count := v_zone_count + 1;
  end loop;

  insert into public.graft_plan_version (
    clinic_id, patient_id, consultation_id, graft_plan_id, version_number,
    zones, donor, total_estimate_grafts, total_range_low_grafts, total_range_high_grafts,
    plan_state, source_hairline_design_version_id,
    supersedes_version_id, created_by
  )
  values (
    v_consultation.clinic_id, v_consultation.patient_id, p_consultation_id, v_plan.id, v_revision,
    v_zones_out, p_donor, v_total_estimate, v_total_low, v_total_high,
    p_plan_state, p_source_hairline_design_version_id,
    v_plan.current_version_id, v_context.platform_user_id
  )
  returning id into v_version_id;

  update public.graft_plan
  set current_version_id = v_version_id, revision = v_revision,
      updated_at = clock_timestamp(), updated_by = v_context.platform_user_id
  where id = v_plan.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_consultation.clinic_id, v_context.platform_user_id, 'user',
    'graft.plan_version_created', 'graft_plan_version', v_version_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'version_number', v_revision,
      'plan_state', p_plan_state,
      'zone_count', v_zone_count,
      'total_estimate_grafts', v_total_estimate,
      'total_range_low_grafts', v_total_low,
      'total_range_high_grafts', v_total_high
    )
  );

  insert into public.graft_plan_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_version_id, result_revision
  )
  values (
    v_consultation.clinic_id, v_context.platform_user_id, 'save', p_idempotency_key,
    v_hash, v_plan.id, v_version_id, v_revision
  );

  return query select v_plan.id, v_version_id, v_revision, true,
    v_total_estimate, v_total_low, v_total_high;
end;
$$;

revoke all on function graftvision_private.save_graft_plan(uuid, uuid, uuid, uuid, text, jsonb, jsonb, text, uuid, integer, uuid)
from public, anon, authenticated;

-- Controlled invalidation (PLAN-002 wiring): appends a 'stale' version that
-- copies the superseded content and records the triggering change. A stale
-- plan cannot receive new authored versions and cannot be approved as current.
create function graftvision_private.invalidate_graft_plan(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_plan_id uuid,
  p_expected_revision integer,
  p_triggering_change jsonb,
  p_idempotency_key uuid
) returns table (plan_id uuid, version_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_plan public.graft_plan%rowtype;
  v_current public.graft_plan_version%rowtype;
  v_version_id uuid;
  v_revision integer;
  v_existing public.graft_plan_idempotency%rowtype;
  v_hash text;
  v_note text;
  v_trigger_clinic uuid;
begin
  select * into strict v_plan
  from public.graft_plan
  where id = p_plan_id
  for update;

  select platform_user_id into strict v_context
  from graftvision_private.assert_graft_plan_doctor_authority(p_session_id, v_plan.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_triggering_change is null or jsonb_typeof(p_triggering_change) <> 'object' then
    raise exception using errcode = '22023', message = 'GRAFT_PLAN_TRIGGER_INVALID';
  end if;
  v_note := p_triggering_change ->> 'note';
  if v_note is null or v_note = '' or length(v_note) > 1000 then
    raise exception using errcode = '22023', message = 'GRAFT_PLAN_TRIGGER_INVALID';
  end if;
  if (p_triggering_change ->> 'region_version_id') is not null then
    select clinic_id into v_trigger_clinic
    from public.scalp_region_version
    where id = (p_triggering_change ->> 'region_version_id')::uuid;
    if not found or v_trigger_clinic <> v_plan.clinic_id then
      raise exception using errcode = '42501', message = 'GRAFT_PLAN_TRIGGER_INVALID';
    end if;
  end if;
  if (p_triggering_change ->> 'measurement_version_id') is not null then
    select clinic_id into v_trigger_clinic
    from public.measurement_version
    where id = (p_triggering_change ->> 'measurement_version_id')::uuid;
    if not found or v_trigger_clinic <> v_plan.clinic_id then
      raise exception using errcode = '42501', message = 'GRAFT_PLAN_TRIGGER_INVALID';
    end if;
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_plan_id::text, p_expected_revision::text, p_triggering_change::text), 'sha256'), 'hex');

  select * into v_existing
  from public.graft_plan_idempotency
  where clinic_id = v_plan.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'invalidate'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'GRAFT_PLAN_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_version_id,
      v_existing.result_revision, false;
    return;
  end if;

  if v_plan.revision <> p_expected_revision then
    raise exception using errcode = '40001', message = 'GRAFT_PLAN_REVISION_CONFLICT';
  end if;

  select * into strict v_current
  from public.graft_plan_version
  where id = v_plan.current_version_id;
  if v_current.plan_state = 'stale' then
    raise exception using errcode = '22023', message = 'GRAFT_PLAN_NOT_INVALIDATABLE';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);
  v_revision := v_plan.revision + 1;

  insert into public.graft_plan_version (
    clinic_id, patient_id, consultation_id, graft_plan_id, version_number,
    zones, donor, total_estimate_grafts, total_range_low_grafts, total_range_high_grafts,
    plan_state, stale_trigger, source_hairline_design_version_id,
    supersedes_version_id, created_by
  )
  values (
    v_current.clinic_id, v_current.patient_id, v_current.consultation_id, v_plan.id, v_revision,
    v_current.zones, v_current.donor, v_current.total_estimate_grafts,
    v_current.total_range_low_grafts, v_current.total_range_high_grafts,
    'stale', p_triggering_change, v_current.source_hairline_design_version_id,
    v_current.id, v_context.platform_user_id
  )
  returning id into v_version_id;

  update public.graft_plan
  set current_version_id = v_version_id, revision = v_revision,
      updated_at = clock_timestamp(), updated_by = v_context.platform_user_id
  where id = v_plan.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_plan.clinic_id, v_context.platform_user_id, 'user',
    'graft.plan_invalidated', 'graft_plan_version', v_version_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'version_number', v_revision,
      'superseded_version_id', v_current.id,
      'triggering_change', p_triggering_change
    )
  );

  insert into public.graft_plan_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_version_id, result_revision
  )
  values (
    v_plan.clinic_id, v_context.platform_user_id, 'invalidate', p_idempotency_key,
    v_hash, v_plan.id, v_version_id, v_revision
  );

  return query select v_plan.id, v_version_id, v_revision, true;
end;
$$;

revoke all on function graftvision_private.invalidate_graft_plan(uuid, uuid, uuid, integer, jsonb, uuid)
from public, anon, authenticated;
