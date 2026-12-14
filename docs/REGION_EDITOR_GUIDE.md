# Manual Region Editor Guide (REGION-002, ADR-006)

The consultation workspace's region editor lets the doctor mark scalp regions
**on the 3D model** — manually, point by point. There is no automatic
segmentation and no AI involvement: every boundary point is placed by the
doctor, either by tapping the model, by typing coordinates, or by nudging a
selected point with the keyboard.

The editor works against the REGION-001 `scalp_region` domain and keeps all
of its guarantees: doctor-only writes, revision-pinned saves, idempotent
replay, immutable version lineage, and a full audit trail. Approval stays
outside the editor: the editor saves draft versions and submits them for
review; formal approval remains in the approval domain.

## Workflow

1. **Open the consultation's 3D model** (`Load model`). The editor panel sits
   below the viewer.
2. **Start region** — pick a region type and start. Only one region may be
   open at a time, so a tap on the model always lands in exactly one region.
   One region per code per consultation (REGION-001 uniqueness): an existing
   region is edited in place, never duplicated.
3. **Place points** — tap the model (a click that does not drag; dragging
   keeps orbiting), or type x/y/z coordinates in "Add a point by
   coordinates". At least 4 points are required. The new point becomes the
   selected point, so arrow keys nudge it immediately.
4. **Close region** — available once the boundary is valid (closed, at least
   4 points, non-degenerate, no self-intersection). Closing does not save.
5. **Edit** — select any region to edit it:
   - **Move** a point: edit its x/y/z numerically, or select it and nudge it
     with the keyboard.
   - **Insert** a point: the point table has no insert button — add a point
     while the region is open (it appends), or move an existing point.
     (Closed regions accept point moves and deletes; deletes that drop the
     region below 4 points reopen it.)
   - **Delete** a point: `Delete point` in its row.
   - **Hide / Show**: hides the region's overlay and list detail. Hide is
     editor-local display state — it never marks the region dirty and is
     never saved.
   - **Discard**: removes an unsaved region. Saved regions cannot be
     discarded; they are archived instead.
6. **Save draft** — writes a new `draft` version (revision-pinned, audited).
7. **Submit for review** — writes a new `review` version of the same
   geometry. This is the editor's terminal step. A doctor approves it in the
   approval domain; the editor itself never approves.
8. **Delete (archive)** — archives with a mandatory reason code
   (`marked_in_error`, `duplicate_region`, `excluded_from_plan`,
   `administrative_cleanup`, `other_controlled`). Archive never deletes:
   versions and graft-plan pins stay intact, and **Restore** (with a restore
   reason) reverses it. Archived regions cannot be edited until restored.

## Labels and patterns

Regions are identified by label **and** pattern, never by colour alone
(colour-vision deficiency, monochrome print, screen-reader description).

| Region | Label | Pattern |
|---|---|---|
| `frontal_recipient_region` | Frontal recipient | Solid fill |
| `mid_scalp_region` | Mid-scalp | Diagonal hatch |
| `crown_region` | Crown | Dots |
| `left_temporal_region` | Left temporal | Crosshatch |
| `right_temporal_region` | Right temporal | Vertical hatch |
| `donor_rear_region` | Donor rear | Horizontal hatch |
| `donor_left_region` | Donor left | Grid |
| `donor_right_region` | Donor right | Diagonal crosshatch |
| `exclusion_region` | Exclusion | X hatch — excluded from planning |

The 3D overlay draws each region's boundary in its colour **plus** its
pattern name; the panel's screen-reader summary reads label, pattern, point
count, open/closed, visible/hidden, status, and saved revision.

## Keyboard alternative (no pointer required)

The editor is fully operable without a mouse:

- **Add a point**: type x/y/z in "Add a point by coordinates" and press
  `Add point`.
- **Edit a point**: type coordinates directly into its row's x/y/z inputs.
- **Select a point**: its row's `Select` button.
- **Nudge the selected point**: `ArrowLeft` / `ArrowRight` move x,
  `ArrowDown` / `ArrowUp` move y, `PageDown` / `PageUp` move z, by 0.05
  units; hold `Shift` for a 0.25-unit step. Arrow keys are only hijacked
  while focus sits inside the editor panel and not inside a text input,
  so inputs keep native caret movement.
