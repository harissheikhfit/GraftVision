"use server";

import { createHash, randomUUID } from "node:crypto";

import { revalidatePath } from "next/cache";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  getCurrentUser,
  removePrivateModelObject,
  requireVerifiedAuthSession,
  uploadPrivateModelObject,
} from "@graftvision/auth/server";
import {
  buildPatientAssetKey,
  createDatabasePool,
  createUploadModelPackage,
  readConsultation,
} from "@graftvision/database";

import {
  GlbValidationFailure,
  validateGlbBytes,
  validateGltfText,
} from "../../../../../../../lib/model-glb-validation";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

/** Inclusive upload cap, matching the model-package byte-size check. */
const MAX_GLB_BYTES = 52_428_800;

export interface UploadModelPackageResult {
  readonly ok: boolean;
  readonly message: string;
  readonly packageId?: string;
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
    throw new Error("MODEL_UPLOAD_DENIED");
  }
  return { clinicId: session.clinicId, session, user };
}

/**
 * Direct 3D model upload (e.g. an iPhone LiDAR GLB, or a self-contained
 * textual glTF): validates the container (magic/version for GLB, self-
 * contained JSON 2.0 for glTF; embedded-only resources; real geometry),
 * stores the bytes in private clinical storage, and records a
 * `direct_upload` model package. Re-uploading identical bytes returns the
 * existing package.
 */
export async function uploadModelPackageAction(
  formData: FormData,
): Promise<UploadModelPackageResult> {
  const invalid = {
    message: "The 3D model could not be uploaded. Try again.",
    ok: false,
  } as const;
  try {
    const file = formData.get("file");
    const consultationId = formData.get("consultationId");
    const fileName = file instanceof File ? file.name.toLowerCase() : "";
    const isGlb = fileName.endsWith(".glb");
    const isGltf = fileName.endsWith(".gltf");
    if (
      !(file instanceof File) ||
      typeof consultationId !== "string" ||
      !uuidPattern.test(consultationId) ||
      !(isGlb || isGltf) ||
      file.size < 1 ||
      file.size > MAX_GLB_BYTES
    ) {
      return invalid;
    }
    const bytes = new Uint8Array(await file.arrayBuffer());
    let vertexCount: number;
    try {
      vertexCount = isGlb
        ? validateGlbBytes(bytes, MAX_GLB_BYTES).vertexCount
        : validateGltfText(new TextDecoder().decode(bytes), MAX_GLB_BYTES).vertexCount;
    } catch (error) {
      if (error instanceof GlbValidationFailure) {
        return {
          message:
            "That file is not a valid self-contained 3D model. Export a .glb or a self-contained .gltf with embedded resources and try again.",
          ok: false,
        };
      }
      return invalid;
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
        extension: isGlb ? "glb" : "gltf",
        objectClass: "model-original",
        patientId: consultation.patientId,
        resourceId: consultationId,
        resourceNamespace: "models",
        variant: "original",
        version: 1,
      });
      await uploadPrivateModelObject({
        bytes,
        contentType: isGlb ? "model/gltf-binary" : "model/gltf+json",
        objectKey,
      });
      let created: Awaited<ReturnType<typeof createUploadModelPackage>>;
      try {
        created = await createUploadModelPackage(pool, {
          applicationSessionId: session.id,
          consultationId,
          providerIdentityId: user.platformUserId,
          uploadByteSize: bytes.length,
          uploadChecksum: checksum,
          uploadObjectKey: objectKey,
          uploadVertexCount: vertexCount,
        });
      } catch (error) {
        // Don't leave orphaned bytes behind when the record fails.
        await removePrivateModelObject(objectKey).catch(() => undefined);
        throw error;
      }
      if (!created.isNew) {
        // Identical bytes were already uploaded: drop this copy.
        await removePrivateModelObject(objectKey).catch(() => undefined);
      }
      revalidatePath(`/clinic/patients/${consultation.patientId}/consultations/${consultationId}`);
      return {
        message: created.isNew ? "3D model uploaded." : "This 3D model was already uploaded.",
        ok: true,
        packageId: created.id,
      };
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return invalid;
  }
}
