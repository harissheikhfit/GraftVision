import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  REPORT_CORRECTION_REASON_MAX_LENGTH,
  REPORT_CORRECTION_RULE_KEY,
  REPORT_HISTORY_EVENT_TYPES,
  correctReport,
  readReportHistory,
} from "./report-correction";

function stubTx(rows: unknown[]): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly tx: TenantTransaction;
} {
  const query = vi.fn().mockResolvedValue({ rows });
  return { query, tx: { query } };
}

const AUTHORITY = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

describe("report correction rule and vocabularies", () => {
  it("names the versioned disclosure rule the correction consults", () => {
    expect(REPORT_CORRECTION_RULE_KEY).toBe("report-disclosure-v1");
  });

  it("bounds correction reasons at 1000 characters", () => {
    expect(REPORT_CORRECTION_REASON_MAX_LENGTH).toBe(1000);
  });

  it("enumerates the history event vocabulary", () => {
    expect(REPORT_HISTORY_EVENT_TYPES).toContain("report.superseded");
    expect(REPORT_HISTORY_EVENT_TYPES).toContain("report.corrected");
    expect(REPORT_HISTORY_EVENT_TYPES).toContain("report.share_created");
  });
});

describe("correctReport", () => {
  it("maps the database correction row to the boundary result", async () => {
    const { query, tx } = stubTx([
      {
        prior_report_id: "33333333-3333-4333-8333-333333333333",
        new_report_id: "44444444-4444-4333-8333-444444444444",
        new_version_id: "55555555-5555-4333-8333-555555555555",
        new_report_number: "GV-RPT-000007",
        superseded: true,
      },
    ]);
    const result = await correctReport(tx, {
      ...AUTHORITY,
      reportId: "33333333-3333-4333-8333-333333333333",
      reason: "Dosage note was wrong",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({
      priorReportId: "33333333-3333-4333-8333-333333333333",
      newReportId: "44444444-4444-4333-8333-444444444444",
      newVersionId: "55555555-5555-4333-8333-555555555555",
      newReportNumber: "GV-RPT-000007",
      superseded: true,
    });
    expect(query).toHaveBeenCalledTimes(1);
  });

  it("rejects blank reasons before they reach the database", async () => {
    const { query, tx } = stubTx([]);
    await expect(
      correctReport(tx, {
        ...AUTHORITY,
        reportId: "33333333-3333-4333-8333-333333333333",
        reason: "   ",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database failures in a boundary error", async () => {
    const query = vi.fn().mockRejectedValue(new Error("REPORT_STATUS_TRANSITION_INVALID"));
    const tx = { query };
    await expect(
      correctReport(tx, {
        ...AUTHORITY,
        reportId: "33333333-3333-4333-8333-333333333333",
        reason: "Valid reason",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});

describe("readReportHistory", () => {
  it("returns the mapped timeline events", async () => {
    const { tx } = stubTx([
      {
        event_at: "2026-09-29T10:00:00.000Z",
        event_type: "report.superseded",
        report_id: "33333333-3333-4333-8333-333333333333",
        report_number: "GV-RPT-000006",
        version_number: 2,
        actor_platform_user_id: "22222222-2222-4222-8222-222222222222",
        detail: "Superseded: Dosage note was wrong",
      },
    ]);
    const events = await readReportHistory(tx, {
      ...AUTHORITY,
      reportId: "33333333-3333-4333-8333-333333333333",
    });
    expect(events).toEqual([
      {
        eventAt: "2026-09-29T10:00:00.000Z",
        eventType: "report.superseded",
        reportId: "33333333-3333-4333-8333-333333333333",
        reportNumber: "GV-RPT-000006",
        versionNumber: 2,
        actorPlatformUserId: "22222222-2222-4222-8222-222222222222",
        detail: "Superseded: Dosage note was wrong",
      },
    ]);
  });

  it("rejects malformed report ids before they reach the database", async () => {
    const { query, tx } = stubTx([]);
    await expect(
      readReportHistory(tx, { ...AUTHORITY, reportId: "not-a-uuid" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});