- **Undo / Redo**: `Ctrl/Cmd+Z` / `Ctrl/Cmd+Shift+Z` (or `Ctrl/Cmd+Y`).
  Undo/redo covers drawing and editing (points, close, hide, discard).
  Server actions (save, submit, archive, restore) are append-only version
  transitions and are deliberately not undoable — their reverse is a new
  version or the explicit restore action.
- **All controls are real buttons, selects, and inputs** — Tab order and
  focus work without a pointer.

## Geometry rules

A region is saveable only when it is **closed** and its boundary satisfies:

- 4–128 points, unique ids, order `0..n-1` without gaps (the REGION-001
  database contract, re-checked by the database on save);
- every coordinate inside the model range `[-2, 2]`;
- no two consecutive points coincide;
- non-degenerate: the loop has extent in at least one coordinate plane
  (not all points on one line);
- no self-intersection: the boundary must not cross itself, checked in
  the dominant projection plane (the plane where the loop is most spread
  out).

The editor validates up front and shows the exact reason; the database
re-checks its own contract on save.

## Conflicts

Saves are revision-pinned (optimistic concurrency). If someone else saved
the region first, the save is rejected with `REGION_REVISION_CONFLICT` and
the editor reports "This region was updated by someone else. Refresh the
page and try again." — it never overwrites the newer version and never
pretends the save worked. Re-sending the same save (same idempotency key)
replays the original result instead of creating a duplicate version.

## Versioning, audit, and doctor control

- Every save appends a new immutable version; the previous version stays
  in history and the new version supersedes it (`supersedes_version_id`).
- Every save writes a `region.version_created` audit event; archive and
  restore write `region.archive` / `region.restore` events.
- Only the consultation's assigned, verified doctor can read or write
  regions (`CONSULT-PERM-001`); assistants and other clinics are denied.
- Reads are tenant-scoped: a consultation from another clinic is denied.
- The editor loads **only** regions bound to the selected model package
  (`source_kind 'model'`, `source_reference_id` = package id,
  `source_revision` = geometry revision). Regions saved against another
  package or another source are never re-saved against this one — the
  source binding is part of a version's identity. Switching model packages
  reloads the editor for that package.

## What the editor does not do

- **No auto segmentation.** Nothing infers, suggests, or completes a
  boundary. (AI segmentation stays Deferred as AI-REGION-001/002/003.)
- **No approval.** Submit for review is the last editor step; approval
  lives in the approval domain.
- **No measurement.** Model units are relative, not millimetres. The
  viewer and the editor never measure, diagnose, or approve treatment
  plans; exact physical measurements come from calibrated sources
  (MEASURE-001/002).
- **No silent retraining, no AI final state.** The editor has no model,
  no inference, and no learning loop.

## Files

- `apps/web/src/app/(clinic)/clinic/patients/[patientId]/consultations/[consultationId]/region-editor.ts` —
  pure editor logic: state machine, geometry validation, labels/patterns,
  keyboard steps, save payload, conflict classification (Vitest 28/28).
- `region-editor-panel.tsx` — the panel UI (Vitest 12/12 with mocked
  server actions).
- `region-editor-actions.ts` — server actions: read, save draft, submit
  for review, archive, restore.
- `model-viewer.tsx` — picking (click-not-drag raycast → normalised
  point) and region boundary overlays; `model-viewer-section.tsx` wires
  viewer ↔ editor (Vitest 15/15 + 8/8).
- `packages/database/src/scalp-region.ts` — `readScalpRegions` boundary
  (Vitest 6/6); saves reuse REGION-001 `save_scalp_region`; delete reuses
  the DELETE-001 lifecycle transition.
- `supabase/migrations/20261014111429_region_editor_read.sql` —
  `read_scalp_regions` (doctor-gated, read-only, no audit writes: reads
  are not clinical actions).
- `supabase/tests/database/region_editor.test.sql` — pgTAP plan(21):
  doctor-only read, model-source save, draft → review submit, revision
  conflict, source/frame/geometry rejection, cross-tenant denial,
  idempotent replay. Execution pending on Docker hardware.

## References

- `docs/adr/adr-006-region-capture-experience.md` — accepted 2026-10-14
  (Haris confirmed in chat): app-like 3D model front door; manual region
  marking on the 3D model.
- `docs/TASKS.md` — REGION-002 (Done; pgTAP execution pending on Docker
  hardware), REGION-001 (Done), DELETE-001 (Done).
- `docs/MODEL_VIEWER_GUIDE.md` — viewer states, controls, calibration.
