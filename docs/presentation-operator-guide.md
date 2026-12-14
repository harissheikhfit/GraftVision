# Presentation Display — Operator Guide

**Task:** PRESENT-003 · **Audience:** Doctors and clinic staff operating the
patient-facing display · **Status:** 2026-10-14

The patient display is a shared LED/LCD screen in the consultation room that
shows one doctor-approved presentation manifest (PRESENT-001) through a
temporary, time-boxed session (PRESENT-002). The display itself holds no
clinic login: it is authenticated by the pairing token only, and it can
never reach general patient, report, or media APIs.

## What the display can and cannot do

- **Can:** show the approved slides of the pinned manifest version, in the
  order the doctor set, each with its fixed disclosure label
  ("Preliminary …", "… not the actual …").
- **Cannot:** search, download, navigate to other patients or records, edit
  anything, or retain content after the session ends. There is no browser
  chrome, no links, and no download affordance on the display.

## Pairing a display

1. In the clinic workspace, create a presentation session for the approved
   manifest (doctor-only). Note the display label and the pairing code.
2. On the display, open `/present/<session-id>`. The pairing screen asks
   for the code.
3. Enter the code exactly as the doctor reads it. A wrong code shows only
   "That code didn't work. Check with the doctor and try again." — the
   display never reveals whether a session exists.
4. While the session is still unpaired, the display shows **"Waiting for
   the doctor"** (amber status LED). Once the doctor pairs the session from
   their device, slides appear (green LED).

## During the presentation

- **Slide states:** Summary (report), Measurements, Hairline design, Graft
  plan — one renderer per approved item kind. A **3D model view** toggle
  appears on measurement/hairline slides once approved patient-safe model
  content is attached (MODEL-track integration; pending — the renderer and
  its disclosure label, "Preliminary 3D visualisation — not the actual
  surgical outcome.", already ship).
- **Navigation:** on-screen Previous/Next buttons or the left/right arrow
  keys. Navigation stays inside the manifest; there is nowhere else to go.
- **Display tuning:** the contrast toggle switches between high-contrast
  (default, for LED panels) and standard (LCD). The frame keeps a 4vmin
  overscan-safe margin plus device safe-area insets; honours
  `prefers-reduced-motion`.
- **Live status:** the display re-checks the session every 5 seconds, so
  pairing progress, expiry, and revocation surface promptly.

## Ending the presentation

- **Doctor revoke (immediate):** revoke the session from the clinic
  workspace with a clinical reason. The display blanks to the neutral
  **"Presentation ended"** screen: no patient information is shown, and all
  slide content is cleared from the display's memory.
- **Expiry:** when the session TTL (from the registered
  `presentation.session_limits` clinical rule) elapses, the display locks
  the same way.
- **Unsafe disconnect:** if the display loses network, it locks to the
  neutral screen and drops all patient content from memory. Re-pairing
  requires the pairing code again.
- **After the session:** nothing is cached — every display response is
  `Cache-Control: private, no-store`, and the display never writes patient
  data to browser storage or history.

## Disclosure labels

Every slide carries a fixed, non-editable disclosure label:

| Slide kind | Disclosure label |
|---|---|
| Graft plan | Preliminary graft plan — not the actual surgical outcome. |
| Measurements | Preliminary measurements — not the actual result. |
| Hairline design | Preliminary hairline design — not the actual result. |
| Summary (report) | Doctor-reviewed summary — not the actual clinical record. |
| 3D model view | Preliminary 3D visualisation — not the actual surgical outcome. |

These labels are emitted by the database function and verified by the
application boundary; a wording change ships as a new migration so the
test suites fail loudly instead of silently dropping disclosure.

## Troubleshooting

| Symptom | Cause | Action |
|---|---|---|
| "That code didn't work" | Wrong/expired pairing code | Doctor re-reads the code from the session; codes expire with the pairing window |
| Display stuck on "Waiting for the doctor" | Session not paired yet | Doctor pairs the session from their device |
| "Presentation ended" unexpectedly | TTL elapsed or doctor revoked | Doctor creates a fresh session if the consultation continues |
| Blank screen after network drop | Unsafe disconnect | Restore network, re-enter the pairing code |
| Wrong slides showing | Manifest was re-versioned | Sessions pin the manifest version at creation; create a new session for the new version |

## Safety notes

- Recording/screenshot risk on a shared display cannot be eliminated
  technically; keep room practice minimal (PRESENT-SEC-001).
- Internal overlays, unapproved content, notes, contacts, and AI
  provisional outputs can never reach the display: the manifest save
  rejects them, and the display projection strips every internal field.
- Display reads are bearer-token reads, not clinical actions; they write
  no audit or event rows. Session lifecycle (create/pair/revoke/expire)
  remains fully audited.
