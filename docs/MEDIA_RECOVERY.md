# Media Recovery (MEDIA-004)

How failed clinical media uploads are retried, resumed, reviewed and —
only for drafts — deleted.

## Bounded retries

`retryWithBoundedBackoff` (in `@graftvision/database`) is the single retry
primitive for transient upload failures:

- **Bounded**: at most `maxAttempts` total attempts (including the first).
  Retries are never infinite; the last error is rethrown unchanged.
- **Backoff**: exponential (`baseDelayMs * 2^(n-1)`), capped at `maxDelayMs`,
  with ±jitter (default 20%) to avoid thundering herds.
- **Injectable**: `sleep`, `random` and `onAttempt` hooks make the policy
  fully deterministic under test.

## Attempt ledger

Every upload pipeline stage (`authorise → upload → register → finalise`)
is traced into the append-only `media_upload_attempt` table via
`withMediaUploadAttempt`:

- Records `started`, then `succeeded`, `failed`, or `timeout` (timeout is a
  distinct outcome — a request that timed out after the bytes landed is not
  the same as one that never sent).
- The attempt number is sequenced server-side; clients cannot rewrite history.
- Telemetry failures are swallowed: tracing can never break the upload.

## Reconciliation: resume from failure

`reconcile_media_upload(session, idempotency_key)` answers "where does this
upload stand?" without side effects:

| Situation | `next_action` |
|---|---|
| Key unknown, no attempts | `resume_authorise` |
| Last attempt failed/timed out at stage S | `resume_<S>` (authorise/upload/register/finalise) |
| Registered but never finalised (timeout-after-upload) | `resume_finalise` |
| Validated or quarantined | `complete` |
| Rejected | `retake_required` |

The client keeps the **same** `assetId` + `idempotencyKey` across retries
(the capture screen stores them in a ref until success or discard), so the
server resumes the same logical upload instead of duplicating it.

The review UX surfaces the reconciled action in plain language
(`describeNextAction`): "Resume the upload.", "This photo was rejected —
take it again.", etc. Sync state is always truthful: a photo is only
"uploaded" when the server acknowledges it (SCAN-005); anything else stays
"on this device only".

## Failed / rejected / retake

- **Failed** (network, server error): the shot stays local, the button reads
  "Retry upload", and the retry reuses the idempotency key.
- **Rejected** (validation verdict): the review card shows "rejected — retake
  needed"; reconciliation returns `retake_required`. Rejected assets are
  clinical records — they are never auto-deleted.
- **Quarantined** (duplicate): "held for review (duplicate)"; the doctor
  decides. Never auto-deleted.

## Draft deletion workflow

`delete_draft_media_asset` removes an upload **draft** — an asset that never
reached a validation verdict — plus its attempts, idempotency rows and
derivatives, then removes the orphaned private object through the storage
API. It refuses with `MEDIA_DRAFT_DELETE_DENIED` for any asset with a
validation receipt:

> **No permanent clinical deletion.** Validated, quarantined and rejected
> assets are clinical records. They can be superseded by retakes, never
> deleted through this path.

## Offline and stale sessions

- Offline: uploads are blocked before they start; the photo stays local-only
  with an explicit banner. Queued-then-offline is not a state — there is no
  silent background queue that could upload after a session expires.
- Stale sessions: every recovery primitive re-validates the session context
  (`require_scan_capture_context`); an expired or revoked session denies
  reconciliation and deletion, and the screen wipes local artifacts.
- Wrong attachment: the idempotency key is bound to (clinic, actor, session,
  asset); a key presented against a different session or asset raises
  `MEDIA_RECONCILE_INVALID` / mismatch errors instead of attaching.
