# Media Validation Processor (MEDIA-002)

Short operator doc for the GraftVision clinical media finalisation pipeline.
Version: `media-validation.v1`.

## Pipeline

```
upload authorised (MEDIA-001)
  → bytes stored to the private object (opaque key, no public URL)
    → registerScanCaptureAsset (checksum as declared by the uploader)
      → finaliseMediaAsset            ← MEDIA-002: the validator
        → media_validation_receipt (validated | quarantined | rejected)
```

Finalisation always **recomputes** the SHA-256 from the stored bytes; the
uploader's declared checksum is compared, never trusted. Image bytes never
enter Postgres — only the receipt metadata does.

## Checks, in decision order

1. **Context & tenancy** — the asset must belong to the caller's clinic and the
   same scan session (`SCAN_CAPTURE_DENIED` otherwise).
2. **Replay** — the finalisation idempotency key is unique per (clinic, actor).
   A replay with identical asset + checksum returns the original receipt and
   records a `replay_detected` event; a mismatched replay raises
   `MEDIA_VALIDATION_IDEMPOTENCY_MISMATCH`.
3. **Orphan** — superseded assets reject with `superseded_asset`; uploads whose
   object bytes are missing reject with `orphan_object_missing`. Orphans are
   recorded as `orphan_detected` evidence, never silently dropped.
4. **Checksum** — recomputed ≠ declared, or size/MIME drift since registration →
   `checksum_mismatch` reject.
5. **Signature** — magic bytes must match the declared MIME (JPEG SOI, PNG
   signature, RIFF/WEBP) → `signature_mismatch` reject on spoofing.
6. **Dimensions/orientation** — dependency-free parse (JPEG SOF, PNG IHDR,
   WebP VP8X/VP8/VP8L); sanity floor 32px, ceiling 12000px; EXIF orientation
   limited to 1/3/6/8 → `invalid_dimensions` / `invalid_orientation` reject.
7. **Duplicate** — a matching SHA-256 already validated for this clinic →
   **quarantine** (`duplicate_checksum`, linked via `duplicate_of_asset_id`).
   Quarantine is a holding state, never a delete.

## States

| State | Meaning | Downstream |
|---|---|---|
| `validated` | Integrity + hygiene confirmed | Eligible for thumbnails (MEDIA-003), quality review, analyzer |
| `quarantined` | Duplicate of an existing validated asset | Visible to the reviewer with the duplicate link; no auto-delete |
| `rejected` | Malformed / oversized / spoofed / orphan | Surfaces in the review UX with a reason code; retake required |

Only `validated` assets may feed measurement or AI planning inputs.

## Security file review

- Private bucket only (`clinical-private`); object keys are opaque and
  tenant-scoped. No public URL is ever minted for originals.
- RLS is forced on all three tables; direct mutation is blocked by the
  `enforce_controlled_scan_mutation()` trigger — writes flow only through
  `finalise_media_asset()`.
- Malware scanning is a separately approved provider (out of scope here); the
  receipt carries `validation_version` so a malware verdict can be joined later
  without revalidating bytes.

## Privacy metadata handling

- EXIF/GPS and other privacy metadata are **stripped before storage**; the
  receipt records `exif_metadata_stripped = true` as evidence.
- The `read_media_validation_receipt` projection deliberately excludes the
  checksum — integrity material stays server-side, following the existing
  duplicate-check convention.
- Audit events carry status/reason/dimensions only: never bytes, checksums, or
  object keys.

## Clinical source preservation

- The original upload is **immutable**: validation never modifies the stored
  object, and a rejected receipt does not delete it — rejection is a verdict on
  the record, not on the bytes.
- Supersession (retakes) marks the prior asset `superseded`; the prior receipt
  remains for the audit trail.
- Validation is provisional file-hygiene only: it makes **no clinical claim**
  about image content, quality, or diagnosis.

## Malware provider note

Per TASKS.md, the malware-scanning provider is approved separately. The
pipeline is ready for it: gate on `validation_status = 'validated'` plus the
external verdict before analyzer handoff.
