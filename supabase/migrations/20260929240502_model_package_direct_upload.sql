-- MODEL-001: first-class direct-upload model packages. Clinic uploads (e.g. an
-- iPhone LiDAR GLB) must not fabricate reconstruction-pipeline rows, so the
-- package table gains an honest `direct_upload` source kind whose bytes live
-- at a patient-model storage key instead of a reconstruction artifact path.
alter table public.scalp_model_package
  add column source_kind text not null default 'reconstruction'
    check (source_kind in ('reconstruction', 'direct_upload')),
  add column upload_object_key text,
  add column upload_checksum text
    check (upload_checksum is null or upload_checksum ~ '^[A-Fa-f0-9]{64}$'),
  add column upload_byte_size integer
    check (upload_byte_size is null or (upload_byte_size between 1 and 52428800)),
  add column upload_vertex_count integer
    check (upload_vertex_count is null or upload_vertex_count > 0);

-- Uploads are consultation-scoped: the reconstruction chain stays null.
alter table public.scalp_model_package
  alter column scan_session_id drop not null,
  alter column analyzer_handoff_id drop not null,
  alter column reconstruction_job_id drop not null,
  alter column reconstruction_output_manifest_id drop not null,
  alter column reconstruction_artifact_id drop not null;

alter table public.scalp_model_package
  add constraint scalp_model_package_source_coherence_check check (
    (source_kind = 'reconstruction'
      and scan_session_id is not null
      and analyzer_handoff_id is not null
      and reconstruction_job_id is not null
      and reconstruction_output_manifest_id is not null
      and reconstruction_artifact_id is not null
      and upload_object_key is null
      and upload_checksum is null
      and upload_byte_size is null
      and upload_vertex_count is null)
    or
    (source_kind = 'direct_upload'
      and scan_session_id is null
      and analyzer_handoff_id is null
      and reconstruction_job_id is null
      and reconstruction_output_manifest_id is null
      and reconstruction_artifact_id is null
      and upload_object_key is not null
      and upload_checksum is not null
      and upload_byte_size is not null
      and upload_vertex_count is not null)
  );

-- Re-uploading the same file to the same consultation returns the existing
-- package instead of duplicating it.
create unique index scalp_model_package_direct_upload_checksum_uidx
  on public.scalp_model_package (consultation_id, upload_checksum)
  where source_kind = 'direct_upload';

-- Upload provenance vocabulary.
alter table public.scalp_model_package
  drop constraint if exists scalp_model_package_engine_name_check;
alter table public.scalp_model_package
  add constraint scalp_model_package_engine_name_check
    check (engine_name in ('recon-engine-synthetic-v1', 'COLMAP', 'direct-upload-v1'));
alter table public.scalp_model_package
  drop constraint if exists scalp_model_package_execution_mode_check;
alter table public.scalp_model_package
  add constraint scalp_model_package_execution_mode_check
    check (execution_mode in ('synthetic', 'sparse_cpu', 'dense_cuda', 'upload'));

