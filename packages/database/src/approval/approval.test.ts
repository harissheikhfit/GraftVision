import { describe, expect, it, vi } from "vitest";

import {
  amendApproval,
  approveApproval,
  rejectApproval,
  submitApproval,
  supersedeApproval,
  type TenantTransaction,
} from "../index";
import { DatabaseBoundaryError } from "../server";

import type { QueryResult } from "pg";

const applicationSessionId = "d4000000-0000-4000-8000-000000000001";
const clinicId = "d2000000-0000-4000-8000-000000000001";
const patientId = "d6000000-0000-4000-8000-000000000001";
const resourceRootId = "d9000000-0000-4000-8000-000000000001";
const resourceId = "d9000000-0000-4000-8000-000000000002";
const approvalId = "d7000000-0000-4000-8000-000000000001";
const supersedingApprovalId = "d7000000-0000-4000-8000-000000000002";
const idempotencyKey = "d8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

function transactionFailing(): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.reject(new Error("synthetic database failure")));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

describe("approval domain server boundary", () => {
  it("submits an approval with pinned source and dependency revisions", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: approvalId,
      approval_status: "submitted",
      is_new: true,
    });

    await expect(
      submitApproval(transaction, {
        applicationSessionId,
        clinicId,
        dependencyRevisions: { region_revision: 5, measurement_revision: 2 },
        idempotencyKey,
        patientId,
        resourceId,
        resourceRootId,
        resourceType: "graft_plan_version",
        sourceRevision: 3,
      }),
    ).resolves.toEqual({ approvalId, isNew: true, status: "submitted" });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("submit_approval"),
      expect.arrayContaining([
        applicationSessionId,
        clinicId,
        patientId,
        "graft_plan_version",
        resourceRootId,
        resourceId,
        3,
        JSON.stringify({ region_revision: 5, measurement_revision: 2 }),
        null,
        idempotencyKey,
      ]),
    );
  });

  it("rejects invalid submit inputs before the database call", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: approvalId,
      approval_status: "submitted",
      is_new: true,
    });

    const base = {
      applicationSessionId,
      clinicId,
      idempotencyKey,
      resourceId,
      resourceRootId,
      resourceType: "graft_plan_version" as const,
      sourceRevision: 3,
    };

    await expect(
      submitApproval(transaction, { ...base, applicationSessionId: "not-a-uuid" }),
    ).rejects.toThrow("applicationSessionId must be a valid UUID.");
    await expect(
      submitApproval(transaction, { ...base, resourceType: "invoice" as never }),
    ).rejects.toThrow("resourceType is invalid.");
    await expect(submitApproval(transaction, { ...base, sourceRevision: 0 })).rejects.toThrow(
      "sourceRevision must be a positive integer revision.",
    );
    await expect(submitApproval(transaction, { ...base, sourceRevision: 1.5 })).rejects.toThrow(
      "sourceRevision must be a positive integer revision.",
    );
    await expect(
      submitApproval(transaction, { ...base, dependencyRevisions: { "bad key!": 1 } }),
    ).rejects.toThrow("dependencyRevisions keys are invalid.");
    await expect(
      submitApproval(transaction, { ...base, dependencyRevisions: { region_revision: 0 } }),
    ).rejects.toThrow(
      'dependencyRevisions["region_revision"] must be a positive integer revision.',
    );
    await expect(
      submitApproval(transaction, { ...base, idempotencyKey: "not-a-uuid" }),
    ).rejects.toThrow("idempotencyKey must be a valid UUID.");

    expect(query).not.toHaveBeenCalled();
  });

  it("approves with the exact expected source revision", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: approvalId,
      approval_status: "approved",
      is_new: true,
    });

    await expect(
      approveApproval(transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        decisionReason: "Synthetic review complete",
        expectedSourceRevision: 3,
        idempotencyKey,
      }),
    ).resolves.toEqual({ approvalId, isNew: true, status: "approved" });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("approve_approval"),
      expect.arrayContaining([
        applicationSessionId,
        clinicId,
        approvalId,
        3,
        "Synthetic review complete",
        idempotencyKey,
      ]),
    );
  });

  it("rejects invalid approve inputs before the database call", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: approvalId,
      approval_status: "approved",
      is_new: true,
    });

    const base = {
      applicationSessionId,
      approvalId,
      clinicId,
      expectedSourceRevision: 3,
      idempotencyKey,
    };

    await expect(
      approveApproval(transaction, { ...base, expectedSourceRevision: 0 }),
    ).rejects.toThrow("expectedSourceRevision must be a positive integer revision.");
    await expect(approveApproval(transaction, { ...base, decisionReason: "   " })).rejects.toThrow(
      "decisionReason must be between 1 and 2000 characters.",
    );
    await expect(
      approveApproval(transaction, { ...base, decisionReason: "x".repeat(2001) }),
    ).rejects.toThrow("decisionReason must be between 1 and 2000 characters.");

    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an approval with a mandatory decision reason", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: approvalId,
      approval_status: "rejected",
      is_new: true,
    });

    await expect(
      rejectApproval(transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        decisionReason: "Synthetic rejection: density unsafe",
        idempotencyKey,
      }),
    ).resolves.toEqual({ approvalId, isNew: true, status: "rejected" });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("reject_approval"),
      expect.arrayContaining([
        applicationSessionId,
        clinicId,
        approvalId,
        "Synthetic rejection: density unsafe",
        idempotencyKey,
      ]),
    );

    await expect(
      rejectApproval(transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        decisionReason: "   ",
        idempotencyKey,
      }),
    ).rejects.toThrow("decisionReason must be between 1 and 2000 characters.");
  });

  it("amends an approval with a mandatory decision reason", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: approvalId,
      approval_status: "amended",
      is_new: true,
    });

    await expect(
      amendApproval(transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        decisionReason: "Synthetic amendment: correct the zone allocation",
        idempotencyKey,
      }),
    ).resolves.toEqual({ approvalId, isNew: true, status: "amended" });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("amend_approval"),
      expect.arrayContaining([
        applicationSessionId,
        clinicId,
        approvalId,
        "Synthetic amendment: correct the zone allocation",
        idempotencyKey,
      ]),
    );

    await expect(
      amendApproval(transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        decisionReason: "x".repeat(2001),
        idempotencyKey,
      }),
    ).rejects.toThrow("decisionReason must be between 1 and 2000 characters.");
  });

  it("supersedes an approval with a validated replacement", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: approvalId,
      approval_status: "superseded",
      is_new: true,
    });

    await expect(
      supersedeApproval(transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        idempotencyKey,
        supersedingApprovalId,
      }),
    ).resolves.toEqual({ approvalId, isNew: true, status: "superseded" });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("supersede_approval"),
      expect.arrayContaining([
        applicationSessionId,
        clinicId,
        approvalId,
        supersedingApprovalId,
        idempotencyKey,
      ]),
    );

    await expect(
      supersedeApproval(transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        idempotencyKey,
        supersedingApprovalId: "not-a-uuid",
      }),
    ).rejects.toThrow("supersedingApprovalId must be a valid UUID.");
  });

  it("maps database failures to explicit safe errors", async () => {
    const failing = transactionFailing();

    await expect(
      submitApproval(failing.transaction, {
        applicationSessionId,
        clinicId,
        idempotencyKey,
        resourceId,
        resourceRootId,
        resourceType: "measurement_version",
        sourceRevision: 1,
      }),
    ).rejects.toThrow("Failed to submit the approval request.");
    await expect(
      approveApproval(failing.transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        expectedSourceRevision: 1,
        idempotencyKey,
      }),
    ).rejects.toThrow("Failed to approve the approval request.");
    await expect(
      rejectApproval(failing.transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        decisionReason: "Synthetic reason",
        idempotencyKey,
      }),
    ).rejects.toThrow("Failed to reject the approval request.");
    await expect(
      amendApproval(failing.transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        decisionReason: "Synthetic reason",
        idempotencyKey,
      }),
    ).rejects.toThrow("Failed to amend the approval request.");
    await expect(
      supersedeApproval(failing.transaction, {
        applicationSessionId,
        approvalId,
        clinicId,
        idempotencyKey,
        supersedingApprovalId,
      }),
    ).rejects.toThrow("Failed to supersede the approval request.");
  });

  it("rejects missing or malformed approval results", async () => {
    const { transaction: empty } = transactionReturning(undefined);
    await expect(
      submitApproval(empty, {
        applicationSessionId,
        clinicId,
        idempotencyKey,
        resourceId,
        resourceRootId,
        resourceType: "hairline_design_version",
        sourceRevision: 1,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);

    const { transaction: badStatus } = transactionReturning({
      approval_id: approvalId,
      approval_status: "unknown",
      is_new: true,
    });
    await expect(
      approveApproval(badStatus, {
        applicationSessionId,
        approvalId,
        clinicId,
        expectedSourceRevision: 1,
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
