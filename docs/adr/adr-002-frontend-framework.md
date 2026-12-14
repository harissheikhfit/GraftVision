# ADR-002 — Frontend framework and monorepo application architecture

**Status:** Accepted
**Date:** 2026-10-14
**Task:** DOC-011

## Summary

GraftVision builds on **Next.js 16 App Router with React 19 and TypeScript
(strict)**, structured as a pnpm/Turborepo monorepo with three apps
(`apps/web`, `apps/scan`, `apps/present`) and five shared packages
(`packages/auth`, `packages/config`, `packages/database`, `packages/types`,
`packages/ui`).

## Context

The product needs a clinic-facing web application, a scan-capture experience,
and a presentation display experience, all sharing domain logic, RBAC, and UI
tokens. `docs/SYSTEM_ARCHITECTURE.md` §9 defines the application and package
boundaries; `docs/API_SPEC.md` §8 recommends trusted server actions for
same-repository orchestration. The implementation already records the framework
choice:

- `apps/web/package.json`: `"next": "16.2.11"`, `"react": "19.2.8"`,
  `"react-dom": "19.2.8"`, build/dev/lint/typecheck via Next.js (`next build`,
  `next dev`, `tsc --project tsconfig.json --noEmit`).
- Root `package.json` dev-dependencies include TypeScript; `tsconfig.base.json`
  has `"strict": true`.
- `packages/auth` also depends on Next (auth package is Next-aware).
- Current shells: `apps/web` is the future clinic web application (minimal
  development shell); `apps/scan` and `apps/present` exist as shells for the
  scan-capture and presentation-display experiences.
- Shared packages: `auth` (identity/sessions/RBAC integration), `database`
  (server-only typed boundaries over Postgres functions), `types`, `ui`
  (shared design tokens/components), `config` (shared tooling config).

## Options considered

| Option | Benefits | Risks |
|---|---|---|
| **Next.js App Router (React, TypeScript)** | Server Components + Server Actions keep clinical data paths server-side; shared TypeScript types with database boundaries; single framework for web, scan and present shells | Framework coupling for orchestration layer; upgrade surface on major Next/React releases |
| **Separate SPA + standalone API server** | Clean framework decoupling; API reusable by native clients | Two codebases, two deployment units, duplicated validation/auth logic; heavier MVP operations |
| **Multiple frameworks per app** | Pick best-of-breed per surface | Duplicated components/tokens/RBAC logic; divergent security posture |

## Decision

Standardise on **Next.js 16 App Router + React 19 + strict TypeScript** across
all three apps, with domain logic in shared packages:

- `apps/web`: the clinic web application (consultations, plans, approvals,
  reports).
- `apps/scan`: the scan-capture experience (guided photo capture flows).
- `apps/present`: the presentation-display experience.
- Shared packages carry the trust boundary: `packages/database` exposes
  **server-only** typed boundaries (validated inputs before every database call),
  keeping raw SQL and service credentials out of browser code; `packages/ui`
  enforces shared clinical-safe design tokens.

## Consequences

- **Positive:** one framework to secure, upgrade, and test; server-side data
  paths by default; typed end-to-end contracts between UI and server boundaries;
  shared `ui` package enforces consistent clinical-safe presentation (e.g.
  provisional-AI labelling, patient-safe vs internal disclosure classes).
- **Negative:** orchestration is coupled to Next.js Server Actions conventions;
  major-version upgrades (Next, React) are project-wide events requiring a test
  sweep.
- **Migration path:** per `docs/API_SPEC.md` §8, domain service semantics stay
  independent of the transport; if an external REST contract is later exposed,
  it adapts the same authorisation/validation/audit core.

## Security and privacy implications

- **Server-side trust boundary:** clinical reads/writes flow through Server
  Actions and server-only `packages/database` boundaries; service-role database
  credentials and raw SQL never enter browser bundles (`packages/auth` Next
  integration must remain server-side — browser code receives session-scoped
  authority only).
- **Shared UI tokens:** labelling rules that carry clinical-safety meaning
  (provisional-AI marking, disclosure class, watermarks) live in the shared `ui`
  package so no app can accidentally render clinical content without them.
- **Framework attack surface:** Next.js brings its own surface (routing,
  caching, server actions); upgrades must be evaluated for security advisories
  before adoption, and lockfile review (see ADR-001) covers transitive
  framework dependencies.
- **Privacy:** all three apps are clinic-internal surfaces; no public patient
  portal exists in MVP (see ADR-005 — no public external API). Patient data
  rendered by these apps is governed by the tenant-isolation and report-security
  rules (see ADR-003, DOC-010 log).

## References

- `apps/web/package.json`, `apps/scan`, `apps/present`, `packages/*`
- `docs/SYSTEM_ARCHITECTURE.md` §9 (Application Architecture), §10 (Shared
  Package Architecture)
- `docs/API_SPEC.md` §8 (API Style Decision)
- `tsconfig.base.json`
