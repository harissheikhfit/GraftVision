import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  cancelDeletionRequest,
  claimDeletionExecution,
  completeDeletionExecution,
  decideDeletionRequest,
  DELETION_POLICY_RULE_KEY,
  executeDeletionItem,
  failDeletionExecution,
  placeDeletionHold,
  recordDeletionReconciliation,
  rehearseDeletionExecution,
  releaseDeletionHold,
  requestDeletion,
  retryDeletionExecution,
  scheduleDeletionRequest,
  type RequestDeletionInput,
} from "./deletion-governance";

import type { QueryResult } from "pg";

const authority = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const requestInput: RequestDeletionInput = {
  ...authority,
  scopeManifest: {
    scopeItems: [
      { domain: "patient", resourceId: "33333333-3333-4333-8333-333333333333" },
      { domain: "scalp_region", resourceId: "44444444-4444-4444-8444-444444444444" },
    ],
  },
  reason: "Patient erasure request, archived record.",
  idempotencyKey: "55555555-5555-4555-8555-555555555555",
};

function txOf(query: ReturnType<typeof vi.fn>): TenantTransaction {
  const tx: TenantTransaction = {
    query: query as unknown as TenantTransaction["query"],
  };
  return tx;
}

function rowsTx(rows: unknown[]): { query: ReturnType<typeof vi.fn>; tx: TenantTransaction } {
  const query = vi.fn(() => Promise.resolve({ rows }) as Promise<QueryResult>);
  return { query, tx: txOf(query) };
}

describe("deletion governance boundary constants", () => {
  it("pins the versioned deletion policy rule key", () => {
    expect(DELETION_POLICY_RULE_KEY).toBe("deletion-policy-v1");
  });
});

describe("requestDeletion", () => {
  it("passes the request contract to PostgreSQL", async () => {
    const { query, tx } = rowsTx([
      {
        request_id: "66666666-6666-4666-8666-666666666666",
        is_new: true,
        status: "requested",
      },
    ]);
    await expect(requestDeletion(tx, requestInput)).resolves.toEqual({
      requestId: "66666666-6666-4666-8666-666666666666",
      isNew: true,
      status: "requested",
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("request_deletion"), [
      authority.applicationSessionId,
      authority.providerIdentityId,
      expect.stringContaining("scope_items"),
      requestInput.reason,
      requestInput.idempotencyKey,
    ]);
  });

  it("serialises the scope manifest to the database shape", async () => {
    const { query, tx } = rowsTx([
      { request_id: "66666666-6666-4666-8666-666666666666", is_new: true, status: "requested" },
    ]);
    await requestDeletion(tx, requestInput);
    const params = query.mock.calls[0]?.[1] as unknown;
    const manifestJson: unknown = Array.isArray(params) ? (params as unknown[])[2] : undefined;
    if (typeof manifestJson !== "string") throw new Error("expected manifest JSON");
    const manifest = JSON.parse(manifestJson) as {
      scope_items: { domain: string; resource_id: string }[];
    };
    expect(manifest.scope_items).toEqual([
      { domain: "patient", resource_id: "33333333-3333-4333-8333-333333333333" },
      { domain: "scalp_region", resource_id: "44444444-4444-4444-8444-444444444444" },
    ]);
  });

  it("rejects an empty scope before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      requestDeletion(tx, { ...requestInput, scopeManifest: { scopeItems: [] } }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a malformed resource id in the scope before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      requestDeletion(tx, {
        ...requestInput,
        scopeManifest: { scopeItems: [{ domain: "patient", resourceId: "bad" }] },
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("DELETION_SCOPE_NOT_ARCHIVED")));
    await expect(requestDeletion(txOf(query), requestInput)).rejects.toThrow(
      "Failed to request the deletion.",
    );
  });
});

describe("deletion hold lifecycle", () => {
  const requestId = "66666666-6666-4666-8666-666666666666";

  it("place maps the on_hold state", async () => {
    const { query, tx } = rowsTx([{ request_id: requestId, is_new: false, status: "on_hold" }]);
    await expect(
      placeDeletionHold(tx, { ...authority, requestId, holdReason: "Counsel review pending." }),
    ).resolves.toEqual({ requestId, isNew: false, status: "on_hold" });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("place_deletion_hold"), [
      authority.applicationSessionId,
      authority.providerIdentityId,
      requestId,
      "Counsel review pending.",
    ]);
  });

  it("release restores the previous status", async () => {
    const { query, tx } = rowsTx([{ request_id: requestId, is_new: false, status: "approved" }]);
    await expect(releaseDeletionHold(tx, { ...authority, requestId })).resolves.toEqual({
      requestId,
      isNew: false,
      status: "approved",
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("release_deletion_hold"), [
      authority.applicationSessionId,
      authority.providerIdentityId,
      requestId,
    ]);
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("DELETION_HOLD_NOT_ALLOWED")));
    await expect(
      placeDeletionHold(txOf(query), { ...authority, requestId, holdReason: "x" }),
    ).rejects.toThrow("Failed to place the deletion hold.");
  });
});

