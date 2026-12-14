# 3D Model Screenshot Disclosure (MODEL-003)

How model screenshots are captured, reviewed, and shared — and what they
are not.

## What a screenshot candidate is

A screenshot candidate is a PNG captured from the current viewer scene,
pinned to an exact model version:

- `model_package_id` — the package it was captured from
- `bound_model_package_version` + `bound_geometry_revision` — recorded at
  request time from the package row, so a candidate can never silently point
  at a newer model version
- `view_preset` — one of the seven named clinical views (front, left,
  right, rear, top, crown, donor)
- `screenshot_checksum` / `screenshot_byte_size` — integrity of the PNG bytes
- `screenshot_object_key` — private clinical storage key (never exposed to
  the browser; served via short-lived signed URLs)

Candidates are **requests**, not publications. Each candidate stays
`candidate` until a verified doctor assigned to the consultation explicitly
approves or rejects it. The deciding doctor, timestamp, and optional note
are recorded on the row as the audit trail.

## No automatic selection

The system never selects, promotes, or publishes a screenshot on its own:

- There is no "best view" heuristic and no auto-approval path.
- The decision function only transitions `candidate → approved|rejected`;
  already-decided candidates cannot be re-decided.
- The patient-safe projection lists approved screenshots newest-first; the
  doctor still chooses which one to share with the patient.

## Patient-safe views

A screenshot reaches a patient only when **both** hold:

1. `status = 'approved'` — a doctor approved this exact image, and
2. `patient_safe = true` — a doctor marked it safe for patient viewing.

The patient-safe projection (`list_patient_safe_model_screenshots`) is
content-minimised: candidate id, model package id, bound version/revision,
view preset, object key, approval timestamp. It excludes the checksum, the
decision audit columns, and — structurally — any overlay reference.

### Internal overlays are excluded

Annotation layers (doctor landmarks/curves/regions) and AI proposal layers
are UI overlays rendered on top of the model in the workspace; they are not
part of the model package and not part of the screenshot record. The
`model_screenshot_candidate` table has **no overlay columns by construction**,
so internal overlays cannot leak into patient-safe views through this path.
Screenshots capture the base model view only.

## Safe-view restrictions

- Only the seven named preset views can be recorded (`view_preset` check
  constraint); free-camera angles are not screenshot-eligible, keeping
  shared views reproducible and reviewable.
- The `patient_safe` flag is set at request time by the requesting doctor
  and stored on the row; the patient projection filters on it in the
  database, not in application code.
- Non-patient-safe candidates use the `report-internal` storage variant;
  patient-safe ones use `report-patient-safe`.

## What screenshots are not

- **Not measurements.** A screenshot is a picture of a preview. It carries
  no scale, no calibration, and no measurement authority
  (see `docs/MODEL_VIEWER_GUIDE.md`).
- **Not diagnoses or plans.** Screenshots document what was seen; clinical
  decisions live in the consultation's approved records.
- **Not version-floating.** The bound version/revision travels with every
  candidate, so a shared screenshot always identifies the exact model it
  shows.

## Storage and access

- PNG bytes live in private clinical storage (`model-screenshot` object
  class); the table stores keys, never bytes.
- RLS is enabled and forced on `model_screenshot_candidate`; no ordinary
  access policies exist — all reads and writes go through doctor-gated
  `graftvision_private` functions (`CONSULT-PERM-001`).
- Direct table mutation is blocked; functions are `security definer` with
  pinned empty `search_path`, revoked from `public`, `anon`, and
  `authenticated`.
