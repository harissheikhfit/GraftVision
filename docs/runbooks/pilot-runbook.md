# Pilot Runbook — GraftVision

**Tasks governed:** PILOT-001, PILOT-002, PILOT-003, PILOT-004 (`docs/TASKS.md` §27)

**Status:** These documents are operational plans. PILOT-001–004 are all
**Not Ready**; no pilot work has started. Nothing in this file is a sign-off,
a decision, or evidence — signatures happen in real life, at the time, by the
named people.

**Clinical safety framing (non-negotiable):**

- All validation uses **synthetic/demo data only** — never real patient data.
- AI-assisted planning outputs are **provisional proposals**; a Doctor (Dr
  Sheraz or an approved delegate) is the only authority that can approve,
  edit, or import them.
- There is no AI "approved" status and no silent retraining.

**Related documents:** `../TASKS.md` (P27 rows), `../clinical-decision-log.md`,
`../security-privacy-decision-log.md`, `../ROLE_PERMISSIONS.md`,
`../phase-26-ux-qa.md`, `../USER_FLOWS.md`.

---

## 1. Entry gates — what must be true before the pilot starts

The pilot may not start until every gate below is met **and** its evidence
artifact exists. Unresolved items are marked **[UNDECIDED PREREQUISITE]**.

| # | Gate | Owner | Evidence artifact |
|---|------|-------|-------------------|
| G1 | Core MVP, security, and accessibility test gates are Done, verified on the MacBook Docker run (`supabase:start`, `db:reset`, `db:test`, `supabase:stop`) | Haris (platform owner) | Docker verification report with suite counts and zero failures |
| G2 | Clinical protocols approved: photography, calibration, report/presentation, reconciliation, follow-up versions (DOC-009) | Dr Sheraz | Protocol pack + `docs/clinical-decision-log.md` entries moved DECIDED |
| G3 | Open protocol items resolved: AI-PLAN-001…007 clinical review, terminology/zone vocabulary, capture/calibration, graft-estimation formulas, invalidation-override policy, report/presentation rules, rule-payload review (CD-O1…O7) — **[UNDECIDED PREREQUISITE]** | Dr Sheraz (or approved clinical delegate) | Dated decision entries in `docs/clinical-decision-log.md` with evidence |
| G4 | On-device usability runs with clinic staff complete: wrong-patient (U1), timeout/lock (U2), denial comprehension (U3), offline/conflict (U4), end-to-end role workflows (U5), real-camera capture (U6), LED/projector (U7) (UX-HARDEN-001; feeds PILOT-004) — **[UNDECIDED PREREQUISITE — needs physical hardware]** | Haris + clinic staff | `docs/phase-26-ux-qa.md` updated with per-device pass/fail evidence |
| G5 | Real-camera scan matrix evidence on target devices (SCAN-003 open item) — **[UNDECIDED PREREQUISITE]** | Haris + clinical assistant | `docs/scan-gate-evidence.md` completion entries |
| G6 | Support access, session/MFA policy, retention/deletion/hosting, notification duties decided (DOC-010) — **[UNDECIDED PREREQUISITE; qualified counsel not yet engaged]** | Haris + security/privacy reviewer + qualified counsel | Written approvals or explicit blockers in `docs/security-privacy-decision-log.md` |
| G7 | Thirteen-role permission matrix approved against the live build (DOC-005 chain) | Haris + security reviewer | Role-projection evidence: all 13 roles log in and see only their projection (see §2) |
| G8 | Synthetic FACE clinic workspace seed guide exists (PILOT-001 precondition) | Haris (operations) | Seed guide document + seeded workspace name |
| G9 | Staging environment is build-verified from the released cumulative patch | Haris (operations) | Staging build log + patch checksum |
| G10 | Training pack for all roles exists (PILOT-003 precondition) | Haris + Dr Sheraz | Training pack (role guides, shared-device/privacy, scan, report, incident/support guides) |

**Gate review:** G1–G10 are reviewed in one entry-gate meeting. Output: a
signed gate record (or a dated list of open blockers). If any P0 gate is open,
the pilot does not start.

---

## 2. Dry-run procedure (no clinic staff yet)

The dry run exercises the pilot choreography end to end on synthetic data
before any staff session. All actions are logged.

1. **Prepare** — Owner: Haris (operations).
   - Stand up the synthetic FACE clinic workspace from the seed guide.
   - Create thirteen-role users per `../ROLE_PERMISSIONS.md` role catalogue:
     Platform Owner, Platform Administrator, Platform Support Engineer,
     Clinic Owner, Clinic Administrator, Doctor / Hair-Transplant Surgeon
     (Dr Sheraz role), Clinical Assistant, Procedure Technician, Reception
     User, Report Coordinator, Presentation User, Read-Only Clinical
     Reviewer, Patient.
   - Confirm **no real patient data** exists in the workspace (query check).
2. **Login sweep** — Owner: Haris (operations); witness: security reviewer.
   - Log in as each of the 13 roles; record that each sees exactly its
     permitted projection (menu, patient records, doctor-private notes,
     approval buttons).
   - Record any wrong-projection finding as a P0 defect — abort the dry run.
3. **Full synthetic workflow** — Owner: Dr Sheraz (clinical steps), Haris
   (operational steps).
   - Register a synthetic patient → consultation → 7-angle scan capture →
     region mapping → measurement review → AI planning proposal →
     **doctor-only approval** → procedure record → follow-ups → report.
   - Confirm at each step: audit trail entry exists; AI proposal stays
     provisional until doctor approval; no silent retraining triggered.
