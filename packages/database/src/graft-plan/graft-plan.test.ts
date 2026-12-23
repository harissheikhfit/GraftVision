import { describe, expect, it, vi } from "vitest";

import {
  GRAFT_PLAN_PRELIMINARY_LABEL,
  invalidateGraftPlan,
  readGraftPlan,
  saveGraftPlan,
  submitGraftPlanForApproval,
  type TenantTransaction,
} from "../index";
import { DatabaseBoundaryError } from "../server";

import type { QueryResult } from "pg";

const applicationSessionId = "e4000000-0000-4000-8000-000000000001";
const providerIdentityId = "e5000000-0000-4000-8000-000000000001";
const clinicId = "e2000000-0000-4000-8000-000000000001";
const consultationId = "e6000000-0000-4000-8000-000000000001";
const planId = "e9000000-0000-4000-8000-000000000001";
const planVersionId = "e9000000-0000-4000-8000-000000000002";
const regionVersionId = "e7000000-0000-4000-8000-000000000001";
const idempotencyKey = "e8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const baseZone = {
  regionVersionId,
  zoneLabel: "Frontal",
  areaCm2: 40,
  densityPerCm2: 45,
  formula: "area_times_density_v1" as const,
  rangeLowGrafts: 1600,
  rangeHighGrafts: 2000,
};

const baseInput = {
  applicationSessionId,
  providerIdentityId,
  consultationId,
  planLabel: "Frontal restoration plan",
  zones: [baseZone],
  donor: { donorNote: "Donor assessed adequate." },
  planState: "draft" as const,
  expectedRevision: 0,
  idempotencyKey,
};

describe("graft plan domain server boundary", () => {
  it("saves a plan version through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      plan_id: planId,
      version_id: planVersionId,
      revision: 1,
      is_new: true,
      total_estimate_grafts: 1800,
      total_range_low_grafts: 1600,
      total_range_high_grafts: 2000,
    });

    await expect(saveGraftPlan(transaction, baseInput)).resolves.toEqual({
      planId,
      planVersionId,
      revision: 1,
      isNew: true,
      totalEstimateGrafts: 1800,
      totalRangeLowGrafts: 1600,
      totalRangeHighGrafts: 2000,
    });
    expect(query).toHaveBeenCalledTimes(1);
    expect(String(query.mock.calls[0]?.[0])).toContain("save_graft_plan");
  });

  it("rejects an empty zone list before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(saveGraftPlan(transaction, { ...baseInput, zones: [] })).rejects.toThrow(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a zone with no density before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    const { densityPerCm2: _omitted, ...zoneWithoutDensity } = baseZone;
    await expect(
      saveGraftPlan(transaction, {
        ...baseInput,
        zones: [zoneWithoutDensity as unknown as typeof baseZone],
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an unknown formula before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      saveGraftPlan(transaction, {
        ...baseInput,
        zones: [{ ...baseZone, formula: "mystery_v9" as unknown as typeof baseZone.formula }],
      }),
    ).rejects.toThrow(/formula/);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an inverted range before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      saveGraftPlan(transaction, {
        ...baseInput,
        zones: [{ ...baseZone, rangeLowGrafts: 2000, rangeHighGrafts: 1600 }],
      }),
    ).rejects.toThrow(/range/);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a doctor adjustment without a reason before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      saveGraftPlan(transaction, {
        ...baseInput,
        zones: [{ ...baseZone, doctorAdjustedGrafts: 1900 }],
      }),
    ).rejects.toThrow(/adjustmentReason/);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an empty donor note before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      saveGraftPlan(transaction, { ...baseInput, donor: { donorNote: "" } }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("reads the current plan with its preliminary label intact", async () => {
    const { transaction } = transactionReturning({
      plan_id: planId,
      plan_label: "Frontal restoration plan",
      revision: 2,
      version_id: planVersionId,
      version_number: 2,
      zones: [
        {
          region_version_id: regionVersionId,
          zone_label: "Frontal",
          area_cm2: 40,
          area_measurement_version_id: null,
          density_per_cm2: 45,
          formula: "area_times_density_v1",
          estimate_grafts: 1800,
          range_low_grafts: 1600,
          range_high_grafts: 2000,
          effective_grafts: 1800,
          doctor_adjusted_grafts: null,
          adjustment_reason: null,
        },
      ],
      donor: { donor_note: "Donor assessed adequate." },
      total_estimate_grafts: 1800,
      total_range_low_grafts: 1600,
      total_range_high_grafts: 2000,
      plan_state: "final_candidate",
      stale_trigger: null,
      source_hairline_design_version_id: null,
      preliminary_label: GRAFT_PLAN_PRELIMINARY_LABEL,
    });

    const plan = await readGraftPlan(transaction, planId);
    expect(plan?.preliminaryLabel).toBe(GRAFT_PLAN_PRELIMINARY_LABEL);
    expect(plan?.planState).toBe("final_candidate");
    expect(plan?.zones[0]?.estimateGrafts).toBe(1800);
    expect(plan?.totalEstimateGrafts).toBe(1800);
  });

  it("refuses a plan whose preliminary label is missing", async () => {
    const { transaction } = transactionReturning({
      plan_id: planId,
      plan_label: "Frontal restoration plan",
      revision: 1,
      version_id: planVersionId,
      version_number: 1,
      zones: [],
      donor: { donor_note: "Donor assessed adequate." },
      total_estimate_grafts: 0,
      total_range_low_grafts: 0,
      total_range_high_grafts: 0,
      plan_state: "draft",
      stale_trigger: null,
      source_hairline_design_version_id: null,
      preliminary_label: "tampered",
    });

    await expect(readGraftPlan(transaction, planId)).rejects.toThrow(/preliminary label/);
  });

  it("invalidates a plan through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      plan_id: planId,
      version_id: planVersionId,
      revision: 3,
      is_new: true,
    });

    await expect(
      invalidateGraftPlan(transaction, {
        applicationSessionId,
        providerIdentityId,
        planId,
        expectedRevision: 2,
        triggeringChange: { note: "Frontal region remapped after rescan." },
        idempotencyKey,
      }),
    ).resolves.toEqual({ planId, planVersionId, revision: 3, isNew: true });
    expect(String(query.mock.calls[0]?.[0])).toContain("invalidate_graft_plan");
  });

  it("rejects an invalidation without a trigger note before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      invalidateGraftPlan(transaction, {
        applicationSessionId,
        providerIdentityId,
        planId,
        expectedRevision: 2,
        triggeringChange: { note: "" },
        idempotencyKey,
      }),
    ).rejects.toThrow(/triggeringChange.note/);
    expect(query).not.toHaveBeenCalled();
  });

  it("submits the plan version as a graft_plan_version approval resource", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: "a1000000-0000-4000-8000-000000000001",
      is_new: true,
      approval_status: "submitted",
    });

    const result = await submitGraftPlanForApproval(transaction, {
      applicationSessionId,
      clinicId,
      planId,
      planVersionId,
      revision: 2,
      idempotencyKey,
    });
    expect(result.status).toBe("submitted");
    const values = query.mock.calls[0]?.[1] as readonly unknown[];
    expect(values).toContain("graft_plan_version");
    expect(values).toContain(planId);
    expect(values).toContain(planVersionId);
  });

  it("wraps database failures in a boundary error", async () => {
    const query = vi.fn(() => Promise.reject(new Error("connection lost")));
    const transaction: TenantTransaction = { query };
    await expect(saveGraftPlan(transaction, baseInput)).rejects.toThrow(
      "Failed to save the graft plan.",
    );
  });
});
