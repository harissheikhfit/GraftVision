import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import { getProcedureSnapshot, submitProcedureReview } from "./procedure-review";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};
const procedureRecordId = "33333333-3333-4333-8333-333333333333";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("submitProcedureReview", () => {
  it("seals an immutable snapshot on approval", async () => {
    const hash = "a".repeat(64);
    const tx = txWith([
      {
        review_id: "44444444-4444-4444-8444-444444444444",
        review_version: 1,
        decision: "approved",
        snapshot_id: "55555555-5555-4555-8555-555555555555",
        snapshot_hash: hash,
        procedure_revision: 6,
      },
    ]);
    const result = await submitProcedureReview(tx, {
      ...session,
      procedureRecordId,
      decision: "approved",
      comment: "Counts verified against trays",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result.snapshotHash).toBe(hash);
    expect(result.decision).toBe("approved");
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("submit_procedure_review"),
      expect.arrayContaining(["approved"]),
    );
  });

  it("rejects a malformed snapshot hash from the database", async () => {
    const tx = txWith([
      {
        review_id: "44444444-4444-4444-8444-444444444444",
        review_version: 1,
        decision: "approved",
        snapshot_id: "55555555-5555-4555-8555-555555555555",
        snapshot_hash: "not-a-hash",
        procedure_revision: 6,
      },
    ]);
    await expect(
      submitProcedureReview(tx, {
        ...session,
        procedureRecordId,
        decision: "approved",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("requires a comment for changes_requested", async () => {
    const tx = txWith([]);
    await expect(
      submitProcedureReview(tx, {
        ...session,
        procedureRecordId,
        decision: "changes_requested",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("records changes_requested with no snapshot", async () => {
    const tx = txWith([
      {
        review_id: "44444444-4444-4444-8444-444444444444",
        review_version: 1,
        decision: "changes_requested",
        snapshot_id: null,
        snapshot_hash: null,
        procedure_revision: 6,
      },
    ]);
    const result = await submitProcedureReview(tx, {
      ...session,
      procedureRecordId,
      decision: "changes_requested",
      comment: "Implanted zone counts need recount",
      idempotencyKey: "77777777-7777-4777-8777-777777777777",
    });
    expect(result.snapshotId).toBeNull();
    expect(result.decision).toBe("changes_requested");
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(
      submitProcedureReview(tx, {
        ...session,
        procedureRecordId,
        decision: "approved",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toThrow("submit_procedure_review failed.");
  });
});

describe("getProcedureSnapshot", () => {
  it("returns the sealed snapshot with a hash-pinned payload", async () => {
    const hash = "b".repeat(64);
    const tx = txWith([
      {
        snapshot_id: "55555555-5555-4555-8555-555555555555",
        review_id: "44444444-4444-4444-8444-444444444444",
        payload: { counts: { extracted_total: 1000 } },
        snapshot_hash: hash,
        reviewed_by: "22222222-2222-4222-8222-222222222222",
        reviewed_at: "2026-10-14T11:00:00Z",
      },
    ]);
    const view = await getProcedureSnapshot(tx, { ...session, procedureRecordId });
    expect(view.snapshotHash).toBe(hash);
    expect(view.payload).toEqual({ counts: { extracted_total: 1000 } });
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(getProcedureSnapshot(tx, { ...session, procedureRecordId })).rejects.toThrow(
      "get_procedure_snapshot failed.",
    );
  });
});