4. **Failure drills** — Owner: Haris (operations).
   - Wrong-patient navigation attempt (must deny, announced error, no
     clinical content).
   - Idle timeout / session lock on a shared device (25-min warning,
     30-min lock).
   - Offline mid-capture → conflict on reconnect (revision-guard recovery).
   - Denial of a disallowed action (must show announced denial, server-side
     RBAC).
   - Backup → synthetic restore on the workspace (restore evidence
     recorded; tenant integrity check passes).
5. **Dry-run report** — Owner: Haris. Evidence artifact: dry-run report
   (steps, evidence, defects found, go/no-go for staff validation).

---

## 3. FACE Aesthetic Clinic validation protocol

### 3.1 Who does what

| Person | Role in validation | Responsible for |
|--------|-------------------|-----------------|
| Dr Sheraz (FACE co-owner, clinical lead) | Clinical approver and authority | All clinical protocol approvals; reviews AI proposals and synthetic cases; final word on clinical findings; signs the clinical exit criteria |
| Haris (FACE co-owner, platform owner) | Operations owner and facilitator | Workspace setup, schedule, equipment, recording evidence, incident handling, abort decisions on operational grounds |
| Clinic staff (Reception User, Clinical Assistant, Procedure Technician, Report Coordinator — staff names from the management system: Ayesha Khan, Sufyan, Sami, plus Dr Mahnoor as participating clinician) | Workflow participants | Execute their role workflows on real target devices; report friction, confusion, and defects |
| Security/privacy reviewer | Independent observer | Verifies projections, audit trails, session lock, and privacy boundaries during sessions |

### 3.2 Synthetic-data-only rule

- Every patient, photo, measurement, and report used in validation is
  **synthetic or demo data**, generated for this purpose.
- Real patient data is **never** loaded, photographed, or typed into the
  pilot workspace. Violation = immediate abort (see §5).
- Synthetic datasets are labelled as such in every screen and export.

### 3.3 What gets observed and recorded

Each validation session produces an observation log with, for every scenario:

- Scenario name (e.g. "new patient registration", "7-angle scan capture",
  "doctor approval of AI proposal", "report presentation mode").
- Participant role and name; device used; duration.
- Outcome: pass / fail / friction-noted.
- For failures: expected vs observed behaviour, screenshots where possible,
  audit-log reference.
- Clinical observations (Dr Sheraz only): protocol adherence, terminology
  correctness, calibration correctness, report/presentation content rules.
- Security observations (reviewer): projection correctness, audit
  completeness, session lock behaviour, no data leakage between roles.

### 3.4 Session plan

- **Session A — front-of-house:** reception registration → consultation
  start → scan capture (7-angle guided flow) → retake handling.
- **Session B — clinical:** region mapping → measurements → AI proposal
  review → doctor approval (doctor-only) → plan finalisation.
- **Session C — procedure & follow-up:** procedure record → follow-up
  scheduling → follow-up assessments → report building and presentation
  mode.
- **Session D — failures & incidents:** wrong-patient, timeout/lock,
  denial, offline/conflict, support-access request flow, backup/restore.
- Each session ends with a 15-minute debrief; notes go into the
  observation log the same day.

---

## 4. Exit criteria (measurable)

PILOT-001 is complete when:

- [ ] Synthetic FACE workspace seeded; **zero** real patient records
  present (verified by query).
- [ ] All 13 roles log in and see exactly their permitted projections
  (evidence: login-sweep record).

PILOT-002 is complete when:

- [ ] Photography, calibration, report/presentation, reconciliation, and
  follow-up protocol versions are approved and recorded in
  `docs/clinical-decision-log.md`.
- [ ] A synthetic case passes each approved protocol end to end.

PILOT-003 is complete when:

- [ ] Every participating staff member passes the comprehension/rehearsal
  checklist (named staff, dated, per role).

PILOT-004 is complete when:

- [ ] Full workflow rehearsal (new + returning patient, through follow-up)
  completes with **zero open P0** defects.
- [ ] Every blocking P1 has a named owner and a fix plan or is fixed.
- [ ] Failure drills (denial, incident, restore) produce evidence.
- [ ] Sign-offs recorded: Dr Sheraz (clinical), Haris (operations/product),
  security/privacy reviewer.
- [ ] Rehearsal report filed as the PILOT-004 evidence artifact.

---

## 5. Rollback / abort conditions

**Immediate abort (stop all pilot activity, secure the workspace):**

- Real patient data is entered, uploaded, or observed in the pilot
  workspace.
- A wrong-patient projection failure exposes another patient's data to any
  role.
- Any clinical output is presented to a real patient as authoritative
  without doctor approval.
- Tenant-isolation breach (one clinic's data visible to another).

**Abort procedure (owner: Haris, operations):**

1. Freeze the workspace (disable logins for all non-owner roles).
2. Preserve audit logs and observation logs unchanged.
3. Notify Dr Sheraz and the security/privacy reviewer.
4. Record the abort in a dated incident note: trigger, time, data
   affected, containment actions.
5. The pilot restarts only after a fresh entry-gate review (see §1).

**Non-abort rollback (defect found, no safety impact):**

- Log the defect with severity, owner, reproduction, and source task.
- Fix in a focused task; re-run the affected scenario before continuing.
- No opportunistic features during the pilot window.
