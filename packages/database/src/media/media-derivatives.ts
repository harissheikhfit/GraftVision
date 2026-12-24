import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * MEDIA-003 — Trusted thumbnail derivatives, clinical categories and
 * required-view capture completion.
 *
 * Originals are immutable: derivatives are separate records pointing at the
 * source asset, generated only from validated originals. Thumbnail sizing
 * policy lives here so every generator (present or future) conforms.
 */

export const THUMBNAIL_VARIANTS = {
  small: 320,
  medium: 640,
  large: 1280,
} as const;
export type ThumbnailVariant = keyof typeof THUMBNAIL_VARIANTS;

/** Version pinned on every derivative record. */
export const MEDIA_DERIVATIVE_VERSION = "media-derivative.v1";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const checksumPattern = /^[0-9a-f]{64}$/;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

export interface MediaDerivativesContext {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly scanSessionId: string;
}

/**
 * Scales source dimensions to fit the variant's long edge, preserving aspect
 * ratio. Never upscales: small sources keep their native size.
 */
export function thumbnailDimensionsFor(
  sourceWidth: number,
  sourceHeight: number,
  variant: ThumbnailVariant,
): { readonly height: number; readonly width: number } {
  if (
    !Number.isInteger(sourceWidth) ||
    !Number.isInteger(sourceHeight) ||
    sourceWidth < 1 ||
    sourceHeight < 1
  ) {
    throw new DatabaseBoundaryError("Source dimensions are invalid.");
  }
  const target = THUMBNAIL_VARIANTS[variant];
  const longEdge = Math.max(sourceWidth, sourceHeight);
  if (longEdge <= target) return { height: sourceHeight, width: sourceWidth };
  const scale = target / longEdge;
  return {
    height: Math.max(1, Math.round(sourceHeight * scale)),
    width: Math.max(1, Math.round(sourceWidth * scale)),
  };
}

/**
 * Builds the opaque private object key for a thumbnail derivative.
 * Mirrors the migration's key constraint; never a public URL.
 */
export function buildMediaDerivativeKey(input: {
  readonly assetId: string;
  readonly captureStep: string;
  readonly clinicId: string;
  readonly consultationId: string;
  readonly patientId: string;
  readonly variant: ThumbnailVariant;
}): string {
  assertUuid(input.clinicId, "clinicId");
  assertUuid(input.patientId, "patientId");
  assertUuid(input.consultationId, "consultationId");
  assertUuid(input.assetId, "assetId");
  if (
    ![
      "front",
      "left_profile",
      "right_profile",
      "crown",
      "donor_rear",
      "donor_left",
      "donor_right",
    ].includes(input.captureStep)
  ) {
    throw new DatabaseBoundaryError("Capture step is invalid.");
  }
  return [
    "clinics",
    input.clinicId,
    "patients",
    input.patientId,
    "consultations",
    input.consultationId,
    "clinical-image-derivative",
    input.captureStep,
    input.assetId,
    "v0001",
    `thumbnail-${input.variant}.jpeg`,
  ].join("/");
}

/** Clinical view categories: the protocol's required views with plain labels. */
export const MEDIA_CLINICAL_CATEGORIES = {
  front: { description: "Straight-on view of the hairline and frontal scalp.", label: "Front" },
  left_profile: {
    description: "Left side view covering temple and side scalp.",
    label: "Left profile",
  },
  right_profile: {
    description: "Right side view covering temple and side scalp.",
    label: "Right profile",
  },
  crown: { description: "Top-down view of the crown and vertex.", label: "Crown" },
  donor_rear: { description: "Rear view of the donor zone.", label: "Donor — rear" },
  donor_left: { description: "Left rear view of the donor zone.", label: "Donor — left" },
  donor_right: { description: "Right rear view of the donor zone.", label: "Donor — right" },
} as const;
export type MediaClinicalCategory = keyof typeof MEDIA_CLINICAL_CATEGORIES;
export const REQUIRED_CAPTURE_VIEWS: readonly MediaClinicalCategory[] = [
  "front",
  "left_profile",
  "right_profile",
  "crown",
  "donor_rear",
  "donor_left",
  "donor_right",
];

