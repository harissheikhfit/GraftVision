# Release Checklist — GraftVision

**Tasks governed:** RELEASE-001, RELEASE-002, RELEASE-003 (`docs/TASKS.md` §28)

**Status:** RELEASE-001–003 are all **Not Ready**. This checklist is the plan
for executing them — it is not evidence that any item is done.

**Clinical safety framing:** the release candidate carries no real patient
data; clinical functions remain gated by doctor-only approvals; AI outputs
stay provisional. RELEASE-003 (limited patient pilot) requires explicit
consent/legal/security approval before it starts.

**Related documents:** `docs/runbooks/pilot-runbook.md`,
`docs/TASKS.md` (P28 rows), `docs/clinical-decision-log.md`,
`docs/security-privacy-decision-log.md`.

---

## GO/NO-GO GATE 1 — Staging release candidate approved (RELEASE-001)

**Gate owners:** Haris (product) + Dr Sheraz (clinical) + security reviewer +
privacy reviewer. **All four must sign; any one may veto.**

**Prerequisite:** PILOT-004 exit criteria met (see
`docs/runbooks/pilot-runbook.md` §4).

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | PILOT-004 rehearsal report reviewed; zero open P0; blocking P1s owned | Haris (product) | Rehearsal report reference in release notes |
| 2 | All blocking test suites pass on the release branch: pgTAP plan (MacBook Docker run), web Vitest, typecheck, ESLint `--max-warnings 0`, production build | Haris (engineering) | Full CI/test log pinned to the release commit |
| 3 | Migration plan reviewed: ordered migrations, no timestamp collisions, rollback script for each schema change | Haris (engineering) | Migration plan + rollback scripts, checked in |
| 4 | Rollback procedure rehearsed on staging (restore to previous version succeeds; tenant data intact) | Haris (operations) | Staging rollback rehearsal log |
| 5 | Known-issues list current: every open defect has severity, owner, and workaround or fix plan | Haris (product) | Known-issues section in release notes |
| 6 | Clinical review: no new clinical behaviour since Dr Sheraz's last protocol approval; rule payloads unchanged | Dr Sheraz | Dated clinical review note referencing protocol versions |
| 7 | Security review: no unaccepted Critical/High findings; secrets rotated or confirmed current; dependencies scanned | Security reviewer | Security evidence pack |
| 8 | Privacy review: no unsupported privacy claims in the build; consent/acknowledgement flows match DOC-010 decisions | Privacy reviewer | Privacy review note |

**Gate 1 record:** signed gate record (four signatures) + versioned release
notes + migration plan + rollback scripts. **No-go** if any P0 is open or any
of the four owners withholds sign-off.

---

## GO/NO-GO GATE 2 — Pilot clinic onboarded and trained (RELEASE-002)

**Gate owners:** Haris (operations) + Dr Sheraz (clinical). Both must sign.

**Prerequisite:** Gate 1 signed.

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | Pilot clinic named in writing (FACE Aesthetic Clinic) with named users per role | Haris (operations) | Onboarding record: clinic, user list, role mapping |
| 2 | Target devices registered (make/model/OS/browser); camera + LED/projector equipment listed | Haris (operations) | Device register in onboarding record |
| 3 | Support contacts published: named support engineer, incident channel, on-call rota, escalation path | Haris (operations) | Support contact sheet acknowledged by clinic |
| 4 | Incident process walked through with clinic staff (how to report, what to capture, who responds) | Haris (operations) | Walkthrough sign-in sheet |
| 5 | Role-specific training delivered from the PILOT-003 training pack | Dr Sheraz (clinical content) + Haris (operational content) | Training completion record per staff member |
| 6 | Shared-device and patient-safe drills pass: login/lock/logout on shared devices, wrong-patient check, denial comprehension | Clinic staff participants | Drill pass record, dated |
| 7 | Training completion acknowledged in writing by the clinic | Dr Sheraz (for FACE) | Acknowledgement in onboarding record |

**Gate 2 record:** completed onboarding record with all seven items attached.
**No-go** if any drill fails or acknowledgement is missing.

---

## RELEASE-003 — Limited patient pilot with daily controls

**Entry requirements (all must be true before day 1):**

- Gates 1 and 2 signed.
- Consent/legal/security approval for limited real-patient use exists in
  writing — **[UNDECIDED PREREQUISITE: qualified counsel not yet engaged;
  consent forms, data-processing terms, and retention/deletion policy
  undecided per DOC-010]**.
- Scope document signed: which patients, which workflows, which devices,
  start and end dates, patient cap. **No broad launch.**

| # | Daily control | Owner | Evidence artifact |
|---|---------------|-------|-------------------|
| 1 | Day-start scope check: activity stays within the signed scope document | Haris (operations) | Daily log entry |
| 2 | Issue capture: every defect, friction point, or near-miss logged with severity, reproduction, and reporter | Clinic staff (report) + Haris (log) | Daily issue log |
| 3 | Audit review: daily scan of audit logs for unauthorised access, denied attempts, and anomalies | Security reviewer | Daily audit review note |
| 4 | Monitoring check: uptime, error rate, backup success, storage health | Haris (operations) | Daily monitoring snapshot |
| 5 | Support review: open support requests, response times, escalations | Named support engineer | Daily support summary |
| 6 | Clinical safety check: any AI proposal presented was doctor-reviewed; no unapproved clinical output left the system | Dr Sheraz | Daily clinical safety note |
| 7 | Rollback readiness: rollback procedure and restore evidence remain current and reachable | Haris (operations) | Weekly rollback-readiness confirmation |

**Weekly:** Haris (product), Dr Sheraz, and the security reviewer review the
week's daily logs and decide: continue, pause, or abort.

**Abort conditions (same as pilot-runbook §5, plus):**

- Any patient-safety or data-breach incident → immediate abort and incident
  procedure.
- Scope exceeded (more patients, more workflows, more devices than signed)
  → pause until a revised scope is signed.
- Support or audit review reveals an unowned Critical issue → pause until
  owned and fixed.

**RELEASE-003 exit artifact:** daily log (complete set), final pilot report
(scope adherence, incidents and resolutions, rollback readiness maintained),
and the handoff package for STABILISE-001 (all issue data categorised by
source).
