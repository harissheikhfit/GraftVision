# Scan Capture Guide

Clinical capture protocol for the guided scalp-capture screen
(`clinic/patients/[patientId]/consultations/[consultationId]/scan/[scanSessionId]`).
Source protocols: UX §§25–27, DOC-009 capture protocol. Status: MVP.

## Required vs optional views

All **7 angles are required**; there are no optional angles in this protocol.
The analyzer package is incomplete until every angle is captured and
server-validated:

| # | Angle | Positioning |
|---|-------|-------------|
| 1 | Front | Face the camera directly; forehead, both ears and chin inside the frame |
| 2 | Left profile | Head fully left; left scalp faces the camera |
| 3 | Right profile | Head fully right; right scalp faces the camera |
| 4 | Crown | Tilt the head forward so the crown points at the camera |
| 5 | Donor — rear | Back of the head (donor zone) faces the camera |
| 6 | Donor — left | Left rear three-quarter view of the donor zone |
| 7 | Donor — right | Right rear three-quarter view of the donor zone |

## Capture conditions

- **Light:** even, diffuse daylight or neutral white light; no flash glare on the scalp, no deep shadows.
- **Distance:** fill ~60–80% of the frame with the head (the framing meter targets this band).
- **Stillness:** hold the device steady; the sharpness meter flags motion blur before upload.
- **Hair:** hair should be dry and in its natural state; no hats, no wet styling product that changes reflectance.
- **Background:** plain, contrasting background where possible.

## Client pre-check (no AI)

Before upload, the screen runs deterministic technical heuristics only —
Laplacian blur variance, mean brightness, framing coverage, minimum dimension
1024, EXIF orientation normalization. Thresholds mirror the server validator
(`graftvision_private.assess_scan_technical_metrics`): blur < 80, brightness
< 45 or > 210, framing < 0.08 or > 0.92 trigger a retake.

**Nothing here is a diagnosis.** The pre-check is provisional guidance; the
authoritative pass/retake decision is server-side, and a doctor reviews every
photo before it reaches the analyzer. There is deliberately no final quality
AI in this flow.

## Camera permission

- The camera is requested **only after an explicit tap** ("Use camera") — the
  screen never auto-prompts.
- If permission is denied: the screen explains how to re-allow it in the
  browser's site settings and offers the file-upload fallback, which covers
  every angle identically.
- If the browser cannot offer a camera at all (in-app webview, old browser),
  the file-upload path becomes primary — capture is never dead-ended.

## Privacy and shared devices

- Photos live **on the device only** until the server confirms the upload.
  The UI never says "Saved" for a local-only photo; it says "on this device
  only — not uploaded yet."
- Leaving the screen with an un-uploaded photo triggers a warning.
- **"End session & wipe this device"** (checklist screen) revokes the session
  server-side and discards every photo still on the device — camera off, object
  URLs released. Use it whenever a shared tablet changes hands.
- Photos already uploaded and confirmed are kept on the server and remain
  visible on the consultation screen.

## Session expiry

The pairing code expires (default 5 minutes from creation at the pairing
screen). The capture screen shows a live countdown. Confirmed uploads are
safe across expiry; un-uploaded photos are lost when the session expires —
capture them again with a fresh pairing code from the consultation screen.
