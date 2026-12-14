# 3D Model Viewer Guide (MODEL-002)

The consultation workspace's 3D viewer (`model-viewer.tsx`) is a **visual
preview only**. It has no measurement authority: distances, areas, and graft
counts used in clinical work come from calibrated measurement records
(MEASURE-001/002), never from this view.

## Viewer states

| State | What the user sees |
|---|---|
| `idle` | "Model preview has not been loaded." Nothing is fetched until the doctor clicks **Load model**. three.js is loaded lazily at that point, keeping the page SSR-safe. |
| `loading` | "Loading model preview." The artifact is fetched through the signed-URL route. |
| `available` | The interactive scene: orbit (drag), zoom (wheel / pinch), pan (right-drag or arrow keys), plus the control bar. |
| `denied` | "Model access is not available." The doctor is not authorised for this package. No storage location is disclosed. |
| `expired` | "Model access expired." The signed URL lapsed; **Refresh preview** re-fetches. |
| `failed` | "The model could not be displayed safely." **Retry** is offered. |
| `unsupported` | "This model format is not supported in the viewer." The load button is disabled; nothing is fetched. |
| `noWebgl` | "3D preview is not available: this device or browser does not support WebGL." The static fallback below remains available. |

### Static fallback

Whenever the scene cannot mount (`denied`, `expired`, `failed`,
`unsupported`, `noWebgl`), the viewer shows a static fallback panel with
the package summary — model type, engine name/version, geometry revision —
so the doctor still knows *what* the package is without the 3D scene. The
fallback never fetches model bytes.

### Version state

Above the viewport the section shows the bound version line, e.g.
`Surface Mesh · direct-upload-v1 1.0.0 · revision 3`. Screenshot candidates
(MODEL-003) bind to this engine version and geometry revision, so a
screenshot always identifies the exact model version it was taken from.

### Calibration state

- Direct uploads (`direct-upload-v1`): **not calibrated** — the section
  states "Calibration: not calibrated — model units are relative, not
  millimetres." The viewer must never be read as a measurement tool.
- Reconstruction packages: calibration metadata lives in the reconstruction
  manifest, not in the viewer; the viewer shows no calibration claim for
  them either.

## Controls

- **Rotate**: left-drag (touch: one finger)
- **Zoom**: mouse wheel / pinch
- **Pan**: right-drag, or **arrow keys** (keyboard focus anywhere on the page)
- **Fit to view** / **Reset camera**: reframe from the model's bounding box
- **Preset views**: Front, Left, Right, Rear, Top, Crown, Donor — smooth
  camera flights that yield to manual interaction
- **Wireframe** (meshes) / **Point size** (point clouds)
- **Auto-rotate**: disabled automatically when the OS reports
  `prefers-reduced-motion`
- **Fullscreen**: inline convenience; failure keeps the inline viewer

All controls are native buttons/inputs, keyboard-focusable, with pressed
state (`aria-pressed`) on toggles. Status changes are announced through an
`aria-live="polite"` region.

## Reduced motion

When `prefers-reduced-motion: reduce` is set, auto-rotate is forced off even
if the toggle is on. Preset-view camera flights still run (they are
user-initiated, single, and brief); manual interaction cancels a flight
immediately.

## WebGL / device support

WebGL2 is preferred; WebGL1 is the fallback. When neither context can be
created, the viewer enters the `noWebgl` state instead of crashing.

| Environment | Status |
|---|---|
| Desktop Chrome / Edge / Firefox / Safari | Supported (mouse + keyboard + touch) |
| iPhone Safari (LiDAR export source) | **Pending physical hardware verification** |
| Android Chrome | **Pending physical hardware verification** |
| No WebGL | Static fallback only |

Real-hardware verification items stay open — no physical-device testing has
been performed. See `docs/MODEL_SUPPORT_MATRIX.md` for the format matrix.

## Failure handling

- Artifact fetch fails (401/403) → `denied`, no storage details in the UI.
- Signed URL expired → `expired`, with an explicit refresh action.
- Loader throws (corrupt bytes, GPU failure) → `failed`, with retry.
- WebGL scene is fully disposed on unmount (geometries, materials,
  renderer, controls, resize observer, key listeners).

## Clinical safety rules

1. The viewer never presents measurements as authoritative. The disclaimer
   "Preview only — this viewer does not measure, diagnose, or approve
   treatment plans." renders on every mount.
2. AI proposal layers and doctor annotation drafts are UI overlays, not part
   of the model; they are excluded from patient-safe screenshot views
   (MODEL-003, `docs/MODEL_DISCLOSURE.md`).
3. No silent retraining: nothing viewed here feeds a model.

## Region editing (REGION-002, ADR-006)

When a model package is selected, the manual region editor sits below the
viewer. A click that does not drag raycasts into the model and places a
boundary point in the open region (dragging keeps orbiting); each saved
region renders as a coloured boundary overlay in its pattern. Full
workflow, labels/patterns, geometry rules, keyboard alternative, and
conflict handling: `docs/REGION_EDITOR_GUIDE.md`. The viewer itself never
measures — coordinates are manual markings on a relative-scale model, not
millimetres.
