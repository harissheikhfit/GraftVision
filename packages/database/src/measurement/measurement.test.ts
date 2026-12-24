import { describe, expect, it, vi } from "vitest";

import { saveMeasurement, type TenantTransaction } from "../index";
import { DatabaseBoundaryError } from "../server";

import type { QueryResult } from "pg";

const applicationSessionId = "d4000000-0000-4000-8000-000000000001";
const providerIdentityId = "d4000000-0000-4000-8000-000000000002";
const consultationId = "d4000000-0000-4000-8000-000000000003";
const measurementId = "d9000000-0000-4000-8000-000000000001";
const measurementVersionId = "d9000000-0000-4000-8000-000000000002";
const scalpRegionId = "d9000000-0000-4000-8000-000000000003";
const sourceRegionVersionId = "d9000000-0000-4000-8000-000000000004";
const idempotencyKey = "d8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

function transactionFailing(): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.reject(new Error("synthetic database failure")));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const baseInput = {
  applicationSessionId,
  providerIdentityId,
  consultationId,
  kind: "surface_area",
  valueNumeric: 42.5,
  unitCode: "relative_unit",
  methodCode: "manual_entry",
  sourceKind: "manual" as const,
  calibrationState: "not_applicable" as const,
  measurementStatus: "preliminary" as const,
  expectedRevision: 0,
  idempotencyKey,
};

describe("measurement domain server boundary", () => {
  it("saves a manual measurement with a relative unit", async () => {
    const { query, transaction } = transactionReturning({
      measurement_id: measurementId,
      measurement_version_id: measurementVersionId,
      revision: 1,
      is_new: true,
    });

    await expect(saveMeasurement(transaction, baseInput)).resolves.toEqual({
      measurementId,
      measurementVersionId,
      revision: 1,
      isNew: true,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("save_measurement"),
      expect.arrayContaining([
        applicationSessionId,
        providerIdentityId,
        consultationId,
        null,
        null,
        "surface_area",
        42.5,
        null,
        null,
        "relative_unit",
        "manual_entry",
        null,
        "manual",
        null,
        null,
        null,
        "not_applicable",
        null,
        null,
        "preliminary",
        null,
        0,
        idempotencyKey,
      ]),
    );
  });

  it("rejects invalid save inputs before the database call", async () => {
    const { query, transaction } = transactionReturning({
      measurement_id: measurementId,
      measurement_version_id: measurementVersionId,
      revision: 1,
      is_new: true,
    });

    await expect(
      saveMeasurement(transaction, { ...baseInput, applicationSessionId: "not-a-uuid" }),
    ).rejects.toThrow("applicationSessionId is invalid.");
    await expect(saveMeasurement(transaction, { ...baseInput, kind: "" })).rejects.toThrow(
      "kind, unitCode, and methodCode are required.",
    );
    await expect(saveMeasurement(transaction, { ...baseInput, valueNumeric: -1 })).rejects.toThrow(
      "valueNumeric is invalid.",
    );
    await expect(
      saveMeasurement(transaction, { ...baseInput, valueNumeric: Number.NaN }),
    ).rejects.toThrow("valueNumeric is invalid.");
    await expect(
      saveMeasurement(transaction, { ...baseInput, expectedRevision: -1 }),
    ).rejects.toThrow("expectedRevision is invalid.");
    await expect(saveMeasurement(transaction, { ...baseInput, sourceRevision: 0 })).rejects.toThrow(
      "sourceRevision is invalid.",
    );
    await expect(
      saveMeasurement(transaction, { ...baseInput, idempotencyKey: "not-a-uuid" }),
    ).rejects.toThrow("idempotencyKey is invalid.");
    expect(query).not.toHaveBeenCalled();
  });

  it("requires an unavailable reason when no value is recorded", async () => {
    const { query, transaction } = transactionReturning({
      measurement_id: measurementId,
      measurement_version_id: measurementVersionId,
      revision: 1,
      is_new: true,
    });

    await expect(
      saveMeasurement(transaction, { ...baseInput, valueNumeric: null }),
    ).rejects.toThrow("unavailableReason is required when no value is recorded.");

    await expect(
      saveMeasurement(transaction, {
        ...baseInput,
        valueNumeric: null,
        unavailableReason: "Calibration target not visible in this capture set.",
      }),
    ).resolves.toEqual({
      measurementId,
      measurementVersionId,
      revision: 1,
      isNew: true,
    });
    expect(query).toHaveBeenCalledTimes(1);
  });

  it("requires a source version for calculated measurements before the database call", async () => {
    const { query, transaction } = transactionReturning({
      measurement_id: measurementId,
      measurement_version_id: measurementVersionId,
      revision: 1,
      is_new: true,
    });

    await expect(
      saveMeasurement(transaction, { ...baseInput, sourceKind: "calculated" }),
    ).rejects.toThrow("A calculated measurement requires a source version.");

    await expect(
      saveMeasurement(transaction, {
        ...baseInput,
        sourceKind: "calculated",
        sourceRegionVersionId,
        valueNumeric: 12.25,
        unitCode: "cm2",
        calibrationState: "verified",
      }),
    ).resolves.toBeDefined();
    expect(query).toHaveBeenCalledTimes(1);
  });

  it("saves a measurement linked opaquely to a region and a source version", async () => {
    const { query, transaction } = transactionReturning({
      measurement_id: measurementId,
      measurement_version_id: measurementVersionId,
      revision: 2,
      is_new: false,
    });

    await expect(
      saveMeasurement(transaction, {
        ...baseInput,
        measurementId,
        scalpRegionId,
        sourceKind: "calculated",
        sourceRegionVersionId,
        expectedRevision: 1,
      }),
    ).resolves.toEqual({
      measurementId,
      measurementVersionId,
      revision: 2,
      isNew: false,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("save_measurement"),
      expect.arrayContaining([
        measurementId,
        scalpRegionId,
        "calculated",
        sourceRegionVersionId,
        1,
      ]),
    );
  });

  it("maps database failures to explicit safe errors", async () => {
    const failing = transactionFailing();
    await expect(saveMeasurement(failing.transaction, baseInput)).rejects.toThrow(
      "Failed to save measurement.",
    );
  });

  it("rejects missing or malformed save results", async () => {
    const { transaction: empty } = transactionReturning(undefined);
    await expect(saveMeasurement(empty, baseInput)).rejects.toBeInstanceOf(DatabaseBoundaryError);

    const { transaction: malformed } = transactionReturning({
      measurement_id: measurementId,
    });
    await expect(saveMeasurement(malformed, baseInput)).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
  });
});
