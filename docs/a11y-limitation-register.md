# Accessibility limitation register (ACCESSIBILITY-003)

Date: 2026-10-14. Companion to `docs/phase-26-a11y-audit.md`.
Principle (UI_UX_GUIDELINES.md §76): where a visual task cannot be made
equivalent, document the limitation, minimise exclusion, provide an assisted
workflow, and include it in accessibility approval rather than claiming
compliance.

## Alternatives shipped in this pass

1. **ScalpViewer 3D scene (AI-planning)** — the canvas mount is exposed as
   `role="img"` with a generated accessible name once the scene loads
   ("Synthetic 3D scalp preview. N zone overlays, hairline variant X. Zones
   shown/hidden, hairline shown/hidden. Camera presets and a text legend
   follow."). The DOM already carries the full text equivalent: the zone
   legend list (labels + source notes), the selected variant label, and the
   synthetic-geometry badge. Core actions have button/keyboard equivalents:
   six named camera presets, zone/hairline layer toggles, auto-rotate, reset
   view, variant switcher. Manual alternative: overlays and variants are data
   records — a doctor can review the same zone labels, source notes, and
   variant labels as text and approve from the structured review panel without
   touching the 3D view.
2. **ModelViewer 3D (real meshes / point clouds)** — viewport has an
   accessible label; status changes (loading/available/expired/failed) are
   announced via `role="status"`; a text `<dl>` summary (mode, engine,
   geometry revision) renders when the static fallback shows; preset views
   (Front/Left/Right/Rear/Top/Crown/Dis…​ seven) are buttons; a "Preview only"
   disclaimer is always visible. Manual alternative: the package summary and
   version line in `ModelViewerSection` carry the provenance as text.
3. **Guided scan capture** — capture angles are text labels with clinical
   guidance; the quality pre-check reports deterministic text reasons
   (IMAGE_TOO_BLURRY, HEAD_OUT_OF_FRAME, …) with retake/override flows; the
   secure preview is now the accessible `Dialog` primitive.
4. **Report PDF** — the render pipeline pins the exact approved report
   version and recomputes a canonical snapshot; reading order follows the
   report's content-block order (title → disclosure → sources → findings →
   plan → approvals → watermark). PDF/UA tagging validation of the generated
   file is NOT yet performed — recorded below.
5. **Charts/LED** — the owner console tables back every chart-like summary
   (clinic table, backup coverage, activity feed) as text; presentation shell
   preserves attribution/disclosure/approval/version state as text.

## Documented limitations (approved-limitation candidates — need review)

| # | Limitation | Minimisation / assisted workflow | Review needed |
|---|---|---|---|
| L1 | Free orbit/zoom/pan inside the 3D canvases is pointer-only; there is no keyboard equivalent for arbitrary camera movement. | Named preset views + reset cover the clinical views; text legend carries the data. | Accessibility + Dr Sheraz: confirm presets suffice for the clinical task. |
| L2 | PDF/UA tagging of generated report PDFs is unverified; reading order is by construction (content-block order), not by tagged-PDF validation. | Screen-reader users can read the same approved report in the web report view, which is fully semantic. | Accessibility + engineering: run a tagged-PDF validator before pilot. |
| L3 | LED/projector low-contrast readability of the presentation shell is code-reviewed only (tokens, distance sizes), not observed on hardware. | Presentation preserves all safety text as text (attribution, disclosure, version, lock state). | Design: observe on a real LED wall/projector. |
| L4 | Anatomical region colours (e.g. frontal `#b45309`, crown `#7c3aed`) are data distinctions; some pairs are close for colour-vision deficiency. | Every region always renders with a text label in legends and panels; meaning never depends on hue alone. | Design/clinical: colour-vision simulation pass on a real device. |
| L5 | Human screen-reader pass over canvas/3D/chart alternatives has not been performed. | Covered by the text equivalents above. | Accessibility: NVDA/VoiceOver/TalkBack pass on devices. |

No limitation above is claimed as compliant; each is recorded as a limitation
with an assisted path, pending the reviews noted. Dr Sheraz's clinical review
of the canvas/3D alternatives (L1) is the outstanding gate for
ACCESSIBILITY-003.
