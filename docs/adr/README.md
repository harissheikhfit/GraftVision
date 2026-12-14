# Architecture Decision Records — GraftVision

This directory holds the project's Architecture Decision Records (ADRs). Each ADR
captures one significant technical decision: the context, the options considered,
the decision taken, its consequences, and its security/privacy implications.

## Index

| ADR | Title | Status | Date |
|---|---|---|---|
| [ADR-001](adr-001-package-manager.md) | Package manager and workspace tooling | Accepted | 2026-10-14 |
| [ADR-002](adr-002-frontend-framework.md) | Frontend framework and monorepo application architecture | Accepted | 2026-10-14 |
| [ADR-003](adr-003-database-auth-storage.md) | Database, authentication, and storage platform | Accepted | 2026-10-14 |
| [ADR-004](adr-004-background-jobs-realtime.md) | Background jobs and real-time event transport | Accepted (architecture); transport not yet active | 2026-10-14 |
| [ADR-005](adr-005-api-style.md) | API style and transport boundaries | Accepted | 2026-10-14 |
| [ADR-006](adr-006-region-capture-experience.md) | Region capture experience: app-like 3D model front door | Accepted — confirmed by Haris in chat 2026-10-14 | 2026-10-14 |

## How to use

- ADRs are numbered sequentially (`ADR-NNN`). New decisions append a new file; never
  renumber or silently rewrite an existing record.
- Superseded decisions get a `Status: Superseded by ADR-XXX` header and a pointer to
  the replacement record; the original text is preserved.
- Each ADR must record: context, options considered, decision, consequences, status,
  and explicit security/privacy implications (per task DOC-011 acceptance criteria).
- Decisions are grounded in what is actually implemented in the repository
  (`package.json`, `supabase/config.toml`, `docs/SYSTEM_ARCHITECTURE.md`,
  `docs/SECURITY.md`, `docs/API_SPEC.md`). An ADR never contradicts the implementation;
  if implementation and an ADR disagree, the implementation is investigated and the ADR
  updated through a new dated revision entry at the top of the file.

## Conventions

- Filenames: `adr-NNN-short-slug.md` (lowercase, zero-padded).
- ADR content follows the same structure: Summary, Context, Options considered,
  Decision, Consequences, Security and privacy implications, Status, References.
- Changes follow the changelog process in `docs/CHANGELOG.md`; ADR additions and
  revisions are recorded there under `Documentation`.
