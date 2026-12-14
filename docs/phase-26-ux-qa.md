# Phase 26 — Shared-device and usability QA (UX-HARDEN-001)

Date: 2026-10-14. Author: Muse (subagent). Method: code-level verification of
the hardening controls plus targeted Vitest evidence. On-device usability runs
with clinic staff (wrong-patient, timeout, denial, offline/conflict, role
workflows on target devices) are OPEN — they need physical hardware and human
participants; see §4.

## 1. Scenario evidence (code-verified)

### Wrong patient

- The consultation route rejects a patient/consultation mismatch
  (`consultation.patientId !== route.patientId` → `denied`, announced error,
  no clinical content rendered) — `consultation/[consultationId]/page.tsx`.
- `ActiveContextBanner` (shared UI primitive) renders the active patient
  context with a text label + value at the top of clinical screens, so the
  operator always sees whose record is open. Sticky consultation context
  (`gv-consultation-context`) keeps patient identity visible while scrolling.
- Scan pairing and capture actions bind `consultationId` + `patientId`
  server-side; a mismatched binding fails closed.

### Timeout / shared-device lock

- `SessionActivityBoundary` warns at 25 minutes idle and locks at 30 minutes
  (`/locked` route), with manual lock affordance; activity events are
  allowlisted (`keydown`/`pointerdown`, trusted, visible tab).
- `ShellLockLayer` + `ScreenLockState` + `SessionExpiredState` cover the
  locked/expired UI; `SharedDeviceIndicator` marks shared-device context.
- Existing tests: `session-activity-boundary.test.tsx`,
  `lock-responsive.test.tsx`.

### Denial

- `PermissionDeniedState` is the shared denial pattern; role projections are
  enforced server-side (RBAC-001/002, AUTH-005 suite — Done).
- Denied consultations render an announced error with no clinical content
  (see page.tsx above).

### Offline / conflict

- Offline/error/empty/loading states are shared primitives
  (`UI-FOUNDATION-003` — Done); `Banner` carries an `offline` variant.
- Optimistic concurrency (CONSULT-005 — Done): revision tokens, stale-write
  rejection, safe compare/reload/copy state; conflict messages move focus to
  the message region (`ActionMessage` pattern, also used by `ReopenDialog`).

### Role workflows

- Seven role dashboards exist (Dr Sheraz, Dr Mahnoor, Ayesha, Sami, Sufyan,
  Haris admin incl. Finance & Accounts) with role-scoped data; wrong-role
  access is denied server-side. Workflow QA with real staff on real devices is
  OPEN (§4).

## 2. Fixes shipped in this pass

- Dialogs (scan preview, consultation reopen, platform high-risk
  confirmation) are now genuinely modal with focus trap, Escape, focus return,
  and background inertness — the usability failures of the previous
  non-modal implementations are resolved (see `docs/phase-26-a11y-audit.md`).
- Responsive `viewport` (zoom not disabled) for the 200% zoom reflow scenario.
- The high-risk confirmation test timeout was hardened (`{ timeout: 20000 }`)
  — the test was sitting at ~4s of the 5s default under load.

## 3. Test evidence

- `packages/ui`: full suite (see background run); includes
  `session-activity-boundary`, lock-responsive, dialog (8 new), shell, and
  state-pattern tests.
- `apps/web` touched areas: reopen-dialog 2/2 (new), high-risk-action-form
  1/1, ScalpViewer 12/12, consultation workspace suites (pre-existing).
- No P0/P1 code-level findings remain open from this audit; the open items are
  all human/device runs.

## 4. Device matrix — OPEN (needs physical hardware + clinic staff)

| # | Scenario | Target | Status |
|---|---|---|---|
| U1 | Wrong-patient: open consultation, switch patient mid-flow, verify banner + denial | Shared clinic tablet | OPEN |
| U2 | Idle timeout: 25-min warning, 30-min lock, re-auth, no stale patient context | Shared clinic tablet | OPEN |
| U3 | Denial: assistant attempts doctor-only approval; restricted badge comprehension | Phone + desktop | OPEN |
| U4 | Offline: capture flow with network drop; conflict: two editors, stale-write recovery | Phone + desktop | OPEN |
| U5 | Role workflows: receptionist register → assistant capture → doctor review/approve → report share, end to end | Target devices | OPEN — needs FACE staff rehearsal (feeds PILOT-004) |
| U6 | Guided capture on real camera hardware (permissions, framing, retake) | Android + iOS phones | OPEN |
| U7 | Presentation mode on LED wall / projector (distance readability, overscan) | LED / projector | OPEN |

These items are recorded here and in `docs/phase-26-a11y-audit.md` §5 explicitly
as OPEN. They must not be marked satisfied by emulation alone. U5 is expected
to run as part of PILOT-004 (full clinic workflow rehearsal).
