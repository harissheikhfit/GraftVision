import "server-only";

import { AuthBoundaryError } from "../shared/errors";

import { createAuthAdminClient } from "./admin";

const clinicBrandingBucket = "clinic-branding-private";
const clinicalBucket = "clinical-private";

function safeStorageKey(value: string): boolean {
  return (
    /^clinics\/[0-9a-f-]{36}\/clinic-assets\/clinic-branding\/clinic-logo\/[0-9a-f-]{36}\/v[0-9]{4}\/original\.(?:jpeg|jpg|png|svg|webp)$/u.test(
      value,
    ) && !value.includes("..")
  );
}

function assertStorageKey(objectKey: string): void {
  if (!safeStorageKey(objectKey)) {
    throw new AuthBoundaryError("AUTH_PERMISSION_DENIED");
  }
}

const clinicalCaptureStep =
  "(?:front|left_profile|right_profile|crown|donor_rear|donor_left|donor_right)";
const clinicalCaptureScope =
  "clinics/[0-9a-f-]{36}/patients/[0-9a-f-]{36}/consultations/[0-9a-f-]{36}/";
const clinicalOriginalKey = new RegExp(
  `^${clinicalCaptureScope}clinical-image-original/${clinicalCaptureStep}/[0-9a-f-]{36}/v0001/original\\.(?:jpeg|png|webp)$`,
  "u",
);
// MEDIA-003: trusted thumbnail derivatives of validated originals.
const clinicalDerivativeKey = new RegExp(
  `^${clinicalCaptureScope}clinical-image-derivative/${clinicalCaptureStep}/[0-9a-f-]{36}/v[0-9]{4}/thumbnail-(?:small|medium|large)\\.jpeg$`,
  "u",
);

function assertClinicalStorageKey(objectKey: string): void {
  if (
    (!clinicalOriginalKey.test(objectKey) && !clinicalDerivativeKey.test(objectKey)) ||
    objectKey.includes("..")
  )
    throw new AuthBoundaryError("AUTH_PERMISSION_DENIED");
}

