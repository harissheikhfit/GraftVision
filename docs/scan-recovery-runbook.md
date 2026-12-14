# Scan Session Recovery Runbook

Operational recovery for scan-session capture failures. Audience: clinic
staff and support. Related: `docs/scan-capture-guide.md`, SCAN-005.

## 1. Pairing code expired

**Symptom:** capture screen shows "Capture session unavailable"; countdown
reached zero.

**What is safe:** every upload the server confirmed ("Uploaded and validated"
or a quality verdict on the checklist) is on the server and unaffected.

**What is lost:** photos still "on this device only" were never uploaded and
cannot be recovered — retake them.

**Recovery:**
1. On the consultation screen, generate a **new** pairing code (reissue is a
   fresh session + fresh code; an expired/revoked code can never be re-armed).
2. Open the new capture screen and retake only the missing angles.

## 2. Session revoked from the laptop

**Symptom:** capture screen flips to "Capture session unavailable" immediately
via the SCAN-004 realtime contract (`scan.session.revoked` on the session's
scoped channel) or within ~30 seconds via the liveness-poll fallback if the
push is missed.

**Recovery:** same as expiry — ask the front desk for a new pairing code.
Local device data is wiped automatically on the transition.

## 3. Device offline mid-capture

**Symptom:** "You are offline" banner; the Upload button is disabled; shots
are labeled "on this device only".

**Rules (no indefinite offline):**
- Keep capturing — the pre-check and local review work fully offline.
- Do **not** close the tab or let the session expire while photos are
  local-only; only confirmed uploads survive expiry.
- On reconnect, the screen revalidates the session automatically. If the
  session expired while offline, request a new code (see §1).

## 4. Upload failed

**Symptom:** "Upload failed. The photo is on this device only — not saved on
the server."

**Recovery:** check connectivity, then tap "Upload photo" again. The upload
is idempotent (same asset idempotency key); a duplicate tap cannot create a
duplicate asset.

## 5. Camera denied / unavailable

**Recovery:** use "Choose photo file" for that angle. If the device camera
should work, re-allow it in the browser's site settings, then tap
"Use camera" again. The camera is only ever requested after a tap.

## 6. Shared tablet changing hands

**Recovery:** on the checklist screen tap **"End session & wipe this
device"** → confirm. This revokes the session server-side and clears the
camera, pending shots and previews from the device. Verify the "Session
ended" confirmation before handing the tablet over.

## 7. Suspected wrong-patient pairing

**Symptom:** the patient shown at pairing does not match the person in front
of you.

**Recovery:** do **not** capture. Revoke the session immediately (consultation
screen → revoke, or the device wipe above) and generate a new pairing code
after re-confirming the patient's identity. Report the incident — every
pairing, revocation and upload is audited (`scan_session_event`,
`audit_event`).

## Escalation

If a session is stuck (not expired, not revoked, but the capture screen will
not load): revoke it from the consultation screen and start a fresh pairing.
If revocation itself fails, escalate to platform support with the scan session
ID from the pairing screen URL.
