# ADR-003 — Database, authentication, and storage platform

**Status:** Accepted
**Date:** 2026-10-14
**Task:** DOC-011

## Summary

GraftVision uses **Supabase's managed PostgreSQL platform** as the single data
plane: **PostgreSQL 17** with **row-level security (RLS)** as the tenant-isolation
mechanism, **Supabase Auth** (email/password for existing users; global signup
disabled) for identity, and **Supabase Storage** (private buckets, signed URLs)
for clinical media. The local stack (`supabase/config.toml`) mirrors production
topology for development; it carries no remote project reference or credential.

## Context

The product is multi-tenant: many clinics, strict patient-data separation,
doctor-controlled clinical workflows, and immutable audit trails. The architecture
records two foundational choices (`docs/SYSTEM_ARCHITECTURE.md` §11–12):

- **Tenant isolation:** shared database, shared schema, mandatory non-null
  `clinic_id` on every clinic-owned record; child records inherit and verify the
  same clinic context. RLS constrains reads/writes to eligible clinic
  memberships and controlled platform operations; tenant context is derived
  from the authenticated session and active membership — a client-supplied
  `clinic_id` is a selector to validate, never proof of authority.
- **Auth:** Supabase Auth; tenant context derives from session + membership or a
  narrowly scoped temporary grant.

What is actually in the repository (`supabase/config.toml`, `project_id =
"graftvision-local"`):

- `[db] major_version = 17`; migrations enabled; 124 migration files in
  `supabase/migrations/`; seed SQL limited to the tenant foundation
  (`seed/001_tenant_foundation.sql`).
- `[auth]` enabled: `site_url` localhost, `enable_refresh_token_rotation =
  true`, `refresh_token_reuse_interval = 10`, `jwt_expiry = 3600`,
  **global `enable_signup = false`**; `[auth.email]` enables the email/password
  provider **for existing users only** (accounts are provisioned, not
  self-registered), with `double_confirm_changes`, `enable_confirmations`,
  `secure_password_change`, 6-digit OTPs.
- `[storage]` enabled; no public-bucket configuration present.
- `[realtime]` disabled, `[edge_runtime]` disabled, `[analytics]` disabled,
  `[studio]` disabled in the local stack (deliberate minimal surface).
- 124 migrations implement the isolation model: pgTAP suites named
  `tenant_regression`, `tenant_policy_families`, `rbac_foundation`,
  `rbac_boundary` prove the RLS/RBAC boundaries; synthetic seed data only
  (`run-synthetic-seed.mjs --confirm-local-synthetic-seed`).

## Options considered

| Option | Benefits | Risks |
|---|---|---|
| **Supabase (managed Postgres + Auth + Storage)** | Single provider, managed backups/encryption, RLS-native, Auth + Storage in one trust boundary, local stack for development | Provider coupling; managed-service limits; exit requires re-implementing Auth/Storage surfaces |
| **Self-managed Postgres + custom auth** | Full control, no vendor lock-in | Own the credential lifecycle, backup/restore, Auth hardening, and storage security — all P0 security scope with no security team yet |
| **Firebase / other BaaS** | Similar convenience | Weaker first-class RLS semantics; migration cost away from the already-built 124-migration RLS model |
| **Schema-per-clinic or DB-per-clinic** | Stronger physical isolation | Migration fan-out, connection/search-path complexity, operational cost — explicitly rejected for MVP in §11 |

## Decision

Adopt **Supabase's managed PostgreSQL platform** as the single data plane:

- **Database:** shared PostgreSQL 17, shared schema, mandatory `clinic_id`,
  RLS as the enforced isolation boundary, plus defence-in-depth application
  checks (role, permission, record state, patient binding, grant, approval
  conditions) before database calls.
- **Auth:** Supabase Auth, email/password for provisioned users only,
  refresh-token rotation enabled, 1-hour JWT expiry.
- **Storage:** Supabase Storage, private buckets only, access exclusively via
  short-lived signed URLs; public buckets are prohibited (release scans per
  `docs/SECURITY.md` §35).
- **Local development:** the `supabase/config.toml` local stack with realtime,
  edge runtime, analytics and studio disabled; no remote project reference or
  credential committed.

## Consequences

- **Positive:** one provider to harden and audit; RLS gives a database-level
  isolation guarantee that survives application bugs; 124 migrations and pgTAP
  regression suites codify the isolation contract; managed encryption and
  backups reduce operational security burden.
- **Negative:** provider coupling — Auth, Storage, RLS policy language and the
  migration tooling are Supabase-specific; a future database-per-enterprise-tier
  (§11 reserves this) must keep the same application contracts and migration
  tooling.
- **Deferred:** realtime transport is disabled locally (see ADR-004); edge
  functions are disabled (all server logic runs in the Next.js tier or Postgres
  functions).

## Security and privacy implications

- **Tenant isolation:** RLS is the primary enforcement; defence-in-depth
  application checks are required companions, never replacements. pgTAP
  `tenant_regression` / `tenant_policy_families` suites are the regression
  evidence — any migration touching RLS policies must keep them green.
- **Identity:** global signup disabled closes the self-registration attack
  surface; refresh-token rotation and 1-hour JWT expiry bound stolen-token
  lifetime. Auth event handling (deactivation, role change) must revoke sessions
  promptly (`docs/SECURITY.md` §21/§23).
- **Secrets and roles:** `docs/SECURITY.md` DB-SEC-001 requires restricted
  network/provider access, service-specific credentials, and separate
  migration/worker/application database roles with least privilege; no raw
  credential appears in `config.toml` or the repository.
- **Media:** private-by-default storage; signed URLs are the only externalised
  access; bearer tokens (e.g. report-share tokens) are SHA-256 hash-stored —
  plaintext issued once, never persisted (REPORT-004).
- **Backups/encryption:** managed encryption in transit and at rest, encrypted
  backups, restricted backup plane (ENCRYPT-SEC-001, BACKUP-SEC-001); restore
  rehearsals must prove no cross-tenant or revoked-state leakage.
- **Privacy:** patient clinical content never leaves the data plane except
  through authorised, audited, disclosure-class-checked paths (internal vs
  `patient_safe` reports — REPORT-001; doctor-only share links — REPORT-004).

## References

- `supabase/config.toml`, `supabase/migrations/` (124 migrations),
  `supabase/seed/001_tenant_foundation.sql`
- `docs/SYSTEM_ARCHITECTURE.md` §11–12, §21, §22
- `docs/SECURITY.md` §14–17, §34–35, §37–38; ENCRYPT-SEC-001, BACKUP-SEC-001,
  DB-SEC-001, SUPPORT-SEC-001
