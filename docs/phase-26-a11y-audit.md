# Phase 26 — Accessibility audit (ACCESSIBILITY-001 / ACCESSIBILITY-002)

Date: 2026-10-14. Auditor: Muse (subagent). Method: static code audit of
`packages/ui` primitives/shells/states/forms and the `apps/web` feature screens
(consultation workspace incl. scan pairing, guided capture, model viewer,
AI-planning 3D viewer, platform console, report panels), plus a computed WCAG
contrast pass over the design tokens. No browser automation, no physical
devices, and no human screen-reader pass were available — see §5 for the
explicitly open device-matrix items.

Target: WCAG 2.2 AA principles (UX-A11Y-001, UI_UX_GUIDELINES.md §76).

## 1. Keyboard / focus / semantics / screen readers (ACCESSIBILITY-001)

### Findings fixed in this pass

1. **Scan-pairing secure preview dialog** (`scan-pairing-panel.tsx`) — was a
   plain `<div role="dialog" aria-modal="true">` with no focus trap, no
   initial focus, no background inertness, and a `trigger` ref that was never
   attached, so focus was never returned. Migrated to the new shared `Dialog`
   primitive (below); the hand-rolled Escape listener was removed because the
   primitive owns it.
2. **`ReopenDialog`** (`reopen-dialog.tsx`) — used a non-modal `<dialog open>`
   (no `showModal()`), so it was not actually modal: no focus trap, no inert
   background; the close button had an `aria-label` but no visible label.
   Rebuilt on the `Dialog` primitive with `DialogTitle` (auto
   `aria-labelledby`), a description (`aria-describedby`), and a `data-autofocus`
   target on the reason select. A visible Cancel button was added.
3. **`HighRiskActionForm`** (`high-risk-action-form.tsx`, platform console) —
   the confirmation `<dialog>` was rendered with the `open` attribute only,
   which is non-modal. It now calls `showModal()` on open (UA-native focus
   trap + top layer + inert background), handles the `cancel` event as a close,
   and falls back to the `open` attribute on engines without `showModal`.
   Initial focus on Cancel and focus return to the opener were already present
   and are preserved.

### New shared primitive: `Dialog` / `DialogTitle` (`packages/ui`)

Implements the UI-FOUNDATION-002 dialog contract:

- `role="dialog"` (or `alertdialog`) with `aria-modal="true"`;
- labelled by `DialogTitle` (auto `aria-labelledby`), or explicit
  `label`/`labelledBy`/`describedBy` props;
- initial focus: `[data-autofocus]` → heading → first focusable control;
- Tab / Shift+Tab cycle inside the dialog (focus trap);
- Escape calls `onClose`; clicking the backdrop calls `onClose`;
- background content (`document.body` children) set `inert` while open;
- page scroll locked while open; focus returns to the opener on close.

Tests: `packages/ui/src/primitives/dialog.test.tsx` — 8/8 pass (labelling,
focus-in, Tab/Shift+Tab trap, Escape close, focus return, inert background,
alertdialog variant, autofocus preference, closed renders nothing).

### Findings verified satisfactory (no change needed)

- **Landmarks/headings**: app shells render `SkipNavigation` + `main#main-content`
  (`shell-main.tsx`); `packages/ui` shell tests assert one page heading.
- **Forms**: `Field` wires `aria-describedby`/`aria-invalid`; `FieldError` supports
  `aria-live` modes; required inputs are marked; labels are programmatically
  associated (implicit or explicit).
- **Notifications/errors**: `InlineMessage announce` maps to `role="alert"`
  (errors) / `role="status"`; `ErrorState` supports assertive announce;
  action failures in the consultation flows move focus to the message region
  (`ActionMessage` pattern). Route errors (`error.tsx`/`global-error.tsx`) show
  generic copy with a retry button and no sensitive detail.
- **Tables**: all data tables use `<th scope="col">`/`<th scope="row">` and
  `<caption>` (consultation panels, platform console, owner dashboard).
- **3D viewers**: camera presets, layer toggles (`aria-pressed`), and view reset
  are real buttons; the model viewer announces status via `role="status"` and
  ships a text `<dl>` summary fallback; the scalp viewer canvas is now
  `role="img"` with a generated scene summary once loaded (ACCESSIBILITY-003).

### Open items (ACCESSIBILITY-001)

- Human screen-reader pass (NVDA/JAWS/VoiceOver/TalkBack) over the critical
  journeys — needs real devices/software; recorded in the device matrix (§5).
- The scan-capture guided screen relies on camera/file input labels; verified
  by code only.

## 2. Contrast / non-colour / zoom / touch / motion (ACCESSIBILITY-002)

