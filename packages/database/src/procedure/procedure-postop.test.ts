import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import { finalisePostop, recordProcedureDeviation, savePostopDraft } from "./procedure-postop";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};
const procedureRecordId = "33333333-3333-4333-8333-333333333333";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("recordProcedureDeviation", () => {
  it("records a deviation for the clinical team", async () => {
    const tx = txWith([{ deviation_id: "44444444-4444-4444-8444-444444444444" }]);
    const result = await recordProcedureDeviation(tx, {
      ...session,
      procedureRecordId,
      deviationType: "extra_break",
      description: "Surgeon took an unscheduled 10-minute break at 13:20",
    });
    expect(result).toEqual({ deviationId: "44444444-4444-4444-8444-444444444444" });
  });

  it("rejects an empty deviation description before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordProcedureDeviation(tx, {
        ...session,
        procedureRecordId,
        deviationType: "extra_break",
        description: "   ",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(
      recordProcedureDeviation(tx, {
        ...session,
        procedureRecordId,
        deviationType: "extra_break",
        description: "Some deviation",
      }),
    ).rejects.toThrow("record_procedure_deviation failed.");
  });
});

describe("savePostopDraft", () => {
  it("saves a versioned draft pinning the instructions version", async () => {
    const tx = txWith([
      { postop_record_id: "55555555-5555-4555-8555-555555555555", draft_version: 2 },
    ]);
    const result = await savePostopDraft(tx, {
      ...session,
      procedureRecordId,
      instructionsKey: "postop-standard-v2",
      instructionsVersion: 2,
      draftPayload: { washing: "day 3" },
      mediaAssetIds: ["66666666-6666-4666-8666-666666666666"],
    });
    expect(result).toEqual({
      postopRecordId: "55555555-5555-4555-8555-555555555555",
      draftVersion: 2,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("save_procedure_postop_draft"),
      expect.arrayContaining(["postop-standard-v2", 2]),
    );
  });

  it("rejects an invalid instructions version before the database call", async () => {
    const tx = txWith([]);
    await expect(
      savePostopDraft(tx, {
        ...session,
        procedureRecordId,
        instructionsKey: "postop-standard-v2",
        instructionsVersion: 0,
        draftPayload: {},
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a malformed media asset id before the database call", async () => {
    const tx = txWith([]);
    await expect(
      savePostopDraft(tx, {
        ...session,
        procedureRecordId,
        instructionsKey: "postop-standard-v2",
        instructionsVersion: 2,
        draftPayload: {},
        mediaAssetIds: ["not-a-uuid"],
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("finalisePostop", () => {
  it("finalises the post-op record (doctor-only, one-way)", async () => {
    const tx = txWith([
      {
        postop_record_id: "55555555-5555-4555-8555-555555555555",
        finalized_at: "2026-10-14T10:00:00Z",
      },
    ]);
    const result = await finalisePostop(tx, {
      ...session,
      procedureRecordId,
      idempotencyKey: "77777777-7777-4777-8777-777777777777",
    });
    expect(result).toEqual({
      postopRecordId: "55555555-5555-4555-8555-555555555555",
      finalizedAt: "2026-10-14T10:00:00Z",
    });
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(
      finalisePostop(tx, {
        ...session,
        procedureRecordId,
        idempotencyKey: "77777777-7777-4777-8777-777777777777",
      }),
    ).rejects.toThrow("finalise_procedure_postop failed.");
  });
});
