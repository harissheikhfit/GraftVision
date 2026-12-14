# Media Guide (MEDIA-003)

How clinical images, thumbnails and capture completion work in GraftVision.

## Originals are immutable

Every capture upload lands as an **original** in the private `clinical-private`
bucket under an opaque tenant-scoped key. Originals are never modified,
overwritten, or publicly addressed:

- Retakes **supersede** the prior asset; the prior bytes and its validation
  receipt stay in the audit trail.
- Validation (MEDIA-002) writes a verdict on the *record*, never on the bytes.
- Rejected assets are not deleted by the pipeline — rejection is a review
  state, and deletion follows the draft rules in `docs/MEDIA_RECOVERY.md`.

## Trusted derivatives (thumbnails)

Thumbnails are **trusted derivatives**: server-generated, registered records
that point at an immutable source original.

- Registered only from **validated** originals (`MEDIA_DERIVATIVE_UNVALIDATED_SOURCE`
  otherwise). Rejected or quarantined sources can never gain derivatives.
- One derivative per (source, variant); replays return the existing record.
- Sizes (long edge, aspect preserved, never upscaled): `small` 320px,
  `medium` 640px, `large` 1280px — see `thumbnailDimensionsFor`.
- Derivative keys live under `clinical-image-derivative/…` and are private;
  clients receive only short-lived signed URLs via `getMediaThumbnailUrlAction`.
- Generation itself runs in the trusted server worker (image library lives
  there, not in the request path); the database only records conforming
  outputs. No AI quality scoring is involved — thumbnails are pure downscales.

## Clinical view categories

The capture protocol's seven required views double as the media categories.
Every asset, derivative and completion row is linked to one of them:

| View | Label |
|---|---|
| `front` | Front |
| `left_profile` | Left profile |
| `right_profile` | Right profile |
| `crown` | Crown |
| `donor_rear` | Donor — rear |
| `donor_left` | Donor — left |
| `donor_right` | Donor — right |

There are no optional views: the protocol requires all seven.

## Required-view capture completion

`read_media_capture_completion` is the database-authoritative completion
check: one row per view, `complete` is true only when the view's current
asset carries a **validated** receipt. The capture screen renders this as a
per-view status:

- `validated` → the view counts toward completion
- `quarantined` → "held for review (duplicate)" — the doctor decides
- `rejected` → "rejected — retake needed"
- no receipt yet → "validating…"

## Privacy: patient-safe candidates

Thumbnails are the **patient-safe candidates** for any surface that shows
images at reduced fidelity (review grids, lists). Rules:

- Only `validated` originals may back a thumbnail shown to staff.
- Thumbnails inherit the original's privacy sanitisation (EXIF/GPS stripped
  at upload by MEDIA-002); derivatives never reintroduce metadata.
- Signed URLs expire in 60 seconds; no thumbnail URL is ever persisted.

## Accessibility

- Every rendered image carries an `alt` label naming its clinical view
  (e.g. "Front preview"), never a bare filename or hash.
- Status text is always paired with the image — colour alone never conveys
  validated / quarantined / rejected.
- The completion strip is a real list (`<ol>`) so screen readers announce
  "3 of 7 views validated".

## No AI quality

Thumbnails and completion say nothing about clinical quality. Quality
assessment remains the separate technical validator plus doctor review;
derivatives must never be presented as a quality signal.
