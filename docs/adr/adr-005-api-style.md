# ADR-005 — API style and transport boundaries

**Status:** Accepted
**Date:** 2026-10-14
**Task:** DOC-011

## Summary

GraftVision uses a **hybrid internal API**: REST-style domain endpoints for core
resources and explicit actions; trusted **server actions / internal RPC** for
same-repository orchestration; **durable asynchronous job resources** for media,
AI, 3D, reports, and exports; **narrowly scoped realtime channels** for scan and
presentation; and **no public external API in MVP**. The API contract — not the
transport — owns tenant scoping, permission, state, concurrency, idempotency,
and audit rules (`docs/API_SPEC.md` §8).

## Context

The system needs one coherent contract across the clinic web app, scan and
presentation shells, server boundaries, and background jobs — while keeping
clinical-data paths server-side and audit-complete. `docs/API_SPEC.md` is a
98-section contract covering principles (§4), versioning (§9), authentication
(§11), authorisation (§12), tenant scoping (§13), idempotency (§25), concurrency
and optimistic locking (§26–27), error model (§18), background jobs (§34),
webhooks (§35), and realtime (§36).

The §8 style-decision table records the recommended hybrid:

| Style | MVP suitability | Notes |
|---|---|---|
| REST | Recommended for domain resources and explicit actions | Familiar semantics, explicit security review; upgrade trigger: publish stable OpenAPI later |
| GraphQL | Not recommended for MVP | Field-level authorisation, query cost, tenant-leakage risk |
| RPC / server actions | Recommended selectively for internal UI orchestration | Strong monorepo typing; keep domain semantics independent so a REST contract can be exposed later |
| Hybrid internal API | **Recommended** | REST domain boundary + internal RPC convenience + async jobs + realtime sessions, with **one shared domain layer** so policy is never duplicated |

What is actually implemented: server-only typed boundaries in
`packages/database` (e.g. `report-gates`, `material-change`, report share/PDF
boundaries) called from Next.js Server Actions (e.g.
`uploadModelPackageAction`); database functions as the mutation choke-point
(SECURITY DEFINER with no ordinary access); provider callbacks restricted to
internal integration endpoints with signature verification (§35).

## Options considered

See the §8 table above. In summary: pure REST (rejected for MVP — endpoint
sprawl and over-fetching risk for internal orchestration), pure GraphQL
(rejected — field-level authorisation and tenant-leakage complexity), and the
adopted hybrid.

## Decision

- **Domain resources and explicit actions:** REST-style semantics (resource /
  action / idempotent operation), with the full contract in `docs/API_SPEC.md`.
- **Internal UI orchestration:** trusted server actions / internal RPC within
  the monorepo, adapting the same authorisation/validation/audit core — no
  duplicated rule paths.
- **Long-running work:** durable job resources per the §34 pattern (opaque ID,
  idempotency key, bounded attempts, safe errors), never synchronous waits.
- **Realtime:** narrowly scoped channels for scan and presentation only
  (ADR-004); realtime is notification, not authority.
- **External surface:** **no public external API in MVP.** Provider callbacks
  (identity, email, storage, AI/3D) are internal integration endpoints with
  provider-specific signature verification, replay limits, and idempotency.
  Clinic webhooks are a reserved post-MVP product requiring event allowlists,
  per-clinic secrets, and privacy review.

## Consequences

- **Positive:** one authorisation/validation/audit core across transports;
  internal orchestration stays type-safe and server-side; the external attack
  surface stays minimal (no partner API to version or deprecate).
- **Negative:** external integrations (EMR, partner clinics) have no
  first-class API in MVP — they wait on the post-MVP webhook/API product;
  implicit server-action contracts need the same review discipline as explicit
  REST endpoints.
- **Migration path:** when external reuse emerges, expose a versioned REST
  contract adapted from the existing domain core; publish stable OpenAPI at
  that point (§8 upgrade trigger).

## Security and privacy implications

- **Single policy core:** the API contract owns tenant, permission, state,
  concurrency, idempotency, and audit rules — transports adapt it but never
  re-implement it. This is the structural defence against inconsistent
  authorisation between REST paths and server actions.
- **Server-side enforcement:** mutations funnel through SECURITY DEFINER
  database functions and server-only boundaries; client-supplied identifiers
  (e.g. `clinic_id`) are selectors to validate, never authority (§13).
- **Idempotency and concurrency:** idempotency keys (§25) and optimistic locking
  (§26–27) prevent duplicate clinical writes on retry — critical for
  graft-plan and approval mutations where double-application would be a
  clinical-safety defect.
- **No public API:** keeping the external surface closed in MVP removes partner
  credential management, token scoping for third parties, and public
  rate-limit/abuse exposure from the threat model (`docs/SECURITY.md` §13).
- **Webhooks:** internal-only provider callbacks require verified signatures,
  timestamp/replay limits, bounded schemas, and tenant/job lookup from stored
  context — never from the callback payload alone.
- **Privacy:** field selection (§24) and the error model (§18) must not leak
  clinical content or tenant-existence information in errors; audit correlation
  (§29) ties every API action to its audit trail.

## References

- `docs/API_SPEC.md` §8 (API Style Decision), §11–13, §18, §24–29, §34–36
- `docs/SYSTEM_ARCHITECTURE.md` §9
- `packages/database/src/` (server-only boundaries: `report-gates`,
  `material-change`, report share/PDF modules)
- `apps/web/src/app/(clinic)/clinic/patients/[patientId]/consultations/[consultationId]/model-upload-panel.tsx`
  (server action example)