-- Doctor-gated creation of a direct-upload package. The GLB bytes must already
-- be validated (magic, version, embedded-only resources) and stored at
-- p_upload_object_key by the caller; this function records the package.
create function graftvision_private.create_scalp_model_package_from_upload(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_upload_object_key text,
  p_upload_checksum text,
  p_upload_byte_size integer,
  p_upload_vertex_count integer
)
returns table (model_package_id uuid, model_mode text, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  ctx_clinic_id uuid;
  ctx_patient_id uuid;
  existing_id uuid;
  next_revision integer;
  new_id uuid;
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
  if p_upload_object_key is null or p_upload_object_key = '' then
    raise exception using errcode = '22000', message = 'MODEL_UPLOAD_KEY_REQUIRED';
  end if;
  if p_upload_checksum !~ '^[A-Fa-f0-9]{64}$' then
    raise exception using errcode = '22000', message = 'MODEL_UPLOAD_CHECKSUM_INVALID';
  end if;
  if p_upload_byte_size is null or p_upload_byte_size < 1 or p_upload_byte_size > 52428800 then
    raise exception using errcode = '22000', message = 'MODEL_UPLOAD_SIZE_INVALID';
  end if;
  if p_upload_vertex_count is null or p_upload_vertex_count < 1 then
    raise exception using errcode = '22000', message = 'MODEL_UPLOAD_GEOMETRY_INVALID';
  end if;

  select id into existing_id from public.scalp_model_package
  where consultation_id = p_consultation_id
    and source_kind = 'direct_upload'
    and upload_checksum = p_upload_checksum;
  if found then
    return query select existing_id, 'surface_mesh'::text, false;
    return;
  end if;

  select coalesce(max(geometry_revision), 0) + 1 into next_revision
  from public.scalp_model_package
  where consultation_id = p_consultation_id;

  perform set_config('graftvision.scan_controlled', 'on', true);
  insert into public.scalp_model_package(
    clinic_id, patient_id, consultation_id,
    source_kind, artifact_type, model_mode,
    engine_name, engine_version, execution_mode,
    geometry_revision, model_package_version, normalization_version,
    upload_object_key, upload_checksum, upload_byte_size, upload_vertex_count,
    created_by
  ) values (
    ctx_clinic_id, ctx_patient_id, p_consultation_id,
    'direct_upload', 'surface_mesh', 'surface_mesh',
    'direct-upload-v1', '1.0.0', 'upload',
    next_revision, 'graftvision-model-package-v1', 'graftvision-model-normalization-v1',
    p_upload_object_key, p_upload_checksum, p_upload_byte_size, p_upload_vertex_count,
    p_provider_identity_id
  ) returning id into new_id;
  return query select new_id, 'surface_mesh'::text, true;
end;
$$;
revoke all on function graftvision_private.create_scalp_model_package_from_upload(uuid, uuid, uuid, text, text, integer, integer)
  from public, anon, authenticated;

-- The single-package read now also exposes the upload source so the artifact
-- route can serve direct-upload bytes from their storage key.
drop function if exists graftvision_private.read_scalp_model_package(uuid, uuid, uuid);
create function graftvision_private.read_scalp_model_package(
  p_session_id uuid, p_provider_identity_id uuid, p_model_package_id uuid
)
returns table (
  model_package_id uuid, model_mode text, artifact_id uuid,
  engine_name text, engine_version text, execution_mode text,
  point_count integer, vertex_count integer, face_count integer,
  bounding_box_mm numeric[], coordinate_system_code text, unit_code text,
  model_package_version text, source_kind text, upload_object_key text
)
language plpgsql security definer set search_path = '' as $$
declare
  p public.scalp_model_package%rowtype;
begin
  select * into strict p from public.scalp_model_package where id = p_model_package_id;
  if p.source_kind = 'reconstruction' then
    perform graftvision_private.require_scan_capture_context(
      p_session_id, p_provider_identity_id, p.scan_session_id
    );
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p.consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'MODEL_ACCESS_DENIED';
  end if;
  return query
  select p.id, p.model_mode, p.reconstruction_artifact_id,
    p.engine_name, p.engine_version, p.execution_mode,
    o.point_count, o.vertex_count, o.face_count,
    o.bounding_box_mm, o.coordinate_system_code, o.unit_code,
    p.model_package_version, p.source_kind, p.upload_object_key
  from public.reconstruction_output_manifest o
  where o.id = p.reconstruction_output_manifest_id
  union all
  select p.id, p.model_mode, p.reconstruction_artifact_id,
    p.engine_name, p.engine_version, p.execution_mode,
    null::integer, null::integer, null::integer,
    null::numeric[], null::text, null::text,
    p.model_package_version, p.source_kind, p.upload_object_key
  where p.source_kind = 'direct_upload';
end;
$$;
revoke all on function graftvision_private.read_scalp_model_package(uuid, uuid, uuid)
  from public, anon, authenticated;
