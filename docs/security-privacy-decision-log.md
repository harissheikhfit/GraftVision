# Security and Privacy Decision Log — GraftVision

**Task:** DOC-010 — Resolve security and privacy/legal decisions
**Maintained:** 2026-10-14
**Status:** In Progress — decided controls recorded below with evidence;
production/legal items remain OPEN. This log is a decision record, **not** a
legal policy, certification, or legal advice. Items needing qualified legal
counsel are labelled as such and are not decided here.

## How to read this log

- **DECIDED** — recorded with dated evidence (control ID, changelog entry, or
  doc section). Stands unless a dated superseding entry replaces it.
- **OPEN** — not decided. Production blockers are labelled as such.

## DECIDED

### SD-001 — Tenant isolation model

**Decision:** Shared database, shared schema, mandatory non-null `clinic_id` on
every clinic-owned record; row-level security (RLS) is the enforced isolation
boundary, with defence-in-depth application checks (role, permission, record
state, patient binding, temporary grant, approval conditions). A
client-supplied `clinic_id` is a selector to validate, never proof of
authority. Platform staff receive no global clinical bypass.

**Evidence:** `docs/SYSTEM_ARCHITECTURE.md` §11 (isolation-choice table: MVP
decision "Adopt for MVP with layered controls"); pgTAP suites
`tenant_regression`, `tenant_policy_families`, `rbac_foundation`,
`rbac_boundary`.

**Status:** Decided (architecture); enforced in all 124 migrations.

### SD-002 — Authentication posture

**Decision:** Supabase Auth; **global signup disabled** — email/password
provider is enabled for existing (provisioned) users only. Refresh-token
rotation enabled; JWT expiry 3600s; double-confirm on email changes; secure
password change.

**Evidence:** `supabase/config.toml` (`[auth] enable_signup = false`,
`[auth.email] enable_signup = true` "for existing users", refresh rotation,
`jwt_expiry = 3600`); `docs/SECURITY.md` §16–17.

**Status:** Decided; implemented in local stack config.

### SD-003 — Clinical support access disabled by default

**Decision:** Support access to clinical content is **disabled by default**.
Access requires a named, clinic-approved, scope-limited, expiring grant with a
recorded reason, and every action under the grant is audited. No support access
through infrastructure privilege; no routine direct database browsing.

**Evidence:** `docs/SECURITY.md` control SUPPORT-SEC-001; §28 (Support Access
Security); §57 (Production Access Control: named, least-privileged,
MFA-protected, time-bounded, no shared credentials, no routine direct DB
browsing).

**Status:** Decided (control); grant lifecycle tests per SUPPORT-SEC-001
acceptance.

### SD-004 — Fail-closed, deliberately unseeded clinical rules

**Decision:** Sensitive operations consult versioned clinical rules and **fail
closed** when a rule is unregistered or malformed. Rules are deliberately
unseeded; the platform owner registers them post-deploy. Evidence:

- `report-disclosure-v1` — report writes fail closed (REPORT-001)
- `report-share-v1` — share creation fails closed (REPORT-004)
- `report-pdf-v1` — PDF requests fail closed (REPORT-003)
- `surgery-transition-v1` — transitions fail closed with
  `SURGERY_TRANSITION_RULE_UNAVAILABLE` (SURGERY-001)
- `presentation.session_limits` — presentation sessions fail closed without it
  (PRESENT-002)

**Evidence:** `docs/CHANGELOG.md` 2026-09-29 entries for REPORT-001, REPORT-003,
REPORT-004, SURGERY-001, PRESENT-002; closes Dr Sheraz's condition C2 (clinical
decision log CD-005).

**Status:** Decided 2026-09-29.

### SD-005 — Token and secret handling

**Decision:** Bearer-capable tokens are **hash-stored only** — plaintext is
issued once and never persisted: report-share tokens are SHA-256-hashed
(REPORT-004); presentation pairing tokens are hash-only (PRESENT-002). Tokens
are not placed in URLs when avoidable, never logged, and hashed at rest where
they act as bearer tokens (`docs/SECURITY.md` §21).

