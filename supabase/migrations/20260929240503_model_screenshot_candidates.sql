-- MODEL-003: version-bound screenshot candidates and patient-safe model
-- projection. A screenshot candidate pins the exact model package version
-- (model_package_version + geometry_revision) it was captured from; a doctor
-- explicitly approves or rejects each candidate — candidates are never
-- auto-selected. The patient-safe projection returns only approved,
-- patient-safe screenshots and carries no internal overlay references (the
-- table has no overlay columns by construction: annotations and AI proposal
-- layers are UI overlays, never part of the screenshot record).
--
-- graftvision:dangerous-sql-approved task=MODEL-003
-- graftvision:dangerous-sql-reason Reviewed: the single UPDATE is inside the doctor-gated decide function, constrained to approved/rejected decisions on one candidate row.
-- graftvision:corrective-plan Decision writes stay inside the controlled decide function; any future status mutation goes through the same audited path.
create table public.model_screenshot_candidate (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic (id)
    on update restrict on delete restrict,
  patient_id uuid not null references public.patient (id)
    on update restrict on delete restrict,
  consultation_id uuid not null references public.consultation (id)
    on update restrict on delete restrict,
  model_package_id uuid not null references public.scalp_model_package (id)
    on update restrict on delete restrict,
  -- Version binding: the exact package version the screenshot was taken from.
  bound_model_package_version text not null,
  bound_geometry_revision integer not null check (bound_geometry_revision > 0),
  view_preset text not null
    check (view_preset in ('front', 'left', 'right', 'rear', 'top', 'crown', 'donor')),
  screenshot_object_key text not null check (screenshot_object_key <> ''),
  screenshot_checksum text not null
    check (screenshot_checksum ~ '^[A-Fa-f0-9]{64}$'),
  screenshot_byte_size integer not null
    check (screenshot_byte_size between 1 and 10485760),
  -- Safe-view restriction: only approved + patient_safe rows reach patients.
  patient_safe boolean not null default false,
  status text not null default 'candidate'
    check (status in ('candidate', 'approved', 'rejected')),
  created_by uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text check (decision_note is null or char_length(decision_note) <= 500),
  constraint model_screenshot_candidate_decision_coherence_check check (
    (status = 'candidate' and decided_by is null and decided_at is null)
    or (status in ('approved', 'rejected') and decided_by is not null and decided_at is not null)
  )
);

alter table public.model_screenshot_candidate enable row level security;
alter table public.model_screenshot_candidate force row level security;
revoke all on public.model_screenshot_candidate from public, anon, authenticated;

create index model_screenshot_candidate_consultation_idx
  on public.model_screenshot_candidate (consultation_id, created_at desc, id desc);
create index model_screenshot_candidate_package_idx
  on public.model_screenshot_candidate (model_package_id);