### Contrast evidence (computed, WCAG 2.x relative-luminance)

All pairs below are resolved token values from `packages/ui/src/styles/tokens.css`.

| Pair | Ratio | Target | Result |
|---|---|---|---|
| text-primary / surface | 14.72:1 | 4.5:1 | PASS |
| text-primary / background | 13.61:1 | 4.5:1 | PASS |
| text-secondary / surface | 8.02:1 | 4.5:1 | PASS |
| text-muted / surface | 5.73:1 | 4.5:1 | PASS |
| link (clinical-700) / surface | 7.53:1 | 4.5:1 | PASS |
| white / brand-primary button | 7.53:1 | 4.5:1 | PASS |
| success text / surface | 8.64:1 | 4.5:1 | PASS |
| warning text / surface | 8.06:1 | 4.5:1 | PASS |
| error text / surface | 8.06:1 | 4.5:1 | PASS |
| information text / surface | 8.76:1 | 4.5:1 | PASS |
| restricted text / surface | 9.65:1 | 4.5:1 | PASS |
| patient-safe text / surface | 9.08:1 | 4.5:1 | PASS |
| internal text / surface | 10.99:1 | 4.5:1 | PASS |
| disabled text / surface | 5.31:1 | 4.5:1 | PASS (disabled exempt, still passes) |
| focus indicator (teal) / surface | 6.37:1 | 3:1 (UI) | PASS |

Reproduction: `/tmp/contrast-check.mjs` (run with `node`).

### Non-colour cues — verified by code

- Statuses are never colour-only: `InlineMessage` and `StatePanel` render a text
  marker glyph (`!`/`✓`/`i`) plus a text title; badges (`status-badge`,
  `approval-badge`, `privacy-badge`, `patient-safe-badge`, `ai-assisted-badge`,
  `restricted-badge`) render text labels; anatomical region colours always
  appear beside text labels in legends.
- Invalid form fields pair `aria-invalid` with a text error, not a red border alone.

### Zoom / reflow

- Added a responsive `viewport` export (`width=device-width, initialScale=1`,
  zoom NOT disabled) in `apps/web/src/app/layout.tsx` so 200% pinch zoom stays
  usable on mobile.
- Layouts use fluid grids and the consultation context becomes non-sticky below
  48rem; verified by code only. 200% zoom reflow on real devices is open (§5).

### Touch

- `--gv-touch-target-minimum: 2.75rem` (44px) is enforced on buttons,
  icon buttons, switches, and choice controls (`primitives.css`). Verified by
  code only; physical touch verification is open (§5).

### Motion

- `prefers-reduced-motion: reduce` disables transitions/animations and forces
  `scroll-behavior: auto` globally (`foundations.css`); motion is only applied
  under `no-preference`.
- `ScalpViewer` auto-rotate stays off under reduced motion (state + API gate);
  `ModelViewer` auto-rotate defaults off and respects the media query.

### Forced colours

- `:focus-visible` gets a high-contrast outline and keyed components remap
  borders to `CanvasText`/`Mark` under `forced-colors: active`.

## 3. Zoom/touch/device notes

200% zoom reflow, real touch targets, and LED/projector conditions are
code-verified only; physical verification is tracked in §5 and in the
limitation register (`docs/a11y-limitation-register.md`).

## 4. Test evidence

- `packages/ui` full suite: see background run result (Vitest); new
  `dialog.test.tsx` 8/8 pass; package `tsc --noEmit` clean; ESLint
  `--max-warnings 0` on touched files (see background run result).
- `apps/web` touched areas: `reopen-dialog.test.tsx` 2/2 (new),
  `high-risk-action-form.test.tsx` 1/1, `ScalpViewer.test.tsx` 12/12
  (1 new a11y test), scan-pairing-panel covered by the `Dialog` primitive tests.
- pgTAP: none applicable to this phase (no schema changes); execution on
  Docker-capable hardware remains pending per convention.

## 5. Device matrix — OPEN (needs physical hardware)

| Item | Target | Status |
|---|---|---|
| Keyboard-only run of critical journeys (consultation, scan pairing, approval, report share) | Desktop browser | OPEN — needs human run |
| NVDA + Chrome / JAWS + Edge screen-reader pass | Windows desktop | OPEN |
| VoiceOver + Safari | iPhone/iPad | OPEN |
| TalkBack + Chrome | Android phone | OPEN |
| Touch target audit + 200% zoom reflow | Phone + tablet | OPEN |
| Reduced-motion + forced-colours observation | Desktop OS settings | OPEN |
| Low-contrast LED / projector readability (presentation shell) | LED wall / projector | OPEN |
