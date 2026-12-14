# Clinical Decision Log — GraftVision

**Task:** DOC-009 — Resolve clinical decisions
**Maintained:** 2026-10-14
**Status:** In Progress — decided items recorded below; protocol-level items
remain open pending Dr Sheraz (or an approved clinical delegate).

This log records clinical decisions that are actually decided, with evidence
citations, and marks everything else explicitly OPEN. Nothing here is a medical
claim, diagnosis, or regulatory clearance.

## How to read this log

- **DECIDED** — recorded with dated evidence. The decision stands unless a
  dated superseding entry replaces it.
- **OPEN** — not decided. Items needing Dr Sheraz or a clinical delegate are
  labelled as such; nothing OPEN may be treated as approved.

## DECIDED

### CD-001 — Clinical approver

**Decision:** Dr Sheraz (FACE Aesthetic Clinic Lahore) is the initial clinical
approver for GraftVision.

**Evidence:** `docs/TASKS.md` §2 "Initial clinical approver: Dr Sheraz".
Reviews of clinical concepts are performed against synthetic/demo data only —
never real patient data (checklist instructions,
`~/workspace/your_files/graftvision-dr-sheraz-checklist.md`).

**Status:** Decided 2026-09-28 (reconciliation).

### CD-002 — Approved clinical concepts (REGION-001, MEASURE-001, PLAN-002, APPROVAL-002)

**Decision:** On 29 September 2026 Dr Sheraz reviewed and approved the clinical
concepts for `REGION-001` (scalp region map), `MEASURE-001` (measurements),
`PLAN-002` (plan invalidation), and `APPROVAL-002` (doctor approval workflow)
against synthetic/demo data, with five recorded conditions.

**The five conditions:**

1. AI/system suggestions stay distinguished from clinician-approved clinical
   information.
2. Clinical rules, invalidation criteria, and status transitions are versioned
   and centrally controlled.
3. Complete audit trail for clinical changes, invalidations, approvals,
   rejections, and overrides.
4. The treating doctor remains responsible for final clinical review — system
   output is never autonomous clinical judgment.
5. Approval covers clinical concepts only — not model diagnostic accuracy,
   regulatory compliance, or medico-legal suitability.

**Evidence:** `docs/CHANGELOG.md` entry "2026-09-29 — Clinical approval: Dr
Sheraz (FACE Aesthetic Clinic Lahore)…" (five conditions recorded verbatim);
`docs/TASKS.md` status-reconciliation note (§21, 2026-09-29 entry). The signed
checklist photo is held by Haris; the checklist template on file is
`~/workspace/your_files/graftvision-dr-sheraz-checklist.md`.

**Status:** Decided 2026-09-29. Those four tasks are Done. The seven
`AI-PLAN-001…007` prototype tasks remain in Clinical Review (unchanged).

### CD-003 — AI outputs are provisional proposals, never diagnoses

**Decision:** Every AI-assisted output is a provisional proposal — a suggestion
for discussion, never a diagnosis or prediction — until the doctor's formal
approval. There is deliberately **no "approved" status for AI output**; only the
doctor's formal approval counts as approval.