export interface MediaDerivativeProjection {
  readonly derivativeId: string;
  readonly height: number;
  /** Opaque private object key: server-only, never sent to the client. */
  readonly objectKey: string;
  readonly trusted: boolean;
  readonly variant: ThumbnailVariant;
  readonly width: number;
}

export async function registerMediaDerivative(
  transaction: TenantTransaction,
  context: MediaDerivativesContext & { readonly assetId: string },
  input: {
    readonly checksum: string;
    readonly derivativeId: string;
    readonly height: number;
    readonly idempotencyKey: string;
    readonly objectKey: string;
    readonly variant: ThumbnailVariant;
    readonly width: number;
  },
): Promise<{ readonly derivativeId: string; readonly isNew: boolean }> {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
  assertUuid(context.scanSessionId, "scanSessionId");
  assertUuid(context.assetId, "assetId");
  assertUuid(input.derivativeId, "derivativeId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!checksumPattern.test(input.checksum)) {
    throw new DatabaseBoundaryError("Derivative checksum is invalid.");
  }
  const result = await transaction.query<{
    readonly derivative_id: string;
    readonly is_new: boolean;
  }>(
    "select * from graftvision_private.register_media_derivative($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::text,$7::text,$8::integer,$9::integer,$10::text,$11::text)",
    [
      context.applicationSessionId,
      context.providerIdentityId,
      context.scanSessionId,
      input.derivativeId,
      context.assetId,
      input.variant,
      input.objectKey,
      input.width,
      input.height,
      input.checksum,
      input.idempotencyKey,
    ],
  );
  const row = result.rows[0];
  if (!row) throw new DatabaseBoundaryError("Media derivative registration failed.");
  return { derivativeId: row.derivative_id, isNew: row.is_new };
}

export async function readMediaDerivatives(
  transaction: TenantTransaction,
  context: MediaDerivativesContext & { readonly assetId: string },
): Promise<readonly MediaDerivativeProjection[]> {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
  assertUuid(context.scanSessionId, "scanSessionId");
  assertUuid(context.assetId, "assetId");
  const result = await transaction.query<{
    readonly derivative_id: string;
    readonly variant: string;
    readonly width_px: number;
    readonly height_px: number;
    readonly object_key: string;
    readonly trusted: boolean;
  }>(
    "select * from graftvision_private.read_media_derivatives($1::uuid,$2::uuid,$3::uuid,$4::uuid)",
    [
      context.applicationSessionId,
      context.providerIdentityId,
      context.scanSessionId,
      context.assetId,
    ],
  );
  return result.rows.map((row) => ({
    derivativeId: row.derivative_id,
    height: row.height_px,
    objectKey: row.object_key,
    trusted: row.trusted,
    variant: row.variant as ThumbnailVariant,
    width: row.width_px,
  }));
}

export interface MediaCaptureCompletionRow {
  readonly assetId: string | null;
  readonly captureStep: MediaClinicalCategory;
  readonly complete: boolean;
  readonly reasonCode: string | null;
  readonly validationStatus: string | null;
}

/** Database-authoritative required-view completion for the protocol. */
export async function readMediaCaptureCompletion(
  transaction: TenantTransaction,
  context: MediaDerivativesContext,
): Promise<readonly MediaCaptureCompletionRow[]> {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
  assertUuid(context.scanSessionId, "scanSessionId");
  const result = await transaction.query<{
    readonly capture_step: string;
    readonly asset_id: string | null;
    readonly validation_status: string | null;
    readonly reason_code: string | null;
    readonly complete: boolean;
  }>(
    "select * from graftvision_private.read_media_capture_completion($1::uuid,$2::uuid,$3::uuid)",
    [context.applicationSessionId, context.providerIdentityId, context.scanSessionId],
  );
  return result.rows.map((row) => ({
    assetId: row.asset_id,
    captureStep: row.capture_step as MediaClinicalCategory,
    complete: row.complete,
    reasonCode: row.reason_code,
    validationStatus: row.validation_status,
  }));
}
