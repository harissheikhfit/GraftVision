# GraftVision — Clinical Review Packet (round 2)

**Reviewer:** Dr Sheraz, FACE Aesthetic Clinic Lahore
**Requested by:** Haris Liaqat, Product Owner
**Date:** 14 October 2026
**Follows:** your 29 September 2026 review (REGION-001, MEASURE-001, PLAN-002, APPROVAL-002 — approved with five conditions, recorded in `docs/CHANGELOG.md` and `docs/clinical-decision-log.md`)

## Purpose

The engineering parts are built and tested, but **clinical judgment is still yours**. This packet asks you to review, in plain clinical language — no code — the remaining clinical concepts:

- **Part A** — six open clinical-decision items under DOC-009 (`docs/clinical-decision-log.md`, items CD-O2…CD-O7)
- **Part B** — the seven AI-assisted planning prototypes (AI-PLAN-001…007, `docs/AI_ASSISTED_PLANNING.md`)
- **Part C** — the alternatives for canvas/3D content for staff and patients (ACCESSIBILITY-003)

For each section, answer: **"Does this match how good clinical practice works?"**

## How to use this packet

1. Do all reviews on the **test system with demo patients** — never real patient data.
2. Tick ☐ each item you have checked. Write notes where something needs changing.
3. At the end of each section, mark your decision: **Approved**, **Approved with changes**, or **Rejected**.
4. Sign, date, and return to Haris (photo/WhatsApp of these pages is fine).

## Your standing conditions (from 29 September 2026)

Your earlier approval recorded five conditions, and they still apply to everything in this packet:

1. AI/system suggestions stay distinguished from clinician-approved clinical information.
2. Clinical rules, invalidation criteria, and status transitions are versioned and centrally controlled.
3. Complete audit trail for clinical changes, invalidations, approvals, rejections, and overrides.
4. The treating doctor remains responsible for final clinical review — system output is never autonomous clinical judgment.
5. Approval covers clinical concepts only — not model diagnostic accuracy, regulatory compliance, or medico-legal suitability.

---

# Part A — Open clinical-decision items (DOC-009)

*You are checking: the operational clinical rules that must be set before the system is used for real. Nothing in Part A is a medical claim; it is the configuration of how the software will behave.*

## Section 1 — Terminology and zone vocabulary (CD-O2)

*The checklist you approved on 29 September confirmed the 9 scalp zones as concepts. This section asks you to close the full vocabulary: zone names, measurement names, and status words the staff will see.*

- [ ] The zone names shown to staff (frontal, mid-scalp, crown, temples, donor zones, exclusion zone) match the language your team uses in practice
- [ ] Measurement names (area in cm², density, graft counts) are unambiguous — two staff members would record the same measurement under the same name
- [ ] Status words (e.g. draft, proposed, approved, superseded) are clear enough that no one mistakes a provisional item for a final one

**Notes:**

___________________________________________________________________________

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 2 — Capture and calibration protocols (CD-O3)

*What counts as an adequate set of scalp photos, what calibration must happen before any measurement is trusted, and which skipped steps block the workflow.*

- [ ] The standard capture set (angles, views, lighting and distance guidance) is adequate for clinical planning
- [ ] The calibration requirement before measurement (a known reference in the image) is clinically acceptable — measurements without valid calibration are flagged or blocked, not silently used
- [ ] Confirm: if a required capture view is skipped, should the workflow stop until a reason is recorded?  Yes / No
- [ ] Confirm: which skipped measurements (if any) may still allow downstream steps with your explicit approval?

**Notes:**

___________________________________________________________________________

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 3 — Graft-estimation formulas and count exceptions (CD-O4)

*How the system estimates graft numbers, what the formulas assume, and when the numbers do not apply.*

- [ ] The estimation approach (area × density × method, presented as a preliminary range rounded to the nearest 50 with stated assumptions) is clinically acceptable as a planning aid
- [ ] The assumptions shown with every estimate (method, calibration status, hair-present vs shaved differences) are the right ones for your staff to see
- [ ] The donor-assessment safety margin is conservative enough — confirm the margin value your team should use
- [ ] Confirm: when counts do not apply or are overridden (e.g. miniaturization, scarring, prior procedures), the required exceptions are recorded and visible — nothing overridden silently
- [ ] The provisional age-hairline rule (`age-hairline-default-v1-prototype`: conservative default under 25, "lowered" flagged as not recommended at that age) reflects your clinical judgment — confirm the age bands make sense or mark the changes needed

**Notes:**

___________________________________________________________________________

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 4 — Plan-invalidation override policy (CD-O5)

*You approved the invalidation concept on 29 September (a stale plan can never be presented or approved as current). The remaining question:*

- [ ] Confirm: should you be able to overrule invalidation for a trivial change (e.g. a label correction), and if so, what counts as "trivial"?
- [ ] Any override must record your identity, the mandatory reason, and the timestamp — confirm this is sufficient, and that the overridden plan remains visibly marked as overridden
- [ ] Confirm: may anyone other than a doctor record such an override?  Yes / No

**Notes:**