export async function uploadPrivateClinicalCaptureObject(input: {
  readonly bytes: Uint8Array;
  readonly contentType: "image/jpeg" | "image/png" | "image/webp";
  readonly objectKey: string;
}): Promise<void> {
  assertClinicalStorageKey(input.objectKey);
  const { error } = await createAuthAdminClient()
    .storage.from(clinicalBucket)
    .upload(input.objectKey, input.bytes, {
      cacheControl: "0",
      contentType: input.contentType,
      upsert: false,
    });
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

export async function createPrivateClinicalCaptureUrl(objectKey: string): Promise<string> {
  assertClinicalStorageKey(objectKey);
  const { data, error } = await createAuthAdminClient()
    .storage.from(clinicalBucket)
    .createSignedUrl(objectKey, 60);
  if (error || !data.signedUrl) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
  return data.signedUrl;
}

export async function createPrivateReconstructionArtifactUrl(objectKey: string): Promise<string> {
  if (
    !/^reconstruction\/artifacts\/[0-9a-f-]{36}\/(?:model\.glb|cloud\.ply|mesh\.(?:glb|obj)|preview\.(?:png|webp)|metadata\.json)$/u.test(
      objectKey,
    ) ||
    objectKey.includes("..")
  )
    throw new AuthBoundaryError("AUTH_PERMISSION_DENIED");
  const { data, error } = await createAuthAdminClient()
    .storage.from(clinicalBucket)
    .createSignedUrl(objectKey, 60);
  if (error || !data.signedUrl) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
  return data.signedUrl;
}

const modelObjectKeyPattern =
  /^clinics\/[0-9a-f-]{36}\/patients\/[0-9a-f-]{36}\/models\/[0-9a-f-]{36}\/model-original\/model\/[0-9a-f-]{36}\/v[0-9]{4}\/original\.(?:glb|gltf)$/u;

function assertModelObjectKey(objectKey: string): void {
  if (!modelObjectKeyPattern.test(objectKey) || objectKey.includes("..")) {
    throw new AuthBoundaryError("AUTH_PERMISSION_DENIED");
  }
}

const modelScreenshotObjectKeyPattern =
  /^clinics\/[0-9a-f-]{36}\/patients\/[0-9a-f-]{36}\/models\/[0-9a-f-]{36}\/model-screenshot\/model\/[0-9a-f-]{36}\/v[0-9]{4}\/(?:report-patient-safe|report-internal)\.png$/u;

function assertModelScreenshotObjectKey(objectKey: string): void {
  if (!modelScreenshotObjectKeyPattern.test(objectKey) || objectKey.includes("..")) {
    throw new AuthBoundaryError("AUTH_PERMISSION_DENIED");
  }
}

/** Store a validated direct-upload model (GLB or self-contained glTF) in private clinical storage. */
export async function uploadPrivateModelObject(input: {
  readonly bytes: Uint8Array;
  readonly contentType: "model/gltf-binary" | "model/gltf+json";
  readonly objectKey: string;
}): Promise<void> {
  assertModelObjectKey(input.objectKey);
  const { error } = await createAuthAdminClient()
    .storage.from(clinicalBucket)
    .upload(input.objectKey, input.bytes, {
      cacheControl: "0",
      contentType: input.contentType,
      upsert: false,
    });
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

/** Short-lived signed URL for a direct-upload model object. */
export async function createPrivateModelObjectUrl(objectKey: string): Promise<string> {
  assertModelObjectKey(objectKey);
  const { data, error } = await createAuthAdminClient()
    .storage.from(clinicalBucket)
    .createSignedUrl(objectKey, 60);
  if (error || !data.signedUrl) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
  return data.signedUrl;
}

/** Remove a direct-upload model object (orphan cleanup on duplicate uploads). */
export async function removePrivateModelObject(objectKey: string): Promise<void> {
  assertModelObjectKey(objectKey);
  const { error } = await createAuthAdminClient().storage.from(clinicalBucket).remove([objectKey]);
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

/**
 * MEDIA-004 — Remove a draft capture object after its database records were
 * deleted. Only ever called for drafts that never reached a validation
 * verdict; validated clinical originals are never removed through this path.
 */
export async function removePrivateClinicalCaptureObject(objectKey: string): Promise<void> {
  assertClinicalStorageKey(objectKey);
  const { error } = await createAuthAdminClient().storage.from(clinicalBucket).remove([objectKey]);
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

/** Store a validated model screenshot PNG in private clinical storage. */
export async function uploadPrivateModelScreenshotObject(input: {
  readonly bytes: Uint8Array;
  readonly contentType: "image/png";
  readonly objectKey: string;
}): Promise<void> {
  assertModelScreenshotObjectKey(input.objectKey);
  const { error } = await createAuthAdminClient()
    .storage.from(clinicalBucket)
    .upload(input.objectKey, input.bytes, {
      cacheControl: "0",
      contentType: input.contentType,
      upsert: false,
    });
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

/** Remove a model screenshot object (orphan cleanup when the record fails). */
export async function removePrivateModelScreenshotObject(objectKey: string): Promise<void> {
  assertModelScreenshotObjectKey(objectKey);
  const { error } = await createAuthAdminClient().storage.from(clinicalBucket).remove([objectKey]);
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

export async function uploadPrivateClinicBrandingObject(input: {
  readonly bytes: Uint8Array;
  readonly contentType: string;
  readonly objectKey: string;
}): Promise<void> {
  assertStorageKey(input.objectKey);
  const { error } = await createAuthAdminClient()
    .storage.from(clinicBrandingBucket)
    .upload(input.objectKey, input.bytes, {
      cacheControl: "3600",
      contentType: input.contentType,
      upsert: false,
    });
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

export async function removePrivateClinicBrandingObject(objectKey: string): Promise<void> {
  assertStorageKey(objectKey);
  const { error } = await createAuthAdminClient()
    .storage.from(clinicBrandingBucket)
    .remove([objectKey]);
  if (error) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
}

export async function createPrivateClinicBrandingUrl(objectKey: string): Promise<string> {
  assertStorageKey(objectKey);
  const { data, error } = await createAuthAdminClient()
    .storage.from(clinicBrandingBucket)
    .createSignedUrl(objectKey, 300);
  if (error || !data.signedUrl) throw new AuthBoundaryError("AUTH_CONFIGURATION_INVALID");
  return data.signedUrl;
}
