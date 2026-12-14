# ADR-006 — Region capture experience: app-like 3D model front door

**Status:** **accepted — confirmed by Haris in chat 2026-10-14**
**Date:** 2026-10-14
**Confirmed:** 2026-10-14 — Haris confirmed this ADR in chat ("fix everything").

## Summary

The scalp-analyser experience opens into an **app-like 3D model experience**:
the model opens up large and legible, is accurate to the captured data, and is
easy to move, zoom, and play with — built to a professional competitor-app
standard. For v1, the 3D surface comes from **direct iPhone-LiDAR mesh upload**
(the MODEL-001/002/003 pipeline, already Done); true photo→3D reconstruction is
explicitly deferred to Phases 31–33. Manual region marking continues to work
with this direction: region work happens against the 3D model and the guided
capture photos, not as a separate 2D-only canvas editor.

## Context

REGION-002 ("Implement manual region editor") is Blocked on the missing
UI-canvas ADR decision: REGION-001 (the versioned scalp-region domain) is Done
and clinically approved (Dr Sheraz, 2026-09-29), but the team had no agreed
experience for how a user draws and edits regions.

On 2026-10-07 Haris reviewed the competitor research and the working
`~/workspace/scalp-analyzer-v2.html` prototype and overruled the pending A/B/C
UI-canvas choice with a clear direction: the analyser should open into an
app-like 3D model experience — open up, accurate, easy to move/zoom/play with,
at professional competitor-app standard.

Competitor research (2026-10-07, project record) converged on seven UX
patterns present across the professional tools (TrichoLAB 3D Transplanner,
Force HT, ScalpScan.AI, FUE-GEN 3D Simulator, KE-Bot, AFS 3D):

1. **Guided capture** — fixed-angle capture flow so models and comparisons are repeatable
2. **Before/after comparison** — same-view comparison over the patient journey
3. **Named preset views** — Front / Top / Crown / Left / Right / Donor camera presets with smooth transitions
4. **Graft calculator tied to measured area** — per-zone graft estimates derived from measured area, shown as a range
5. **Clinician-controlled "not a promise" framing** — estimates framed as planning aids for discussion; the surgeon makes the final call
6. **Exportable report** — a report artefact (values, stage, assumptions) exportable from the planning session
7. **Norwood overlay** — hair-loss staging in the shared clinical language (Norwood scale)

All seven are embodied in the `scalp-analyzer-v2.html` prototype: 7 guided
capture photos, camera-preset chips, per-zone graft calculator with a
"Range ±12%: … · planning estimate, not a promise" total, clinician-controlled
disclaimers, an exportable report tab, and the Norwood stepper.

The v1 3D supply chain already exists: MODEL-001 (direct GLB/glTF upload with
dependency-free validation, private clinical storage, SHA-256 provenance),
MODEL-002 (accessible viewer: orbit/zoom/pan, named presets, layer toggles,
text fallbacks, reduced-motion behaviour), MODEL-003 (version-bound
screenshots and patient-safe model projection). Reconstruction stays behind
the disabled COLMAP proof-of-concept flag — direct uploads never fabricate
reconstruction-pipeline rows (`docs/MODEL_SUPPORT_MATRIX.md`).

## Options considered

| Option | Benefits | Risks |
|---|---|---|
| **3D-app front door (proposed)** | Matches Haris's product direction; competitors' converged pattern; reuses the Done MODEL-001/002/003 pipeline; Norwood + guided capture give a shared clinical language; regions can be painted/edited on the model | Needs a region-on-3D editing interaction (revised REGION-002 scope); WebGL/device support must be verified on real hardware; more engineering than a flat canvas |
| Manual 2D region editor first (REGION-002 as originally scoped) | Smaller, fastest to build; familiar draw/close/edit/move interaction | Doesn't match the product direction Haris set; risks rework when the 3D experience arrives; two region-editing UIs to reconcile |
| Wait for true photo→3D reconstruction (Phases 31–33) | "Real" model without a LiDAR device | Reconstruction quality is unproven (deferred R&D); blocks REGION-002 indefinitely; no v1 experience at all |

