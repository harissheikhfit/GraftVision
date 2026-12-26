import { describe, expect, it, vi } from "vitest";

import {
  listScalpRegionLifecycleEvents,
  transitionScalpRegionLifecycle,
  type TransitionScalpRegionLifecycleInput,
} from "./scalp-region";

const input: TransitionScalpRegionLifecycleInput = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
  regionId: "33333333-3333-4333-8333-333333333333",
  expectedRevision: 1,
  targetState: "archived",
  reasonCode: "marked_in_error",
  idempotencyKey: "44444444-4444-4444-8444-444444444444",
};

function transactionWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("scalp region lifecycle boundary", () => {
  it("passes the archive transition contract to PostgreSQL", async () => {
    const tx = transactionWith([
      {
        region_id: input.regionId,
        lifecycle_state: "archived",
        revision: 2,
      },
    ]);

    await expect(transitionScalpRegionLifecycle(tx, input)).resolves.toEqual({
      regionId: input.regionId,
      lifecycleState: "archived",
      revision: 2,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("transition_scalp_region_lifecycle"),
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.regionId,
        1,
        "archived",
        "marked_in_error",
        input.idempotencyKey,
      ],
    );
  });

  it("rejects an archive reason for a restore", async () => {
    const tx = transactionWith([]);
    await expect(
      transitionScalpRegionLifecycle(tx, {
        ...input,
        targetState: "active",
        reasonCode: "marked_in_error",
      }),
    ).rejects.toThrow("reasonCode is invalid.");
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a restore reason for an archive", async () => {
    const tx = transactionWith([]);
    await expect(
      transitionScalpRegionLifecycle(tx, {
        ...input,
        targetState: "archived",
        reasonCode: "archived_in_error",
      }),
    ).rejects.toThrow("reasonCode is invalid.");
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects negative expected revisions", async () => {
    const tx = transactionWith([]);
    await expect(
      transitionScalpRegionLifecycle(tx, { ...input, expectedRevision: -1 }),
    ).rejects.toThrow("expectedRevision is invalid.");
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects malformed identities before any query", async () => {
    const tx = transactionWith([]);
    await expect(
      transitionScalpRegionLifecycle(tx, { ...input, regionId: "nope" }),
    ).rejects.toThrow("regionId is invalid.");
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("passes the lifecycle timeline contract to PostgreSQL and maps rows", async () => {
    const tx = transactionWith([
      {
        history_id: "55555555-5555-4555-8555-555555555555",
        previous_state: "active",
        new_state: "archived",
        previous_revision: 1,
        new_revision: 2,
        reason_code: "marked_in_error",
        actor_reference: "Clinic user 22222222",
        occurred_at: new Date("2026-10-14T10:00:00.000Z"),
        audit_reference_id: "66666666-6666-4666-8666-666666666666",
      },
    ]);

    await expect(
      listScalpRegionLifecycleEvents(tx, {
        applicationSessionId: input.applicationSessionId,
        providerIdentityId: input.providerIdentityId,
        regionId: input.regionId,
      }),
    ).resolves.toEqual([
      {
        historyId: "55555555-5555-4555-8555-555555555555",
        previousState: "active",
        newState: "archived",
        previousRevision: 1,
        newRevision: 2,
        reasonCode: "marked_in_error",
        actorReference: "Clinic user 22222222",
        occurredAt: "2026-10-14T10:00:00.000Z",
        auditReferenceId: "66666666-6666-4666-8666-666666666666",
      },
    ]);
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("list_scalp_region_lifecycle_events"),
      [input.applicationSessionId, input.providerIdentityId, input.regionId],
    );
  });
});
