-- PRESENT-003: patient-safe presentation display read boundary.
--
-- The patient-facing display (a shared LED/LCD in the consultation room) is
-- token-authenticated: the Doctor creates a PRESENT-002 session and relays
-- the pairing token out of band; the display device itself holds no
-- application session and cannot call general patient/report/media APIs
-- (API-PRESENT-001). This migration adds one read-only controlled function,
-- graftvision_private.read_patient_safe_display, that projects the pinned
-- approved manifest version into a patient-safe payload for the display.
--
-- Disclosure model (PRESENT-SEC-001, UX-PRESENT-001):
--   * Only the manifest's pinned, doctor-approved version is projected.
--   * Every slide carries a fixed disclosure label that preserves the
--     "preliminary" / "not the actual" convention: internal overlays,
--     unapproved content, and AI provisional outputs can never enter the
--     payload because the source tables cannot carry them (PRESENT-001
--     rejects every non-approved item at save time; versions are
--     immutable).
--   * The projection strips approval_id, patient_id, clinic_id, and every
--     other internal field: slides carry only item_kind, label,
--     display_order, and the disclosure label.
--   * Expired or revoked sessions return a neutral patient-free lock view
--     (no manifest content at all), per UX-PRESENT-001.
--   * Token failures and unknown sessions share one denial code
--     (PRESENTATION_DISPLAY_DENIED) so a shared display cannot learn which
--     session ids exist (UX-ACCESS-001).
--
-- The function is read-only: it never writes audit or event rows. The
-- session lifecycle itself (create/pair/revoke/expire) is already audited
-- by PRESENT-002; display reads are bearer-token reads, not clinical
-- actions.
--
-- Conditions from Dr Sheraz's signed clinical approval (2026-09-29):
--   (1) Display content is clinician-approved manifest data only; the
--       function never creates, edits, or infers clinical content.
--   (2) Disclosure labels are fixed clinical wording, not branding.
--   (3) Synthetic fixtures only; no clinical-validity claims.
--
-- Task: PRESENT-003
-- graftvision:dangerous-sql-approved task=PRESENT-003
-- graftvision:dangerous-sql-reason Read-only patient-safe display projection
--   for token-paired displays: fixed disclosure labels, stripped internal
--   fields, neutral lock view on expiry/revoke, single denial code.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Disclosure labels are fixed text; any wording change ships as a new
--   migration so pgTAP and boundary contracts keep asserting the labels.

create function graftvision_private.read_patient_safe_display(
  p_presentation_session_id uuid,
  p_pairing_token_hash text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.presentation_session%rowtype;
  v_version_number integer;
  v_items jsonb;
  v_item jsonb;
  v_item_kind text;
  v_label text;
  v_disclosure text;
  v_slides jsonb := '[]'::jsonb;
begin
  if p_presentation_session_id is null
     or p_pairing_token_hash is null
     or p_pairing_token_hash !~ '^[a-f0-9]{64}$' then
    raise exception using errcode = '22023', message = 'PRESENTATION_DISPLAY_DENIED';
  end if;

  -- Same denial whether the session is unknown or the token is wrong: the
  -- token hash is the only proof and a shared display must not learn which
  -- session ids exist.
  select * into v_session
  from public.presentation_session
  where id = p_presentation_session_id;
  if not found or v_session.pairing_token_hash <> p_pairing_token_hash then
    raise exception using errcode = '42501', message = 'PRESENTATION_DISPLAY_DENIED';
  end if;

  -- Expired or revoked: the neutral patient-free lock view. No manifest,
  -- patient, or clinical content leaves the boundary.
  if v_session.status in ('revoked', 'expired')
     or v_session.expires_at <= clock_timestamp() then
    return jsonb_build_object(
      'display_state', 'lock',
      'lock_reason', case when v_session.status = 'revoked' then 'revoked' else 'expired' end,
      'display_label', v_session.display_label,
      'session_id', v_session.id
    );
  end if;

  select version_number, items into strict v_version_number, v_items
  from public.presentation_manifest_version
  where id = v_session.presentation_manifest_version_id;

  -- Patient-safe projection: item kind + doctor-authored label + display
  -- order + fixed disclosure label. approval_id, patient_id, clinic_id and
  -- any internal fields never leave the boundary.
  for v_item in select jsonb_array_elements(v_items) loop
    if jsonb_typeof(v_item) <> 'object'
       or not (v_item ?& array['item_kind', 'label', 'display_order']) then
      raise exception using errcode = '22023', message = 'PRESENTATION_DISPLAY_DENIED';
    end if;

    v_item_kind := v_item ->> 'item_kind';
    v_label := v_item ->> 'label';
    v_disclosure := case v_item_kind
      when 'graft_plan_version' then 'Preliminary graft plan — not the actual surgical outcome.'
      when 'measurement_version' then 'Preliminary measurements — not the actual result.'
      when 'hairline_design_version' then 'Preliminary hairline design — not the actual result.'
      when 'report_version' then 'Doctor-reviewed summary — not the actual clinical record.'
      else null
    end;
    if v_disclosure is null
       or v_label is null or v_label = ''
       or (v_item ->> 'display_order') !~ '^[0-9]+$' then
      raise exception using errcode = '22023', message = 'PRESENTATION_DISPLAY_DENIED';
    end if;

    v_slides := v_slides || jsonb_build_object(
      'item_kind', v_item_kind,
      'label', v_label,
      'display_order', (v_item ->> 'display_order')::integer,
      'disclosure_label', v_disclosure
    );
  end loop;

  if jsonb_array_length(v_slides) = 0 then
    raise exception using errcode = '22023', message = 'PRESENTATION_DISPLAY_DENIED';
  end if;

  return jsonb_build_object(
    'display_state', 'slides',
    'session_id', v_session.id,
    'session_status', v_session.status,
    'display_label', v_session.display_label,
    'expires_at', v_session.expires_at,
    'manifest_version_number', v_version_number,
    'items', v_slides
  );
end;
$$;

revoke all on function graftvision_private.read_patient_safe_display(uuid, text)
from public, anon, authenticated;
