import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  buildMediaDerivativeKey,
  MEDIA_CLINICAL_CATEGORIES,
  readMediaCaptureCompletion,
  readMediaDerivatives,
  registerMediaDerivative,
  REQUIRED_CAPTURE_VIEWS,
  thumbnailDimensionsFor,
} from "./media-derivatives";

import type { TenantTransaction } from "../server";

const context = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
  scanSessionId: "33333333-3333-4333-8333-333333333333",
  assetId: "44444444-4444-4444-8444-444444444444",
};
const derivativeId = "55555555-5555-4555-8555-555555555555";
const idempotencyKey = "66666666-6666-4666-8666-666666666666";

describe("thumbnailDimensionsFor", () => {
  it("scales the long edge to the variant target", () => {
    expect(thumbnailDimensionsFor(4000, 3000, "small")).toEqual({ height: 240, width: 320 });
    expect(thumbnailDimensionsFor(3000, 4000, "medium")).toEqual({ height: 640, width: 480 });
  });
  it("never upscales small sources", () => {
    expect(thumbnailDimensionsFor(200, 100, "large")).toEqual({ height: 100, width: 200 });
  });
  it("keeps square images square", () => {
    expect(thumbnailDimensionsFor(2000, 2000, "small")).toEqual({ height: 320, width: 320 });
  });
  it("rejects invalid source dimensions", () => {
    expect(() => thumbnailDimensionsFor(0, 100, "small")).toThrow(DatabaseBoundaryError);
    expect(() => thumbnailDimensionsFor(100.5, 100, "small")).toThrow(DatabaseBoundaryError);
  });
});

describe("buildMediaDerivativeKey", () => {
  const keyInput = {
    assetId: context.assetId,
    captureStep: "front",
    clinicId: "77777777-7777-4777-8777-777777777777",
    consultationId: "88888888-8888-4888-8888-888888888888",
    patientId: "99999999-9999-4999-8999-999999999999",
    variant: "medium" as const,
  };
  it("builds the opaque private derivative key", () => {
    expect(buildMediaDerivativeKey(keyInput)).toBe(
      "clinics/77777777-7777-4777-8777-777777777777/patients/99999999-9999-4999-8999-999999999999/consultations/88888888-8888-4888-8888-888888888888/clinical-image-derivative/front/44444444-4444-4444-8444-444444444444/v0001/thumbnail-medium.jpeg",
    );
  });
  it("rejects unknown capture steps", () => {
    expect(() => buildMediaDerivativeKey({ ...keyInput, captureStep: "selfie" })).toThrow(
      DatabaseBoundaryError,
    );
  });
  it("rejects non-uuid segments", () => {
    expect(() => buildMediaDerivativeKey({ ...keyInput, clinicId: "nope" })).toThrow(
      DatabaseBoundaryError,
    );
  });
});

describe("MEDIA_CLINICAL_CATEGORIES", () => {
  it("covers every required protocol view", () => {
    expect(REQUIRED_CAPTURE_VIEWS).toHaveLength(7);
    for (const view of REQUIRED_CAPTURE_VIEWS) {
      expect(MEDIA_CLINICAL_CATEGORIES[view].label).toBeTruthy();
      expect(MEDIA_CLINICAL_CATEGORIES[view].description).toBeTruthy();
    }
  });
});

describe("registerMediaDerivative", () => {
  function mockTransaction(row: unknown): {
    query: ReturnType<typeof vi.fn>;
    transaction: TenantTransaction;
  } {
    const query = vi.fn().mockResolvedValue({ rows: [row] });
    const transaction: TenantTransaction = { query };
    return { query, transaction };
  }
  const input = {
    checksum: "a".repeat(64),
    derivativeId,
    height: 240,
    idempotencyKey,
    objectKey: buildMediaDerivativeKey({
      assetId: context.assetId,
      captureStep: "front",
      clinicId: "77777777-7777-4777-8777-777777777777",
      consultationId: "88888888-8888-4888-8888-888888888888",
      patientId: "99999999-9999-4999-8999-999999999999",
      variant: "small",
    }),
    variant: "small" as const,
    width: 320,
  };
  it("registers a derivative and reports isNew", async () => {
    const { transaction } = mockTransaction({ derivative_id: derivativeId, is_new: true });
    const result = await registerMediaDerivative(transaction, context, input);
    expect(result).toEqual({ derivativeId, isNew: true });
  });
  it("reports replays without re-registering", async () => {
    const { transaction } = mockTransaction({ derivative_id: derivativeId, is_new: false });
    const result = await registerMediaDerivative(transaction, context, input);
    expect(result.isNew).toBe(false);
  });
  it("rejects a malformed checksum before any database call", async () => {
    const { query, transaction } = mockTransaction({});
    await expect(
      registerMediaDerivative(transaction, context, { ...input, checksum: "xyz" }),
    ).rejects.toThrow("Derivative checksum is invalid.");
    expect(query).not.toHaveBeenCalled();
  });
  it("throws when the database returns no row", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({ rows: [] }),
    } as unknown as TenantTransaction;
    await expect(registerMediaDerivative(transaction, context, input)).rejects.toThrow(
      "Media derivative registration failed.",
    );
  });
});

describe("readMediaDerivatives", () => {
  it("projects derivatives with a server-only object key", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({
        rows: [
          {
            derivative_id: derivativeId,
            height_px: 240,
            object_key: "clinics/x/thumbnail-small.jpeg",
            trusted: true,
            variant: "small",
            width_px: 320,
          },
        ],
      }),
    } as unknown as TenantTransaction;
    const rows = await readMediaDerivatives(transaction, context);
    expect(rows).toEqual([
      {
        derivativeId,
        height: 240,
        objectKey: "clinics/x/thumbnail-small.jpeg",
        trusted: true,
        variant: "small",
        width: 320,
      },
    ]);
  });
});

describe("readMediaCaptureCompletion", () => {
  it("maps the database completion rows", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({
        rows: [
          {
            asset_id: context.assetId,
            capture_step: "front",
            complete: true,
            reason_code: null,
            validation_status: "validated",
          },
          {
            asset_id: null,
            capture_step: "crown",
            complete: false,
            reason_code: null,
            validation_status: null,
          },
        ],
      }),
    } as unknown as TenantTransaction;
    const rows = await readMediaCaptureCompletion(transaction, context);
    expect(rows).toEqual([
      {
        assetId: context.assetId,
        captureStep: "front",
        complete: true,
        reasonCode: null,
        validationStatus: "validated",
      },
      {
        assetId: null,
        captureStep: "crown",
        complete: false,
        reasonCode: null,
        validationStatus: null,
      },
    ]);
  });
});
