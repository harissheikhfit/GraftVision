# Production Readiness — GraftVision

**Tasks governed:** STABILISE-001, STABILISE-002, STABILISE-003 (P29),
PROD-001, PROD-002, PROD-003, PROD-004, PROD-005 (P30) (`docs/TASKS.md`).

**Status:** All eight tasks are **Not Ready**. This document is the plan for
executing them — nothing here is decided, signed, or evidence.

**Clinical safety framing:** every stabilisation change keeps AI outputs
provisional and doctor-only approvals intact; no change may weaken the
clinical safety rules recorded in `docs/clinical-decision-log.md`
(provisional AI proposals, doctor-only approval, versioned rules, audit
trail, no silent retraining).

**Related documents:** `docs/TASKS.md` (P29/P30 rows),
`docs/runbooks/release-checklist.md`,
`docs/security-privacy-decision-log.md`, `docs/clinical-decision-log.md`,
`docs/SECURITY.md` (§111 legal/privacy), `docs/SECRET_ROTATION_RUNBOOK.md`.

---

## Part A — Stabilisation (STABILISE-001–003)

### STABILISE-001 — Triage pilot feedback and defects

Owner: **Haris (product)**. Cross-functional review with engineering,
clinical, security, privacy, and support participants.

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | All pilot issue data collected: daily logs, support tickets, audit anomalies, staff feedback | Haris (product) | Consolidated issue list |
| 2 | Each issue categorised: security / clinical / privacy / UX / device / performance / support | Triage group | Categorised triage log |
| 3 | Each issue has: severity (Critical/P0/P1/P2), named owner, reproduction steps, source task, decision (fix / accept / defer with reason) | Issue owner | Triage log entries |
| 4 | Clinical-impacting issues reviewed by Dr Sheraz before any fix design | Dr Sheraz | Dated clinical triage notes |
| 5 | Triage log approved (no un-triaged issues) | Haris (product) | Approved triage log |

### STABILISE-002 — Resolve release-blocking defects through focused tasks

Owner: **Haris (engineering)**; each fix has its own named owner.

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | One focused task per bug/friction/schema/API change; no opportunistic features | Fix owner | Task list in `docs/TASKS.md` (P29) |
| 2 | Schema changes use approved migrations only (migration policy; no timestamp collisions) | Fix owner | Migration review record |
| 3 | Each fix passes: regression suite + the original failing scenario | Fix owner | Test evidence per fix |
| 4 | Category-appropriate review: security fixes → security reviewer; clinical → Dr Sheraz; privacy → privacy reviewer; UX → design/a11y reviewer | Reviewer per category | Review sign-offs in changelog |
| 5 | Changelog updated for every fix | Fix owner | `docs/CHANGELOG.md` entries |

### STABILISE-003 — Revalidate clinic workflow and support load

Owner: **Haris (operations)** with Dr Sheraz (clinical validation).

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | Fixes deployed to staging; affected workflows re-run on target devices (repeat device matrix from `docs/phase-26-ux-qa.md`) | Haris (operations) | Re-run evidence per workflow |
| 2 | Device matrix re-validated (scan capture, presentation, LED/projector where in scope) | Haris + clinic staff | Updated device matrix |
| 3 | Audit and support metrics within agreed bounds (no anomaly spikes; support queue clearing within SLA) | Security reviewer + support owner | Metrics report |
| 4 | Zero open Critical/P0; every P1 has an accepted plan with owner and date | Haris (product) | Open-issue list with plans |
| 5 | Stabilisation report filed | Haris (product) | Stabilisation report (evidence artifact for STABILISE-003) |

---

## Part B — Production readiness gates (PROD-001–005)

### PROD-001 — Legal / privacy / contracts readiness (Pakistan)

Owner: **Haris (product)** with **qualified counsel** (not yet engaged —
**[UNDECIDED PREREQUISITE]**).

Each item needs a **written decision or written approval** from qualified
counsel; "assumed" is not acceptable.

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | Patient consent content and acknowledgement flow (photography, clinical data, AI-assisted features) | Counsel + privacy reviewer | Approved consent text + version record |
| 2 | Role and responsibility definitions (who is data controller/processor per clinic and platform) | Counsel | DPA/contracts between platform owner and each clinic |
| 3 | Hosting location and cross-border data decisions | Counsel | Written hosting decision |
| 4 | Data export and deletion policy (patient rights, timelines, deletion workflow per DELETE-002) | Counsel + privacy reviewer | Written policy; deletion rehearsal evidence (see PROD-002) |
| 5 | Breach notification duties and timelines | Counsel | Written breach procedure |
| 6 | Data retention schedule per data class | Counsel + Haris (product) | Retention schedule |
| 7 | Photography and AI-disclosure wording (what patients are told about AI-assisted planning) | Counsel + Dr Sheraz | Approved disclosure text |
| 8 | No unsupported legal/regulatory claims anywhere in product or marketing copy | Haris (product) + counsel | Copy review record |

**Sign-off line (unsigned — signed in real life by counsel and Haris):**

> PROD-001 legal readiness: ______________________ (qualified counsel), date
> ________ · ______________________ (Haris, product), date ________

### PROD-002 — RPO/RTO, backup/restore, operational ownership

