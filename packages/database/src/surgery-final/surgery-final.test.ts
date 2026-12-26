import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  createSurgeryFinalAssessment,
  getSurgeryFinalAssessment,
  recordSurgeryFinalAllocation,
  recordSurgeryFinalCapture,
  recordSurgeryFinalHairline,
  recordSurgeryFinalMeasurement,
  recordSurgeryFinalRegion,
  recordSurgeryPlanDeviation,
  submitSurgeryFinalAssessment,
} from "./surgery-final";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const assessment = {
  ...session,
  assessmentId: "33333333-3333-4333-8333-333333333333",
};

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("createSurgeryFinalAssessment", () => {
  it("creates a draft assessment with shaved attestation and calibration", async () => {
    const tx = txWith([
      {
        assessment_id: "44444444-4444-4444-8444-444444444444",
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await createSurgeryFinalAssessment(tx, {
      ...session,
      episodeId: "55555555-5555-4555-8555-555555555555",
      shavedAt: "2026-10-05T08:00:00Z",
      calibration: { reference_type: "ruler_card", pixels_per_mm: 10 },
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({
      assessmentId: "44444444-4444-4444-8444-444444444444",
      revision: 1,
      isNew: true,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("create_surgery_final_assessment"),
      expect.arrayContaining(["2026-10-05T08:00:00Z"]),
    );
  });

  it("rejects an invalid shaved timestamp before the database call", async () => {
    const tx = txWith([]);
    await expect(
      createSurgeryFinalAssessment(tx, {
        ...session,
        episodeId: "55555555-5555-4555-8555-555555555555",
        shavedAt: "not-a-date",
        calibration: { reference_type: "ruler_card" },
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("recordSurgeryFinalRegion", () => {
  it("records a region and reports the new revision", async () => {
    const tx = txWith([{ revision: 2, is_new: true }]);
    const result = await recordSurgeryFinalRegion(tx, {
      ...assessment,
      regionCode: "frontal",
      geometry: { points: [[10, 20]] },
      areaMm2: 4200.5,
      expectedRevision: 1,
      idempotencyKey: "77777777-7777-4777-8777-777777777777",
    });
    expect(result).toEqual({ revision: 2, isNew: true });
  });

  it("rejects a negative area before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordSurgeryFinalRegion(tx, {
        ...assessment,
        regionCode: "frontal",
        geometry: { points: [] },
        areaMm2: -1,
        expectedRevision: 1,
        idempotencyKey: "77777777-7777-4777-8777-777777777777",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a stale revision before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordSurgeryFinalRegion(tx, {
        ...assessment,
        regionCode: "frontal",
        geometry: { points: [] },
        areaMm2: 4200.5,
        expectedRevision: 0,
        idempotencyKey: "77777777-7777-4777-8777-777777777777",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("recordSurgeryFinalCapture", () => {
  it("records a capture source against the assessment", async () => {
    const tx = txWith([{ revision: 3, is_new: true }]);
    const result = await recordSurgeryFinalCapture(tx, {
      ...assessment,
      captureAssetId: "88888888-8888-4888-8888-888888888888",
      captureAngle: "front",
      expectedRevision: 2,
      idempotencyKey: "99999999-9999-4999-8999-999999999999",
    });
    expect(result).toEqual({ revision: 3, isNew: true });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("record_surgery_final_capture"),
      expect.arrayContaining(["front"]),
    );
  });
});

describe("recordSurgeryFinalMeasurement", () => {
  it("rejects a blank unit before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordSurgeryFinalMeasurement(tx, {
        ...assessment,
        measurementType: "scalp_laxity_mm",
        valueNumeric: 8.5,
        unit: "  ",
        expectedRevision: 3,
        idempotencyKey: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("recordSurgeryFinalHairline", () => {
  it("accepts a null midline height", async () => {
    const tx = txWith([{ revision: 5, is_new: true }]);
    const result = await recordSurgeryFinalHairline(tx, {
      ...assessment,
      design: { midline: [100, 200] },
      midlineHeightMm: null,
      expectedRevision: 4,
      idempotencyKey: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
    });
    expect(result).toEqual({ revision: 5, isNew: true });
  });
});

describe("recordSurgeryFinalAllocation", () => {
  it("rejects a negative graft count before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordSurgeryFinalAllocation(tx, {
        ...assessment,
        regionCode: "frontal",
        graftsFinal: -5,
        expectedRevision: 5,
        idempotencyKey: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("recordSurgeryPlanDeviation", () => {
  it("records an explicit deviation with a mandatory reason", async () => {
    const tx = txWith([
      {
        deviation_id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
        revision: 8,
        is_new: true,
      },
    ]);
    const result = await recordSurgeryPlanDeviation(tx, {
      ...assessment,
      domain: "regions",
      fieldPath: "frontal.area_mm2",
      preliminaryValue: { area_mm2: 4000 },
      finalValue: { area_mm2: 4200.5 },
      reason: "Shaved scalp measured 5% larger than the preliminary estimate.",
      expectedRevision: 7,
      idempotencyKey: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
    });
    expect(result).toEqual({
      deviationId: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
      revision: 8,
      isNew: true,
    });
  });

  it("rejects an empty reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordSurgeryPlanDeviation(tx, {
        ...assessment,
        domain: "regions",
        fieldPath: "frontal.area_mm2",
        reason: "   ",
        expectedRevision: 7,
        idempotencyKey: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects an unknown deviation domain before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordSurgeryPlanDeviation(tx, {
        ...assessment,
        domain: "billing" as never,
        fieldPath: "x",
        reason: "A reason.",
        expectedRevision: 7,
        idempotencyKey: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("submitSurgeryFinalAssessment", () => {
  it("submits the assessment with a mandatory reason", async () => {
    const tx = txWith([{ revision: 12, is_new: true }]);
    const result = await submitSurgeryFinalAssessment(tx, {
      ...assessment,
      expectedRevision: 11,
      reason: "Surgery-day final values confirmed against synthetic demo data.",
      idempotencyKey: "ffffffff-ffff-4fff-8fff-ffffffffffff",
    });
    expect(result).toEqual({ revision: 12, isNew: true });
  });

  it("rejects an empty submit reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      submitSurgeryFinalAssessment(tx, {
        ...assessment,
        expectedRevision: 11,
        reason: "",
        idempotencyKey: "ffffffff-ffff-4fff-8fff-ffffffffffff",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("getSurgeryFinalAssessment", () => {
  it("maps the assessment view", async () => {
    const tx = txWith([
      {
        assessment_id: "33333333-3333-4333-8333-333333333333",
        episode_id: "55555555-5555-4555-8555-555555555555",
        assessment_state: "submitted",
        shaved_at: "2026-10-05T08:00:00Z",
        calibration: { reference_type: "ruler_card" },
        capture_count: "2",
        region_count: "1",
        measurement_count: "1",
        hairline_present: true,
        allocation_count: "1",
        deviation_count: "4",
        revision: 12,
        created_at: "2026-10-05T09:00:00Z",
      },
    ]);
    const view = await getSurgeryFinalAssessment(tx, assessment);
    expect(view).toEqual({
      assessmentId: "33333333-3333-4333-8333-333333333333",
      episodeId: "55555555-5555-4555-8555-555555555555",
      assessmentState: "submitted",
      shavedAt: "2026-10-05T08:00:00Z",
      calibration: { reference_type: "ruler_card" },
      captureCount: 2,
      regionCount: 1,
      measurementCount: 1,
      hairlinePresent: true,
      allocationCount: 1,
      deviationCount: 4,
      revision: 12,
      createdAt: "2026-10-05T09:00:00Z",
    });
  });
});
