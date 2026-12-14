# Secret Rotation Runbook

**SECURITY-003** — Implements SECRET-SEC-001 (SECURITY §55).
Scan config: `.gitleaks.toml`. Verifier: `pnpm verify:secret-scan-policy`.

## Golden rule

**Revoke/rotate first, clean up second.** A detected exposure triggers
immediate revoke/rotation of the exposed credential *before* any history
rewriting or cleanup. Cleanup without rotation leaves the secret valid.

## What counts as a secret

API keys, service tokens, private keys, signing keys, database passwords,
provider credentials, webhook signing secrets. Session/token *hashes* and
synthetic test fixtures are not secrets.

## Storage rules

- Secrets live in the approved environment-specific secret manager,
  scoped by service and environment, with least privilege.
- Never commit `.env` secrets. Never expose secrets in client bundles,
  build logs, tickets, or chat. Never share production credentials with
  local/staging. Never copy production secrets into staging "to simplify".
- Secret scanning covers the repository, history, artefacts, logs, and CI.

## Rotation triggers

- Scheduled rotation per the secret's policy (documented per secret).
- On any suspected or confirmed exposure (scan finding, log leak, staff exit).
- On provider incident or CVE affecting the secret's system.

## Rotation procedure

1. **Contain**: identify every place the exposed value exists
   (repo history, artefacts, logs, chat, screenshots). Do not delete
   evidence yet.
2. **Revoke/rotate**: generate the new credential in the secret manager;
   revoke the old one at the provider. Verify the old value is dead
   (a probe with the old value must fail).
3. **Deploy**: roll the new value to every environment that used the old
   one (staging first, then production). Verify health checks pass.
4. **Clean**: purge the value from git history, artefacts, and logs where
   feasible (history rewrite only after rotation is confirmed).
5. **Review**: record a security event, note the blast radius, and schedule
   a lessons-learned note in `docs/security-privacy-decision-log.md`.

## Emergency contacts

Defined per environment in the deployment runbook (`docs/DEPLOYMENT.md`).
Production rotation requires the on-call engineer plus Security approval;
the platform owner (Haris) is notified for any production credential
rotation.

## Verification

- `pnpm verify:secret-scan-policy` — gitleaks config present, seeded
  positive/negative fixtures behave, no `.env` files tracked, runbook
  present.
- CI runs `gitleaks detect --config .gitleaks.toml` on every push.
