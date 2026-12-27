import { createHash } from "node:crypto";

import { beforeEach, describe, expect, it, vi } from "vitest";

const auth = vi.hoisted(() => ({
  createRequestAuthClient: vi.fn(),
  getActiveApplicationSession: vi.fn(),
  getCurrentUser: vi.fn(),
  removePrivateModelScreenshotObject: vi.fn(),
  requireVerifiedAuthSession: vi.fn(),
  uploadPrivateModelScreenshotObject: vi.fn(),
}));
const database = vi.hoisted(() => ({
  buildPatientAssetKey: vi.fn(),
  createDatabasePool: vi.fn(),
  decideModelScreenshotCandidate: vi.fn(),
  readConsultation: vi.fn(),
  requestModelScreenshotCandidate: vi.fn(),
}));
const cache = vi.hoisted(() => ({
  revalidatePath: vi.fn(),
}));

vi.mock("@graftvision/auth/server", () => auth);
vi.mock("@graftvision/database", () => database);
vi.mock("next/cache", () => cache);

import {
  decideModelScreenshotAction,
  requestModelScreenshotAction,
} from "./model-screenshot-actions";

const consultationId = "33333333-3333-4333-8333-333333333333";
const modelPackageId = "44444444-4444-4444-8444-444444444444";
const candidateId = "55555555-5555-4555-8555-555555555555";
const patientId = "66666666-6666-4666-8666-666666666666";
const objectKey =
  "clinics/11111111-1111-4111-8111-111111111111/patients/66666666-6666-4666-8666-666666666666/models/33333333-3333-4333-8333-333333333333/model-screenshot/77777777-7777-4777-8777-777777777777/v0001/report-patient-safe.png";

/** Minimal PNG: magic bytes plus a payload. */
function buildPng(): Uint8Array<ArrayBuffer> {
  const bytes = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4]);
  return bytes;
}

function requestFormData(name: string, bytes: Uint8Array<ArrayBuffer>): FormData {
  const formData = new FormData();
  formData.set("file", new File([bytes], name, { type: "image/png" }));
  formData.set("consultationId", consultationId);
  formData.set("modelPackageId", modelPackageId);
  formData.set("viewPreset", "front");
  formData.set("patientSafe", "true");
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
  auth.uploadPrivateModelScreenshotObject.mockResolvedValue(undefined);
  auth.removePrivateModelScreenshotObject.mockResolvedValue(undefined);
  database.createDatabasePool.mockReturnValue({ end: vi.fn().mockResolvedValue(undefined) });
  database.readConsultation.mockResolvedValue({ id: consultationId, patientId });
  database.buildPatientAssetKey.mockReturnValue(objectKey);
  database.requestModelScreenshotCandidate.mockResolvedValue({ id: candidateId });
  database.decideModelScreenshotCandidate.mockResolvedValue(undefined);
});

