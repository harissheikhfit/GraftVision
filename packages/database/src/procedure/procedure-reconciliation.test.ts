import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import { reconcileProcedureCounts, signReconciliationException } from "./procedure-reconciliation";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};
const procedureRecordId = "33333333-3333-4333-8333-333333333333";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("reconcileProcedureCounts", () => {
  it("returns the full equation with a balanced state", async () => {
    const tx = txWith([
      {
        reconciliation_id: "44444444-4444-4444-8444-444444444444",
        version: 3,
        planned_total: 1200,
        extracted_total: 1000,
        discarded_total: 40,
        usable_total: 960,
        implanted_total: 960,
        difference: 0,
        reconcile_state: "balanced",
      },
    ]);
    const result = await reconcileProcedureCounts(tx, { ...session, procedureRecordId });
    expect(result.usableTotal).toBe(result.extractedTotal - result.discardedTotal);
    expect(result.difference).toBe(result.usableTotal - result.implantedTotal);
    expect(result.reconcileState).toBe("balanced");
  });

  it("rejects a malformed procedure id before the database call", async () => {
    const tx = txWith([]);
    await expect(
      reconcileProcedureCounts(tx, { ...session, procedureRecordId: "not-a-uuid" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(reconcileProcedureCounts(tx, { ...session, procedureRecordId })).rejects.toThrow(
      "reconcile_procedure_counts failed.",
    );
  });
});

describe("signReconciliationException", () => {
  it("signs the exception with a doctor reason", async () => {
    const tx = txWith([
      {
        reconciliation_id: "55555555-5555-4555-8555-555555555555",
        version: 4,
        reconcile_state: "exception",
      },
    ]);
    const result = await signReconciliationException(tx, {
      ...session,
      procedureRecordId,
      reason: "12 grafts lost to transection, verified by surgeon",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({
      reconciliationId: "55555555-5555-4555-8555-555555555555",
      version: 4,
      reconcileState: "exception",
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("sign_reconciliation_exception"),
      expect.arrayContaining(["12 grafts lost to transection, verified by surgeon"]),
    );
  });

  it("rejects an unsigned exception reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      signReconciliationException(tx, {
        ...session,
        procedureRecordId,
        reason: "",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(
      signReconciliationException(tx, {
        ...session,
        procedureRecordId,
        reason: "Surgeon-verified reason",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toThrow("sign_reconciliation_exception failed.");
  });
});
