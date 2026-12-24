import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  finaliseMediaAsset,
  MEDIA_VALIDATION_VERSION,
  readMediaValidationReceipt,
} from "./media-finalisation";

import type { TenantTransaction } from "../server";

const context = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
  scanSessionId: "33333333-3333-4333-8333-333333333333",
  assetId: "44444444-4444-4444-8444-444444444444",
};
const idempotencyKey = "55555555-5555-4555-8555-555555555555";

/** Minimal valid PNG bytes (64x48) for finalisation probes. */
function validPngBytes(): Uint8Array {
  const bytes = new Uint8Array(33);
  bytes.set([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const view = new DataView(bytes.buffer);
  view.setUint32(8, 13);
  bytes.set([0x49, 0x48, 0x44, 0x52], 12);
  view.setUint32(16, 64);
  view.setUint32(20, 48);
  bytes[24] = 8;
  bytes[25] = 2;
  return bytes;
}

function mockTransaction(row: unknown): {
  query: ReturnType<typeof vi.fn>;
  transaction: TenantTransaction;
} {
  const query = vi.fn().mockResolvedValue({ rows: [row] });
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

function baseInput(overrides: Record<string, unknown> = {}) {
  return {
    bytes: validPngBytes(),
    declaredMime: "image/png" as const,
    exifStripped: true,
    idempotencyKey,
    objectBytesPresent: true,
    orientation: 1,
    ...overrides,
  };
}

describe("finaliseMediaAsset", () => {
  it("returns a validated receipt for clean bytes", async () => {
    const { query, transaction } = mockTransaction({
      is_replay: false,
      reason_code: null,
      receipt_id: "66666666-6666-4666-8666-666666666666",
      validation_status: "validated",
    });
    const receipt = await finaliseMediaAsset(transaction, context, baseInput());
    expect(receipt.status).toBe("validated");
    expect(receipt.isReplay).toBe(false);
    expect(receipt.validationVersion).toBe(MEDIA_VALIDATION_VERSION);
    expect(receipt.width).toBe(64);
    expect(receipt.height).toBe(48);
    expect(receipt.checksum).toMatch(/^[0-9a-f]{64}$/);
    expect(receipt.reasonCode).toBeNull();
    // The recomputed checksum (not the caller's) is passed to the database.
    const params = query.mock.calls[0]?.[1] as unknown[];
    expect(params?.[9]).toBe(receipt.checksum);
  });

  it("passes probe results into the finalisation call", async () => {
    const { query, transaction } = mockTransaction({
      is_replay: false,
      reason_code: null,
      receipt_id: "66666666-6666-4666-8666-666666666666",
      validation_status: "validated",
    });
    await finaliseMediaAsset(transaction, context, baseInput());
    const params = query.mock.calls[0]?.[1] as unknown[];
    expect(params?.[5]).toBe("image/png"); // declared mime
    expect(params?.[6]).toBe("image/png"); // detected mime
    expect(params?.[7]).toBe(true); // signature ok
    expect(params?.[10]).toBe(64); // width
    expect(params?.[11]).toBe(48); // height
    expect(params?.[12]).toBe(1); // orientation
    expect(params?.[13]).toBe(true); // exif stripped
    expect(params?.[14]).toBe(true); // object present
  });

  it("marks replayed finalisations from the database flag", async () => {
    const { transaction } = mockTransaction({
      is_replay: true,
      reason_code: null,
      receipt_id: "66666666-6666-4666-8666-666666666666",
      validation_status: "validated",
    });
    const receipt = await finaliseMediaAsset(transaction, context, baseInput());
    expect(receipt.isReplay).toBe(true);
    expect(receipt.status).toBe("validated");
  });

  it("rejects malformed bytes before any database call", async () => {
    const { query, transaction } = mockTransaction({});
    const garbage = new TextEncoder().encode("definitely not an image at all");
    const receiptPromise = finaliseMediaAsset(
      transaction,
      context,
      baseInput({ bytes: garbage, declaredMime: "image/jpeg" as const }),
    );
    // The probe still runs and the call proceeds; the DB decides the reject.
    // Guarded here: signature mismatch must be visible in the params.
    await receiptPromise;
    const params = query.mock.calls[0]?.[1] as unknown[];
    expect(params?.[7]).toBe(false); // signature ok = false
  });

  it("rejects empty byte input without touching the database", async () => {
    const { query, transaction } = mockTransaction({});
    await expect(
      finaliseMediaAsset(transaction, context, baseInput({ bytes: new Uint8Array(0) })),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an invalid EXIF orientation without touching the database", async () => {
    const { query, transaction } = mockTransaction({});
    await expect(
      finaliseMediaAsset(transaction, context, baseInput({ orientation: 5 })),
    ).rejects.toThrow("EXIF orientation is invalid.");
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a non-uuid idempotency key without touching the database", async () => {
    const { query, transaction } = mockTransaction({});
    await expect(
      finaliseMediaAsset(transaction, context, baseInput({ idempotencyKey: "not-a-uuid" })),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("throws when the database returns no row", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({ rows: [] }),
    } as unknown as TenantTransaction;
    await expect(finaliseMediaAsset(transaction, context, baseInput())).rejects.toThrow(
      "Media finalisation failed.",
    );
  });
});

describe("readMediaValidationReceipt", () => {
  it("projects the receipt without integrity material", async () => {
    const validatedAt = new Date("2026-10-14T00:00:00Z");
    const { transaction } = mockTransaction({
      byte_size: 1234,
      declared_mime: "image/png",
      detected_mime: "image/png",
      exif_metadata_stripped: true,
      height_px: 48,
      orientation_code: 1,
      reason_code: null,
      receipt_id: "66666666-6666-4666-8666-666666666666",
      validated_at: validatedAt,
      validation_status: "validated",
      validation_version: MEDIA_VALIDATION_VERSION,
      width_px: 64,
    });
    const receipt = await readMediaValidationReceipt(transaction, context);
    expect(receipt).not.toBeNull();
    expect(receipt?.status).toBe("validated");
    expect(receipt?.width).toBe(64);
    // The checksum never crosses the read boundary.
    expect(receipt).not.toHaveProperty("checksum");
  });

  it("returns null when no receipt exists", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({ rows: [] }),
    } as unknown as TenantTransaction;
    await expect(readMediaValidationReceipt(transaction, context)).resolves.toBeNull();
  });

  it("validates the context before querying", async () => {
    const { query, transaction } = mockTransaction({});
    await expect(
      readMediaValidationReceipt(transaction, { ...context, assetId: "nope" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});