**Evidence:** Checklist Part B (AI-PLAN-001…007) introductory statement and
Section 10 ("AI proposal tracking"); `docs/CHANGELOG.md` 2026-09-28 AI-PLAN
entries ("No diagnosis, no approval semantics, no confidence scores; every
output is labeled provisional/AI-suggested").

**Status:** Decided 2026-09-28/29.

### CD-004 — Doctor-only formal approval

**Decision:** Only a doctor can approve a clinical plan. Any edit after approval
voids it (re-approval required). Rejections require a written reason. The full
approval history (who, when, which version) is preserved and viewable. AI
suggestions a doctor "accepts" remain visibly provisional until formal
approval.

**Evidence:** Checklist Section 4 (APPROVAL-002); `APPROVAL-002` implementation
(pgTAP `doctor_authority.test.sql`); condition C4 of CD-002.

**Status:** Decided 2026-09-29.

### CD-005 — Versioned, centrally controlled clinical rules (closes condition C2)

**Decision:** Clinical rules, invalidation criteria, and status transitions are
versioned in a central registry (`clinical_rule`: platform-scoped, exactly one
effective version per rule key; registration retires the prior version; history
immutable). Rules fail closed when unregistered. Rule payloads are
deliberately unseeded — the platform owner registers them post-deploy.

**Rules registered in implementation:**

- `report-disclosure-v1` — report disclosure classes (REPORT-001)
- `report-share-v1` — patient-safe report share links (REPORT-004)
- `report-pdf-v1` — report PDF rendering (REPORT-003)
- `surgery-transition-v1` — surgery-episode transitions (SURGERY-001)
- `presentation.session_limits` — presentation session limits (PRESENT-002)
- `age-hairline-default-v1-prototype` — provisional age-aware hairline defaults,
  **explicitly pending Dr Sheraz** (see OPEN CD-O4)

**Evidence:** `docs/CHANGELOG.md` 2026-09-29 `APPROVAL-004` entry ("closing Dr
Sheraz's condition C2"); REPORT-001/003/004, SURGERY-001, PRESENT-002 entries.

**Status:** Decided 2026-09-29 (registry and fail-closed pattern); individual
rule *payloads* remain provisional until clinical review (see OPEN items).

### CD-006 — No silent retraining from doctor corrections

**Decision:** Doctor corrections to AI suggestions (AI suggested X, doctor set
Y) are captured in the proposal ledger as feedback data only. That feedback is
never used to silently change the system — only as training data, under
explicit governance.

**Evidence:** Checklist Section 10 (AI-PLAN-007): "Your corrections … are
captured so the system can improve over time … never used to silently change
the system — only as training data"; proposal lifecycle
proposed → accepted / accepted-with-changes / rejected / superseded.

**Status:** Decided 2026-09-29 (concept); ledger implementation per AI-PLAN-007
remains prototype-grade, pending clinical review.

### CD-007 — Complete audit trail for clinical changes (closes condition C3)

**Decision:** Every clinical change, invalidation, approval, rejection, and
override writes audit rows. Report versions are immutable; corrections are
append-only with supersession chains (REPORT-001/005); material-change events
pin rule key + version and the fields that tripped materiality (APPROVAL-004).

**Evidence:** `docs/CHANGELOG.md` 2026-09-29 entries: REPORT-001, REPORT-005,
APPROVAL-004, REPORT-006 (report security gates).

**Status:** Decided 2026-09-29.

### CD-008 — Scope of clinical approval (closes condition C5)

**Decision:** Dr Sheraz's approval is a product clinical-concept review against
synthetic demo data. It is explicitly **not** medical advice, regulatory
approval, medico-legal clearance, or a validation of model diagnostic accuracy.

**Evidence:** Signed-statement text in the checklist ("This is a product
clinical-concept review — not medical advice, regulatory approval, or
medico-legal clearance"); condition 5 of CD-002.

**Status:** Decided 2026-09-29.

## DECIDED 2026-10-15 — approved by Dr Sheraz (signed round-2 packet, evidence docs/approval-packets/dr-sheraz-round2-signed-2026-10-15.jpg; no new conditions; five 2026-09-29 conditions still apply)

### CD-O1 — AI-PLAN-001…007 clinical review

The seven AI-assisted planning prototype tasks (graft-count estimator, donor
assessment, hairline suggestions, 3D viewer, intake/editing, proposal tracking,
report composer) were reviewed by Dr Sheraz against synthetic demo data and
**approved 2026-10-15** (signed round-2 packet, Part B). TASKS.md statuses moved
to **Done**. The five standing conditions still apply: every AI output remains a
provisional proposal until a doctor's formal decision; no AI output may be used
as autonomous clinical judgment.

### CD-O2 — Terminology and zone vocabulary

DOC-009 scope requires deciding clinical terminology (zone names, measurement
names, status vocabulary). The checklist Section 1 items (zone boundaries
reproducible between staff; exclusion-zone concept) were approved as concepts
for REGION-001, but the full terminology set is not yet closed. **Decided:** approved 2026-10-15 by Dr Sheraz.

### CD-O3 — Capture and calibration protocols

What counts as an adequate capture (angles, resolution, lighting), calibration
requirements before measurement, and which skipped measurements block
downstream steps. Checklist Section 2 items were approved as concepts for
MEASURE-001; the operational protocol values are not yet set. **Decided:** approved 2026-10-15 by Dr Sheraz.

### CD-O4 — Graft-estimation formulas and count exceptions

The estimation formulas, their assumptions, and the exceptions (when counts do
not apply or are overridden). The provisional rule
`age-hairline-default-v1-prototype` (age bands for hairline defaults, checklist
Section 7) is explicitly pending Dr Sheraz. **Decided:** approved 2026-10-15 by Dr Sheraz.

### CD-O5 — Invalidation-override policy for trivial changes

The checklist (PLAN-002, Section 3) asked whether the doctor should be able to
overrule invalidation for a trivial change. Engineering implemented
`invalidation_override` (doctor-recorded clinical override with mandatory
reason — APPROVAL-004), but the explicit clinical sign-off on the
trivial-change override policy is not recorded. **Decided:** approved 2026-10-15 by Dr Sheraz.

### CD-O6 — Report and presentation content rules

What may appear in patient-safe vs internal reports and in presentation
displays, beyond the disclosure-class mechanics already built (REPORT-001).
Needs Privacy/Clinical approval for patient-facing durations and content
(see DOC-010 log). **Decided:** clinical portion approved 2026-10-15 by Dr Sheraz; privacy-review aspect still pending under DOC-010.

### CD-O7 — Rule payload clinical review

The fail-closed rule *mechanism* is decided (CD-005), but each rule's clinical
*payload* (`report-disclosure-v1`, `report-share-v1`, `report-pdf-v1`,
`surgery-transition-v1`, `presentation.session_limits`) awaits clinical review
before production use. **Decided:** approved 2026-10-15 by Dr Sheraz.
