import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  correctProcedureCount,
  getProcedureCountTotals,
  recordProcedureCount,
} from "./procedure-counts";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};
const procedureRecordId = "33333333-3333-4333-8333-333333333333";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("recordProcedureCount", () => {
  it("records an extracted-by-type event", async () => {
    const tx = txWith([
      {
        count_event_id: "44444444-4444-4444-8444-444444444444",
        procedure_revision: 2,
        is_new: true,
      },
    ]);
    const result = await recordProcedureCount(tx, {
      ...session,
      procedureRecordId,
      eventKind: "extracted",
      extractionType: "fue",
      quantity: 250,
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({
      countEventId: "44444444-4444-4444-8444-444444444444",
      procedureRevision: 2,
      isNew: true,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("record_procedure_count"),
      expect.arrayContaining(["extracted", "fue", 250]),
    );
  });

  it("requires the extraction type for extracted counts", async () => {
    const tx = txWith([]);
    await expect(
      recordProcedureCount(tx, {
        ...session,
        procedureRecordId,
        eventKind: "extracted",
        quantity: 100,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("requires the zone for implanted counts", async () => {
    const tx = txWith([]);
    await expect(
      recordProcedureCount(tx, {
        ...session,
        procedureRecordId,
        eventKind: "implanted",
        quantity: 100,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a non-positive quantity before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordProcedureCount(tx, {
        ...session,
        procedureRecordId,
        eventKind: "discarded",
        quantity: 0,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(
      recordProcedureCount(tx, {
        ...session,
        procedureRecordId,
        eventKind: "discarded",
        quantity: 12,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toThrow("record_procedure_count failed.");
  });
});

describe("correctProcedureCount", () => {
  it("creates a correction event with a mandatory reason", async () => {
    const tx = txWith([
      {
        count_event_id: "55555555-5555-4555-8555-555555555555",
        procedure_revision: 2,
        is_new: true,
      },
    ]);
    const result = await correctProcedureCount(tx, {
      ...session,
      countEventId: "44444444-4444-4444-8444-444444444444",
      correctedQuantity: 240,
      reason: "Tray recount by surgeon",
      idempotencyKey: "77777777-7777-4777-8777-777777777777",
    });
    expect(result.isNew).toBe(true);
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("correct_procedure_count"),
      expect.arrayContaining([240, "Tray recount by surgeon"]),
    );
  });

  it("rejects a correction without a reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      correctProcedureCount(tx, {
        ...session,
        countEventId: "44444444-4444-4444-8444-444444444444",
        correctedQuantity: 240,
        reason: "   ",
        idempotencyKey: "77777777-7777-4777-8777-777777777777",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("getProcedureCountTotals", () => {
  it("keeps each count concept distinct in the live totals", async () => {
    const tx = txWith([
      {
        extracted_fue: 800,
        extracted_fut: 200,
        extracted_total: 1000,
        discarded_total: 40,
        implanted_by_zone: { frontal: 600, crown: 360 },
        implanted_total: 960,
        live_event_count: 5,
        superseded_event_count: 1,
      },
    ]);
    const totals = await getProcedureCountTotals(tx, { ...session, procedureRecordId });
    // usable = 1000 - 40 = 960; difference = 960 - 960 = 0
    expect(totals.extractedFue + totals.extractedFut).toBe(totals.extractedTotal);
    expect(totals.extractedTotal - totals.discardedTotal).toBe(totals.implantedTotal);
    expect(totals.implantedByZone).toEqual({ frontal: 600, crown: 360 });
    expect(totals.supersededEventCount).toBe(1);
  });

  it("defaults the zone map when the database returns null", async () => {
    const tx = txWith([
      {
        extracted_fue: 0,
        extracted_fut: 0,
        extracted_total: 0,
        discarded_total: 0,
        implanted_by_zone: null,
        implanted_total: 0,
        live_event_count: 0,
        superseded_event_count: 0,
      },
    ]);
    const totals = await getProcedureCountTotals(tx, { ...session, procedureRecordId });
    expect(totals.implantedByZone).toEqual({});
  });
});
