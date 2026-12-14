# GraftVision — AI-Assisted Planning Prototype

## Document status

Product-owner-authorized prototype scope. Defines three prototype tasks
(AI-PLAN-001/002/003) in Phase 32 (post-MVP AI). This document authorizes
prototype implementation only: no clinical-validity claims, no autonomous
clinical decisions, synthetic data only. It does not replace clinical review
(TASKS.md §15) or the AI Roadmap stage gates.

## 1. Goal

Give the doctor AI-assisted starting points for surgical planning, in the
owner's words: (1) estimated graft counts, (2) front hairline design
ideas/suggestions, (3) donor-area assessment — where the doctor always
reviews afterward and the outcome is correct, edit, or reject.

Standing rule (docs/AI_ROADMAP.md, PRODUCT_PRINCIPLES.md AI-PRINCIPLE-001,
DOCTOR-PRINCIPLE-001/002): AI output is ALWAYS provisional. Nothing
AI-generated becomes clinical state without an explicit doctor decision.
AI may suggest, estimate, and highlight; it may never diagnose, approve,
finalize a plan, or guarantee an outcome.

## 2. Proposed tasks

| Task | Title | Depends on |
|---|---|---|
| AI-PLAN-001 | Deterministic graft-count estimator producing a preliminary graft range | REGION-001 (region versions), MEASURE-001 (calculated measurements) |
| AI-PLAN-002 | Provisional donor-area capacity assessment | MEASURE-001 |
| AI-PLAN-003 | Hairline design suggestion variants derived from AI-MAP geometry | AI-MAP-002C (landmark/curve proposals), model-annotation draft curves |

All three are prototype-grade: formula-driven estimates and geometric
variants, not trained clinical models. "AI-assisted" here means the ONNX
landmark/curve pipeline (AI-MAP) supplies geometry and deterministic,
doctor-adjustable clinical formulas produce the estimates.

## 3. Architecture

### 3.1 Pure calculation library — `packages/database/src/ai-planning/`

No database access. Deterministic, side-effect-free functions with
explicit assumption records:

- `graft-estimator.ts` — `estimateGraftRange(input)`: per recipient region,
  `areaCm2 × densityFuPerCm2 × methodYield × coverageFactor`, summed to a
  total and widened to a range by `± uncertainty`. Rounded coarsely
  (nearest 50 grafts, min rounded down, max rounded up) per
  MEASURE-PRINCIPLE-001 (never fabricate precision). Every input is
  doctor-adjustable; defaults are conservative prototype assumptions,
  recorded — not hidden.
- `donor-assessment.ts` — `assessDonorCapacity(input)`: per donor zone,
  `safeAreaCm2 × densityFuPerCm2 × (1 − miniaturizationRatio) × safetyFactor`,
  summed to a provisional harvestable range. Carries stated limits
  (excludes prior scarring/depletion; doctor must confirm laxity and
  miniaturization).
- `hairline-suggestions.ts` — `suggestHairlineVariants(baseCurve)`:
  takes AI-MAP/annotated `proposed_hairline` (or `current_hairline`) control
  points and returns labeled variants (e.g. `conservative`, `balanced`,
  `lowered`) as geometric offsets in normalized coordinates. Each variant
  is an *illustrative suggestion — not a prediction of outcome*
  (CLINICAL-PRINCIPLE-002).
- `labels.ts` — single source of provisional UI strings, e.g.
  `AI_SUGGESTION_BADGE = "AI suggestion — provisional, doctor review required"`,
  `ILLUSTRATIVE_SUGGESTION_NOTE = "Illustrative suggestion — not a prediction of outcome."`
- `types.ts` — shared input/output/provenance types. All output types are
  named `Preliminary*`, `Provisional*`, or `*Suggestion`; there is no
  `Final*` or `Approved*` type in this module.

Region classification (recipient vs donor) uses a default role map over the
REGION-001 codes with a per-call `regionRoles` override — the formula never
hardcodes clinical taxonomy; the caller (doctor-driven UI) owns it.

### 3.2 Proposal ledger — new migration `ai_planning_proposals`

New clinic-owned tables, RLS forced deny-all, SECURITY DEFINER functions
with pinned search path (mirror `20260928125718_approval_domain.sql`):