describe("requestModelScreenshotAction", () => {
  it("rejects a missing file without touching storage", async () => {
    const formData = new FormData();
    formData.set("consultationId", consultationId);

    const result = await requestModelScreenshotAction(formData);

    expect(result.ok).toBe(false);
    expect(auth.uploadPrivateModelScreenshotObject).not.toHaveBeenCalled();
    expect(database.requestModelScreenshotCandidate).not.toHaveBeenCalled();
  });

  it("rejects an unknown view preset", async () => {
    const formData = requestFormData("shot.png", buildPng());
    formData.set("viewPreset", "xray");

    const result = await requestModelScreenshotAction(formData);

    expect(result.ok).toBe(false);
    expect(auth.uploadPrivateModelScreenshotObject).not.toHaveBeenCalled();
  });

  it("rejects non-PNG bytes", async () => {
    const result = await requestModelScreenshotAction(
      requestFormData("shot.png", new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8])),
    );

    expect(result.ok).toBe(false);
    expect(result.message).toContain("PNG");
    expect(auth.uploadPrivateModelScreenshotObject).not.toHaveBeenCalled();
  });

  it("records a patient-safe candidate end to end", async () => {
    const bytes = buildPng();
    const expectedChecksum = createHash("sha256").update(bytes).digest("hex");

    const result = await requestModelScreenshotAction(requestFormData("shot.png", bytes));

    expect(result).toEqual({
      candidateId,
      message: "Screenshot saved for doctor review.",
      ok: true,
    });
    expect(auth.uploadPrivateModelScreenshotObject).toHaveBeenCalledWith({
      bytes,
      contentType: "image/png",
      objectKey,
    });
    expect(database.buildPatientAssetKey).toHaveBeenCalledWith(
      expect.objectContaining({
        extension: "png",
        objectClass: "model-screenshot",
        variant: "report-patient-safe",
      }),
    );
    expect(database.requestModelScreenshotCandidate).toHaveBeenCalledWith(expect.anything(), {
      applicationSessionId: "99999999-9999-4999-8999-999999999999",
      consultationId,
      modelPackageId,
      patientSafe: true,
      providerIdentityId: "22222222-2222-4222-8222-222222222222",
      screenshotByteSize: bytes.length,
      screenshotChecksum: expectedChecksum,
      screenshotObjectKey: objectKey,
      viewPreset: "front",
    });
    expect(auth.removePrivateModelScreenshotObject).not.toHaveBeenCalled();
  });

  it("uses the internal variant for non-patient-safe candidates", async () => {
    const formData = requestFormData("shot.png", buildPng());
    formData.set("patientSafe", "false");

    const result = await requestModelScreenshotAction(formData);

    expect(result.ok).toBe(true);
    expect(database.buildPatientAssetKey).toHaveBeenCalledWith(
      expect.objectContaining({ variant: "report-internal" }),
    );
  });

  it("cleans up storage when the candidate record fails", async () => {
    database.requestModelScreenshotCandidate.mockRejectedValue(new Error("db down"));

    const result = await requestModelScreenshotAction(requestFormData("shot.png", buildPng()));

    expect(result.ok).toBe(false);
    expect(auth.removePrivateModelScreenshotObject).toHaveBeenCalledWith(objectKey);
  });
});

describe("decideModelScreenshotAction", () => {
  it("rejects an invalid decision without touching the database", async () => {
    const formData = new FormData();
    formData.set("candidateId", candidateId);
    formData.set("decision", "maybe");

    const result = await decideModelScreenshotAction(formData);

    expect(result.ok).toBe(false);
    expect(database.decideModelScreenshotCandidate).not.toHaveBeenCalled();
  });

  it("approves a candidate with an audit note", async () => {
    const formData = new FormData();
    formData.set("candidateId", candidateId);
    formData.set("decision", "approved");
    formData.set("decisionNote", "Clear front view, safe to share.");

    const result = await decideModelScreenshotAction(formData);

    expect(result).toEqual({ message: "Screenshot approved.", ok: true });
    expect(database.decideModelScreenshotCandidate).toHaveBeenCalledWith(expect.anything(), {
      applicationSessionId: "99999999-9999-4999-8999-999999999999",
      candidateId,
      decision: "approved",
      decisionNote: "Clear front view, safe to share.",
      providerIdentityId: "22222222-2222-4222-8222-222222222222",
    });
  });

  it("rejects a candidate without a note", async () => {
    const formData = new FormData();
    formData.set("candidateId", candidateId);
    formData.set("decision", "rejected");

    const result = await decideModelScreenshotAction(formData);

    expect(result).toEqual({ message: "Screenshot rejected.", ok: true });
    expect(database.decideModelScreenshotCandidate).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ decision: "rejected" }),
    );
    const input = database.decideModelScreenshotCandidate.mock.calls[0]?.[1] as unknown as
      Record<string, unknown> | undefined;
    expect(input).not.toHaveProperty("decisionNote");
  });
});
