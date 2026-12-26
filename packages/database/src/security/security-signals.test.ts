import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import { recordSecuritySignal, type SecuritySignalInput } from "./security-signals";

function transactionReturning(id: string | null): {
  transaction: TenantTransaction;
  query: ReturnType<typeof vi.fn>;
} {
  const query = vi.fn().mockResolvedValue({ rows: id ? [{ record_security_signal: id }] : [] });
  return { transaction: { query }, query };
}

const validInput: SecuritySignalInput = {
  clinicId: null,
  signalType: "rate_limit_exceeded",
  actorKey: "login:user@example.test:0123456789abcdef0123456789abcdef",
  ipHash: "0123456789abcdef0123456789abcdef",
  action: "login",
  detail: { limit: 5, windowMs: 600_000 },
};

describe("recordSecuritySignal", () => {
  it("records a valid signal and returns the ledger id", async () => {
    const { transaction, query } = transactionReturning("signal-id-1");
    await expect(recordSecuritySignal(transaction, validInput)).resolves.toBe("signal-id-1");
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("record_security_signal"),
      expect.arrayContaining(["rate_limit_exceeded"]),
    );
  });

  it("serialises the detail payload as JSON", async () => {
    const { transaction, query } = transactionReturning("signal-id-2");
    await recordSecuritySignal(transaction, validInput);
    const values = query.mock.calls[0]?.[1] as unknown[];
    expect(values?.[5]).toBe(JSON.stringify(validInput.detail));
  });

  it("rejects an unknown signal type", async () => {
    await expect(
      recordSecuritySignal(transactionReturning("x").transaction, {
        ...validInput,
        signalType: "not_a_signal" as never,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("rejects a raw IP address — only hashes or sentinels", async () => {
    await expect(
      recordSecuritySignal(transactionReturning("x").transaction, {
        ...validInput,
        ipHash: "203.0.113.7",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("accepts the unknown/withheld sentinels", async () => {
    await expect(
      recordSecuritySignal(transactionReturning("x").transaction, {
        ...validInput,
        ipHash: "unknown",
      }),
    ).resolves.toBe("x");
    await expect(
      recordSecuritySignal(transactionReturning("x").transaction, {
        ...validInput,
        ipHash: "withheld",
      }),
    ).resolves.toBe("x");
  });

  it("rejects oversized actor keys and actions", async () => {
    await expect(
      recordSecuritySignal(transactionReturning("x").transaction, {
        ...validInput,
        actorKey: "a".repeat(201),
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      recordSecuritySignal(transactionReturning("x").transaction, {
        ...validInput,
        action: "a".repeat(121),
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("rejects a malformed clinic id", async () => {
    await expect(
      recordSecuritySignal(transactionReturning("x").transaction, {
        ...validInput,
        clinicId: "not-a-uuid",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("throws when the recorder returns no row", async () => {
    await expect(
      recordSecuritySignal(transactionReturning(null).transaction, validInput),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
