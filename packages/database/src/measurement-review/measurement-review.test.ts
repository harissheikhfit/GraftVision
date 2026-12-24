import { describe, expect, it, vi } from "vitest";

import {
  getMeasurementReviewList,
  invalidateMeasurementCandidates,
  submitMeasurementForReview,
  type TenantTransaction,
} from "../index";
import { DatabaseBoundaryError } from "../server";

import type { QueryResult } from "pg";

const applicationSessionId = "e4000000-0000-4000-8000-000000000001";
const providerIdentityId = "e5000000-0000-4000-8000-000000000001";
const consultationId = "e6000000-0000-4000-8000-000000000001";
const measurementId = "e9000000-0000-4000-8000-000000000001";
const versionId = "e9000000-0000-4000-8000-000000000002";
const sourceVersionId = "e9000000-0000-4000-8000-000000000003";
const idempotencyKey = "e8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

describe("measurement-review domain server boundary", () => {
  it("submits a measurement for review through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      measurement_id: measurementId,
      measurement_version_id: versionId,
      revision: 2,
      is_new: true,
    });

    await expect(
      submitMeasurementForReview(transaction, {
        applicationSessionId,
        providerIdentityId,
        measurementId,
        expectedRevision: 1,
        idempotencyKey,
      }),
    ).resolves.toEqual({
      measurementId,
      measurementVersionId: versionId,
      revision: 2,
      isNew: true,
    });
    expect(query).toHaveBeenCalledTimes(1);
    expect(String(query.mock.calls[0]?.[0])).toContain("submit_measurement_for_review");
  });

  it("rejects an invalid expected revision before touching the database", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      submitMeasurementForReview(transaction, {
        applicationSessionId,
        providerIdentityId,
        measurementId,
        expectedRevision: 0,
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("invalidates candidates through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      invalidated_count: 1,
      is_new: true,
    });

    await expect(
      invalidateMeasurementCandidates(transaction, {
        applicationSessionId,
        providerIdentityId,
        consultationId,
        sourceKind: "region_version",
        sourceVersionId,
        reason: "source region superseded",
        idempotencyKey,
      }),
    ).resolves.toEqual({ invalidatedCount: 1, isNew: true });
    expect(String(query.mock.calls[0]?.[0])).toContain("invalidate_measurement_candidates");
  });

  it("rejects a blank invalidation reason before touching the database", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      invalidateMeasurementCandidates(transaction, {
        applicationSessionId,
        providerIdentityId,
        consultationId,
        sourceKind: "region_version",
        sourceVersionId,
        reason: "   ",
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an unknown source kind before touching the database", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      invalidateMeasurementCandidates(transaction, {
        applicationSessionId,
        providerIdentityId,
        consultationId,
        sourceKind: "calibration_record" as never,
        sourceVersionId,
        reason: "reason",
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("returns the review list with source labels", async () => {
    const row = {
      measurement_id: measurementId,
      version_number: 2,
      kind: "surface_area",
      value_numeric: "42.5",
      value_min: null,
      value_max: null,
      unit_code: "relative_unit",
      unit_label: "Relative unit (uncalibrated comparison only)",
      method_code: "manual_entry",
      method_version: null,
      source_kind: "manual",
      source_label: "Manual entry",
      calibration_state: "not_applicable",
      measurement_status: "final_candidate",
      stale_reason: null,
      is_current: true,
      created_at: "2026-09-29T12:00:00.000Z",
      revision: 2,
    };
    const { query, transaction } = transactionReturning(row);

    const list = await getMeasurementReviewList(transaction, {
      applicationSessionId,
      providerIdentityId,
      consultationId,
    });
    expect(list).toHaveLength(1);
    expect(list[0]).toMatchObject({
      measurementId,
      sourceLabel: "Manual entry",
      measurementStatus: "final_candidate",
      staleReason: null,
      isCurrent: true,
    });
    expect(String(query.mock.calls[0]?.[0])).toContain("get_measurement_review_list");
  });

  it("rejects a malformed consultation id before touching the database", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      getMeasurementReviewList(transaction, {
        applicationSessionId,
        providerIdentityId,
        consultationId: "not-a-uuid",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});
