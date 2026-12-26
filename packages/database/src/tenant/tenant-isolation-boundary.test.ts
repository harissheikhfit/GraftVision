import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  establishTenantContext,
  getTrustedTenantContext,
  reuseTenantTransaction,
  validateTenantIdentifier,
  withTenantTransaction,
  TENANT_ERROR_CODES,
  TenantBoundaryError,
} from "./index";

import type { TenantContext, TenantTransaction } from "../server";
import type { Pool, PoolClient, QueryResult } from "pg";

const clinicA: TenantContext = {
  clinicId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
  platformUserId: "11111111-1111-4111-8111-111111111111",
};
const clinicB: TenantContext = {
  clinicId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
  platformUserId: "22222222-2222-4222-8222-222222222222",
};

function databaseError(code: string): Error & { readonly code: string } {
  return Object.assign(new Error("postgresql://user:secret@db.example.test/private"), { code });
}

function queryResult(rows: unknown[] = []): QueryResult {
  return { rows } as unknown as QueryResult;
}

describe("tenant error taxonomy is leak-safe", () => {
  it("exposes a stable, closed set of boundary error codes", () => {
    expect([...TENANT_ERROR_CODES]).toEqual([
      "INVALID_TENANT_IDENTIFIER",
      "TENANT_CONTEXT_MISSING",
      "TENANT_CONTEXT_SETUP_FAILED",
      "TENANT_CONTEXT_SWITCH_REJECTED",
      "TENANT_MEMBERSHIP_REQUIRED",
    ]);
  });

  it("never embeds identifiers in boundary error messages", () => {
    const uuidLike = /[0-9a-f]{8}-[0-9a-f]{4}/i;

    for (const code of TENANT_ERROR_CODES) {
      const error = new TenantBoundaryError(code);
      expect(error.name).toBe("TenantBoundaryError");
      expect(error.code).toBe(code);
      expect(error.message).not.toMatch(uuidLike);
      expect(error.message).not.toContain(clinicA.clinicId);
      expect(error.message).not.toContain(clinicB.clinicId);
    }
  });

  it("keeps boundary messages free of connection details", () => {
    for (const code of TENANT_ERROR_CODES) {
      const error = new TenantBoundaryError(code);
      expect(error.message).not.toMatch(/postgres/i);
      expect(error.message).not.toMatch(/secret/i);
    }
  });
});

describe("tenant context establishment is parameterised", () => {
  it("sends identifiers only as bound parameters, never interpolated", async () => {
    const query = vi.fn(() => Promise.resolve(queryResult()));
    const transaction = { query } as unknown as TenantTransaction;

    await establishTenantContext(transaction, clinicA);

    expect(query).toHaveBeenCalledTimes(1);
    const [text, values] = query.mock.calls[0] as unknown as [string, readonly unknown[]];
    expect(text).toBe("select graftvision_private.set_tenant_context($1::uuid, $2::uuid)");
    expect(text).not.toContain(clinicA.clinicId);
    expect(text).not.toContain(clinicA.platformUserId);
    expect(values).toEqual([clinicA.platformUserId, clinicA.clinicId]);
  });

  it("never reaches the database with an unvalidated clinic identifier", async () => {
    const query = vi.fn(() => Promise.resolve(queryResult()));
    const transaction = { query } as unknown as TenantTransaction;

    await expect(
      establishTenantContext(transaction, { ...clinicA, clinicId: "clinic-alpha" }),
    ).rejects.toMatchObject({ code: "INVALID_TENANT_IDENTIFIER" });
    expect(query).not.toHaveBeenCalled();
  });

  it("fails closed when the actor belongs to a different clinic than the context", async () => {
    const query = vi.fn(() => Promise.reject(databaseError("42501")));
    const transaction = { query } as unknown as TenantTransaction;

    await expect(
      establishTenantContext(transaction, {
        platformUserId: clinicA.platformUserId,
        clinicId: clinicB.clinicId,
      }),
    ).rejects.toEqual(new TenantBoundaryError("TENANT_MEMBERSHIP_REQUIRED"));
  });
});

describe("trusted context is re-validated on read", () => {
  function transactionReturning(clinicId: string | null, platformUserId: string | null) {
    const query = vi.fn((text: string) => {
      if (text.includes("current_platform_user_id")) {
        return Promise.resolve(
          queryResult([{ clinic_id: clinicId, platform_user_id: platformUserId }]),
        );
      }
      return Promise.resolve(queryResult());
    });
    return { query, transaction: { query } as unknown as TenantTransaction };
  }

  it("rejects a malformed clinic identifier coming back from the database", async () => {
    const { transaction } = transactionReturning("not-a-uuid", clinicA.platformUserId);

    await expect(getTrustedTenantContext(transaction)).rejects.toEqual(
      new TenantBoundaryError("INVALID_TENANT_IDENTIFIER"),
    );
  });

  it("rejects a malformed actor identifier coming back from the database", async () => {
    const { transaction } = transactionReturning(clinicA.clinicId, "actor-alpha");

    await expect(getTrustedTenantContext(transaction)).rejects.toEqual(
      new TenantBoundaryError("INVALID_TENANT_IDENTIFIER"),
    );
  });

  it("fails safely when either trusted identifier is missing", async () => {
    const missingClinic = transactionReturning(null, clinicA.platformUserId);
    await expect(getTrustedTenantContext(missingClinic.transaction)).rejects.toEqual(
      new TenantBoundaryError("TENANT_CONTEXT_MISSING"),
    );

    const missingActor = transactionReturning(clinicA.clinicId, null);
    await expect(getTrustedTenantContext(missingActor.transaction)).rejects.toEqual(
      new TenantBoundaryError("TENANT_CONTEXT_MISSING"),
    );
  });
});

