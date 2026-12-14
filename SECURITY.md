# Security Policy

GraftVision handles clinic workflows, so security reports are taken seriously.

## Reporting a vulnerability

Please do **not** open a public issue for security problems. Instead, report
privately through GitHub's private vulnerability reporting on this repository
(Security tab → Report a vulnerability), or contact the maintainer directly.

Include what you found, how to reproduce it, and the impact you believe it has.
You should receive an acknowledgement within a few days.

## Scope notes

- Development and review always use synthetic demo data — never real patient data.
- Tenant isolation is enforced at the database layer (row-level security) and
  covered by pgTAP regression suites.
- AI-assisted planning output stays in proposal state until a doctor reviews and
  accepts, edits, or rejects it. There is no AI "approved" state.
