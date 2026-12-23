import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  assessComparisonSuitability,
  createComparisonSession,
  getComparisonSession,
} from "./comparison-session";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const sessionId = "33333333-3333-4333-8333-333333333333";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("createComparisonSession", () => {
  const base = {
    ...session,
    procedureRecordId: "44444444-4444-4444-8444-444444444444",
    baselineScanCaptureAssetId: "55555555-5555-4555-8555-555555555555",
    followupScanCaptureAssetId: "66666666-6666-4666-8666-666666666666",
    baselineStage: "pre_procedure",
    followupStage: "month_6",
    idempotencyKey: "77777777-7777-4777-8777-777777777777",
  };

  it("creates a comparison session over exact sources", async () => {
    const tx = txWith([{ comparison_session_id: sessionId, revision: 1, is_new: true }]);
    const result = await createComparisonSession(tx, base);
    expect(result).toEqual({ comparisonSessionId: sessionId, revision: 1, isNew: true });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("create_comparison_session"),
      expect.arrayContaining([base.baselineScanCaptureAssetId, base.followupScanCaptureAssetId]),
    );
  });

  it("rejects identical baseline and follow-up sources before the database call", async () => {
    const tx = txWith([]);
    await expect(
      createComparisonSession(tx, {
        ...base,
        followupScanCaptureAssetId: base.baselineScanCaptureAssetId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a non-object conditions payload before the database call", async () => {
    const tx = txWith([]);
    await expect(
      createComparisonSession(tx, { ...base, conditions: ["bad"] as never }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(createComparisonSession(tx, base)).rejects.toThrow(
      "create_comparison_session failed.",
    );
  });
});

describe("assessComparisonSuitability", () => {
  const base = {
    ...session,
    comparisonSessionId: sessionId,
    expectedRevision: 1,
    idempotencyKey: "77777777-7777-4777-8777-777777777777",
  };

  it("assesses suitability with alignment notes", async () => {
    const tx = txWith([{ revision: 2, is_new: false }]);
    const result = await assessComparisonSuitability(tx, {
      ...base,
      alignmentNotes: "Both frames level; lighting matched.",
    });
    expect(result).toEqual({ revision: 2, isNew: false });
  });

  it("rejects overlong alignment notes before the database call", async () => {
    const tx = txWith([]);
    await expect(
      assessComparisonSuitability(tx, { ...base, alignmentNotes: "x".repeat(2001) }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("getComparisonSession", () => {
  it("maps suitability metadata explicitly", async () => {
    const tx = txWith([
      {
        comparison_session_id: sessionId,
        procedure_record_id: "44444444-4444-4444-8444-444444444444",
        baseline_scan_capture_asset_id: "55555555-5555-4555-8555-555555555555",
        baseline_capture_step: "front",
        baseline_capture_revision: 1,
        baseline_captured_at: "2026-01-10T09:00:00.000Z",
        baseline_stage: "pre_procedure",
        followup_scan_capture_asset_id: "66666666-6666-4666-8666-666666666666",
        followup_capture_step: "front",
        followup_capture_revision: 1,
        followup_captured_at: "2026-07-10T09:00:00.000Z",
        followup_stage: "month_6",
        conditions: { lighting: "indoor" },
        alignment_notes: null,
        suitability: {
          verdict: "suitable",
          angle_matched: true,
          angle_group_matched: true,
          baseline_capture_step: "front",
          followup_capture_step: "front",
          days_between: 181,
          reasons: [],
        },
        suitability_assessed_at: "2026-10-14T00:00:00.000Z",
        session_status: "assessed",
        revision: 2,
      },
    ]);
    const row = await getComparisonSession(tx, { ...session, comparisonSessionId: sessionId });
    expect(row.suitability?.verdict).toBe("suitable");
    expect(row.suitability?.angleMatched).toBe(true);
    expect(row.suitability?.daysBetween).toBe(181);
    expect(row.sessionStatus).toBe("assessed");
  });

  it("returns null suitability before assessment", async () => {
    const tx = txWith([
      {
        comparison_session_id: sessionId,
        procedure_record_id: "44444444-4444-4444-8444-444444444444",
        baseline_scan_capture_asset_id: "55555555-5555-4555-8555-555555555555",
        baseline_capture_step: "front",
        baseline_capture_revision: 1,
        baseline_captured_at: "2026-01-10T09:00:00.000Z",
        baseline_stage: "pre_procedure",
        followup_scan_capture_asset_id: "66666666-6666-4666-8666-666666666666",
        followup_capture_step: "front",
        followup_capture_revision: 1,
        followup_captured_at: "2026-07-10T09:00:00.000Z",
        followup_stage: "month_6",
        conditions: null,
        alignment_notes: null,
        suitability: null,
        suitability_assessed_at: null,
        session_status: "pending_assessment",
        revision: 1,
      },
    ]);
    const row = await getComparisonSession(tx, { ...session, comparisonSessionId: sessionId });
    expect(row.suitability).toBeNull();
    expect(row.sessionStatus).toBe("pending_assessment");
  });

  it("rejects an unknown verdict from the database", async () => {
    const tx = txWith([{ session_status: "assessed", suitability: { verdict: "miraculous" } }]);
    await expect(
      getComparisonSession(tx, { ...session, comparisonSessionId: sessionId }),
    ).rejects.toThrow("unknown suitability verdict");
  });
});
