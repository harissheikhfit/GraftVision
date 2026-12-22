import { describe, expect, it, vi } from "vitest";

import { requestReviewNotification, readReviewQueue, type TenantTransaction } from "../index";
import { DatabaseBoundaryError } from "../server";

import type { QueryResult } from "pg";

const SESSION = "11111111-1111-4111-8111-111111111111";
const PROVIDER = "22222222-2222-4222-8222-222222222222";
const CLINIC = "33333333-3333-4333-8333-333333333333";
const APPROVAL = "44444444-4444-4444-8444-444444444444";
const KEY = "55555555-5555-4555-8555-555555555555";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

function transactionThrowing(error: Error): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.reject(error));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

describe("requestReviewNotification", () => {
  it("returns the notification id and replay flag", async () => {
    const { transaction } = transactionReturning({
      notification_id: APPROVAL,
      already_requested: false,
    });
    const result = await requestReviewNotification(transaction, {
      applicationSessionId: SESSION,
      providerIdentityId: PROVIDER,
      clinicId: CLINIC,
      approvalId: APPROVAL,
      idempotencyKey: KEY,
    });
    expect(result).toEqual({ notificationId: APPROVAL, alreadyRequested: false });
  });

  it("surfaces the replay flag for already-requested approvals", async () => {
    const { transaction } = transactionReturning({
      notification_id: APPROVAL,
      already_requested: true,
    });
    const result = await requestReviewNotification(transaction, {
      applicationSessionId: SESSION,
      providerIdentityId: PROVIDER,
      clinicId: CLINIC,
      approvalId: APPROVAL,
      idempotencyKey: KEY,
    });
    expect(result.alreadyRequested).toBe(true);
  });

  it("rejects a non-UUID idempotency key before touching the database", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      requestReviewNotification(transaction, {
        applicationSessionId: SESSION,
        providerIdentityId: PROVIDER,
        clinicId: CLINIC,
        approvalId: APPROVAL,
        idempotencyKey: "not-a-uuid",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database errors without leaking internals", async () => {
    const { transaction } = transactionThrowing(new Error("42501"));
    await expect(
      requestReviewNotification(transaction, {
        applicationSessionId: SESSION,
        providerIdentityId: PROVIDER,
        clinicId: CLINIC,
        approvalId: APPROVAL,
        idempotencyKey: KEY,
      }),
    ).rejects.toThrow("requestReviewNotification failed");
  });
});

describe("readReviewQueue", () => {
  it("maps snake_case queue rows to camelCase items", async () => {
    const { transaction } = transactionReturning({
      queue: [
        {
          approval_id: APPROVAL,
          resource_type: "hairline_design_version",
          resource_root_id: CLINIC,
          resource_id: SESSION,
          source_revision: 2,
          dependency_revisions: { measurement: 1 },
          patient_id: null,
          requested_by_platform_user_id: PROVIDER,
          created_at: "2026-09-29T10:00:00Z",
          notification_requested: true,
          notification_requested_at: "2026-09-29T10:01:00Z",
        },
      ],
    });
    const queue = await readReviewQueue(transaction, {
      applicationSessionId: SESSION,
      providerIdentityId: PROVIDER,
      clinicId: CLINIC,
    });
    expect(queue).toHaveLength(1);
    expect(queue[0]).toMatchObject({
      approvalId: APPROVAL,
      resourceType: "hairline_design_version",
      sourceRevision: 2,
      dependencyRevisions: { measurement: 1 },
      notificationRequested: true,
    });
  });

  it("returns an empty queue when nothing is pending", async () => {
    const { transaction } = transactionReturning({ queue: [] });
    const queue = await readReviewQueue(transaction, {
      applicationSessionId: SESSION,
      providerIdentityId: PROVIDER,
      clinicId: CLINIC,
    });
    expect(queue).toEqual([]);
  });

  it("rejects an invalid payload shape", async () => {
    const { transaction } = transactionReturning({ queue: "not-an-array" });
    await expect(
      readReviewQueue(transaction, {
        applicationSessionId: SESSION,
        providerIdentityId: PROVIDER,
        clinicId: CLINIC,
      }),
    ).rejects.toThrow("invalid queue");
  });

  it("validates identifiers before querying", async () => {
    const { query, transaction } = transactionReturning({ queue: [] });
    await expect(
      readReviewQueue(transaction, {
        applicationSessionId: "bad",
        providerIdentityId: PROVIDER,
        clinicId: CLINIC,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});