describe("decideDeletionRequest", () => {
  const decideInput = {
    ...authority,
    requestId: "66666666-6666-4666-8666-666666666666",
    decision: "approve" as const,
    decisionReason: "Retention window elapsed per policy v1.",
  };

  it("passes the approval contract to PostgreSQL", async () => {
    const { query, tx } = rowsTx([
      { request_id: decideInput.requestId, is_new: false, status: "approved" },
    ]);
    await expect(decideDeletionRequest(tx, decideInput)).resolves.toEqual({
      requestId: decideInput.requestId,
      isNew: false,
      status: "approved",
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("decide_deletion_request"),
      expect.any(Array),
    );
  });

  it("rejects an unknown decision before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      decideDeletionRequest(tx, { ...decideInput, decision: "maybe" as never }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps the undecided-policy refusal safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("DELETION_POLICY_UNDECIDED")));
    await expect(decideDeletionRequest(txOf(query), decideInput)).rejects.toThrow(
      "Failed to decide the deletion request.",
    );
  });
});

describe("scheduleDeletionRequest", () => {
  it("passes the schedule contract and maps the result", async () => {
    const { query, tx } = rowsTx([
      {
        request_id: "66666666-6666-4666-8666-666666666666",
        status: "scheduled",
        scheduled_for: new Date("2026-11-01T00:00:00.000Z"),
      },
    ]);
    await expect(
      scheduleDeletionRequest(tx, {
        ...authority,
        requestId: "66666666-6666-4666-8666-666666666666",
        scheduledFor: "2026-11-01T00:00:00.000Z",
      }),
    ).resolves.toEqual({
      requestId: "66666666-6666-4666-8666-666666666666",
      status: "scheduled",
      scheduledFor: "2026-11-01T00:00:00.000Z",
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("schedule_deletion_request"),
      expect.any(Array),
    );
  });

  it("rejects a non-timestamp scheduledFor before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      scheduleDeletionRequest(tx, {
        ...authority,
        requestId: "66666666-6666-4666-8666-666666666666",
        scheduledFor: "soon",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("cancel follows its contract", async () => {
    const { query, tx } = rowsTx([
      { request_id: "66666666-6666-4666-8666-666666666666", is_new: false, status: "cancelled" },
    ]);
    await expect(
      cancelDeletionRequest(tx, {
        ...authority,
        requestId: "66666666-6666-4666-8666-666666666666",
        reason: "Patient withdrew the erasure request.",
      }),
    ).resolves.toEqual({
      requestId: "66666666-6666-4666-8666-666666666666",
      isNew: false,
      status: "cancelled",
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("cancel_deletion_request"),
      expect.any(Array),
    );
  });
});

describe("deletion execution lifecycle", () => {
  const worker = { workerIdentity: "deletion-worker-1" };
  const executionId = "77777777-7777-4777-8777-777777777777";

  it("claim returns null when nothing is due", async () => {
    const { tx } = rowsTx([]);
    await expect(claimDeletionExecution(tx, worker)).resolves.toBeNull();
  });

  it("claim maps a due execution with its item count", async () => {
    const { query, tx } = rowsTx([
      {
        execution_id: executionId,
        clinic_id: "88888888-8888-4888-8888-888888888888",
        request_id: "66666666-6666-4666-8666-666666666666",
        item_count: 7,
      },
    ]);
    await expect(claimDeletionExecution(tx, worker)).resolves.toEqual({
      executionId,
      clinicId: "88888888-8888-4888-8888-888888888888",
      requestId: "66666666-6666-4666-8666-666666666666",
      itemCount: 7,
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("claim_deletion_execution"), [
      "deletion-worker-1",
    ]);
  });

  it("rehearsal maps verdicts", async () => {
    const { query, tx } = rowsTx([
      {
        scope_index: 0,
        domain: "patient",
        resource_id: "33333333-3333-4333-8333-333333333333",
        verdict: "ok",
        notes: "same-clinic archived resource",
      },
    ]);
    await expect(rehearseDeletionExecution(tx, { ...authority, executionId })).resolves.toEqual([
      {
        scopeIndex: 0,
        domain: "patient",
        resourceId: "33333333-3333-4333-8333-333333333333",
        verdict: "ok",
        notes: "same-clinic archived resource",
      },
    ]);
    expect(query).toHaveBeenCalledWith(expect.stringContaining("rehearse_deletion_execution"), [
      authority.applicationSessionId,
      authority.providerIdentityId,
      executionId,
    ]);
  });

  it("item execution passes the worker attestation", async () => {
    const { query, tx } = rowsTx([]);
    await executeDeletionItem(tx, {
      ...worker,
      executionId,
      scopeIndex: 0,
      cleanupCategory: "tombstone",
      cleanupAttestation: { cleanup_channel: "storage-plane-v1", cleanup_reference: "op-123" },
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("execute_deletion_item"), [
      "deletion-worker-1",
      executionId,
      0,
      "tombstone",
      JSON.stringify({ cleanup_channel: "storage-plane-v1", cleanup_reference: "op-123" }),
    ]);
  });

  it("item execution rejects an unknown category before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      executeDeletionItem(tx, {
        ...worker,
        executionId,
        scopeIndex: 0,
        cleanupCategory: "backups" as never,
        cleanupAttestation: { cleanup_channel: "x", cleanup_reference: "y" },
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("fail, retry and complete follow their contracts", async () => {
    const failTx = rowsTx([]);
    await failDeletionExecution(failTx.tx, {
      ...worker,
      executionId,
      failureCode: "CLEANUP_CHANNEL_FAILED",
    });
    expect(failTx.query).toHaveBeenCalledWith(expect.stringContaining("fail_deletion_execution"), [
      "deletion-worker-1",
      executionId,
      "CLEANUP_CHANNEL_FAILED",
      null,
    ]);

    const retryTx = rowsTx([]);
    await retryDeletionExecution(retryTx.tx, { ...worker, executionId });
    expect(retryTx.query).toHaveBeenCalledWith(
      expect.stringContaining("retry_deletion_execution"),
      ["deletion-worker-1", executionId],
    );

    const completeTx = rowsTx([]);
    await completeDeletionExecution(completeTx.tx, { ...worker, executionId });
    expect(completeTx.query).toHaveBeenCalledWith(
      expect.stringContaining("complete_deletion_execution"),
      ["deletion-worker-1", executionId],
    );
  });

  it("wraps the undecided-policy refusal safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("DELETION_POLICY_UNDECIDED")));
    await expect(
      executeDeletionItem(txOf(query), {
        ...worker,
        executionId,
        scopeIndex: 0,
        cleanupCategory: "tombstone",
        cleanupAttestation: { cleanup_channel: "x", cleanup_reference: "y" },
      }),
    ).rejects.toThrow("Failed to execute the deletion item.");
  });
});

describe("recordDeletionReconciliation", () => {
  it("passes the reconciliation contract and maps the id", async () => {
    const { query, tx } = rowsTx([{ reconciliation_id: "99999999-9999-4999-8999-999999999999" }]);
    await expect(
      recordDeletionReconciliation(tx, {
        ...authority,
        executionId: "77777777-7777-4777-8777-777777777777",
        subjectReference: {
          domain: "patient",
          resource_id: "33333333-3333-4333-8333-333333333333",
        },
        finding: "backup_residual",
        outcome: "pending_decision",
        detail: "Awaiting counsel on backup window.",
      }),
    ).resolves.toEqual({ reconciliationId: "99999999-9999-4999-8999-999999999999" });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("record_deletion_reconciliation"),
      expect.any(Array),
    );
  });

  it("rejects an unknown finding before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      recordDeletionReconciliation(tx, {
        ...authority,
        executionId: "77777777-7777-4777-8777-777777777777",
        subjectReference: { domain: "patient" },
        finding: "unknown" as never,
        outcome: "resolved",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("boom")));
    await expect(
      recordDeletionReconciliation(txOf(query), {
        ...authority,
        executionId: "77777777-7777-4777-8777-777777777777",
        subjectReference: { domain: "patient" },
        finding: "tombstoned",
        outcome: "resolved",
      }),
    ).rejects.toThrow("Failed to record the deletion reconciliation.");
  });
});