Owner: **Haris (operations)**; review: security reviewer.

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | RPO and RTO targets approved in writing | Haris (operations) + security reviewer | Approved targets document |
| 2 | Backup schedule, encrypted backup plane, and per-clinic backup coverage % monitoring in place (per OBSERVE-004) | Haris (operations) | Backup monitoring dashboard evidence |
| 3 | Restore drill executed against a **synthetic** copy: full restore meets RPO/RTO; tenant integrity checks pass (RLS, shares, deletion reconciliation) | Haris (operations) + security reviewer | Restore drill report (meets approved objectives) |
| 4 | Deletion rehearsal executed (DELETE-002 workflow end to end, synthetic data) — **[UNDECIDED PREREQUISITE: open per security-privacy-decision-log SD-O5]** | Haris (operations) + privacy reviewer | Deletion rehearsal evidence |
| 5 | Operational ownership named: owner/on-call, monitoring owner, incident contacts, escalation path | Haris (operations) | Ownership roster (names, channels, rotation) |
| 6 | Incident runbook current (detection → containment → recovery → review) | Haris (operations) | Incident runbook reference |

**Sign-off line (unsigned):**

> PROD-002 backup/restore & operations: ______________________ (Haris,
> operations), date ________ · ______________________ (security reviewer),
> date ________

### PROD-003 — Final security / penetration / release review

Owner: **security reviewer**; decision authority shared with Haris (product).

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | Penetration test (or agreed scoped security assessment) completed on the release candidate | Security reviewer | Pen-test report |
| 2 | All findings triaged: **no unaccepted Critical/High blocker**; accepted risks documented with owner | Security reviewer | Findings register with dispositions |
| 3 | Secrets inventory: all production secrets rotated or confirmed current; rotation runbook followed (`docs/SECRET_ROTATION_RUNBOOK.md`) | Haris (operations) | Secrets rotation record |
| 4 | Access review: production access list current; leavers removed; support access disabled by default (per SD-003) | Haris (operations) + security reviewer | Access review record |
| 5 | Dependency and provider review: dependencies scanned; provider configurations hardened (storage private buckets per SD-006, headers/CSP per SD-010, rate limits per SD-011, malware scanning per SD-012) | Security reviewer | Dependency/provider review record |
| 6 | Monitoring and alerting in place: security events, auth anomalies, backup failures, error-rate alerts | Haris (operations) | Monitoring configuration + alert test evidence |

**Sign-off line (unsigned):**

> PROD-003 security review: ______________________ (security reviewer), date
> ________ · ______________________ (Haris, product), date ________

### PROD-004 — Support, billing operations, marketing, onboarding playbook

Owner: **Haris (product)**; review: legal/privacy/security/design as noted.

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | Manual billing process documented (plans, invoicing, payment gating, suspension/resumption) — **no automatic billing, no public signup** | Haris (product) | Billing operations playbook |
| 2 | Support SLA and process documented (channels, response times, escalation, support-access approval flow per SUPPORT-001 — named engineer, scoped, time-boxed, approved) | Support owner | Support playbook |
| 3 | Support-access procedure rehearsed: request → clinic approval → scoped temporary access → automatic expiry → audit | Haris (operations) + clinic approver | Rehearsal evidence |
| 4 | Marketing copy reviewed for truthfulness: no unsupported clinical, efficacy, or regulatory claims | Haris (product) + Dr Sheraz (clinical claims) + counsel (regulatory claims) | Copy review record |
| 5 | Repeatable onboarding playbook (clinic setup → users → devices → training → go-live checklist), derived from RELEASE-002 evidence | Haris (operations) | Onboarding playbook |
| 6 | Staff ownership clear for every operational process above (named person, not "the team") | Haris (product) | Ownership matrix |

**Sign-off line (unsigned):**

> PROD-004 commercial & support readiness: ______________________ (Haris,
> product), date ________

### PROD-005 — Approve production release

Owner: **Haris (product)**; all approvers below must sign.

**Prerequisite:** PROD-001–004 sign-offs complete.

| # | Item | Owner | Evidence artifact |
|---|------|-------|-------------------|
| 1 | Production checklist complete: all Part A and Part B items above evidenced | Haris (product) | This document, completed |
| 2 | Signed gate record assembled (PROD-001–004 sign-off lines) | Haris (product) | Signed gate record |
| 3 | Rollout plan: ordered steps, verification after each step, rollback trigger points | Haris (operations) | Rollout plan |
| 4 | Rollback plan: tested procedure, restore evidence current, decision authority named | Haris (operations) | Rollback plan |
| 5 | Monitoring live: dashboards, alerts, on-call reachable | Haris (operations) | Monitoring verification |
| 6 | Issue policy for production: severity definitions, response times, who can pause the rollout | Haris (product) | Production issue policy |
| 7 | Release notes + changelog published | Haris (product) | Release notes |

**Final sign-off lines (unsigned — every line is signed in real life before
launch; any approver may veto):**

> PROD-005 production release approval:
>
> · Haris (product / platform owner): ______________________ date ________
> · Dr Sheraz (clinical approver): ______________________ date ________
> · Security reviewer: ______________________ date ________
> · Privacy / legal reviewer: ______________________ date ________

**No-go:** any missing signature, any open Critical/P0, or any undecided
prerequisite flagged in this document.
