-- GraftVision migration
-- Task: REGION-002
-- Purpose: region editor read — doctor-gated read of current scalp region versions plus geometry for one consultation
-- Created UTC: 20261014111429
-- Category: Read boundary (additive; no schema change)
-- Compatibility: Expand only — adds one new function; existing save/lifecycle functions untouched
-- Transaction and locks: Read-only; no locks taken. Uses require_active_application_session and the
--   assigned-verified-doctor gate, matching save_scalp_region (REGION-001).
-- Tenant and RLS impact: Tenant-scoped by the trusted session clinic; consultation must belong to the
--   session clinic or the call is denied. No RLS policy change; function is security definer with
--   ordinary roles revoked.
-- Data impact: No writes. The function never inserts audit or event rows: reads are not clinical
--   actions (same convention as read_patient_safe_display, PRESENT-003).
-- Verification: supabase/tests/database/region_editor.test.sql (plan(20)) — execution pending on Docker hardware.
-- Corrective plan: Forward-fix through an additive migration; the function can be replaced without
--   touching stored region versions, geometry, or audit history.
--
-- REGION-002 (ADR-006): the manual region editor works on the 3D model against
-- the REGION-001 scalp_region domain. Saves already exist (save_scalp_region:
-- doctor-only, revision-pinned, idempotent, audited); the editor also needs a
-- read path to load the current version of each region for a consultation so
-- the doctor can edit, move, hide, delete, or submit it. This migration adds
-- that read path only — no new tables, no new audit actions, no change to the
-- audit validator (owned by the SUPPORT-001 fix; deliberately untouched here).
-- Approval stays outside the editor: the editor saves draft versions and
-- submits them for review (region_status 'review'); approval itself remains in
-- the approval domain. No auto segmentation: nothing here infers geometry.

create or replace function graftvision_private.read_scalp_regions(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid
)
returns table (
  region_id uuid,
  region_code text,
  revision integer,
  lifecycle_state text,
  current_version_id uuid,
  version_number integer,
  region_status text,
  source_kind text,
  source_reference_id uuid,
  source_revision integer,
  coordinate_frame_version text,
  authoring_method text,
  boundary_points jsonb,
  geometry_status text,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
begin
  select * into strict v_context
    from graftvision_private.require_active_application_session(p_session_id, p_provider_identity_id);
  select * into v_consultation
    from public.consultation
    where id = p_consultation_id and clinic_id = v_context.clinic_id;
  if not found then
    raise exception using errcode = '42501', message = 'REGION_READ_DENIED';
  end if;
  if not graftvision_private.is_assigned_verified_doctor(
    p_session_id, p_provider_identity_id, p_consultation_id, 'CONSULT-PERM-001'
  ) then
    raise exception using errcode = '42501', message = 'REGION_READ_DENIED';
  end if;

  return query
  select
    r.id,
    r.region_code,
    r.revision,
    r.lifecycle_state,
    r.current_version_id,
    v.version_number,
    v.region_status,
    v.source_kind,
    v.source_reference_id,
    v.source_revision,
    v.coordinate_frame_version,
    v.authoring_method,
    g.boundary_points,
    g.geometry_status,
    r.created_at,
    r.updated_at
  from public.scalp_region r
  join public.scalp_region_version v
    on v.id = r.current_version_id and v.clinic_id = r.clinic_id
  join public.scalp_region_geometry g
    on g.scalp_region_version_id = v.id and g.clinic_id = r.clinic_id
  where r.clinic_id = v_context.clinic_id
    and r.consultation_id = p_consultation_id
  order by r.region_code, r.created_at;
end;
$$;

revoke all on function graftvision_private.read_scalp_regions(uuid, uuid, uuid)
  from public, anon, authenticated;
