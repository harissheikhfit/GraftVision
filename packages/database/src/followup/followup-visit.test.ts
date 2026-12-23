import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  completeFollowupVisit,
  createFollowupVisit,
  getFollowupVisit,
  recordFollowupObservations,
} from "./followup-visit";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const visitId = "33333333-3333-4333-8333-333333333333";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("createFollowupVisit", () => {
  const base = {
    ...session,
    procedureRecordId: "44444444-4444-4444-8444-444444444444",
    actualAt: "2026-12-14T09:00:00.000Z",
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("creates a draft visit", async () => {
    const tx = txWith([{ followup_visit_id: visitId, revision: 1, is_new: true }]);
    const result = await createFollowupVisit(tx, base);
    expect(result).toEqual({ followupVisitId: visitId, revision: 1, isNew: true });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("create_followup_visit"),
      expect.arrayContaining([base.procedureRecordId, base.actualAt]),
    );
  });

  it("passes an optional schedule link through", async () => {
    const tx = txWith([{ followup_visit_id: visitId, revision: 1, is_new: true }]);
    await createFollowupVisit(tx, {
      ...base,
      followupVisitScheduleId: "55555555-5555-4555-8555-555555555555",
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("create_followup_visit"),
      expect.arrayContaining(["55555555-5555-4555-8555-555555555555"]),
    );
  });

  it("rejects an invalid timestamp before the database call", async () => {
    const tx = txWith([]);
    await expect(
      createFollowupVisit(tx, { ...base, actualAt: "not-a-time" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(createFollowupVisit(tx, base)).rejects.toThrow("create_followup_visit failed.");
  });
});

describe("recordFollowupObservations", () => {
  const base = {
    ...session,
    followupVisitId: visitId,
    expectedRevision: 1,
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("records observations with validated media and conditions", async () => {
    const tx = txWith([{ revision: 2, is_new: false }]);
    const result = await recordFollowupObservations(tx, {
      ...base,
      standardImageAssetIds: ["77777777-7777-4777-8777-777777777777"],
      donorObservations: "Donor area healing well.",
      conditions: { lighting: "indoor", shaved: true },
      patientReport: "No pain since week two.",
    });
    expect(result).toEqual({ revision: 2, isNew: false });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("record_followup_observations"),
      expect.arrayContaining(['{"lighting":"indoor","shaved":true}']),
    );
  });

  it("rejects more than 20 standard images before the database call", async () => {
    const tx = txWith([]);
    const assetIds = Array.from(
      { length: 21 },
      (_, index) => `77777777-7777-4777-8777-7777777777${String(index).padStart(2, "0")}`,
    );
    await expect(
      recordFollowupObservations(tx, { ...base, standardImageAssetIds: assetIds }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a non-object conditions payload before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordFollowupObservations(tx, { ...base, conditions: ["not", "an", "object"] as never }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(recordFollowupObservations(tx, base)).rejects.toThrow(
      "record_followup_observations failed.",
    );
  });
});

describe("completeFollowupVisit", () => {
  const base = {
    ...session,
    followupVisitId: visitId,
    expectedRevision: 2,
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("completes a draft visit", async () => {
    const tx = txWith([{ revision: 3, is_new: false }]);
    const result = await completeFollowupVisit(tx, base);
    expect(result).toEqual({ revision: 3, isNew: false });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("complete_followup_visit"),
      expect.arrayContaining([visitId, 2]),
    );
  });

  it("rejects an invalid revision before the database call", async () => {
    const tx = txWith([]);
    await expect(
      completeFollowupVisit(tx, { ...base, expectedRevision: 0 }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("getFollowupVisit", () => {
  it("returns the mapped visit row", async () => {
    const tx = txWith([
      {
        followup_visit_id: visitId,
        clinic_id: "88888888-8888-4888-8888-888888888888",
        patient_id: "99999999-9999-4999-8999-999999999999",
        consultation_id: "aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa",
        procedure_record_id: "44444444-4444-4444-8444-444444444444",
        followup_visit_schedule_id: null,
        actual_at: "2026-12-14T09:00:00.000Z",
        visit_status: "completed",
        standard_image_asset_ids: ["77777777-7777-4777-8777-777777777777"],
        donor_observations: "Healed.",
        recipient_observations: "Normal shedding.",
        conditions: { lighting: "indoor" },
        patient_report: "Satisfied.",
        revision: 3,
        created_at: "2026-12-14T08:00:00.000Z",
      },
    ]);
    const row = await getFollowupVisit(tx, { ...session, followupVisitId: visitId });
    expect(row.followupVisitId).toBe(visitId);
    expect(row.visitStatus).toBe("completed");
    expect(row.standardImageAssetIds).toHaveLength(1);
    expect(row.revision).toBe(3);
  });

  it("rejects an unknown status from the database", async () => {
    const tx = txWith([{ visit_status: "teleported" }]);
    await expect(getFollowupVisit(tx, { ...session, followupVisitId: visitId })).rejects.toThrow(
      "unknown status",
    );
  });
});
