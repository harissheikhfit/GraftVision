import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  deleteDraftMediaAsset,
  describeNextAction,
  reconcileMediaUpload,
  recordMediaUploadAttempt,
  retryDelayMs,
  retryWithBoundedBackoff,
  withMediaUploadAttempt,
} from "./media-recovery";

import type { TenantTransaction } from "../server";

const context = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
  scanSessionId: "33333333-3333-4333-8333-333333333333",
};
const assetId = "44444444-4444-4444-8444-444444444444";
const idempotencyKey = "55555555-5555-4555-8555-555555555555";

describe("retryDelayMs", () => {
  const policy = { baseDelayMs: 1000, jitterRatio: 0, maxAttempts: 5, maxDelayMs: 8000 };
  it("grows exponentially and caps at maxDelayMs", () => {
    expect(retryDelayMs(1, policy)).toBe(1000);
    expect(retryDelayMs(2, policy)).toBe(2000);
    expect(retryDelayMs(3, policy)).toBe(4000);
    expect(retryDelayMs(4, policy)).toBe(8000);
    expect(retryDelayMs(10, policy)).toBe(8000);
  });
  it("applies jitter within the configured ratio", () => {
    const jittered = { ...policy, jitterRatio: 0.5 };
    expect(retryDelayMs(2, jittered, () => 0)).toBe(1000); // -50%
    expect(retryDelayMs(2, jittered, () => 1)).toBe(3000); // +50%
    expect(retryDelayMs(2, jittered, () => 0.5)).toBe(2000); // exact
  });
  it("never returns a negative delay", () => {
    expect(retryDelayMs(1, { ...policy, jitterRatio: 1 }, () => 0)).toBeGreaterThanOrEqual(0);
  });
  it("rejects an invalid policy", () => {
    expect(() => retryDelayMs(1, { ...policy, maxAttempts: 0 })).toThrow(DatabaseBoundaryError);
    expect(() => retryDelayMs(1, { ...policy, maxDelayMs: 10 })).toThrow(DatabaseBoundaryError);
  });
});

describe("retryWithBoundedBackoff", () => {
  const policy = { baseDelayMs: 100, jitterRatio: 0, maxAttempts: 3, maxDelayMs: 1000 };
  it("returns the first success without sleeping", async () => {
    const sleep = vi.fn().mockResolvedValue(undefined);
    const operation = vi.fn().mockResolvedValue("ok");
    await expect(retryWithBoundedBackoff(operation, policy, { sleep })).resolves.toBe("ok");
    expect(operation).toHaveBeenCalledTimes(1);
    expect(operation).toHaveBeenCalledWith(1);
    expect(sleep).not.toHaveBeenCalled();
  });
  it("retries transient failures and passes the attempt number", async () => {
    const sleep = vi.fn().mockResolvedValue(undefined);
    const attempts: number[] = [];
    const operation = vi.fn((attempt: number) => {
      attempts.push(attempt);
      if (attempt < 3) return Promise.reject(new Error("boom"));
      return Promise.resolve("recovered");
    });
    await expect(retryWithBoundedBackoff(operation, policy, { sleep })).resolves.toBe("recovered");
    expect(attempts).toEqual([1, 2, 3]);
    expect(sleep).toHaveBeenCalledTimes(2);
    expect(sleep).toHaveBeenNthCalledWith(1, 100);
    expect(sleep).toHaveBeenNthCalledWith(2, 200);
  });
  it("is bounded: exactly maxAttempts calls, then rethrows the last error", async () => {
    const sleep = vi.fn().mockResolvedValue(undefined);
    const operation = vi.fn().mockRejectedValue(new Error("always"));
    await expect(retryWithBoundedBackoff(operation, policy, { sleep })).rejects.toThrow("always");
    expect(operation).toHaveBeenCalledTimes(3);
    expect(sleep).toHaveBeenCalledTimes(2);
  });
  it("reports attempts through onAttempt", async () => {
    const seen: Array<[number, unknown]> = [];
    const operation = vi.fn().mockRejectedValueOnce(new Error("one")).mockResolvedValue("two");
    await retryWithBoundedBackoff(
      operation,
      { ...policy, maxAttempts: 2 },
      {
        onAttempt: (attempt, error) => seen.push([attempt, error]),
        sleep: () => Promise.resolve(),
      },
    );
    expect(seen).toHaveLength(2);
    expect(seen[0]?.[0]).toBe(1);
    expect(seen[0]?.[1]).toBeInstanceOf(Error);
    expect(seen[1]).toEqual([2, null]);
  });
});