- `ai_planning_proposal` — envelope: `kind`
  (`graft_estimate` | `donor_assessment` | `hairline_suggestion`),
  `status`
  (`proposed` | `accepted` | `modified` | `rejected` | `imported` | `superseded`),
  `assumptions` (JSONB, full formula inputs), `provenance` (JSONB:
  pipeline, pipeline_version, formula, formula_version, adapter,
  adapter_version, model_name, model_version, artifact_checksum,
  input_contract, generated_at), `input_ref` (JSONB: source region version
  ids, AI-MAP proposal id, …).
- `ai_planning_proposal_item` — line items: ranges (`value_min`,
  `value_max`, `unit_code`) or curve variants (`curve_points` JSONB); every
  item carries a `display_note` with the provisional labeling.
- `ai_planning_proposal_decision` — one decision per proposal:
  `accepted` | `rejected` | `modified`, deciding doctor identity, reason,
  `modified_values` (doctor corrections; the original suggestion is
  preserved per AI-PRINCIPLE-003).
- `ai_planning_proposal_import` — links a proposal to the clinical records
  its import created (measurement version ids, curve version ids).
- `ai_planning_idempotency`.

Functions: `propose_ai_planning` (clinic member), `decide_ai_planning_proposal`
(**Doctor authority asserted**, mirrors approval domain),
`mark_ai_planning_proposal_imported` (Doctor only; requires a prior
accepted/modified decision — rejected proposals can never import).

The migration MUST NOT copy the REGION-001 taxonomy (isolation boundary,
same rule as the MEASURE-001 migration): regions are referenced by version
id only.

### 3.3 TypeScript boundary — `proposal.ts`

- `proposeAiPlanning(tx, input)` → calls `propose_ai_planning`; stores the
  pure-library output (ranges/variants + assumptions + provenance).
- `decideAiPlanningProposal(tx, input)` → calls `decide_ai_planning_proposal`
  (accepted/rejected/modified + reason + optional corrections).
- `importAiPlanningProposal(tx, input)` → orchestrates, in one tenant
  transaction: (1) verify a prior accepted/modified decision exists;
  (2) for estimate items, call existing `saveMeasurement` with
  `sourceKind: "calculated"`, `measurementStatus: "preliminary"`,
  `methodCode: "ai-plan-graft-estimator"` / `"ai-plan-donor-assessment"`,
  pinned `methodVersion`, `precisionLabel: "preliminary-range"`,
  `calibrationState: "not_applicable"`, and `sourceRegionVersionId` set;
  (3) for accepted hairline variants, call existing `saveModelCurve`
  with `curveCode: "proposed_hairline"` into the caller-supplied draft
  annotation package; (4) call `mark_ai_planning_proposal_imported`
  linking created version ids.
- `readAiPlanningProposal(tx, input)` — read model for the review UI.

### 3.4 Why not APPROVAL-002 `submitApproval` for AI proposals

APPROVAL-002 is the *clinical approval* path: submit → approve/reject/amend
by a Doctor, producing final clinical state. An AI proposal is pre-clinical;
routing it through `submitApproval` would conflate "the doctor looked at a
suggestion" with "the doctor approved a clinical version". Instead:

- AI suggestion gating reuses the **AI-MAP pattern**: proposal →
  recorded doctor decision (accepted/modified/rejected) → import to
  **draft/preliminary** records only.
- When the doctor finalizes a plan built from imported drafts, the normal
  planning flow submits it through **APPROVAL-002** (`submitApproval` →
  `approveApproval`). No parallel approval path is invented; the approval
  domain remains the single place where clinical finality happens.

## 4. Data flow (graft estimate example)

1. Doctor (or staff, preparing) opens planning for a consultation; recipient
   region areas come from REGION-001 region versions (or doctor-entered).
2. `estimateGraftRange` runs with doctor-visible/-editable assumptions
   (densities, method, uncertainty).
3. `proposeAiPlanning` stores the proposal: ranges + assumptions +
   provenance. Status `proposed`. UI shows the provisional badge.
4. Doctor reviews: **accept**, **modify** (edit any assumption/value, original
   preserved), or **reject** (with reason). Recorded with doctor identity.
5. On accept/modify, `importAiPlanningProposal` writes a **preliminary**
   calculated measurement (`preliminary_graft_range`, unit `graft_count`).
   Status `imported`.
6. The measurement feeds the draft planning package; formal approval later
   goes through APPROVAL-002. The AI estimate never becomes a final value
   on its own.

## 5. Doctor-gating rules (normative)

1. Every AI output is created with status `proposed` and provisional
   labeling; no code path writes AI output directly to clinical state.