___________________________________________________________________________

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 5 — Report and presentation content rules (CD-O6)

*What may appear in patient-safe reports, internal reports, and the presentation (LED/display) screens — beyond the disclosure mechanics already built.*

- [ ] The patient-safe report content list (what a patient may take home or receive via a share link) is correct and complete — nothing clinical that a patient should not see alone
- [ ] The internal report (doctor/staff) content is appropriate for its audience
- [ ] Confirm what identity fields (name, photo, MRN) may appear on the presentation display, and for how long the display may stay up
- [ ] Confirm which channels are acceptable for sharing patient-safe report links with patients in Pakistan
- [ ] Confirm: which report corrections require telling the recipient or revoking the share link?  Yes / No — if yes, which kinds

**Notes:**

___________________________________________________________________________

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 6 — Clinical rule payloads (CD-O7)

*The mechanism is decided: clinical rules are versioned, unseeded rules fail closed, and no one can silently change them. This section is about the actual content of each rule.*

- [ ] The report-content checklist rule (`report-content-checklist-v1`): the items checked before a report version may be approved are the right clinical items
- [ ] The report-sharing rule (`report-share-v1`): who may share, to whom, for how long, and under what conditions is clinically and ethically acceptable
- [ ] The PDF-rendering rule (`report-pdf-v1`): what the PDF may contain and how it is marked (watermarks, disclaimers) is acceptable
- [ ] The surgery-transition rule (`surgery-transition-v1`): the allowed episode transitions and the reasons required match clinical workflow
- [ ] The presentation session-limits rule: maximum display duration and session behaviour are acceptable

**Notes:**

___________________________________________________________________________

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

# Part B — AI-assisted planning prototypes (AI-PLAN-001…007)

*You are checking: the early-stage AI aids. Every AI output in this part is* ***provisional*** *— a suggestion for discussion, never a diagnosis or prediction — until your formal approval. Please confirm that principle holds everywhere below.*

**What "approve" would mean for each section:** you confirm the *concept* (how the suggestion is made, shown, labelled, and gated before any doctor decision) matches good clinical practice and may proceed to further engineering against demo data.

**What "approve" would NOT mean:** it would not validate any model's diagnostic accuracy or numbers; it would not clear any regulatory or medico-legal use; it would not allow real-patient use; it would not permit any AI output to bypass your formal approval. (Your conditions 4 and 5 above.)

## Section 7 — AI graft-count estimator (AI-PLAN-001)

*What it does:* takes the marked recipient area (cm², from REGION-001/MEASURE-001) and a density input, and produces a **preliminary graft-count range** (rounded to the nearest 50, shown with a ± uncertainty range), always together with the area report, the method used, calibration status, and the stated limits. The calculation is deterministic — the same inputs always give the same output — and the formula defaults are labelled as prototype placeholders, not clinical guidance.

*Limits:* every input is overridable; the estimator never runs before the required intake data is present; estimates cannot be shown to a patient as a promise.

- [ ] The graft estimate is always shown as a preliminary **range**, never a single "exact" number
- [ ] The estimate shows the assumptions behind it (area, density, method, calibration)
- [ ] You can change the density/method inputs and the estimate updates accordingly
- [ ] The estimate can never be shown to a patient as a promise or guaranteed result

**Notes:**

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 8 — AI donor-area assessment (AI-PLAN-002)

*What it does:* applies a donor formula with a safety factor and miniaturization input to estimate usable donor capacity, shown as a range with provisional labelling and a conservative safety margin.

*Limits:* the safety margin and every input are overridable; the assessment is labelled provisional until you approve it.

- [ ] The assessment shows its inputs (donor density, miniaturization) and its limits
- [ ] The safety margin is conservative enough for clinical use — confirm the margin
- [ ] You can override every input value
- [ ] The assessment is labelled provisional until you approve it

**Notes:**

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 9 — AI hairline suggestions (AI-PLAN-003)

*What it does:* produces three illustrative hairline variants (conservative / balanced / lowered) as **draft curves for discussion**, with an age-aware rule choosing the preselected default: conservative under 25, with "lowered" flagged as not recommended at that age.

*Limits:* the age bands and defaults are prototype assumptions, not guideline-derived thresholds — the *direction* (extra caution for younger patients) matches published guidance; the specific bands are pending your validation. Every variant still requires your explicit decision; nothing is a final design.

- [ ] Suggestions are presented as design **ideas / discussion aids**, not predictions
- [ ] The age-aware defaults position the hairline appropriately for the patient's age — confirm the age bands make clinical sense
- [ ] Confirm the cautious approach for patients under 25 (more conservative hairlines)
- [ ] You can accept, edit, or reject each suggestion

**Notes:**

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 10 — 3D scalp viewer (AI-PLAN-004)

*What it does:* a rotatable 3D scalp view with colour-coded zone overlays (donor / implantation area / hairline) and a hairline-variant switcher, for discussing plans with the team. In this prototype the geometry is **synthetic** — a placeholder head, not the patient's reconstruction — and a notice says so at all times. (Real model uploads from iPhone-LiDAR scans arrive separately through the direct-upload path; true photo-to-3D reconstruction is deferred to a later phase.)