describe("withMediaUploadAttempt", () => {
  function mockTransaction(): TenantTransaction & { calls: unknown[][] } {
    const calls: unknown[][] = [];
    const query = vi.fn((...args: unknown[]) => {
      calls.push(args);
      return Promise.resolve({ rows: [{ record_media_upload_attempt: calls.length }] });
    });
    return { calls, query } as unknown as TenantTransaction & { calls: unknown[][] };
  }
  const attemptContext = { ...context, assetId, idempotencyKey };
  it("records started/succeeded around a successful stage", async () => {
    const transaction = mockTransaction();
    const result = await withMediaUploadAttempt(transaction, attemptContext, "upload", () =>
      Promise.resolve("done"),
    );
    expect(result).toBe("done");
    const outcomes = transaction.calls.map((call) => (call[1] as unknown[])[6]);
    expect(outcomes).toEqual(["started", "succeeded"]);
  });
  it("records failed and rethrows the stage error", async () => {
    const transaction = mockTransaction();
    await expect(
      withMediaUploadAttempt(transaction, attemptContext, "register", () =>
        Promise.reject(new Error("db down")),
      ),
    ).rejects.toThrow("db down");
    const outcomes = transaction.calls.map((call) => (call[1] as unknown[])[6]);
    expect(outcomes).toEqual(["started", "failed"]);
  });
  it("records timeout distinctly for timeout errors", async () => {
    const transaction = mockTransaction();
    await expect(
      withMediaUploadAttempt(transaction, attemptContext, "upload", () => {
        const error = new Error("request timed out");
        error.name = "TimeoutError";
        return Promise.reject(error);
      }),
    ).rejects.toThrow("timed out");
    const outcomes = transaction.calls.map((call) => (call[1] as unknown[])[6]);
    expect(outcomes).toEqual(["started", "timeout"]);
  });
  it("never fails the upload when telemetry itself fails", async () => {
    const transaction = {
      query: vi.fn().mockRejectedValue(new Error("telemetry down")),
    } as unknown as TenantTransaction;
    await expect(
      withMediaUploadAttempt(transaction, attemptContext, "upload", () => Promise.resolve("ok")),
    ).resolves.toBe("ok");
  });
});

describe("reconcileMediaUpload", () => {
  it("maps the database reconciliation row", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({
        rows: [
          {
            asset_id: assetId,
            next_action: "resume_finalise",
            phase: "register",
            validation_status: null,
          },
        ],
      }),
    } as unknown as TenantTransaction;
    const result = await reconcileMediaUpload(transaction, { ...context, idempotencyKey });
    expect(result).toEqual({
      assetId,
      nextAction: "resume_finalise",
      phase: "register",
      validationStatus: null,
    });
  });
  it("validates the idempotency key before querying", async () => {
    const query = vi.fn();
    const transaction = { query } as unknown as TenantTransaction;
    await expect(
      reconcileMediaUpload(transaction, { ...context, idempotencyKey: "bad" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});

describe("deleteDraftMediaAsset", () => {
  it("returns the deletion outcome", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({
        rows: [{ deleted: true, storage_cleanup_required: true }],
      }),
    } as unknown as TenantTransaction;
    const result = await deleteDraftMediaAsset(transaction, { ...context, assetId });
    expect(result).toEqual({ deleted: true, storageCleanupRequired: true });
  });
});

describe("recordMediaUploadAttempt", () => {
  it("returns the server-sequenced attempt number", async () => {
    const transaction = {
      query: vi.fn().mockResolvedValue({ rows: [{ record_media_upload_attempt: 3 }] }),
    } as unknown as TenantTransaction;
    const attempt = await recordMediaUploadAttempt(transaction, {
      ...context,
      assetId,
      idempotencyKey,
      outcome: "failed",
      stage: "upload",
    });
    expect(attempt).toBe(3);
  });
});

describe("describeNextAction", () => {
  it("labels every reconciliation action for the review UX", () => {
    expect(describeNextAction("resume_upload")).toContain("Resume");
    expect(describeNextAction("complete")).toContain("complete");
    expect(describeNextAction("retake_required")).toContain("again");
  });
});