2. Only a verified Doctor (asserted in the DB function, same pattern as
   the approval domain) may record a decision.
3. Only `accepted`/`modified` proposals may be imported; `rejected`
   proposals are terminal and can never import.
4. Import writes **only** `preliminary` measurements and **draft** curves.
5. Doctor corrections are preserved alongside the original suggestion
   (AI-PRINCIPLE-003); silent replacement is prohibited.
6. Manual planning remains fully available with AI disabled
   (FALLBACK-PRINCIPLE-001).

## 6. Explicit non-goals

- No clinical-validity, accuracy, or outcome claims of any kind.
- No autonomous decisions: no auto-accept, no auto-import, no background
  finalization.
- No confidence scores or survival predictions (not computed; would
  fabricate precision).
- No real-patient data: synthetic fixtures only.
- No changes to the four clinical-review tasks' implementations, the
  approval domain, or the AI-MAP worker contract.
- Formula defaults are prototype placeholders, not clinical guidance;
  every default is overridable and labeled.

## 7. Rework risks

- REGION-001 and MEASURE-001 are in clinical review. If Dr Sheraz changes
  the region taxonomy or measurement semantics, the estimator's default
  role map, method codes, and assumption shapes must be revised. Mitigation:
  taxonomy is referenced by id (never copied into the migration); the role
  map is a labeled prototype default with per-call override.
- The ONNX model is synthetic/prototype-grade; hairline variants derived
  from its curves inherit that limitation and must keep the illustrative
  labeling until a validated model exists.
- pgTAP execution evidence is pending on the owner's MacBook (no Docker in
  this environment); the SQL is written but unexecuted here.

## 8. Acceptance

- Deterministic: same inputs → same outputs (unit-tested).
- Every AI output carries provenance and provisional labeling (static
  verifier `tooling/verify-ai-planning-policy.mjs`).
- Doctor decision is required before any import (decision-gating tests;
  DB function asserts Doctor authority).
- Rejected proposals cannot import (negative test).
- Import writes only preliminary/draft records (assertion tests).
- `prettier`, `eslint --max-warnings 0`, `tsc`, `vitest`, and relevant
  policy verifiers pass; pgTAP runs on the MacBook.

---

# Part B — Expanded owner spec: end-to-end AI-assisted planning (v2)

Supersedes the narrower Part A brief where they differ. Owner-directed
sequence: required-data form → estimators (graft numbers, cm² areas) →
zone-overlay model → 3D viewer → manual-edit UI → approval/report →
feedback capture.

## 9. Proposed tasks (extended)

| Task | Title | Depends on |
|---|---|---|
| AI-PLAN-001 | Deterministic graft-count estimator + bald-area cm² reporting | REGION-001, MEASURE-001 |
| AI-PLAN-002 | Provisional donor-area capacity assessment | MEASURE-001 |
| AI-PLAN-003 | Age-aware hairline design suggestion variants | AI-MAP-002C, model-annotation draft curves |
| AI-PLAN-004 | 3D scalp viewer + AI zone overlays (donor / implantation / hairline) | AI-PLAN-001/002/003, reconstruction placeholder geometry |
| AI-PLAN-005 | Required-data intake form + full manual-editing UI | AI-PLAN-001/002/003 |
| AI-PLAN-006 | Approval→report composer (AI summary vs doctor record, distinguished) | AI-PLAN-003, APPROVAL-002 |
| AI-PLAN-007 | Doctor-correction feedback capture (learning loop, training-data only) | AI-PLAN-001/002/003 |

## 10. Required data before designing (AI-PLAN-005)

A pre-design input step captures: patient age (**required**, 18–90 —
drives age-aware hairline defaults), recipient region areas (cm², from
REGION-001 versions or doctor-entered), target densities per region, method
(FUE/FUT), uncertainty; donor inputs: safe area, density, miniaturization
ratio per donor zone. No estimate or suggestion step runs without age +
areas. All fields doctor-editable with honest validation errors.

## 11. Age-aware hairline rules (AI-PLAN-003 extension)

Prototype defaults encoding the standard principle of age-appropriate,
conservative hairline design in younger patients with likely progressive
loss. **Provisional — pending Dr Sheraz validation.** Rule id
`age-hairline-default-v1-prototype`:

- Age < 25: default variant `conservative`; `lowered` flagged
  "not recommended at this age — discuss future loss".
- Age 25–35: default `balanced`.
- Age 36–50: default `balanced`; `lowered` available.
- Age > 50: default `balanced`; `lowered` available with caution note.

