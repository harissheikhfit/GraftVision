import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  activateSupportSession,
  approveSupportGrant,
  denySupportGrant,
  getActiveSupportGrants,
  getSupportGrantReview,
  logSupportAction,
  requestSupportGrant,
  revokeSupportGrant,
  SUPPORT_GRANT_ACTIONS,
  SUPPORT_GRANT_REASON_MAX_LENGTH,
  SUPPORT_GRANT_RULE_KEY,
} from "./support-access";

import type { QueryResult } from "pg";

const authority = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const grantInput = {
  ...authority,
  clinicId: "33333333-3333-4333-8333-333333333333",
  engineerPlatformUserId: "44444444-4444-4444-8444-444444444444",
  moduleScope: "clinic_settings",
  patientId: null,
  permittedActions: ["view", "diagnose"] as const,
  reason: "Investigate settings sync.",
  durationHours: 24,
  idempotencyKey: "55555555-5555-4555-8555-555555555555",
};

function stubTx(): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly tx: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [] } as unknown as QueryResult));
  const tx: TenantTransaction = { query };
  return { query, tx };
}

function txOf(query: ReturnType<typeof vi.fn>): TenantTransaction {
  const tx: TenantTransaction = { query: query as unknown as TenantTransaction["query"] };
  return tx;
}

describe("support access boundary constants", () => {
  it("pins the versioned rule key", () => {
    expect(SUPPORT_GRANT_RULE_KEY).toBe("support-access-v1");
  });

  it("allow-lists exactly view, diagnose, configure", () => {
    expect([...SUPPORT_GRANT_ACTIONS]).toEqual(["view", "diagnose", "configure"]);
  });

  it("bounds the reason length", () => {
    expect(SUPPORT_GRANT_REASON_MAX_LENGTH).toBe(1000);
  });
});

