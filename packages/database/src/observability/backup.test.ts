import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  OBSERVE_BACKUP_RULE_KEY,
  recordBackupResult,
  recordRestoreDrill,
  type BackupErrorCode,
} from "./backup";

import type { TenantTransaction as Tx } from "../server";
import type { QueryResult } from "pg";

const CLINIC_ID = "94000000-0000-4000-8000-000000000001";
const SESSION_ID = "95000000-0000-4000-8000-000000000001";
const OWNER_ID = "96000000-0000-4000-8000-000000000001";

function fakeTx(handler: (text: string, values: readonly unknown[]) => unknown): Tx {
  return {
    query: vi.fn((text: string, values?: readonly unknown[]) =>
      Promise.resolve({
        rows: [handler(text, values ?? [])],
        rowCount: 1,
      } as unknown as QueryResult),
    ),
  };
}

describe("OBSERVE-004 backup boundary", () => {
  it("exposes the observe.backup_v1 rule key", () => {
    expect(OBSERVE_BACKUP_RULE_KEY).toBe("observe.backup_v1");
  });

  it("recordBackupResult calls the controlled function with exact positional args", async () => {
    const seen: { text?: string; values?: readonly unknown[] } = {};
    const tx = fakeTx((text, values) => {
      seen.text = text;
      seen.values = values;
      return {
        backup_event_id: "97000000-0000-4000-8000-000000000001",
        coverage_pct: "50",
        consecutive_failures: 0,
      };
    });

    const result = await recordBackupResult(tx, {
      applicationSessionId: SESSION_ID,
      providerIdentityId: OWNER_ID,
      clinicId: CLINIC_ID,
      backupType: "database",
      status: "success",
      bytes: 1024,
      checksum: "abc123",
      durationMs: 5000,
      errorCode: null,
    });

    expect(result).toEqual({
      backupEventId: "97000000-0000-4000-8000-000000000001",
      coveragePct: 50,
      consecutiveFailures: 0,
    });
    expect(seen?.text).toBe(
      "select * from graftvision_private.record_backup_result($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::bigint, $7::text, $8::integer, $9::text)",
    );
    // Exact positional args: session, provider, clinic, type, status, bytes, checksum, duration, error.
    expect(seen?.values).toEqual([
      SESSION_ID,
      OWNER_ID,
      CLINIC_ID,
      "database",
      "success",
      1024,
      "abc123",
      5000,
      null,
    ]);
  });

  it("recordBackupResult passes a failed backup with its closed-vocabulary error code", async () => {
    const tx = fakeTx(() => ({
      backup_event_id: "97000000-0000-4000-8000-000000000002",
      coverage_pct: "50",
      consecutive_failures: 2,
    }));
    const result = await recordBackupResult(tx, {
      applicationSessionId: null,
      providerIdentityId: null,
      clinicId: CLINIC_ID,
      backupType: "storage",
      status: "failed",
      bytes: null,
      checksum: null,
      durationMs: 120000,
      errorCode: "BACKUP_TIMEOUT",
    });
    expect(result.consecutiveFailures).toBe(2);
  });

  it("rejects invalid enums, negative durations, and error codes on success", async () => {
    const tx = fakeTx(() => ({}));
    const base = {
      applicationSessionId: null,
      providerIdentityId: null,
      clinicId: CLINIC_ID,
      backupType: "database" as const,
      status: "success" as const,
      durationMs: 10,
    };
    await expect(
      recordBackupResult(tx, { ...base, backupType: "tape" as never }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(recordBackupResult(tx, { ...base, durationMs: -1 })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    await expect(
      recordBackupResult(tx, {
        ...base,
        errorCode: "BACKUP_TIMEOUT",
      }),
    ).rejects.toThrowError(/errorCode must be absent on a successful backup/);
    // An out-of-vocabulary code smuggled past the type system must still be
    // rejected at runtime by the closed vocabulary check.
    const unknownErrorCode: unknown = JSON.parse('"SOMETHING_ELSE"');
    await expect(
      recordBackupResult(tx, {
        ...base,
        status: "failed",
        errorCode: unknownErrorCode as BackupErrorCode,
      }),
    ).rejects.toThrowError(/errorCode must be one of/);
    await expect(
      recordBackupResult(tx, { ...base, clinicId: "not-a-uuid" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("wraps database errors without leaking internals", async () => {
    const tx: Tx = {
      query: vi.fn(() => Promise.reject(new Error("OBSERVE_RULE_UNAVAILABLE: pg detail"))),
    };
    await expect(
      recordBackupResult(tx, {
        applicationSessionId: null,
        providerIdentityId: null,
        clinicId: CLINIC_ID,
        backupType: "database",
        status: "success",
        durationMs: 10,
      }),
    ).rejects.toThrowError("Failed to record the backup result.");
  });

  it("recordRestoreDrill calls the controlled function with exact positional args", async () => {
    const seen: { text?: string; values?: readonly unknown[] } = {};
    const tx = fakeTx((text, values) => {
      seen.text = text;
      seen.values = values;
      return { record_restore_drill: "98000000-0000-4000-8000-000000000001" };
    });

    const result = await recordRestoreDrill(tx, {
      applicationSessionId: SESSION_ID,
      providerIdentityId: OWNER_ID,
      clinicId: CLINIC_ID,
      status: "success",
      tenantIntegrityOk: true,
      notes: "synthetic drill ok",
    });

    expect(result).toEqual({ drillId: "98000000-0000-4000-8000-000000000001" });
    expect(seen?.text).toBe(
      "select graftvision_private.record_restore_drill($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::boolean, $7::text)",
    );
    // Exact positional args: session, provider, clinic, drill type, status, integrity, notes.
    expect(seen?.values).toEqual([
      SESSION_ID,
      OWNER_ID,
      CLINIC_ID,
      "synthetic",
      "success",
      true,
      "synthetic drill ok",
    ]);
  });

  it("recordRestoreDrill validates its inputs", async () => {
    const tx = fakeTx(() => ({}));
    await expect(
      recordRestoreDrill(tx, {
        applicationSessionId: SESSION_ID,
        providerIdentityId: OWNER_ID,
        clinicId: CLINIC_ID,
        status: "success",
        tenantIntegrityOk: "yes" as never,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