**Evidence:** `docs/CHANGELOG.md` 2026-09-29 REPORT-004 ("expiring SHA-256-hashed
tokens (plaintext issued once, never stored)"), PRESENT-002 ("hash-only pairing
tokens").

**Status:** Decided 2026-09-29.

### SD-006 — Private media storage; no public buckets

**Decision:** Clinical media lives in **private** Supabase Storage buckets,
accessed exclusively via short-lived signed URLs. Public buckets are
prohibited; public-bucket/configuration scans run before release and
periodically. Originals and derivatives remain linked but independently
authorised.

**Evidence:** `docs/SECURITY.md` §34–35; threat-model row 34 ("public bucket");
`supabase/config.toml` `[storage] enabled = true` with no public-bucket
configuration.

**Status:** Decided (control).

### SD-007 — Encrypted backups and restricted backup plane

**Decision:** Sensitive data encrypted in transit and at rest using verified
provider capabilities; backups encrypted with restricted access; restore
rehearsals must prove recovery restores integrity **without cross-tenant or
revoked-state errors**; deletion reconciliation against backups/tombstones.

**Evidence:** `docs/SECURITY.md` controls ENCRYPT-SEC-001, BACKUP-SEC-001;
`docs/SYSTEM_ARCHITECTURE.md` trust boundaries ("live systems and backups").

**Status:** Decided (control); restore exercise is the acceptance gate —
not yet run (needs production-like environment).

### SD-008 — No permanent deletion from one ordinary action

**Decision:** No permanent deletion occurs from one ordinary action
(DELETE-SEC-001): archive, holds, separation of duties, manifests, and
backup/tombstone reconciliation. MVP logical support required.

**Evidence:** `docs/SECURITY.md` control DELETE-SEC-001.

**Status:** Decided (principle); exact retention periods and deletion flows
remain OPEN (see SD-O3).

### SD-009 — Session security requirements (SESSION-SEC-001)

**Decision:** Secure HttpOnly cookies where suitable; `Secure` transport;
deliberate `SameSite`; CSRF protection; rotation after authentication/privilege
change; inactivity **and** absolute expiry enforced on the trusted server (not
client timers alone); device-session visibility; revoke-one/revoke-all;
immediate effect of deactivation/role change. Session durations are proposed
pilot defaults, **not final** — final values require Product+Security approval
after the Lahore pilot; Privacy/Clinical approval additionally required for
presentation, report-sharing, and patient-facing durations.

**Evidence:** `docs/SECURITY.md` §21 (session table explicitly labelled
"proposed pilot defaults for validation, not permanent policy").

**Status:** Requirements decided; durations OPEN (see SD-O2).

### SD-010 — Browser/API security headers and CSP rollout (SECURITY-001)

**Decision:** Strict header baseline on every route (HSTS on staging/production,
nosniff, DENY framing, strict referrer, restrictive permissions policy, COOP);
per-request nonce CSP with `script-src 'self'` + nonce (no unsafe-inline/unsafe-eval),
`frame-ancestors 'none'`, `object-src 'none'`. The CSP ships **Report-Only**
until a violation-free staging window and layout nonce wiring complete;
promotion to enforcing (`CSP_ENFORCE=true`) is a conscious follow-up, never a
default — the rollout cannot break rendering or accessibility. CSRF: matching
`Origin` required on state-changing cookie-authenticated requests, centralised
in `packages/auth/src/server/csrf.ts`; the scan-pairing flow keeps its explicit
pairing-origin allowlist (cross-origin by design).

**Evidence:** `docs/SECURITY_HEADERS.md`; `apps/web/src/lib/security/security-headers.ts`.

**Status:** Decided; CSP enforcement promotion OPEN.

### SD-011 — Rate limits are proposed values (SECURITY-002)

**Decision:** Layered sliding-window limits (IP/identity/device/clinic/token/action)
with progressive login delay (1s→30s) on the (identity, IP-hash) composite and
**no identity-only hard lockout** (lockout-denial resistance). All exact limits
in `docs/RATE_LIMIT_CATALOGUE.md` are **proposed pilot values, not final** —
final values require Product+Security approval after staging traffic
observation (same convention as SD-009). Raw IPs are never stored; only
truncated hashes. Multi-instance deployments must inject a shared (Redis)
store; until then, single-instance budgets apply.

**Evidence:** `docs/RATE_LIMIT_CATALOGUE.md`; `packages/auth/src/server/rate-limit.ts`.

**Status:** Requirements decided; exact values OPEN (Product+Security).

### SD-012 — Malware scanning and quarantine (SECURITY-003)

**Decision:** Always-on dependency-free baseline malware screen at media
finalisation (EICAR, executable/script markers); threats quarantine the asset
(`malware_suspect`) and exclude it from clinical workflows. Vendor AV scans
plug in through the `MalwareScanner` interface — **no vendor is approved**;
adding one requires Security approval (no unapproved vendor). Quarantine
holds are ledgered with a controlled release workflow; quarantined assets are
unavailable to clinical workflows. Secret rotation follows
revoke-before-cleanup (`docs/SECRET_ROTATION_RUNBOOK.md`).

**Evidence:** `packages/database/src/media/malware-scan.ts`;
`supabase/migrations/20260929240702_security_file_quarantine.sql`.

**Status:** Decided; vendor selection OPEN.

### SD-013 — Security regression matrix (SECURITY-004)

**Decision:** The cross-tenant / cross-patient / RBAC / session / share /
support / export / deletion regression matrix
(`supabase/tests/database/security_regression.test.sql`, 36 assertions) is
the release gate for security regressions: **zero unresolved Critical/High
bypasses**, verified by Docker execution before any production release.
No permanent clinical deletion exists as a function (DELETE-SEC-001 holds).

**Status:** Suite written; Docker execution OPEN (pre-production gate).

## OPEN — production blockers and items needing qualified counsel

### SD-O1 — Legal and regulatory posture (needs qualified counsel)

No qualified legal counsel has reviewed the product. Undecided: applicable
data-protection law and clinic-data obligations (Pakistan / pilot jurisdiction),
patient consent wording and capture, breach-notification duties and timelines,
data-processing roles (clinic vs platform), and whether any certification or
regulatory clearance is needed before pilot/production. **Nothing in this log
is legal advice or a compliance determination.** Explicit production blocker
until counsel is engaged.

### SD-O2 — Session durations and MFA final policy (needs Product + Security)

MFA: `docs/SECURITY.md` §18 records a **proposed** policy (mandatory for
Platform Owner/Administrator and production admins; strongly recommended or
clinic-configurable for Clinic Owner/Administrator/Doctor). "Final scope,
acceptable factors, recovery, grace period, enforcement, and exception handling
remain unresolved. SMS should not be presumed sufficient without risk review."
Session durations: proposed pilot defaults in §21, not final. **Needs:**
Product + Security decision after the Lahore pilot; privacy/legal input on
patient-facing durations.

### SD-O3 — Retention, deletion, and hosting decisions

Undecided: data-retention periods per data class, deletion-request flows,
production hosting provider and region/jurisdiction, key-management and
rotation schedule, and backup-retention windows. DB-SEC-001 requires "approved
services meet documented encryption requirements" — the approved-service list
is not yet recorded. Explicit production blockers.

### SD-O4 — Notification duties

Security-incident and breach notification duties (who is notified, when, by
whom — clinic vs platform) are not yet assigned. Tied to SD-O1 (counsel) and
the incident-response plan, which is not yet written.

### SD-O5 — Restore and deletion rehearsals

BACKUP-SEC-001 (restore exercise) and DELETE-SEC-001 (deletion rehearsal)
acceptance gates have not been run — they require a production-like
environment and are explicitly deferred, not waived.

### SD-O6 — Rule-payload privacy/clinical review

The fail-closed rule *mechanism* is decided (SD-004), but rule payloads that
touch patient-facing disclosure (`report-disclosure-v1`, `report-share-v1`,
patient-facing session/share durations) still need privacy/clinical approval
before production use (see clinical decision log CD-O7).
