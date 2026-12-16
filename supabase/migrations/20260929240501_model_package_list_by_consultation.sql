-- MODEL-002: list a consultation's model packages so the workspace can mount
-- the 3D viewer. Doctor-gated exactly like read_scalp_model_package: only a
-- verified doctor assigned to the consultation may enumerate its packages.
create function graftvision_private.list_scalp_model_packages(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid
)
returns table (
  model_package_id uuid,
  model_mode text,
  artifact_type text,
  engine_name text,
  engine_version text,
  geometry_revision integer,
  created_at timestamptz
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
  select p.id, p.model_mode, p.artifact_type, p.engine_name, p.engine_version,
    p.geometry_revision, p.created_at
  from public.scalp_model_package p
  where p.consultation_id = p_consultation_id
  order by p.created_at desc, p.id desc;
end;
$$;
revoke all on function graftvision_private.list_scalp_model_packages(uuid, uuid, uuid)
  from public, anon, authenticated;
