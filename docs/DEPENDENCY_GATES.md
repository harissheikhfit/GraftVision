# Dependency Gates

**SECURITY-003** — Implements the VULN controls (SECURITY §§55–57 context).
Verifier: `pnpm verify:dependency-policy`. Audit gate:
`pnpm security:dependency-audit`.

## Gates

1. **Lockfile integrity**: `pnpm-lock.yaml` is committed; installs are
   `--frozen-lockfile` in CI. No unpinned floating ranges for
   security-sensitive packages.
2. **Install-time script control**: `pnpm-workspace.yaml` `allowBuilds`
   allowlists exactly which packages may run postinstall scripts
   (`sharp`, `unrs-resolver`); everything else — including
   `onnxruntime-node` — is denied. A new package needing build scripts
   requires Security review before allowlisting.
3. **Vulnerability audit**: `pnpm security:dependency-audit`
   (`pnpm audit --audit-level=high`) runs in CI and before releases.
   High/Critical findings block the release until fixed, upgraded, or
   formally accepted with a documented exception and expiry.
4. **No unapproved vendor**: adding a dependency that contacts a new
   third-party service (AV vendor, analytics, fonts, error tracking)
   requires Security + Privacy approval first. The malware scanner
   provider interface (`MalwareScanner`) has no approved vendor yet —
   the baseline screen is the only active scanner.

## Process

- Weekly: review `pnpm audit` output; triage new advisories.
- On Critical CVE in a direct dependency: patch within the SLA defined
  in the operations runbook; emergency release if exploitable in our
  configuration.
- Exceptions: recorded in `docs/security-privacy-decision-log.md` with
  the CVE, affected versions, mitigation, owner, and expiry date.

## Verification

- `pnpm verify:dependency-policy` — lockfile present, `allowBuilds`
  configured, audit script registered.
- `pnpm security:dependency-audit` — live registry audit (CI / release).
