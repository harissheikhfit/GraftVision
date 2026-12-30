import { createHash } from "node:crypto";

import { NextResponse, type NextRequest } from "next/server";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  getCurrentUser,
  requireVerifiedAuthSession,
  uploadPrivateClinicalCaptureObject,
} from "@graftvision/auth/server";
import {
  assessScanTechnicalMetrics,
  authoriseScanCaptureUpload,
  createDatabasePool,
  finaliseMediaAsset,
  hasValidSignature,
  isDuplicateScanCaptureChecksum,
  readImageDimensions,
  readScanPackageReadiness,
  registerScanCaptureAsset,
  saveScanQualityResult,
  stripPrivacyMetadata,
} from "@graftvision/database";
import type { ScanTechnicalImageMetrics } from "@graftvision/types";

const scanOrigin = "http://localhost:3001";
const allowedTypes = new Set(["image/jpeg", "image/png", "image/webp"]);
const steps = new Set([
  "front",
  "left_profile",
  "right_profile",
  "crown",
  "donor_rear",
  "donor_left",
  "donor_right",
]);
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function response(body: Record<string, unknown>, status: number): NextResponse {
  return NextResponse.json(body, {
    headers: {
      "access-control-allow-credentials": "true",
      "access-control-allow-headers": "content-type",
      "access-control-allow-methods": "POST, OPTIONS",
      "access-control-allow-origin": scanOrigin,
      vary: "Origin",
    },
    status,
  });
}

/**
 * MEDIA-002: signature and dimension probing now live in @graftvision/database
 * (single source of truth shared with the capture-screen server action).
 */

function parseTechnicalMetrics(
  value: FormDataEntryValue | null,
  dimensions: { height: number; width: number } | null,
): ScanTechnicalImageMetrics | null {
  if (typeof value !== "string" || !dimensions) return null;
  try {
    const metrics = JSON.parse(value) as Omit<ScanTechnicalImageMetrics, "height" | "width"> & {
      readonly height: unknown;
      readonly width: unknown;
    };
    if (
      metrics.width !== dimensions.width ||
      metrics.height !== dimensions.height ||
      !Number.isFinite(metrics.blurVariance) ||
      !Number.isFinite(metrics.brightness) ||
      !Number.isFinite(metrics.framingCoverage) ||
      ![1, 3, 6, 8].includes(metrics.orientation)
    )
      return null;
    return {
      blurVariance: metrics.blurVariance,
      brightness: metrics.brightness,
      framingCoverage: metrics.framingCoverage,
      height: dimensions.height,
      orientation: metrics.orientation,
      width: dimensions.width,
    };
  } catch {
    return null;
  }
}

export function OPTIONS() {
  return response({}, 204);
}

