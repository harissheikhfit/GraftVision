import { createHash } from "node:crypto";

import { beforeEach, describe, expect, it, vi } from "vitest";

const auth = vi.hoisted(() => ({
  createRequestAuthClient: vi.fn(),
  getActiveApplicationSession: vi.fn(),
  getCurrentUser: vi.fn(),
  removePrivateModelObject: vi.fn(),
  requireVerifiedAuthSession: vi.fn(),
  uploadPrivateModelObject: vi.fn(),
}));
const database = vi.hoisted(() => ({
  buildPatientAssetKey: vi.fn(),
  createDatabasePool: vi.fn(),
  createUploadModelPackage: vi.fn(),
  readConsultation: vi.fn(),
}));
const cache = vi.hoisted(() => ({
  revalidatePath: vi.fn(),
}));

vi.mock("@graftvision/auth/server", () => auth);
vi.mock("@graftvision/database", () => database);
vi.mock("next/cache", () => cache);

import { uploadModelPackageAction } from "./model-upload-actions";

const consultationId = "33333333-3333-4333-8333-333333333333";
const patientId = "66666666-6666-4666-8666-666666666666";
const objectKey =
  "clinics/11111111-1111-4111-8111-111111111111/patients/66666666-6666-4666-8666-666666666666/models/33333333-3333-4333-8333-333333333333/model-original/model/77777777-7777-4777-8777-777777777777/v0001/original.glb";

/** Minimal in-memory GLB: one mesh, one POSITION accessor with 120 vertices. */
function buildGlb(): Uint8Array<ArrayBuffer> {
  const jsonBytes = new TextEncoder().encode(
    JSON.stringify({
      asset: { version: "2.0" },
      accessors: [{ bufferView: 0, componentType: 5126, count: 120, type: "VEC3" }],
      meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
    }),
  );
  const paddedLength = Math.ceil(jsonBytes.length / 4) * 4;
  const padded = new Uint8Array(paddedLength).fill(0x20);
  padded.set(jsonBytes);
  const total = 12 + 8 + paddedLength;
  const bytes = new Uint8Array(total);
  bytes.set([0x67, 0x6c, 0x54, 0x46], 0);
  const view = new DataView(bytes.buffer);
  view.setUint32(4, 2, true);
  view.setUint32(8, total, true);
  view.setUint32(12, paddedLength, true);
  view.setUint32(16, 0x4e4f534a, true);
  bytes.set(padded, 20);
  return bytes;
}

function formDataWithFile(name: string, bytes: Uint8Array<ArrayBuffer>): FormData {
  const formData = new FormData();
  formData.set("file", new File([bytes], name, { type: "model/gltf-binary" }));
  formData.set("consultationId", consultationId);
  return formData;
}

beforeEach(() => {
  vi.clearAllMocks();
  auth.createRequestAuthClient.mockResolvedValue({});
  auth.requireVerifiedAuthSession.mockResolvedValue(undefined);
  auth.getCurrentUser.mockResolvedValue({
    clinicId: "11111111-1111-4111-8111-111111111111",
    platformUserId: "22222222-2222-4222-8222-222222222222",
  });
  auth.getActiveApplicationSession.mockResolvedValue({
    authorityScope: "clinic",
    clinicId: "11111111-1111-4111-8111-111111111111",
    id: "99999999-9999-4999-8999-999999999999",
  });
  auth.uploadPrivateModelObject.mockResolvedValue(undefined);
  auth.removePrivateModelObject.mockResolvedValue(undefined);
  database.createDatabasePool.mockReturnValue({ end: vi.fn().mockResolvedValue(undefined) });
  database.readConsultation.mockResolvedValue({ id: consultationId, patientId });
  database.buildPatientAssetKey.mockReturnValue(objectKey);
  database.createUploadModelPackage.mockResolvedValue({
    id: "88888888-8888-4888-8888-888888888888",
    isNew: true,
    modelMode: "surface_mesh",
  });
});

