"use server";

import { createHash, randomUUID } from "node:crypto";

import { revalidatePath } from "next/cache";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  getCurrentUser,
  removePrivateModelScreenshotObject,
  requireVerifiedAuthSession,
  uploadPrivateModelScreenshotObject,
} from "@graftvision/auth/server";
import {
  buildPatientAssetKey,
  createDatabasePool,
  decideModelScreenshotCandidate,
  readConsultation,
  type ModelScreenshotViewPreset,
  requestModelScreenshotCandidate,
} from "@graftvision/database";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

/** Inclusive PNG screenshot cap. */
const MAX_SCREENSHOT_BYTES = 10_485_760;

const viewPresets: ReadonlySet<string> = new Set([
  "front",
  "left",
  "right",
  "rear",
  "top",
  "crown",
  "donor",
]);

/** PNG magic bytes. */
const PNG_MAGIC = [0x89, 0x50, 0x4e, 0x47] as const;

export interface ScreenshotActionResult {
  readonly ok: boolean;
  readonly message: string;
  readonly candidateId?: string;
}

async function clinicContext() {
  const authClient = await createRequestAuthClient();
  await requireVerifiedAuthSession(authClient, "clinic");
  const [user, session] = await Promise.all([
    getCurrentUser(authClient),
    getActiveApplicationSession(),
  ]);
  if (
    !session ||
    session.authorityScope !== "clinic" ||
    !session.clinicId ||
    session.clinicId !== user.clinicId
  ) {
    throw new Error("MODEL_SCREENSHOT_DENIED");
  }
  return { clinicId: session.clinicId, session, user };
}

function isPng(bytes: Uint8Array): boolean {
  return PNG_MAGIC.every((magic, index) => bytes[index] === magic);
}

/**
 * Record a version-bound screenshot candidate for a model package. The PNG
 * is captured from the current viewer scene client-side; the bytes are
 * validated (PNG magic, size cap), stored in private clinical storage, and
 * bound to the package's current version/revision by the database function.
 * The candidate stays pending until a doctor explicitly approves or rejects
 * it — screenshots are never auto-selected.
 */
export async function requestModelScreenshotAction(
  formData: FormData,
): Promise<ScreenshotActionResult> {
  const invalid = {
    message: "The screenshot could not be saved. Try again.",
    ok: false,
  } as const;
  try {
    const file = formData.get("file");
    const consultationId = formData.get("consultationId");
    const modelPackageId = formData.get("modelPackageId");
    const viewPreset = formData.get("viewPreset");
    const patientSafe = formData.get("patientSafe") === "true";
    if (
      !(file instanceof File) ||
      typeof consultationId !== "string" ||
      !uuidPattern.test(consultationId) ||
      typeof modelPackageId !== "string" ||
      !uuidPattern.test(modelPackageId) ||
      typeof viewPreset !== "string" ||
      !viewPresets.has(viewPreset) ||
      file.size < 1 ||
      file.size > MAX_SCREENSHOT_BYTES
    ) {
      return invalid;
    }
    const bytes = new Uint8Array(await file.arrayBuffer());
    if (!isPng(bytes)) {
      return { message: "That file is not a PNG screenshot.", ok: false };
    }

    const { clinicId, session, user } = await clinicContext();
    const checksum = createHash("sha256").update(bytes).digest("hex");
    const pool = createDatabasePool();
    try {
      const consultation = await readConsultation(pool, {
        applicationSessionId: session.id,
        consultationId,
        providerIdentityId: user.platformUserId,
      });
      if (!consultation) {
        return { message: "This consultation is not available.", ok: false };
      }
      const objectKey = buildPatientAssetKey({
        assetCategory: "model",
        assetId: randomUUID(),
        clinicId,
        extension: "png",
        objectClass: "model-screenshot",
        patientId: consultation.patientId,
        resourceId: consultationId,
        resourceNamespace: "models",
        variant: patientSafe ? "report-patient-safe" : "report-internal",
        version: 1,
      });
      await uploadPrivateModelScreenshotObject({
        bytes,
        contentType: "image/png",
        objectKey,
      });
      let candidateId: string;
      try {
        candidateId = (
          await requestModelScreenshotCandidate(pool, {
            applicationSessionId: session.id,
            consultationId,
            modelPackageId,
            patientSafe,
            providerIdentityId: user.platformUserId,
            screenshotByteSize: bytes.length,
            screenshotChecksum: checksum,
            screenshotObjectKey: objectKey,
            viewPreset: viewPreset as ModelScreenshotViewPreset,
          })
        ).id;
      } catch (error) {
        // Don't leave orphaned bytes behind when the record fails.
        await removePrivateModelScreenshotObject(objectKey).catch(() => undefined);
        throw error;
      }
      revalidatePath(`/clinic/patients/${consultation.patientId}/consultations/${consultationId}`);
      return {
        candidateId,
        message: "Screenshot saved for doctor review.",
        ok: true,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return invalid;
  }
}

/**
 * Approve or reject a pending screenshot candidate. The deciding doctor and
 * timestamp are recorded on the row as the audit trail.
 */
export async function decideModelScreenshotAction(
  formData: FormData,
): Promise<ScreenshotActionResult> {
  const invalid = {
    message: "The screenshot decision could not be saved. Try again.",
    ok: false,
  } as const;
  try {
    const candidateId = formData.get("candidateId");
    const decision = formData.get("decision");
    const decisionNote = formData.get("decisionNote");
    if (
      typeof candidateId !== "string" ||
      !uuidPattern.test(candidateId) ||
      (decision !== "approved" && decision !== "rejected") ||
      (typeof decisionNote === "string" && decisionNote.length > 500)
    ) {
      return invalid;
    }
    const { session, user } = await clinicContext();
    const pool = createDatabasePool();
    const note =
      typeof decisionNote === "string" && decisionNote.length > 0 ? decisionNote : undefined;
    try {
      await decideModelScreenshotCandidate(
        pool,
        note === undefined
          ? {
              applicationSessionId: session.id,
              candidateId,
              decision,
              providerIdentityId: user.platformUserId,
            }
          : {
              applicationSessionId: session.id,
              candidateId,
              decision,
              decisionNote: note,
              providerIdentityId: user.platformUserId,
            },
      );
      revalidatePath(`/clinic/patients`);
      return {
        message: decision === "approved" ? "Screenshot approved." : "Screenshot rejected.",
        ok: true,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return invalid;
  }
}