-- Doctor-gated screenshot request. Binds the candidate to the package's
-- current model_package_version and geometry_revision at request time, so a
-- candidate can never silently point at a newer model version.
create function graftvision_private.request_model_screenshot_candidate(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_model_package_id uuid,
  p_view_preset text,
  p_patient_safe boolean,
  p_screenshot_object_key text,
  p_screenshot_checksum text,
  p_screenshot_byte_size integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  ctx_clinic_id uuid;
  ctx_patient_id uuid;
  pkg_version text;
  pkg_revision integer;
  candidate_id uuid;
begin
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p_consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MODEL_ACCESS_DENIED';
  end if;
  select c.clinic_id, c.patient_id into ctx_clinic_id, ctx_patient_id
  from graftvision_private.clinical_context(
    p_session_id, p_provider_identity_id, p_consultation_id, 'CONSULT-PERM-001'
  ) c;
  if ctx_clinic_id is null or ctx_patient_id is null then
    raise exception using errcode = '42501', message = 'MODEL_ACCESS_DENIED';
  end if;

  select p.model_package_version, p.geometry_revision
  into pkg_version, pkg_revision
  from public.scalp_model_package p
  where p.id = p_model_package_id and p.consultation_id = p_consultation_id;
  if not found then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_PACKAGE_INVALID';
  end if;

  if p_view_preset is null
    or p_view_preset not in ('front', 'left', 'right', 'rear', 'top', 'crown', 'donor') then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_VIEW_INVALID';
  end if;
  if p_screenshot_object_key is null or p_screenshot_object_key = '' then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_KEY_REQUIRED';
  end if;
  if p_screenshot_checksum !~ '^[A-Fa-f0-9]{64}$' then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_CHECKSUM_INVALID';
  end if;
  if p_screenshot_byte_size is null
    or p_screenshot_byte_size < 1
    or p_screenshot_byte_size > 10485760 then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_SIZE_INVALID';
  end if;

  insert into public.model_screenshot_candidate(
    clinic_id, patient_id, consultation_id, model_package_id,
    bound_model_package_version, bound_geometry_revision, view_preset,
    screenshot_object_key, screenshot_checksum, screenshot_byte_size,
    patient_safe, created_by
  ) values (
    ctx_clinic_id, ctx_patient_id, p_consultation_id, p_model_package_id,
    pkg_version, pkg_revision, p_view_preset,
    p_screenshot_object_key, p_screenshot_checksum, p_screenshot_byte_size,
    coalesce(p_patient_safe, false), p_provider_identity_id
  ) returning id into candidate_id;
  return candidate_id;
end;
$$;
revoke all on function graftvision_private.request_model_screenshot_candidate(uuid, uuid, uuid, uuid, text, boolean, text, text, integer)
  from public, anon, authenticated;

-- Doctor-gated decision on a screenshot candidate. Only a pending candidate
-- can be decided; the deciding doctor and timestamp are recorded on the row
-- as the audit trail (no automatic selection ever occurs).
create function graftvision_private.decide_model_screenshot_candidate(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_candidate_id uuid,
  p_decision text,
  p_decision_note text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  candidate_consultation_id uuid;
  updated_id uuid;
begin
  select c.consultation_id into candidate_consultation_id
  from public.model_screenshot_candidate c
  where c.id = p_candidate_id;
  if not found then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_CANDIDATE_INVALID';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, candidate_consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MODEL_ACCESS_DENIED';
  end if;
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_DECISION_INVALID';
  end if;

  update public.model_screenshot_candidate
  set status = p_decision,
    decided_by = p_provider_identity_id,
    decided_at = clock_timestamp(),
    decision_note = nullif(p_decision_note, '')
  where id = p_candidate_id and status = 'candidate'
  returning id into updated_id;
  if not found then
    raise exception using errcode = '22000', message = 'MODEL_SCREENSHOT_ALREADY_DECIDED';
  end if;
  return true;
end;
$$;
revoke all on function graftvision_private.decide_model_screenshot_candidate(uuid, uuid, uuid, text, text)
  from public, anon, authenticated;

-- Clinical read: all candidates for a consultation, newest first, including
-- decision audit columns. Doctor-gated.
create function graftvision_private.list_model_screenshot_candidates(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid
)
returns table (
  candidate_id uuid,
  model_package_id uuid,
  bound_model_package_version text,
  bound_geometry_revision integer,
  view_preset text,
  screenshot_object_key text,
  patient_safe boolean,
  status text,
  created_by uuid,
  created_at timestamptz,
  decided_by uuid,
  decided_at timestamptz,
  decision_note text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p_consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MODEL_ACCESS_DENIED';
  end if;
  return query
  select c.id, c.model_package_id,
    c.bound_model_package_version, c.bound_geometry_revision, c.view_preset,
    c.screenshot_object_key, c.patient_safe, c.status,
    c.created_by, c.created_at, c.decided_by, c.decided_at, c.decision_note
  from public.model_screenshot_candidate c
  where c.consultation_id = p_consultation_id
  order by c.created_at desc, c.id desc;
end;
$$;
revoke all on function graftvision_private.list_model_screenshot_candidates(uuid, uuid, uuid)
  from public, anon, authenticated;

-- Patient-safe projection: only approved, patient-safe screenshots, with a
-- content-minimised column set. No overlay references exist on the table by
-- construction, so internal annotation/AI layers can never leak into this
-- projection. Doctor-gated: the doctor retrieves these to share with the
-- patient; selection is always explicit, never automatic.
create function graftvision_private.list_patient_safe_model_screenshots(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid
)
returns table (
  candidate_id uuid,
  model_package_id uuid,
  bound_model_package_version text,
  bound_geometry_revision integer,
  view_preset text,
  screenshot_object_key text,
  approved_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p_consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MODEL_ACCESS_DENIED';
  end if;
  return query
  select c.id, c.model_package_id,
    c.bound_model_package_version, c.bound_geometry_revision, c.view_preset,
    c.screenshot_object_key, c.decided_at
  from public.model_screenshot_candidate c
  where c.consultation_id = p_consultation_id
    and c.status = 'approved'
    and c.patient_safe = true
  order by c.decided_at desc, c.id desc;
end;
$$;
revoke all on function graftvision_private.list_patient_safe_model_screenshots(uuid, uuid, uuid)
  from public, anon, authenticated;