describe("uploadModelPackageAction", () => {
  it("rejects a missing file without touching the database", async () => {
    const formData = new FormData();
    formData.set("consultationId", consultationId);

    const result = await uploadModelPackageAction(formData);

    expect(result.ok).toBe(false);
    expect(database.createDatabasePool).not.toHaveBeenCalled();
  });

  it("rejects a non-glb filename", async () => {
    const result = await uploadModelPackageAction(formDataWithFile("scan.obj", buildGlb()));

    expect(result.ok).toBe(false);
    expect(auth.uploadPrivateModelObject).not.toHaveBeenCalled();
  });

  it("rejects malformed GLB bytes with a validity message", async () => {
    const result = await uploadModelPackageAction(
      formDataWithFile("scan.glb", new Uint8Array([1, 2, 3, 4])),
    );

    expect(result.ok).toBe(false);
    expect(result.message).toContain("valid self-contained");
    expect(auth.uploadPrivateModelObject).not.toHaveBeenCalled();
  });

  it("uploads a valid GLB end to end", async () => {
    const bytes = buildGlb();
    const expectedChecksum = createHash("sha256").update(bytes).digest("hex");

    const result = await uploadModelPackageAction(formDataWithFile("scan.glb", bytes));

    expect(result).toEqual({
      message: "3D model uploaded.",
      ok: true,
      packageId: "88888888-8888-4888-8888-888888888888",
    });
    expect(auth.uploadPrivateModelObject).toHaveBeenCalledWith({
      bytes,
      contentType: "model/gltf-binary",
      objectKey,
    });
    expect(database.createUploadModelPackage).toHaveBeenCalledWith(expect.anything(), {
      applicationSessionId: "99999999-9999-4999-8999-999999999999",
      consultationId,
      providerIdentityId: "22222222-2222-4222-8222-222222222222",
      uploadByteSize: bytes.length,
      uploadChecksum: expectedChecksum,
      uploadObjectKey: objectKey,
      uploadVertexCount: 120,
    });
    expect(cache.revalidatePath).toHaveBeenCalledWith(
      `/clinic/patients/${patientId}/consultations/${consultationId}`,
    );
    expect(auth.removePrivateModelObject).not.toHaveBeenCalled();
  });

  it("uploads a self-contained textual glTF end to end", async () => {
    const text = JSON.stringify({
      asset: { version: "2.0" },
      accessors: [{ bufferView: 0, componentType: 5126, count: 64, type: "VEC3" }],
      bufferViews: [{ buffer: 0, byteLength: 768 }],
      buffers: [{ uri: "data:application/octet-stream;base64,AAAA", byteLength: 768 }],
      meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
    });
    // Build the bytes without TextEncoder: in the jsdom test realm
    // TextEncoder produces a cross-realm Uint8Array that breaks deep equality.
    const bytes = Uint8Array.from(Array.from(text).map((ch) => ch.charCodeAt(0)));
    const formData = new FormData();
    formData.set("file", new File([bytes], "scan.gltf", { type: "model/gltf+json" }));
    formData.set("consultationId", consultationId);

    const result = await uploadModelPackageAction(formData);

    expect(result.ok).toBe(true);
    expect(auth.uploadPrivateModelObject).toHaveBeenCalledWith({
      bytes,
      contentType: "model/gltf+json",
      objectKey,
    });
    expect(database.createUploadModelPackage).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ uploadVertexCount: 64 }),
    );
  });

  it("rejects a textual glTF with external resources", async () => {
    const text = JSON.stringify({
      asset: { version: "2.0" },
      accessors: [{ bufferView: 0, componentType: 5126, count: 64, type: "VEC3" }],
      buffers: [{ uri: "model.bin", byteLength: 768 }],
      meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
    });
    const formData = new FormData();
    formData.set(
      "file",
      new File([new TextEncoder().encode(text)], "scan.gltf", { type: "model/gltf+json" }),
    );
    formData.set("consultationId", consultationId);

    const result = await uploadModelPackageAction(formData);

    expect(result.ok).toBe(false);
    expect(result.message).toContain("valid self-contained");
    expect(auth.uploadPrivateModelObject).not.toHaveBeenCalled();
  });

  it("cleans up storage when the bytes were already uploaded", async () => {
    database.createUploadModelPackage.mockResolvedValue({
      id: "88888888-8888-4888-8888-888888888888",
      isNew: false,
      modelMode: "surface_mesh",
    });

    const result = await uploadModelPackageAction(formDataWithFile("scan.glb", buildGlb()));

    expect(result.ok).toBe(true);
    expect(result.message).toContain("already uploaded");
    expect(auth.removePrivateModelObject).toHaveBeenCalledWith(objectKey);
  });

  it("cleans up storage when the package record fails", async () => {
    database.createUploadModelPackage.mockRejectedValue(new Error("db down"));

    const result = await uploadModelPackageAction(formDataWithFile("scan.glb", buildGlb()));

    expect(result.ok).toBe(false);
    expect(auth.removePrivateModelObject).toHaveBeenCalledWith(objectKey);
  });
});
