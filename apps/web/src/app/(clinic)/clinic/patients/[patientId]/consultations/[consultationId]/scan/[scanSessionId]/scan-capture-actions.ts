"use server";

import { createHash, randomUUID } from "node:crypto";

import {
  createPrivateClinicalCaptureUrl,
  createRequestAuthClient,
  getActiveApplicationSession,
  getCurrentUser,
  removePrivateClinicalCaptureObject,
  requireVerifiedAuthSession,
  uploadPrivateClinicalCaptureObject,
} from "@graftvision/auth/server";
import {
  acknowledgeScanRealtimeSession,
  assessScanTechnicalMetrics,
  authoriseScanCaptureUpload,
  authoriseScanRealtimeChannel,
  createDatabasePool,
  deleteDraftMediaAsset,
  describeNextAction,
  finaliseMediaAsset,
  hasValidSignature,
  isDuplicateScanCaptureChecksum,
  MEDIA_CLINICAL_CATEGORIES,
  publishScanRealtimeEvent,
  readImageDimensions,
  readMediaCaptureCompletion,
  readMediaDerivatives,
  readScanCapturePreview,
  readScanCaptureState,
  readScanPackageReadiness,
  readScanQualityMatrix,
  readScanRealtimeOutbox,
  reconcileMediaUpload,
  recordScanCaptureStep,
  registerScanCaptureAsset,
  saveScanQualityResult,
  stripPrivacyMetadata,
  transitionScanSessionStatus,
  withMediaUploadAttempt,
  type ScanCaptureStep,
  type ScanRealtimeDeviceRole,
} from "@graftvision/database";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const allowedMimeTypes = new Set(["image/jpeg", "image/png", "image/webp"] as const);
const captureSteps = new Set([
  "preparation",
  "front",
  "left_profile",
  "right_profile",
  "crown",
  "donor_rear",
  "donor_left",
  "donor_right",
  "review",
]);
const uploadSteps = new Set([
  "front",
  "left_profile",
  "right_profile",
  "crown",
  "donor_rear",
  "donor_left",
  "donor_right",
]);
const stepActions = new Set(["complete", "retake", "review"] as const);

type MimeType = "image/jpeg" | "image/png" | "image/webp";

async function clinicContext() {
  const auth = await createRequestAuthClient();
  await requireVerifiedAuthSession(auth, "clinic");
  const [session, user] = await Promise.all([getActiveApplicationSession(), getCurrentUser(auth)]);
  if (!session || session.authorityScope !== "clinic" || session.clinicId !== user.clinicId)
    throw new Error("SCAN_CAPTURE_DENIED");
  return { session, user };
}

/**
 * SCAN-004 — emits a scan realtime event after a server-side mutation. The
 * phone never publishes an event that changes clinical state: it submits a
 * validated command or upload confirmation, and the server emits the
 * resulting event here. Best-effort by design: realtime is notification-only
 * and never the authority, so a publish failure must never fail the
 * mutation it announces.
 */