describe("tenant identifier validation is strict", () => {
  it("accepts canonical and uppercase UUIDs", () => {
    expect(validateTenantIdentifier(clinicA.clinicId)).toBe(clinicA.clinicId);
    expect(validateTenantIdentifier(clinicA.clinicId.toUpperCase())).toBe(
      clinicA.clinicId.toUpperCase(),
    );
  });

  it("rejects non-v4 UUID shapes that could smuggle a different identity", () => {
    expect(() => validateTenantIdentifier("00000000-0000-0000-0000-000000000000")).toThrowError(
      expect.objectContaining({ code: "INVALID_TENANT_IDENTIFIER" }),
    );
    expect(() => validateTenantIdentifier("aaaaaaaa-aaaa-6aaa-8aaa-aaaaaaaaaaaa")).toThrowError(
      expect.objectContaining({ code: "INVALID_TENANT_IDENTIFIER" }),
    );
  });

  it("rejects path-like and URL-like tenant labels", () => {
    for (const identifier of ["clinic-a", "../b", "https://tenant.example.test", ""]) {
      expect(() => validateTenantIdentifier(identifier)).toThrowError(
        expect.objectContaining({ code: "INVALID_TENANT_IDENTIFIER" }),
      );
    }
  });
});

describe("cross-clinic context switches fail closed", () => {
  function switchingTransaction() {
    let active: TenantContext | undefined;
    const query = vi.fn((text: string, values?: readonly unknown[]) => {
      if (text.includes("set_tenant_context")) {
        const requested = {
          platformUserId: values?.[0] as string,
          clinicId: values?.[1] as string,
        };
        if (
          active &&
          (active.clinicId !== requested.clinicId ||
            active.platformUserId !== requested.platformUserId)
        ) {
          return Promise.reject(databaseError("25001"));
        }
        active = requested;
        return Promise.resolve(queryResult());
      }
      return Promise.resolve(queryResult());
    });
    return { query, transaction: { query } as unknown as TenantTransaction };
  }

  it("rejects a nested cross-clinic context without running the inner operation", async () => {
    const { transaction } = switchingTransaction();
    const innerOperation = vi.fn(() => Promise.resolve("must-not-run"));

    await expect(
      reuseTenantTransaction(transaction, clinicA, (trusted) =>
        reuseTenantTransaction(trusted, clinicB, innerOperation),
      ),
    ).rejects.toEqual(new TenantBoundaryError("TENANT_CONTEXT_SWITCH_REJECTED"));
    expect(innerOperation).not.toHaveBeenCalled();
  });

  it("rejects an actor switch within the same clinic", async () => {
    const { transaction } = switchingTransaction();

    await expect(
      reuseTenantTransaction(transaction, clinicA, (trusted) =>
        reuseTenantTransaction(
          trusted,
          { ...clinicA, platformUserId: clinicB.platformUserId },
          () => Promise.resolve(),
        ),
      ),
    ).rejects.toMatchObject({ code: "TENANT_CONTEXT_SWITCH_REJECTED" });
  });
});

describe("tenant transaction failures stay contained", () => {
  function mockPool(onQuery?: (text: string) => Promise<QueryResult>) {
    const queries: string[] = [];
    const query = vi.fn((text: string) => {
      queries.push(text);
      if (onQuery) {
        return onQuery(text);
      }
      return Promise.resolve(queryResult());
    });
    const release = vi.fn();
    const client = { query, release } as unknown as PoolClient;
    const connect = vi.fn(() => Promise.resolve(client));
    const pool = { connect } as unknown as Pool;
    return { pool, connect, release, queries };
  }

  it("rolls back, releases, and hides tenant details when the operation fails", async () => {
    const { pool, release, queries } = mockPool();
    const operationFailure = new Error("synthetic failure");

    await expect(
      withTenantTransaction(pool, clinicA, () => Promise.reject(operationFailure)),
    ).rejects.toEqual(new DatabaseBoundaryError("Tenant-scoped database operation failed."));
    expect(queries).toEqual([
      "begin",
      "select graftvision_private.set_tenant_context($1::uuid, $2::uuid)",
      "rollback",
    ]);
    expect(release).toHaveBeenCalledTimes(1);
  });

  it("rolls back when establishing a cross-clinic context mid-transaction", async () => {
    const { pool, queries } = mockPool((text) => {
      if (text.includes("set_tenant_context")) {
        return Promise.reject(databaseError("25001"));
      }
      return Promise.resolve(queryResult());
    });

    await expect(
      withTenantTransaction(pool, clinicA, () => Promise.resolve()),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(queries).toContain("rollback");
  });

  it("validates the tenant context before touching the pool", async () => {
    const { pool, connect } = mockPool();

    await expect(
      withTenantTransaction(pool, { ...clinicA, clinicId: "clinic-alpha" }, () =>
        Promise.resolve(),
      ),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(connect).not.toHaveBeenCalled();
  });
});
