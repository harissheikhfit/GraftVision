import "server-only";

import { createHash } from "node:crypto";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import { baselineMalwareScan } from "./malware-scan";
import {
  probeMediaBytes,
  type SupportedClinicalImageMime,
  VALID_EXIF_ORIENTATION_CODES,
} from "./media-validation";

export type MediaValidationStatus = "validated" | "quarantined" | "rejected";

/** Reason codes persisted on the validation receipt for audit and review UX. */
export const MEDIA_VALIDATION_REASON_CODES = [
  "signature_mismatch",
  "checksum_mismatch",
  "oversized_or_size_mismatch",
  "truncated_stream",
  "invalid_dimensions",
  "invalid_orientation",
  "duplicate_checksum",
  "orphan_object_missing",
  "superseded_asset",
  "malware_suspect",
] as const;
export type MediaValidationReasonCode = (typeof MEDIA_VALIDATION_REASON_CODES)[number];

/** Version pinned on every receipt so the validator can evolve without ambiguity. */
export const MEDIA_VALIDATION_VERSION = "media-validation.v2";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

export interface MediaFinalisationContext {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly scanSessionId: string;
}

export interface MediaFinalisationProbeInput {
  /** Recomputed from the stored bytes, never trusted from the client. */
  readonly bytes: Uint8Array;
  /** MIME the uploader declared at authorisation time. */
  readonly declaredMime: SupportedClinicalImageMime;
  /** EXIF orientation normalised by the capture client (1/3/6/8). */
  readonly orientation: number;
  /** True when privacy metadata (EXIF/GPS) was stripped before storage. */
  readonly exifStripped: boolean;
  /** True when the private object was confirmed present after upload. */
  readonly objectBytesPresent: boolean;
  /** Idempotency key for the finalisation itself; replays return the receipt. */
  readonly idempotencyKey: string;
}

export interface MediaValidationReceipt {
  readonly assetId: string;
  readonly byteSize: number;
  readonly checksum: string;
  readonly declaredMime: string;
  readonly detectedMime: string | null;
  readonly duplicateOfAssetId: string | null;
  readonly exifStripped: boolean;
  readonly height: number | null;
  readonly id: string;
  readonly isReplay: boolean;
  readonly orientation: number | null;
  readonly reasonCode: MediaValidationReasonCode | null;
  readonly status: MediaValidationStatus;
  readonly validatedAt: Date;
  readonly validationVersion: string;
  readonly width: number | null;
}

function assertFinalisationInput(
  context: MediaFinalisationContext,
  input: MediaFinalisationProbeInput,
): void {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
  assertUuid(context.scanSessionId, "scanSessionId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (
    !Number.isInteger(input.orientation) ||
    !(VALID_EXIF_ORIENTATION_CODES as readonly number[]).includes(input.orientation)
  ) {
    throw new DatabaseBoundaryError("EXIF orientation is invalid.");
  }
  if (input.bytes.length < 1) throw new DatabaseBoundaryError("Media bytes are empty.");
}

/**
 * MEDIA-002 finalisation: probes the stored bytes and records a validation
 * receipt with validated / quarantined / rejected states.
 *
 * - Replays with the same idempotency key return the original receipt.
 * - Malformed, oversized, signature-mismatched and orphan inputs are rejected.
 * - Duplicate checksums are quarantined (never auto-deleted).
 * - SECURITY-003: the baseline malware screen runs before any receipt is
 *   written; a threat verdict quarantines the asset with `malware_suspect`.
 * - Only the receipt (metadata) is returned; image bytes never cross the boundary.
 */
export async function finaliseMediaAsset(
  transaction: TenantTransaction,
  context: MediaFinalisationContext & { readonly assetId: string },
  input: MediaFinalisationProbeInput,
): Promise<MediaValidationReceipt> {
  assertUuid(context.assetId, "assetId");
  assertFinalisationInput(context, input);

  const probe = probeMediaBytes(input.bytes, input.declaredMime);
  // The checksum is always recomputed from the stored bytes; the uploader's
  // declared checksum is never trusted here.
  const checksum = createHash("sha256").update(input.bytes).digest("hex");

  // SECURITY-003: dependency-free malware screen on the stored bytes.
  const malware = baselineMalwareScan(input.bytes);

  const result = await transaction.query<{
    readonly receipt_id: string;
    readonly validation_status: string;
    readonly reason_code: string | null;
    readonly is_replay: boolean;
  }>(
    "select * from graftvision_private.finalise_media_asset($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::text,$7::text,$8::boolean,$9::integer,$10::text,$11::integer,$12::integer,$13::integer,$14::boolean,$15::boolean,$16::boolean)",
    [
      context.applicationSessionId,
      context.providerIdentityId,
      context.scanSessionId,
      context.assetId,
      input.idempotencyKey,
      input.declaredMime,
      probe.detectedMime,
      probe.signatureOk,
      input.bytes.length,
      checksum,
      probe.width,
      probe.height,
      input.orientation,
      input.exifStripped,
      input.objectBytesPresent,
      malware.verdict === "threat",
    ],
  );
  const row = result.rows[0];
  if (!row) throw new DatabaseBoundaryError("Media finalisation failed.");
  return {
    assetId: context.assetId,
    byteSize: input.bytes.length,
    checksum,
    declaredMime: input.declaredMime,
    detectedMime: probe.detectedMime,
    duplicateOfAssetId: null,
    exifStripped: input.exifStripped,
    height: probe.height,
    id: row.receipt_id,
    isReplay: row.is_replay,
    orientation: input.orientation,
    reasonCode: (row.reason_code as MediaValidationReasonCode | null) ?? null,
    status: row.validation_status as MediaValidationStatus,
    validatedAt: new Date(),
    validationVersion: MEDIA_VALIDATION_VERSION,
    width: probe.width,
  };
}

/** Reads a validation receipt without touching image bytes or integrity material. */
export async function readMediaValidationReceipt(
  transaction: TenantTransaction,
  context: MediaFinalisationContext & { readonly assetId: string },
): Promise<Omit<MediaValidationReceipt, "checksum" | "isReplay" | "duplicateOfAssetId"> | null> {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
  assertUuid(context.scanSessionId, "scanSessionId");
  assertUuid(context.assetId, "assetId");
  const result = await transaction.query<{
    readonly receipt_id: string;
    readonly validation_status: string;
    readonly reason_code: string | null;
    readonly declared_mime: string;
    readonly detected_mime: string | null;
    readonly byte_size: number;
    readonly width_px: number | null;
    readonly height_px: number | null;
    readonly orientation_code: number | null;
    readonly exif_metadata_stripped: boolean;
    readonly validated_at: Date;
    readonly validation_version: string;
  }>(
    "select * from graftvision_private.read_media_validation_receipt($1::uuid,$2::uuid,$3::uuid,$4::uuid)",
    [
      context.applicationSessionId,
      context.providerIdentityId,
      context.scanSessionId,
      context.assetId,
    ],
  );
  const row = result.rows[0];
  if (!row) return null;
  return {
    assetId: context.assetId,
    byteSize: row.byte_size,
    declaredMime: row.declared_mime,
    detectedMime: row.detected_mime,
    exifStripped: row.exif_metadata_stripped,
    height: row.height_px,
    id: row.receipt_id,
    orientation: row.orientation_code,
    reasonCode: (row.reason_code as MediaValidationReasonCode | null) ?? null,
    status: row.validation_status as MediaValidationStatus,
    validatedAt: row.validated_at,
    validationVersion: row.validation_version,
    width: row.width_px,
  };
}