async function publishScanRealtimeEventBestEffort(input: {
  readonly sessionId: string;
  readonly platformUserId: string;
  readonly scanSessionId: string;
  readonly eventType:
    | "scan.capture.step_completed"
    | "scan.capture.step_retaken"
    | "scan.capture.review_ready"
    | "scan.upload.completed"
    | "scan.session.revoked";
  readonly resourceType: "scan_session" | "scan_capture_step" | "scan_capture_asset";
  readonly resourceId: string;
  readonly actorClass: "laptop" | "device";
  readonly payload: Readonly<Record<string, unknown>>;
}): Promise<void> {
  try {
    const pool = createDatabasePool();
    try {
      await publishScanRealtimeEvent(pool, {
        actorClass: input.actorClass,
        applicationSessionId: input.sessionId,
        eventType: input.eventType,
        idempotencyKey: randomUUID(),
        payload: input.payload,
        providerIdentityId: input.platformUserId,
        resourceId: input.resourceId,
        resourceType: input.resourceType,
        scanSessionId: input.scanSessionId,
      });
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    // Realtime is notification-only; the authorised state refresh is the
    // recovery path. Never fail the mutation because the push failed.
  }
}

export interface ScanRealtimeChannelView {
  readonly channel: string;
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly currentSequence: number;
}

/**
 * SCAN-004 — join-time connection acknowledgement: verifies the caller may
 * subscribe to this session's channel and returns the exact scoped channel
 * (the client never guesses it) plus the current head sequence so the client
 * can reconcile any gap from the outbox.
 */
export async function getScanRealtimeChannelAction(
  scanSessionId: string,
): Promise<ScanRealtimeChannelView | null> {
  if (!uuidPattern.test(scanSessionId)) return null;
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      return await authoriseScanRealtimeChannel(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return null;
  }
}

export interface ScanRealtimeOutboxEventView {
  readonly eventId: string;
  readonly eventType: string;
  readonly sequence: number;
  readonly resourceType: "scan_session" | "scan_capture_step" | "scan_capture_asset";
  readonly resourceId: string;
  readonly actorClass: "laptop" | "device" | "system";
  readonly payload: Readonly<Record<string, unknown>>;
  readonly occurredAt: string;
}

/**
 * SCAN-004 — gap reconciliation: reads outbox events after the client's last
 * seen sequence, in order. Reconnect revalidates access and never replays
 * content outside the current session scope.
 */
export async function getScanRealtimeEventsAction(
  scanSessionId: string,
  fromSequence: number,
): Promise<readonly ScanRealtimeOutboxEventView[]> {
  if (!uuidPattern.test(scanSessionId) || !Number.isInteger(fromSequence) || fromSequence < 0)
    return [];
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const rows = await readScanRealtimeOutbox(pool, {
        applicationSessionId: session.id,
        fromSequence,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      return rows.map((row) => ({
        actorClass: row.actorClass,
        eventId: row.eventId,
        eventType: row.eventType,
        occurredAt: row.occurredAt.toISOString(),
        payload: row.payload,
        resourceId: row.resourceId,
        resourceType: row.resourceType,
        sequence: row.sequence,
      }));
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return [];
  }
}

export interface ScanRealtimeAckView {
  readonly acknowledgedSequence: number;
  readonly currentSequence: number;
}

/**
 * SCAN-004 — connection acknowledgement: checkpoints how far this device has
 * consumed the session outbox. Monotonic per device role and bounded by the
 * head sequence; the server answers with the current head for reconciliation.
 */
export async function acknowledgeScanRealtimeAction(
  scanSessionId: string,
  deviceRole: ScanRealtimeDeviceRole,
  connectionId: string,
  lastSeenSequence: number,
): Promise<ScanRealtimeAckView | null> {
  if (
    !uuidPattern.test(scanSessionId) ||
    !uuidPattern.test(connectionId) ||
    (deviceRole !== "laptop" && deviceRole !== "device") ||
    !Number.isInteger(lastSeenSequence) ||
    lastSeenSequence < 0
  )
    return null;
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const ack = await acknowledgeScanRealtimeSession(pool, {
        applicationSessionId: session.id,
        connectionId,
        deviceRole,
        lastSeenSequence,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      return {
        acknowledgedSequence: ack.acknowledgedSequence,
        currentSequence: ack.currentSequence,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return null;
  }
}

export interface ScanCaptureStateResult {
  readonly captureRevision: number;
  readonly captureStatus: "preparation" | "capturing" | "review" | "capture_complete";
  readonly completedAt: string | null;
  readonly completedSteps: readonly string[];
  readonly currentStep: string;
  readonly expiresAt: string;
  readonly lastActivityAt: string;
  readonly retakeCounts: Readonly<Record<string, number>>;
  readonly sessionRevision: number;
  readonly startedAt: string | null;
  readonly status: string;
}

export async function getScanCaptureStateAction(
  scanSessionId: string,
): Promise<ScanCaptureStateResult | null> {
  if (!uuidPattern.test(scanSessionId)) return null;
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const state = await readScanCaptureState(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      if (!state) return null;
      return {
        captureRevision: state.capture.revision,
        captureStatus: state.capture.captureStatus,
        completedAt: state.capture.completedAt?.toISOString() ?? null,
        completedSteps: state.capture.completedSteps,
        currentStep: state.capture.currentStep,
        expiresAt: state.expiresAt.toISOString(),
        lastActivityAt: state.capture.lastActivityAt.toISOString(),
        retakeCounts: state.capture.retakeCounts,
        sessionRevision: state.revision,
        startedAt: state.capture.startedAt?.toISOString() ?? null,
        status: state.status,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return null;
  }
}

export type UploadScanCaptureResult =
  | {
      readonly assetId: string;
      readonly ok: true;
      readonly qualityReasonCode: string | null;
      readonly qualityRevision: number;
      readonly qualityState: string;
      /** MEDIA-002 finalisation verdict for the stored bytes. */
      readonly validationStatus: "validated" | "quarantined" | "rejected";
    }
  | { readonly message: string; readonly ok: false };

/**
 * MEDIA-002: signature and dimension probing now live in @graftvision/database
 * (single source of truth shared with the scan-device upload route).
 */

interface ClientTechnicalMetrics {
  readonly blurVariance: number;
  readonly brightness: number;
  readonly framingCoverage: number;
}

function parseTechnicalMetrics(
  value: FormDataEntryValue | null,
  dimensions: { height: number; width: number },
): (ClientTechnicalMetrics & { height: number; orientation: 1; width: number }) | null {
  if (typeof value !== "string") return null;
  try {
    const metrics = JSON.parse(value) as {
      readonly blurVariance: unknown;
      readonly brightness: unknown;
      readonly framingCoverage: unknown;
    };
    if (
      !Number.isFinite(metrics.blurVariance) ||
      !Number.isFinite(metrics.brightness) ||
      !Number.isFinite(metrics.framingCoverage)
    )
      return null;
    return {
      blurVariance: metrics.blurVariance as number,
      brightness: metrics.brightness as number,
      framingCoverage: metrics.framingCoverage as number,
      height: dimensions.height,
      orientation: 1,
      width: dimensions.width,
    };
  } catch {
    return null;
  }
}

/**
 * Full capture upload pipeline for the guided capture screen: validates the
 * file, stores the bytes in private clinical storage, registers the asset,
 * runs the technical quality validator and saves the quality result.
 * Mirrors POST /api/scan-sessions/[id]/media for same-origin capture UI.
 */
export async function uploadScanCaptureAction(
  formData: FormData,
): Promise<UploadScanCaptureResult> {
  const invalid = { message: "The photo could not be uploaded. Try again.", ok: false } as const;
  const denied = { message: "This capture session is not available.", ok: false } as const;
  try {
    const file = formData.get("file");
    const scanSessionId = formData.get("scanSessionId");
    const step = formData.get("step");
    const assetId = formData.get("assetId");
    const idempotencyKey = formData.get("idempotencyKey");
    const captureRevision = Number(formData.get("captureRevision"));
    const mimeType = formData.get("mimeType");
    if (
      !(file instanceof File) ||
      typeof scanSessionId !== "string" ||
      typeof step !== "string" ||
      typeof assetId !== "string" ||
      typeof idempotencyKey !== "string" ||
      typeof mimeType !== "string" ||
      !uuidPattern.test(scanSessionId) ||
      !uuidPattern.test(assetId) ||
      !uuidPattern.test(idempotencyKey) ||
      !uploadSteps.has(step) ||
      !allowedMimeTypes.has(mimeType as MimeType) ||
      file.type !== mimeType ||
      !Number.isInteger(captureRevision) ||
      file.size < 1 ||
      file.size > 10_485_760
    )
      return invalid;
    // MEDIA-002: signature gate, then privacy sanitisation. Everything downstream
    // (checksum, storage, registration, finalisation) operates on the sanitised
    // bytes so the stored original is privacy-clean by construction.
    const rawBytes = new Uint8Array(await file.arrayBuffer());
    if (!hasValidSignature(rawBytes, mimeType)) return invalid;
    const sanitised = stripPrivacyMetadata(rawBytes, mimeType);
    const bytes = sanitised.bytes;
    const dimensions = readImageDimensions(bytes);
    const metrics = dimensions
      ? parseTechnicalMetrics(formData.get("technicalMetrics"), dimensions)
      : null;
    if (!dimensions || !metrics) return invalid;

    const { session, user } = await clinicContext();
    const checksum = createHash("sha256").update(bytes).digest("hex");
    const pool = createDatabasePool();
    // MEDIA-004: every pipeline stage is traced into the append-only attempt
    // ledger so a failed upload can be reconciled and resumed by idempotency key.
    const attemptContext = {
      applicationSessionId: session.id,
      assetId,
      idempotencyKey,
      providerIdentityId: user.platformUserId,
      scanSessionId,
    };
    try {
      const objectKey = await withMediaUploadAttempt(pool, attemptContext, "authorise", () =>
        authoriseScanCaptureUpload(pool, {
          applicationSessionId: session.id,
          assetId,
          captureRevision,
          mimeType: mimeType as MimeType,
          providerIdentityId: user.platformUserId,
          scanSessionId,
          step,
        }),
      );
      await withMediaUploadAttempt(pool, attemptContext, "upload", () =>
        uploadPrivateClinicalCaptureObject({
          bytes,
          contentType: mimeType as MimeType,
          objectKey,
        }),
      );
      const registered = await withMediaUploadAttempt(pool, attemptContext, "register", () =>
        registerScanCaptureAsset(pool, {
          applicationSessionId: session.id,
          assetId,
          byteSize: bytes.length,
          captureRevision,
          checksum,
          idempotencyKey,
          mimeType: mimeType as MimeType,
          objectKey,
          providerIdentityId: user.platformUserId,
          scanSessionId,
          step,
        }),
      );
      // MEDIA-002 finalisation: integrity + hygiene verdict on the stored bytes.
      // The upload idempotency key doubles as the finalisation key, so retries
      // replay the original receipt instead of double-validating.
      const finalised = await withMediaUploadAttempt(pool, attemptContext, "finalise", () =>
        finaliseMediaAsset(
          pool,
          {
            applicationSessionId: session.id,
            assetId: registered.assetId,
            providerIdentityId: user.platformUserId,
            scanSessionId,
          },
          {
            bytes,
            declaredMime: mimeType as MimeType,
            exifStripped: sanitised.stripped,
            idempotencyKey,
            objectBytesPresent: true,
            orientation: sanitised.exifOrientation ?? 1,
          },
        ),
      );
      if (finalised.status === "rejected") return invalid;
      const duplicateChecksum = await isDuplicateScanCaptureChecksum(pool, {
        applicationSessionId: session.id,
        assetId: registered.assetId,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      const readiness = await readScanPackageReadiness(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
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
        scanSessionId,
        validatorVersion: "technical.v1",
      });
      // SCAN-004 — announce the completed upload so the initiating laptop
      // can advance its live progress without polling.
      await publishScanRealtimeEventBestEffort({
        actorClass: "device",
        eventType: "scan.upload.completed",
        payload: {
          asset_id: registered.assetId,
          capture_revision: captureRevision,
          quality_state: assessment.qualityState,
          step_code: step,
        },
        platformUserId: user.platformUserId,
        resourceId: registered.assetId,
        resourceType: "scan_capture_asset",
        scanSessionId,
        sessionId: session.id,
      });
      return {
        assetId: registered.assetId,
        ok: true,
        qualityReasonCode: assessment.reasonCode,
        qualityRevision: quality.revision,
        qualityState: assessment.qualityState,
        validationStatus: finalised.status,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch (error) {
    if (error instanceof Error && error.message.includes("DENIED")) return denied;
    return invalid;
  }
}

export type RecordScanCaptureStepResult =
  | { readonly captureRevision: number; readonly currentStep: string; readonly ok: true }
  | { readonly message: string; readonly ok: false };

export async function recordScanCaptureStepAction(
  scanSessionId: string,
  step: string,
  action: "complete" | "retake" | "review",
  expectedRevision: number,
): Promise<RecordScanCaptureStepResult> {
  if (
    !uuidPattern.test(scanSessionId) ||
    !captureSteps.has(step) ||
    !stepActions.has(action) ||
    !Number.isInteger(expectedRevision)
  )
    return { message: "The capture step could not be updated.", ok: false };
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const result = await recordScanCaptureStep(pool, {
        action,
        applicationSessionId: session.id,
        expectedRevision,
        idempotencyKey: randomUUID(),
        providerIdentityId: user.platformUserId,
        scanSessionId,
        step: step as Exclude<ScanCaptureStep, "capture_complete">,
      });
      // SCAN-004 — the server emits the resulting event; the initiating
      // laptop learns about capture progress through the contract.
      await publishScanRealtimeEventBestEffort({
        actorClass: "device",
        eventType:
          action === "retake"
            ? "scan.capture.step_retaken"
            : action === "review"
              ? "scan.capture.review_ready"
              : "scan.capture.step_completed",
        payload: { capture_revision: result.capture.revision, step_code: step },
        platformUserId: user.platformUserId,
        resourceId: scanSessionId,
        resourceType: "scan_capture_step",
        scanSessionId,
        sessionId: session.id,
      });
      return {
        captureRevision: result.capture.revision,
        currentStep: result.capture.currentStep,
        ok: true,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch (error) {
    if (error instanceof Error && error.message.includes("DENIED"))
      return { message: "This capture session is not available.", ok: false };
    return { message: "The capture step changed. Refresh and try again.", ok: false };
  }
}

export async function getScanCaptureQualityAction(scanSessionId: string): Promise<
  readonly {
    readonly assetId: string | null;
    readonly captureStep: string;
    readonly qualityState: string | null;
    readonly reasonCode: string | null;
    readonly retakeRequested: boolean;
    readonly stale: boolean;
  }[]
> {
  if (!uuidPattern.test(scanSessionId)) return [];
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const rows = await readScanQualityMatrix(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      return rows.map((row) => ({
        assetId: row.assetId,
        captureStep: row.captureStep,
        qualityState: row.qualityState,
        reasonCode: row.reasonCode,
        retakeRequested: row.retakeRequested,
        stale: row.stale,
      }));
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return [];
  }
}

export async function getScanCapturePreviewUrlAction(
  scanSessionId: string,
  assetId: string,
): Promise<{ readonly url: string } | null> {
  if (!uuidPattern.test(scanSessionId) || !uuidPattern.test(assetId)) return null;
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const preview = await readScanCapturePreview(pool, {
        applicationSessionId: session.id,
        assetId,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      if (!preview) return null;
      const url = await createPrivateClinicalCaptureUrl(preview.objectKey);
      return { url };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return null;
  }
}

export type RevokeScanCaptureSessionResult =
  { readonly ok: true } | { readonly message: string; readonly ok: false };

/**
 * SCAN-005 — end the capture session from the capture device itself (shared
 * devices, lost/revoked pairings). Transitions the session to `revoked` via
 * the controlled lifecycle function; the caller must then run local cleanup
 * (camera tracks, object URLs, pending shots) so no capture residue stays on
 * the device. The revocation is pushed live through the SCAN-004 realtime
 * contract (`scan.session.revoked`); other subscribers fall back to the
 * liveness poll if the push is missed.
 */
export async function revokeScanCaptureSessionAction(
  scanSessionId: string,
  reason: "DEVICE_WIPE" | "PATIENT_CANCELLED",
): Promise<RevokeScanCaptureSessionResult> {
  if (
    !uuidPattern.test(scanSessionId) ||
    (reason !== "DEVICE_WIPE" && reason !== "PATIENT_CANCELLED")
  )
    return { message: "This capture session is not available.", ok: false };
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      await transitionScanSessionStatus(pool, {
        applicationSessionId: session.id,
        idempotencyKey: randomUUID(),
        newStatus: "revoked",
        providerIdentityId: user.platformUserId,
        reason,
        scanSessionId,
      });
      // SCAN-004 — live revocation push: the laptop (or another paired
      // device) learns immediately through the contract instead of waiting
      // for the next liveness poll.
      await publishScanRealtimeEventBestEffort({
        actorClass: "device",
        eventType: "scan.session.revoked",
        payload: { status: "revoked" },
        platformUserId: user.platformUserId,
        resourceId: scanSessionId,
        resourceType: "scan_session",
        scanSessionId,
        sessionId: session.id,
      });
      return { ok: true };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch (error) {
    if (error instanceof Error && error.message.includes("DENIED"))
      return { message: "This capture session is not available.", ok: false };
    return { message: "The session could not be ended. Try again.", ok: false };
  }
}

export interface ScanCaptureCompletionView {
  readonly assetId: string | null;
  readonly captureStep: string;
  readonly complete: boolean;
  readonly label: string;
  readonly reasonCode: string | null;
  readonly validationStatus: string | null;
}

/**
 * MEDIA-003 — required-view capture completion. One row per protocol view,
 * database-authoritative: a view is complete only when its current asset is
 * validated. Drives the review UX completion strip.
 */
export async function getScanCaptureCompletionAction(
  scanSessionId: string,
): Promise<readonly ScanCaptureCompletionView[]> {
  if (!uuidPattern.test(scanSessionId)) return [];
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const rows = await readMediaCaptureCompletion(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      return rows.map((row) => ({
        assetId: row.assetId,
        captureStep: row.captureStep,
        complete: row.complete,
        label: MEDIA_CLINICAL_CATEGORIES[row.captureStep]?.label ?? row.captureStep,
        reasonCode: row.reasonCode,
        validationStatus: row.validationStatus,
      }));
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return [];
  }
}

const thumbnailVariants = new Set(["small", "medium", "large"] as const);

/**
 * MEDIA-003 — trusted derivative serving. The derivative's opaque object key
 * stays server-side; the client receives only a short-lived signed URL.
 * Returns null when no derivative of that variant is registered yet.
 */
export async function getMediaThumbnailUrlAction(
  scanSessionId: string,
  assetId: string,
  variant: string,
): Promise<{ readonly url: string } | null> {
  if (
    !uuidPattern.test(scanSessionId) ||
    !uuidPattern.test(assetId) ||
    !thumbnailVariants.has(variant as "small" | "medium" | "large")
  )
    return null;
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const derivatives = await readMediaDerivatives(pool, {
        applicationSessionId: session.id,
        assetId,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      const match = derivatives.find((derivative) => derivative.variant === variant);
      if (!match || !match.trusted) return null;
      const url = await createPrivateClinicalCaptureUrl(match.objectKey);
      return { url };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return null;
  }
}

export interface MediaReconciliationResult {
  readonly assetId: string | null;
  readonly label: string;
  readonly nextAction: string;
  readonly phase: string;
  readonly validationStatus: string | null;
}

/**
 * MEDIA-004 — resume/retry reconciliation. Given the idempotency key of a
 * failed or interrupted upload, reports exactly where it stands and what to
 * do next. Read-only and idempotent.
 */
export async function reconcileMediaUploadAction(
  scanSessionId: string,
  idempotencyKey: string,
): Promise<MediaReconciliationResult | null> {
  if (!uuidPattern.test(scanSessionId) || !uuidPattern.test(idempotencyKey)) return null;
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const reconciled = await reconcileMediaUpload(pool, {
        applicationSessionId: session.id,
        idempotencyKey,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      });
      return {
        assetId: reconciled.assetId,
        label: describeNextAction(reconciled.nextAction),
        nextAction: reconciled.nextAction,
        phase: reconciled.phase,
        validationStatus: reconciled.validationStatus,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return null;
  }
}

export type DeleteDraftMediaResult =
  | { readonly ok: true; readonly storageCleaned: boolean }
  | { readonly message: string; readonly ok: false };

/**
 * MEDIA-004 — draft deletion workflow. Removes an upload draft that never
 * reached a validation verdict, then removes its orphaned private object.
 * Validated, quarantined and rejected assets are clinical records and are
 * refused here ("no permanent clinical deletion").
 */
export async function deleteDraftMediaAssetAction(
  scanSessionId: string,
  assetId: string,
): Promise<DeleteDraftMediaResult> {
  if (!uuidPattern.test(scanSessionId) || !uuidPattern.test(assetId))
    return { message: "This photo cannot be discarded.", ok: false };
  try {
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    try {
      const context = {
        applicationSessionId: session.id,
        assetId,
        providerIdentityId: user.platformUserId,
        scanSessionId,
      };
      const preview = await readScanCapturePreview(pool, context);
      const deleted = await deleteDraftMediaAsset(pool, context);
      if (!deleted.deleted) return { message: "This photo cannot be discarded.", ok: false };
      let storageCleaned = false;
      if (deleted.storageCleanupRequired && preview) {
        try {
          await removePrivateClinicalCaptureObject(preview.objectKey);
          storageCleaned = true;
        } catch {
          storageCleaned = false;
        }
      }
      return { ok: true, storageCleaned };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch (error) {
    if (error instanceof Error && error.message.includes("DENIED"))
      return {
        message: "Validated photos are clinical records and cannot be discarded.",
        ok: false,
      };
    return { message: "This photo cannot be discarded.", ok: false };
  }
}
