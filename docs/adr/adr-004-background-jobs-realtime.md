# ADR-004 — Background jobs and real-time event transport

**Status:** Accepted (architecture); local realtime transport not yet active
**Date:** 2026-10-14
**Task:** DOC-011

## Summary

Long-running work (media processing, AI/3D reconstruction, report PDF rendering,
exports) runs as **durable database-backed jobs** with explicit
claim/complete/fail/retry semantics per the job API pattern in
`docs/API_SPEC.md` §34. Change notification and temporary-session coordination
use **Supabase Realtime** as the MVP event transport per
`docs/SYSTEM_ARCHITECTURE.md` §19 — but realtime is currently **disabled in the
local stack**, the SCAN-004 live transport is not delivered, and realtime is
never the authority for state. There is no separate worker framework or external
message broker in MVP.

## Context

Several domains need asynchronous execution: 3D reconstruction
(`reconstruction_job_foundation` migration `20260801000019`), report PDF
rendering (`report_pdf_jobs` migration `20260929210000`), share/export grants,
and media processing. `docs/API_SPEC.md` §34 defines the canonical job shape
(opaque ID, immutable clinic/patient/source scope, type, requester, idempotency
key, priority policy, status, attempts, safe error, processor version, output
references, timestamps, cancellation/invalidation state; statuses
`queued`/`running`/`succeeded`/`failed`/`cancel_requested`/`cancelled`/
`invalidated`).

What is actually implemented:

- **Job tables in Postgres:** `report_pdf_job` (queued/running/succeeded/failed,
  bounded attempts, deterministic render snapshot + SHA-256, watermark lines,
  metadata-sanitisation attestation, closed failure vocabulary) with an
  immutable `report_pdf_job_event` ledger; controlled by `request_report_pdf` /
  `claim_report_pdf_job` / `complete_report_pdf_job` / `fail_report_pdf_job` /
  `retry_report_pdf_job` / `read_report_pdf_job` SECURITY DEFINER functions with
  no ordinary access (REPORT-003, changelog 2026-09-29).
- **Reconstruction jobs** follow the same pattern (migrations
  `20260801000019_reconstruction_job_foundation`,
  `20260801000057_reconstruction_revision_qualification`).
- **Realtime:** `docs/SYSTEM_ARCHITECTURE.md` §19 names Supabase Realtime the
  suitable MVP transport; `docs/API_SPEC.md` §36 defines the event strategy
  (opaque event ID, clinic-bound channel, resource type/ID, sequence/revision,
  minimal payload, schema version; clients dedupe by event ID and reconcile
  against server state). PRESENT-002 built a monotonic per-session event outbox
  (sequence numbers) explicitly "for the future realtime transport — the
  SCAN-004 live transport is not a dependency" (changelog 2026-09-29).
- `supabase/config.toml` has `[realtime] enabled = false`; no broker, queue
  service, or edge-runtime worker is configured or deployed.

## Options considered

| Option | Benefits | Risks |
|---|---|---|
| **DB-backed job tables + SECURITY DEFINER claim functions (chosen)** | Jobs inherit RLS/audit/migration discipline; no new infrastructure; claim semantics prevent double-processing; idempotent creation | Throughput ceiling of polling claim; no built-in scheduling/delayed execution |
| **External queue (BullMQ/SQS/Cloud Tasks)** | Mature retries/scheduling/dead-letter | Second infrastructure dependency, separate auth/tenant scoping, additional audit surface |
| **Supabase Edge Functions as workers** | Colocated with data | Edge runtime disabled in local stack; adds deployment/secret surface; rejected for MVP |
| **Realtime via dedicated gateway (WS/SSE)** | Full protocol control | Own the scaling, presence, and auth-per-channel problems; heavier operations |
| **Supabase Realtime (chosen)** | Managed transport, Auth-integrated, no new infrastructure | Provider coupling, channel misconfiguration risk, transient loss, cost at high concurrency |

## Decision

- **Jobs:** durable Postgres job tables per domain with the §34 contract —
  controlled functions (request/claim/complete/fail/retry/read), idempotency
  keys, bounded attempts, safe error vocabulary, immutable event ledgers, and
  full audit rows. Job **rules** (what may run, under which conditions) live in
  versioned clinical rules that fail closed when unregistered (e.g.
  `report-pdf-v1`; see DOC-010 log). Worker execution itself runs in trusted
  server code (Next.js tier / server boundaries), never in the browser.
- **Realtime:** Supabase Realtime is the selected MVP event transport, carrying
  **change notification and temporary-session coordination only — never primary
  authority**. PostgreSQL remains authoritative; the server publishes or
  authorises only tenant- and session-scoped events; events carry minimal
  payloads and receivers reconcile against server state after reconnect.
- **Explicitly deferred:** the live realtime transport (SCAN-004) is not
  delivered; local realtime is disabled; ordering guarantees exist only where a
  per-session sequence is enforced (PRESENT-002 outbox).

## Consequences

- **Positive:** jobs are auditable, tenant-scoped, and governed by the same
  clinical-rule registry as synchronous paths; no second infrastructure to
  secure; realtime, when enabled, reuses Auth and RLS scoping.
- **Negative:** job throughput is bounded by claim-polling; no built-in
  delayed/scheduled execution — scheduling needs a new ADR; realtime absence
  means scan/presentation progress currently surfaces via authorised state
  refresh, not push.
- **Upgrade trigger:** a dedicated broker or gateway becomes a candidate when
  volume, ordering, presence, regional latency, or reliability demands exceed
  managed realtime — per §19 the exit strategy is the product-owned event
  envelope and reconciliation endpoint contract, which PRESENT-002 already
  pre-builds.

## Security and privacy implications

- **Job authority:** worker callbacks use service identity and validate the
  stored job; **clients cannot submit success** (§34). Only controlled
  SECURITY DEFINER functions mutate job state; no ordinary role has direct
  write access.
- **Fail-closed rules:** job pipelines consult versioned clinical rules and
  refuse to proceed when a rule is unregistered (e.g. `report-pdf-v1` gates
  every PDF request). Rules are deliberately unseeded; the platform owner
  registers them post-deploy.
- **Realtime scoping:** channels are exact-resource scoped and expire with the
  user/temporary session; authorisation occurs at join and on sensitive
  commands. Prohibited payloads (§36) include patient lists, medical history,
  unrelated patients, raw provider responses, secrets, and internal reports —
  the transport carries notifications, not clinical content.
- **Phone-to-server asymmetry:** the phone never publishes an event that
  directly changes clinical state; it submits a validated command or upload
  confirmation, and the server emits the resulting event (§19).
- **Privacy:** job payloads and event envelopes carry the minimum fields needed;
  scan-session event consumers are limited to the initiating laptop and paired
  phone.

## References

- `docs/API_SPEC.md` §34 (Background Job API Pattern), §36 (Real-Time Event
  Strategy)
- `docs/SYSTEM_ARCHITECTURE.md` §19 (Real-Time Synchronisation Architecture)
- `docs/SECURITY.md` §40 (Background Job Security), §28–30 (session security)
- `supabase/config.toml` (`[realtime] enabled = false`)
- `supabase/migrations/20260801000019_reconstruction_job_foundation.sql`,
  `supabase/migrations/20260929210000_report_pdf_jobs.sql`