export async function POST(
  request: NextRequest,
  { params }: { readonly params: Promise<{ readonly scanSessionId: string }> },
) {
  if (request.headers.get("origin") !== scanOrigin)
    return response({ error: "SCAN_MEDIA_DENIED" }, 403);
  try {
    const form = await request.formData();
    const file = form.get("file");
    const step = form.get("step");
    const assetId = form.get("assetId");
    const idempotencyKey = form.get("idempotencyKey");
    const captureRevision = Number(form.get("captureRevision"));
    if (
      !(file instanceof File) ||
      typeof step !== "string" ||
      typeof assetId !== "string" ||
      typeof idempotencyKey !== "string" ||
      !uuid.test(assetId) ||
      !uuid.test(idempotencyKey) ||
      !steps.has(step) ||
      !allowedTypes.has(file.type) ||
      !Number.isInteger(captureRevision) ||
      file.size < 1 ||
      file.size > 10_485_760
    )
      return response({ error: "SCAN_MEDIA_INVALID" }, 400);
    // MEDIA-002: signature gate, then privacy sanitisation. Everything downstream
    // operates on the sanitised bytes so the stored original is privacy-clean.
    const rawBytes = new Uint8Array(await file.arrayBuffer());
    if (!hasValidSignature(rawBytes, file.type))
      return response({ error: "SCAN_MEDIA_INVALID" }, 400);
    const sanitised = stripPrivacyMetadata(rawBytes, file.type);
    const bytes = sanitised.bytes;
    const metrics = parseTechnicalMetrics(form.get("technicalMetrics"), readImageDimensions(bytes));
    if (!metrics) return response({ error: "SCAN_MEDIA_INVALID" }, 400);

    const auth = await createRequestAuthClient();
    await requireVerifiedAuthSession(auth, "clinic");
    const [session, user, route] = await Promise.all([
      getActiveApplicationSession(),
      getCurrentUser(auth),
      params,
    ]);
    if (!session || session.authorityScope !== "clinic" || session.clinicId !== user.clinicId)
      return response({ error: "SCAN_MEDIA_DENIED" }, 403);
    const checksum = createHash("sha256").update(bytes).digest("hex");
    const pool = createDatabasePool();
    try {
      const objectKey = await authoriseScanCaptureUpload(pool, {
        applicationSessionId: session.id,
        assetId,
        captureRevision,
        mimeType: file.type as "image/jpeg" | "image/png" | "image/webp",
        providerIdentityId: user.platformUserId,
        scanSessionId: route.scanSessionId,
        step,
      });
      await uploadPrivateClinicalCaptureObject({
        bytes,
        contentType: file.type as "image/jpeg" | "image/png" | "image/webp",
        objectKey,
      });
      const registered = await registerScanCaptureAsset(pool, {
        applicationSessionId: session.id,
        assetId,
        byteSize: bytes.length,
        captureRevision,
        checksum,
        idempotencyKey,
        mimeType: file.type as "image/jpeg" | "image/png" | "image/webp",
        objectKey,
        providerIdentityId: user.platformUserId,
        scanSessionId: route.scanSessionId,
        step,
      });
      // MEDIA-002 finalisation: integrity + hygiene verdict on the stored bytes.
      const finalised = await finaliseMediaAsset(
        pool,
        {
          applicationSessionId: session.id,
          assetId: registered.assetId,
          providerIdentityId: user.platformUserId,
          scanSessionId: route.scanSessionId,
        },
        {
          bytes,
          declaredMime: file.type as "image/jpeg" | "image/png" | "image/webp",
          exifStripped: sanitised.stripped,
          idempotencyKey,
          objectBytesPresent: true,
          orientation: sanitised.exifOrientation ?? metrics.orientation,
        },
      );
      if (finalised.status === "rejected") return response({ error: "SCAN_MEDIA_INVALID" }, 400);
      const [duplicateChecksum, readiness] = await Promise.all([
        isDuplicateScanCaptureChecksum(pool, {
          applicationSessionId: session.id,
          assetId: registered.assetId,
          providerIdentityId: user.platformUserId,
          scanSessionId: route.scanSessionId,
        }),
        readScanPackageReadiness(pool, {
          applicationSessionId: session.id,
          providerIdentityId: user.platformUserId,
          scanSessionId: route.scanSessionId,
        }),
      ]);
      const assessment = await assessScanTechnicalMetrics(pool, {
        ...metrics,
        duplicateChecksum,
      });
      const quality = await saveScanQualityResult(pool, {
        applicationSessionId: session.id,
        assetId: registered.assetId,
        assetRevision: captureRevision,
        captureStep: step,
        expectedRevision: Math.max(1, readiness.qualityReviewRevision),
        idempotencyKey: registered.assetId,
        providerIdentityId: user.platformUserId,
        qualityState: assessment.qualityState,
        reasonCode: assessment.reasonCode,
        scanSessionId: route.scanSessionId,
        validatorVersion: "technical.v1",
      });
      return response(
        {
          assetId: registered.assetId,
          quality: { reasonCode: assessment.reasonCode, state: assessment.qualityState },
          qualityRevision: quality.revision,
          status: "uploaded",
          validationStatus: finalised.status,
        },
        200,
      );
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return response({ error: "SCAN_MEDIA_DENIED" }, 403);
  }
}
