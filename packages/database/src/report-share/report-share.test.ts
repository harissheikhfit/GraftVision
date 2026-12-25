import { createHash } from "node:crypto";

import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  REPORT_SHARE_RECIPIENT_LABEL_MAX_LENGTH,
  REPORT_SHARE_RULE_KEY,
  REPORT_SHARE_TOKEN_BYTES,
  createShare,
  generateShareToken,
  redeemShare,
  revokeShare,
} from "./report-share";

describe("generateShareToken", () => {
  it("returns a 64-char hex token whose SHA-256 matches", () => {
    const { token, tokenSha256 } = generateShareToken();
    expect(token).toMatch(/^[0-9a-f]{64}$/);
    expect(tokenSha256).toBe(createHash("sha256").update(token, "utf8").digest("hex"));
  });

  it("generates unique tokens", () => {
    const first = generateShareToken();
    const second = generateShareToken();
    expect(first.token).not.toBe(second.token);
  });

  it("uses 32 random bytes", () => {
    expect(REPORT_SHARE_TOKEN_BYTES).toBe(32);
  });
});

describe("report share boundary constants", () => {
  it("pins the versioned rule key", () => {
    expect(REPORT_SHARE_RULE_KEY).toBe("report-share-v1");
  });

  it("bounds the recipient label", () => {
    expect(REPORT_SHARE_RECIPIENT_LABEL_MAX_LENGTH).toBe(120);
  });
});

function stubTx(): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly tx: TenantTransaction;
} {
  const query = vi.fn().mockResolvedValue({ rows: [] });
  return { query, tx: { query } };
}

describe("report share boundary validation", () => {
  it("rejects malformed tokens before they reach the database", async () => {
    const { query, tx } = stubTx();
    await expect(redeemShare(tx, "not-a-token")).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects empty recipient labels", async () => {
    const { query, tx } = stubTx();
    await expect(
      createShare(tx, {
        applicationSessionId: "11111111-1111-4111-8111-111111111111",
        providerIdentityId: "22222222-2222-4222-8222-222222222222",
        reportId: "33333333-3333-4333-8333-333333333333",
        recipientLabel: "",
        expiresInHours: 24,
        maxDownloads: 3,
        idempotencyKey: "44444444-4444-4444-8444-444444444444",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects non-positive download bounds", async () => {
    const { query, tx } = stubTx();
    await expect(
      createShare(tx, {
        applicationSessionId: "11111111-1111-4111-8111-111111111111",
        providerIdentityId: "22222222-2222-4222-8222-222222222222",
        reportId: "33333333-3333-4333-8333-333333333333",
        recipientLabel: "Patient handoff",
        expiresInHours: 24,
        maxDownloads: 0,
        idempotencyKey: "44444444-4444-4444-8444-444444444444",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("returns no token on idempotent replay (is_new=false)", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({
      rows: [
        {
          share_id: "33333333-3333-4333-8333-333333333333",
          is_new: false,
          expires_at: "2026-09-30T00:00:00.000Z",
          max_downloads: 3,
        },
      ],
    });
    const result = await createShare(tx, {
      applicationSessionId: "11111111-1111-4111-8111-111111111111",
      providerIdentityId: "22222222-2222-4222-8222-222222222222",
      reportId: "33333333-3333-4333-8333-333333333333",
      recipientLabel: "Patient handoff",
      expiresInHours: 24,
      maxDownloads: 3,
      idempotencyKey: "44444444-4444-4444-8444-444444444444",
    });
    expect(result.isNew).toBe(false);
    expect(result.token).toBeNull();
    expect(result.shareId).toBe("33333333-3333-4333-8333-333333333333");
  });

  it("rejects empty revoke reasons", async () => {
    const { query, tx } = stubTx();
    await expect(
      revokeShare(tx, {
        applicationSessionId: "11111111-1111-4111-8111-111111111111",
        providerIdentityId: "22222222-2222-4222-8222-222222222222",
        shareId: "33333333-3333-4333-8333-333333333333",
        reason: "   ",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});