describe("requestSupportGrant validation", () => {
  it("rejects a blank reason before the database", async () => {
    const { query, tx } = stubTx();
    await expect(requestSupportGrant(tx, { ...grantInput, reason: "  " })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects forbidden actions before the database", async () => {
    const { query, tx } = stubTx();
    await expect(
      requestSupportGrant(tx, { ...grantInput, permittedActions: ["export"] }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an empty action list before the database", async () => {
    const { query, tx } = stubTx();
    await expect(
      requestSupportGrant(tx, { ...grantInput, permittedActions: [] }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects non-positive durations before the database", async () => {
    const { query, tx } = stubTx();
    await expect(
      requestSupportGrant(tx, { ...grantInput, durationHours: 0 }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("maps a valid grant row", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [
            {
              grant_id: "66666666-6666-4666-8666-666666666666",
              is_new: true,
              status: "requested",
            },
          ],
        }) as unknown as QueryResult,
    );
    const result = await requestSupportGrant(txOf(query), grantInput);
    expect(result).toEqual({
      grantId: "66666666-6666-4666-8666-666666666666",
      isNew: true,
      status: "requested",
    });
    expect(query).toHaveBeenCalledTimes(1);
    expect((query.mock.calls as unknown[][])[0]?.[0]).toContain("request_support_grant");
  });

  it("rejects malformed grant rows", async () => {
    const query = vi
      .fn()
      .mockResolvedValue({ rows: [{ grant_id: "bad", is_new: true, status: "requested" }] });
    await expect(requestSupportGrant(txOf(query), grantInput)).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("SUPPORT_RULE_UNAVAILABLE")));
    await expect(requestSupportGrant(txOf(query), grantInput)).rejects.toThrow(
      "Failed to request the support grant.",
    );
  });
});

describe("approveSupportGrant", () => {
  it("rejects malformed grant ids before the database", async () => {
    const { query, tx } = stubTx();
    await expect(approveSupportGrant(tx, { ...authority, grantId: "bad" })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("maps an approval row with expiry", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [
            {
              grant_id: "66666666-6666-4666-8666-666666666666",
              is_new: true,
              status: "approved",
              expires_at: "2026-09-30T10:00:00Z",
            },
          ],
        }) as unknown as QueryResult,
    );
    const result = await approveSupportGrant(txOf(query), {
      ...authority,
      grantId: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({
      grantId: "66666666-6666-4666-8666-666666666666",
      isNew: true,
      status: "approved",
      expiresAt: "2026-09-30T10:00:00Z",
    });
  });
});

describe("denySupportGrant and revokeSupportGrant", () => {
  it("requires a reason for denial", async () => {
    const { query, tx } = stubTx();
    await expect(
      denySupportGrant(tx, {
        ...authority,
        grantId: "66666666-6666-4666-8666-666666666666",
        reason: "",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("requires a reason for revocation", async () => {
    const { query, tx } = stubTx();
    await expect(
      revokeSupportGrant(tx, {
        ...authority,
        grantId: "66666666-6666-4666-8666-666666666666",
        reason: "   ",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("maps a revocation row", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [
            { grant_id: "66666666-6666-4666-8666-666666666666", is_new: false, status: "revoked" },
          ],
        }) as unknown as QueryResult,
    );
    const result = await revokeSupportGrant(txOf(query), {
      ...authority,
      grantId: "66666666-6666-4666-8666-666666666666",
      reason: "Access no longer needed.",
    });
    expect(result).toEqual({
      grantId: "66666666-6666-4666-8666-666666666666",
      isNew: false,
      status: "revoked",
    });
  });
});

describe("activateSupportSession", () => {
  it("maps an activation row", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [
            {
              activation_id: "77777777-7777-4777-8777-777777777777",
              is_new: true,
              grant_id: "66666666-6666-4666-8666-666666666666",
              expires_at: "2026-09-30T10:00:00Z",
            },
          ],
        }) as unknown as QueryResult,
    );
    const result = await activateSupportSession(txOf(query), {
      ...authority,
      grantId: "66666666-6666-4666-8666-666666666666",
      idempotencyKey: "55555555-5555-4555-8555-555555555555",
    });
    expect(result.activationId).toBe("77777777-7777-4777-8777-777777777777");
    expect(result.isNew).toBe(true);
  });
});

describe("getActiveSupportGrants", () => {
  it("maps banner rows and rejects forbidden actions in the projection", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [
            {
              grant_id: "66666666-6666-4666-8666-666666666666",
              engineer_label: "Support engineer 44444444",
              module_scope: "clinic_settings",
              permitted_actions: ["view", "diagnose"],
              expires_at: "2026-09-30T10:00:00Z",
              status: "approved",
            },
          ],
        }) as unknown as QueryResult,
    );
    const rows = await getActiveSupportGrants(txOf(query), {
      ...authority,
      clinicId: "33333333-3333-4333-8333-333333333333",
    });
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      grantId: "66666666-6666-4666-8666-666666666666",
      engineerLabel: "Support engineer 44444444",
      moduleScope: "clinic_settings",
      status: "approved",
    });
  });

  it("rejects a projection carrying a non-allowlisted action", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [
            {
              grant_id: "66666666-6666-4666-8666-666666666666",
              engineer_label: "Support engineer 44444444",
              module_scope: "clinic_settings",
              permitted_actions: ["export"],
              expires_at: "2026-09-30T10:00:00Z",
              status: "approved",
            },
          ],
        }) as unknown as QueryResult,
    );
    await expect(
      getActiveSupportGrants(txOf(query), {
        ...authority,
        clinicId: "33333333-3333-4333-8333-333333333333",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});

describe("logSupportAction", () => {
  it("rejects a blank summary before the database", async () => {
    const { query, tx } = stubTx();
    await expect(
      logSupportAction(tx, {
        ...authority,
        grantId: "66666666-6666-4666-8666-666666666666",
        action: "view",
        moduleScope: "patients",
        patientId: null,
        summary: "",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("returns the log id for a valid action", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [{ log_id: "88888888-8888-4888-8888-888888888888" }],
        }) as unknown as QueryResult,
    );
    const logId = await logSupportAction(txOf(query), {
      ...authority,
      grantId: "66666666-6666-4666-8666-666666666666",
      action: "view",
      moduleScope: "patients",
      patientId: null,
      summary: "Reviewed intake notes.",
    });
    expect(logId).toBe("88888888-8888-4888-8888-888888888888");
  });
});

describe("getSupportGrantReview", () => {
  it("maps review rows", async () => {
    const query = vi.fn(
      () =>
        Promise.resolve({
          rows: [
            {
              entry_kind: "requested",
              entry_at: "2026-09-29T10:00:00Z",
              actor_label: "Clinic Owner",
              entry_detail: "Grant requested",
            },
          ],
        }) as unknown as QueryResult,
    );
    const rows = await getSupportGrantReview(txOf(query), {
      ...authority,
      grantId: "66666666-6666-4666-8666-666666666666",
    });
    expect(rows).toHaveLength(1);
    expect(rows[0]?.entryKind).toBe("requested");
  });
});