## Decision

Record Haris's 2026-10-07 direction as the standing architecture decision,
confirmed by Haris in chat on 2026-10-14:

1. The analyser opens into the **app-like 3D model experience** described above.
2. The v1 model source is **direct iPhone-LiDAR mesh upload** via MODEL-001/002/003.
3. The **seven converged UX patterns** are the experience checklist for the analyser surface.
4. **True photo→3D reconstruction remains deferred to Phases 31–33** (AI-REGION-001/002 are Deferred; the COLMAP proof-of-concept stays behind its disabled flag).
5. REGION-002's scope is re-aimed: manual region marking happens **on the 3D
   model and guided capture photos** (paint/tap zones on the model, verify
   against the 7 capture views), not as a standalone 2D canvas editor.
   Haris confirmed this ADR in chat on 2026-10-14, unblocking REGION-002;
   its status is recorded in `docs/TASKS.md`.

## Consequences

- **Positive:** one coherent region-capture experience aligned with the product
  owner's direction; the Done model pipeline is put to work immediately;
  guided capture + Norwood give region marking a repeatable clinical frame;
  no parallel 2D editor to reconcile later.
- **Negative:** REGION-002's original acceptance criteria (2D canvas
  draw/close/edit/move/undo) must be rewritten for 3D interaction at task
  start; device/WebGL verification stays an open item pending physical
  hardware; accessibility alternatives for the 3D interaction must stay
  equivalent (ACCESSIBILITY-003 L1 — Dr Sheraz's review gate).
- **Migration path:** if true photo→3D reconstruction lands in Phases 31–33,
  it feeds the same `scalp_model_package` pipeline as a new `source_kind`;
  the experience surface is unchanged.

## Security and privacy implications

- **Private clinical storage:** 3D model uploads are private clinical artefacts
  (MODEL-001): never exposed to the browser except via short-lived signed
  URLs; SHA-256 provenance and version binding (`geometry_revision`) keep
  screenshots and plans tied to the exact model version (MODEL-003).
- **Disclosure classes:** internal overlays and measurement detail never enter
  patient-safe projections — the report composer (AI-PLAN-006) and report
  gates (REPORT-006) structurally separate provisional/internal content from
  patient-safe output.
- **Fail-closed measurement:** model rendering never grants measurement
  authority — exact final physical measurements still require calibrated
  sources (REGION-001/MEASURE-001 clinical rules, Dr Sheraz-approved).
- **Privacy:** no model data leaves the tenant; no external reconstruction
  service is used in v1, so no patient geometry goes to a third party.
- **Device surface:** iPhone-LiDAR upload introduces a new capture device —
  the supported device matrix and local-draft cleanup policy remain open
  decisions (PRD, SECURITY §117); capture devices are clinic-managed and
  drafts must not linger on them.

## Status

**accepted — confirmed by Haris in chat 2026-10-14**

REGION-002 is unblocked by this confirmation; its implementation follows the
re-aimed scope in the Decision above.

## References

- `docs/TASKS.md` — REGION-002 (unblocked by this confirmation), MODEL-001/002/003 (Done), AI-REGION-001/002 (Deferred)
- `docs/MODEL_SUPPORT_MATRIX.md` — accepted formats (GLB v2 / self-contained glTF 2.x), validation limits, `direct_upload` provenance
- `docs/MODEL_VIEWER_GUIDE.md` — viewer behaviour, presets, accessibility fallbacks
- `docs/AI_ASSISTED_PLANNING.md` — AI boundaries; provisional labelling; no AI final state
- `docs/a11y-limitation-register.md` (L1–L5) — canvas/3D alternative limits
- `docs/adr/README.md` — ADR conventions
- `~/workspace/scalp-analyzer-v2.html` — prototype embodying the seven converged patterns
