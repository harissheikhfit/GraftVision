# Scan Security / Device Gate Evidence (SCAN-006)

## Test files

| File | Kind | Assertions | Status |
|------|------|-----------|--------|
| `apps/web/.../scan/[scanSessionId]/scan-capture-panel.test.tsx` | Vitest (jsdom) | 22 | **22 passed** |
| `packages/database/src/scan-session.test.ts` (token-class block) | Vitest (node) | 4 new | **4 passed** |
| `supabase/tests/database/scan_recovery.test.sql` | pgTAP | 15 | written, **execution pending on Docker-capable hardware** |
| `supabase/tests/database/scan_security_gates.test.sql` | pgTAP | 16 | written, **execution pending on Docker-capable hardware** |

## What is covered without devices

**Pairing replay (pgTAP, pending run):** redeeming a token twice fails the
second time with `INVALID_LIFECYCLE_TRANSITION`; exactly one `paired` event;
status stays `paired`.

**Brute-force limits (pgTAP, pending run):** unknown, truncated token hash and
truncated nonce are denied with generic `SCAN_PAIRING_DENIED`; failed guesses
write no events and change no status (no enumeration oracle). **Known gap:**
there is no per-token attempt counter in the schema — brute-force protection
rests on 256-bit unguessable tokens, generic denials and short expiry. An
explicit rate-limit is NOT implemented and NOT claimed.

**Wrong-patient rejection (pgTAP, pending run):** redemption addresses exactly
the token-bearing session; capture-state reads return only the addressed
session; cross-clinic pair/redeem fail (`P0002`).

**Token classes (Vitest, passed):** one 256-bit bearer token class presented as
QR URL or manual code; uniqueness, base64url shape, deterministic HMAC hash,
no raw-token/hash cross-leakage, mistyped manual code hashes differently.

**Event duplicates (pgTAP, pending run):** same idempotency key on revocation
returns the same revision with no duplicate `revoked` event; uncontrolled
direct table mutation is blocked (`SCAN_CONTROLLED_MUTATION_REQUIRED`).

**Expiry/revoke immediacy (pgTAP, pending run):** revoked sessions deny
capture-state reads and upload authorisation immediately; lapsed expiry is
enforced on reads/uploads; stale `created` sessions flip to `expired` with an
event row at pairing time; a revoked token cannot re-pair; `completed`
sessions cannot be revoked (confirmed work protected).

**a11y pass (Vitest, passed):** every control has an accessible name; progress
and errors are announced via `aria-live`/`role="alert"`; section heading
hierarchy present; camera preview meets iOS inline-playback attributes
(muted + playsInline). Manual screen-reader pass on a real device is OPEN
(see below).

## Device matrix — hardware-dependent items (OPEN)

These cannot be verified without physical devices and remain OPEN:

1. Real camera capture on iOS Safari (permission prompt, rear camera
   selection, torch availability) and Android Chrome.
2. Touch targets ≥ 44pt and gesture behavior on small phones.
3. Device orientation changes mid-capture (portrait ↔ landscape) with the
   camera stream live.
4. QR-code scanning with a physical phone camera (SCAN-002 redemption path).
5. `beforeunload` / background-tab behavior on mobile Safari (tab suspension
   with a local-only shot).
6. Screen-reader pass (VoiceOver/TalkBack) over the full capture flow.
7. Performance on low-end Android (client-side metric computation on
   12MP photos).

## Realtime dependency

Laptop-side revocation/expiry push to the capture screen is delivered via
the **SCAN-004** realtime event contract (now Done): the capture screen
subscribes to its exact scoped session channel (`scan.{clinicId}.
{scanSessionId}`) through a contract-conformant outbox polling transport
until the managed Realtime transport is enabled, flips to the unavailable
screen immediately on `scan.session.revoked`/`scan.session.expired`, and
keeps the 30s + tab-visibility + reconnect poll as the authorised-recovery
fallback for missed pushes.
