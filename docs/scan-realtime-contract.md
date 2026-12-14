# Scan Realtime Event Contract (SCAN-004)

Realtime carries change notification and temporary-session coordination, never
primary authority. PostgreSQL remains authoritative; the server publishes or
authorises only tenant- and session-scoped events; events carry minimal
payloads and receivers reconcile against server state after reconnect
(API_SPEC §36, SYSTEM_ARCHITECTURE §19, ADR-004).

## Channel naming

One channel per clinic + scan session, named exactly:

```
scan.{clinicId}.{scanSessionId}
```

- There are **no global broadcasts**, no clinic-wide fan-out channels, and no
  patient-wide topics.
- The initiating laptop and the paired phone join only this channel.
- The channel name is derived **server-side at join time**
  (`graftvision_private.authorise_scan_realtime_channel`) and handed to the
  client in the join acknowledgement. Clients never construct or guess
  channel names; a subscription whose channel does not bind to the authorised
  clinic + session is rejected before any event is processed.
- Authorisation occurs at join and is revalidated on reconnect and on
  sensitive commands. A session that expires or is revoked stops emitting;
  reconnect revalidation denies joins for dead sessions.

## Event envelope

Every event carries:

| Field | Meaning |
|---|---|
| `id` | Opaque event UUID — the dedupe key |
| `schemaVersion` | `1` (envelopes with any other version are rejected) |
| `channel` | The exact scoped channel; must bind to `clinicId` + `scanSessionId` |
| `clinicId` / `scanSessionId` | Tenant + session scope |
| `resource` | `{ type, id }`; type ∈ `scan_session` \| `scan_capture_step` \| `scan_capture_asset` |
| `eventType` | One of the vocabulary below |
| `sequence` | Monotonic per-session sequence number (1, 2, 3, …) |
| `occurredAt` | ISO timestamp of the server-side mutation |
| `actorClass` | `laptop` \| `device` (capture phone) \| `system` |
| `payload` | Minimal operational references only (see allowlist) |

### Event vocabulary

- Lifecycle: `scan.session.created`, `scan.session.paired`,
  `scan.session.completed`, `scan.session.expired`, `scan.session.revoked`
- Capture: `scan.capture.step_completed`, `scan.capture.step_retaken`,
  `scan.capture.review_ready`, `scan.capture.completed`
- Upload: `scan.upload.authorized`, `scan.upload.progress`,
  `scan.upload.completed`
- Quality: `scan.quality.saved`, `scan.quality.retake_requested`,
  `scan.quality.overridden`

### Payload allowlist

Payload keys are restricted to an explicit allowlist, enforced both in the
TypeScript contract (`SCAN_REALTIME_PAYLOAD_KEYS`) and by a database check
constraint (`scan_realtime_event_payload_keys_ck`):

`status`, `step_code`, `asset_id`, `capture_revision`, `capture_status`,
`progress_percentage`, `progress_stage`, `quality_state`, `reason_code`,
`retake_count`, `completed_step_count`, `connection_id`.

Payloads carry session/media references and counters only — never diagnoses,
patient lists, medical history, or any other clinical content. The phone
never publishes an event that directly changes clinical state; it submits a
validated command or upload confirmation, and the server emits the resulting
event.

## Sequence, dedupe, and gaps

- The server assigns the next monotonic per-session sequence under a row lock
  on the scan session; `(scan_session_id, sequence_number)` is unique.
- Publishing is idempotent: the `(clinic, actor, request_family, idempotency_key)`
  key returns the original event ID and sequence on replay — no duplicates.
- Clients dedupe by event ID and order by the per-session sequence.
- Ordering is guaranteed only where the per-session sequence is enforced, so
  clients must tolerate delayed or repeated events:
  - `sequence === last + 1` → process.
  - `sequence <= last` → replay, drop.
  - `sequence > last + 1` → **gap**: do not process out of order; run an
    authorised state refresh (read the outbox from the last sequence).

## Connection acknowledgement

1. The client joins with a fresh `connectionId` and its last seen sequence.
2. The server records the acknowledgement (monotonic per device role —
   `laptop` / `device`; the marker never moves backwards) and answers with
   the current head sequence (`acknowledge_scan_realtime_session`).
3. The client reconciles any gap from the outbox
   (`read_scan_realtime_outbox(session, provider, sessionId, fromSequence, limit)`)
   instead of replaying history.
4. An acknowledgement claiming a sequence beyond the head is rejected.

## Transport

Supabase Realtime is the selected MVP transport but is **not yet active** in
the local stack (`supabase/config.toml` `[realtime] enabled = false`). The
contract is the product-owned envelope that any transport must honour:

- `pg_notify('scan_realtime', …)` fires on every publish; the future managed
  publisher fans the envelope out from `public.scan_realtime_event`.
- Until then, the capture screen uses `createOutboxPollingTransport`
  (`apps/web/src/lib/scan-realtime.ts`) — a contract-conformant transport
  backed by the authoritative outbox that preserves scoped channels,
  envelope validation, dedupe, sequencing, and gap-driven reconciliation.
  The Supabase Realtime adapter is a drop-in replacement for it.

Client subscription helpers: `createScanRealtimeSubscription` binds one
scoped channel, validates every envelope, dedupes by event ID, and hands
sequence gaps back to the consumer for an authorised refresh.
