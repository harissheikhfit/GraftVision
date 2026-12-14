# Rate, Brute-Force and Abuse Control Catalogue

**SECURITY-002** — Implements SECURITY §52 (RATE-SEC-001) and §53.
Policy code: `packages/auth/src/server/rate-limit.ts`.
Signal ledger: `supabase/migrations/20260929240701_security_signals.sql`
(`security_signal`, append-only, service-only).
Policy verifier: `node tooling/verify-rate-limit-policy.mjs`
(`pnpm verify:rate-limit-policy`).

> **Status: proposed.** Every exact value below is a proposal and requires
> **Product + Security approval** before production (same convention as the
> session durations in SD-009). Tuning follows staging traffic observation.

## Design principles

- **Layered keys**: IP/network, identity, device/session, clinic, token,
  action, provider cost. Bucket keys hash the client IP (SHA-256, truncated);
  raw IPs are never stored or logged.
- **Progressive delay, not hard lockout, for login**: the brute-force budget
  is keyed on the composite (normalised identity + IP hash). There is
  deliberately **no identity-only hard lockout** — an attacker must not be
  able to deny a victim access by burning their budget (lockout-denial
  resistance).
- **Generic errors everywhere**: `RATE_LIMITED` (429 + `Retry-After`),
  `AUTH_INVALID_CREDENTIALS` for all login failures. Unknown identities are
  delayed identically to known ones — no enumeration.
- **Clinical retries are never silently dropped**: `withRateLimit` accepts an
  idempotency/dedupe key; replays reuse the first decision without consuming
  extra budget (§52).
- **Alert signals**: every denial and suspected brute-force episode emits a
  `SecuritySignal` through the injected sink; the durable sink is the
  `security_signal` ledger (`recordSecuritySignal` in
  `@graftvision/database`).
- **Tenant fairness**: per-clinic buckets on shared resources (report
  generation, exports, AI/3D jobs) so one clinic cannot exhaust shared
  workers or storage.

## Proposed limits

| Surface | Bucket key | Limit | Window | Notes |
|---|---|---|---|---|
| Login (`loginAction`) | identity + IP | progressive delay 1s → 30s | per failure | signal at 10 consecutive failures |
| Session activity heartbeat | IP | 60 | 1 min | |
| Session lock | IP | 30 | 1 min | |
| Session revoke (one) | IP | 30 | 1 min | |
| Session revoke-all | IP | 10 | 1 min | sensitive; tight |
| CSP report collector | IP | 60 | 1 min | abuse of the collector |
| Scan pairing redemption | IP | 20 | 10 min | token probing |
| Password recovery request | identity + IP | 3 | 1 hour | enumeration-sensitive |
| Invitation create | clinic + actor | 10 | 1 hour | invitation spam |
| Signed-link access | token | 20 | 1 hour | share-token probing → signal |
| File reservation / upload authorise | user | 30 | 1 hour | |
| Patient search | user | 60 | 1 min | scraping guard |
| Report generation | clinic | 10 | 1 hour | worker fairness |
| Report share create | clinic | 20 | 1 hour | |
| Data export | clinic | 5 | 1 hour | bulk-export signal above threshold |
| Support request | user | 10 | 1 hour | support-grant misuse |
| AI / 3D jobs | clinic (+ entitlement) | per plan | 1 hour | entitlement-gated |
| Public verification pages | IP | 30 | 1 hour | bot scraping |

## Distributed enforcement

The default store is in-memory (single instance). Multi-instance
deployments **must** inject a shared `RateLimitStore` (Redis). The store
contract is distributed-safe: two `SlidingWindowRateLimiter` instances
sharing one store aggregate counts (asserted in
`rate-limit.test.ts`). Until the shared store lands, run a single web
instance or accept per-instance budgets.

## Abuse signals catalogue

Persisted to `security_signal` (append-only, immutable trigger, RLS forced):

- `rate_limit_exceeded` — any 429 denial
- `brute_force_suspected` — 10 consecutive login failures on one composite key
- `account_enumeration_suspected` — repeated foreign identifiers
- `share_token_probing` — share-token miss bursts
- `invitation_spam_suspected` — invitation bursts
- `bulk_export_suspected` — export volume anomaly
- `lockout_denial_attempt` — patterns suggesting deliberate victim lockout

False positives have an authorised recovery path: budgets reset on
successful authentication, and support can clear a composite key after
identity verification.

## Open decisions

- Exact values above — **Product + Security approval required**.
- Shared (Redis) store selection and WAF/bot-detection layer (§54) —
  privacy/accessibility review before any managed bot control.
- Alert routing (who gets paged on `brute_force_suspected`) — OBSERVE runbooks.