*Limits:* overlay colours follow a server-enforced clinical palette; the viewer is for discussion and planning, never measurement authority.

- [ ] You can rotate and zoom the scalp model freely
- [ ] The zone overlays are clearly distinguishable yet subtle, and do not obscure clinical detail
- [ ] The "synthetic preview — not the patient's reconstructed scalp" notice is always visible
- [ ] Confirm: the colour coding for zones is distinguishable for your team (including anyone with colour-vision deficiency — text labels accompany every colour)

**Notes:**

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 11 — Required data and manual editing (AI-PLAN-005)

*What it does:* the intake form requires age (18–90) and the clinical inputs **before** any AI design runs; an edit panel lets you change **every** AI-suggested value — zones, graft numbers, hairline — with each edit emitting a supersede-or-modify record (what changed, why, by whom).

*Limits:* edits never silently overwrite; nothing AI-suggested becomes part of the plan until you act on it.

- [ ] The intake form requires age (18–90) and the clinical inputs **before** any AI design runs
- [ ] You can edit **every** AI-suggested value (zones, graft numbers, hairline)
- [ ] Every edit records what changed, why, and by whom
- [ ] Nothing AI-suggested becomes part of the plan until you act on it

**Notes:**

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 12 — AI proposal tracking (AI-PLAN-007)

*What it does:* every AI suggestion is tracked as a proposal — proposed → accepted / accepted-with-changes / rejected / superseded. There is deliberately **no "approved" status for AI output**; only your formal approval (APPROVAL-002) counts. Your corrections ("AI suggested X, you set Y") are captured so the system can improve — as training data only, never to silently change the system (no auto-retraining).

- [ ] Every AI suggestion is tracked as a proposal: proposed → accepted / accepted-with-changes / rejected / superseded
- [ ] There is deliberately **no "approved" status for AI output** — only your formal approval counts as approval
- [ ] Your corrections (AI suggested X, you set Y) are captured so the system can improve over time
- [ ] That captured feedback is never used to silently change the system — only as training data

**Notes:**

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

## Section 13 — Report composer (AI-PLAN-006)

*What it does:* the report keeps the AI proposal summary **structurally separate** from your doctor record. AI values appear in your section only inside explicit correction rows. "Accepted" on an AI proposal is not the same as "approved" on a plan.

- [ ] The report keeps the AI proposal summary structurally **separate** from your doctor record
- [ ] AI values appear in your section only inside explicit correction rows
- [ ] The report never presents AI output as your clinical judgment

**Notes:**

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

# Part C — Canvas/3D alternatives for review (ACCESSIBILITY-003)

*You are checking: whether the alternatives provided for canvas/3D content are clinically safe for staff and patients who cannot use the interactive 3D view.*

The engineering work delivered these alternatives (documented in `docs/a11y-limitation-register.md`, items L1–L5). For each, confirm the alternative preserves the clinical meaning:

- [ ] **3D scalp viewer:** every core 3D action has a button equivalent (named camera presets, layer toggles, reset); a text summary of the scene (zones, overlays, hairline variant) is generated once loaded, backed by the zone legend and variant labels as plain text — confirm no clinically important information is only visible inside the 3D canvas
- [ ] **Model viewer (real uploaded scans):** the viewport is labelled, status announcements are made to screen readers, and a text description list of the model's contents is available as a fallback — confirm the fallback text is sufficient for a doctor's review
- [ ] **Guided capture:** angles and guidance are given as text, and quality failures give plain-language reasons with retake/override options — confirm the text guidance is adequate for a staff member doing capture
- [ ] **Report PDF:** the reading order follows the report's content-block order — confirm the document reads sensibly when read aloud top to bottom
- [ ] Known limits you are being told, not asked to approve: free orbit remains pointer-only (presets are the alternative); PDF accessibility tagging is unverified (the web report view is the alternative); anatomical colour pairs may be close for colour-vision-deficient users (text labels are always present); a full human screen-reader pass is still outstanding

**Notes:**

___________________________________________________________________________

___________________________________________________________________________

**Decision:** [ ] Approved · [ ] Approved with changes · [ ] Rejected

---

# Final sign-off

**Overall notes / conditions:**

___________________________________________________________________________

___________________________________________________________________________

**Reviewer name:** ___________________________  **Signature:** ___________________________

**Date:** ___________________________

*By signing, I confirm I reviewed the sections above against synthetic demo data (no real patient data). This is a product clinical-concept review — not medical advice, regulatory approval, or medico-legal clearance, and not a validation of model diagnostic accuracy. AI outputs remain provisional proposals; only my formal doctor approval constitutes approval.*

*Status note: this packet does not change any task status. If Dr Sheraz signs sections, Haris may then record that outcome in `docs/TASKS.md` — e.g. Part A decisions against DOC-009's open items (CD-O2…CD-O7), Part B outcomes against AI-PLAN-001…007 (still in Clinical Review until he records it), and the Part C outcome against ACCESSIBILITY-003's canvas/3D alternatives gate (L1). Only Haris changes statuses, on receipt of the signed packet.*