Every variant still requires an explicit doctor decision; the rule only
chooses the preselected default and annotates guidance.

**Literature basis (added 2026-09-28).** The *direction* of the rule — extra
caution and conservative hairline design for younger patients — is consistent
with published clinical guidance: hair-transplant practice guidelines
(Journal of Cutaneous and Aesthetic Surgery) advise particular caution with
younger patients because androgenetic alopecia can continue to progress, with
many sources recommending waiting until roughly 23–25 when the pattern is
clearer; the International Society of Hair Restoration Surgery warns that
treating the young patient requires extra caution because future loss is hard
to predict; and multiple clinical overviews recommend conservative,
future-proof hairline design for patients under 25–30 to avoid an unnatural
result as native hair behind the transplanted line recedes. The *specific
band boundaries* (<25 / 25–35 / 36–50 / >50) and the default-variant mapping
are product-owner prototype assumptions, not guideline-derived thresholds,
and remain provisional pending Dr Sheraz's clinical review.

## 12. Graft estimate in numbers + bald area in cm² (AI-PLAN-001 extension)

Estimator output includes an `areaReport`: per-region and total recipient
(bald) area in cm², plus the caller-stated `method` (e.g.
region-boundary planimetry) and `limits` (e.g. uncalibrated areas are
approximate; hair-present vs shaved differences). Value + method + limits
are always presented together; the UI never claims "exact".

## 13. Zone-overlay data model (AI-PLAN-004)

`ai_planning_zone_overlay`: `proposal_id`, `zone_kind`
(`donor_area` | `implantation_area` | `front_hairline`), `label`,
`color` (hex), `opacity`, `boundary_points` JSONB (closed loop, normalized
coordinates), `source_note`. Canonical colors: donor `#2F9E44` (green),
implantation `#1C7ED6` (blue), front hairline `#F08C00` (amber). Overlays
are AI suggestions with the same provisional labeling and decision gating
as other proposal items.

## 14. 3D scalp viewer (AI-PLAN-004)

`apps/web` component `ScalpViewer` (three.js): renders **placeholder**
scalp geometry — visibly labeled
"Synthetic preview geometry — not the patient's reconstructed scalp" —
until the real reconstruction pipeline lands. Orbit rotate + zoom + pan,
zone overlays as translucent meshes, hairline variants as line overlays,
variant switcher, reset view. SSR-safe (dynamic import). Unit tests mock
three.js; geometry math tested directly. The viewer never implies the
placeholder is a reconstruction.

## 15. Full manual editing (AI-PLAN-005)

The doctor can edit **everything**: zone mappings (reassign region
roles), hairline variant control points, graft numbers, densities, and all
assumptions. Edits to a `proposed` proposal create a **superseding**
proposal (old → `superseded`, full history preserved); edits at decision
time are recorded as `modified` with the original preserved. Every AI
value is replaceable; the manual path is never blocked
(FALLBACK-PRINCIPLE-001).

## 16. Approve → report (AI-PLAN-006)

The report composer builds two strictly separated sections:

1. **AI proposal summary (provisional)** — what the AI suggested, its
   assumptions, provenance, and labeling.
2. **Doctor record** — the decision (accepted/modified/rejected + reason),
   final values, and the APPROVAL-002 approval record when the plan is
   formally approved.

The report never mingles AI suggestions with doctor-approved values; the
distinction is structural, not cosmetic.

## 17. Learning loop (AI-PLAN-007)

`ai_planning_feedback`: append-only, per-case versioned records of doctor
corrections — `proposal_id`, `item_id`, `field_name`
(e.g. `graft_range_max`, `hairline_variant`, `density_fu_per_cm2`),
`ai_value` JSONB, `doctor_value` JSONB, `decided_by`, `created_at`.
Explicitly framed as **training-data capture for future model
improvement**. NOT silent auto-retraining: no model, formula default, or
pipeline behavior changes from this table without a separate approved
task. UI label: "Saved as feedback for future improvement — does not
change the AI."

## 18. Part B acceptance (extends §8)

- Viewer renders placeholder geometry + overlays with orbit/zoom; the
  synthetic-geometry label is always visible.
- Intake form blocks progress without age + areas (tested).
- Every editable field round-trips through supersede/modify with history
  preserved (tested).
- Report output structurally separates AI summary from doctor record
  (tested — no mingling).
- Feedback records are append-only and labeled training-data-only
  (tested; no auto-retraining path exists).
