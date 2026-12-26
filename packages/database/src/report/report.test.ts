import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  REPORT_DISCLOSURE_CLASSES,
  approveReport,
  createReport,
  readReport,
  saveReportVersion,
  supersedeReport,
} from "./report";

import type { QueryResult } from "pg";

const applicationSessionId = "f4000000-0000-4000-8000-000000000001";
const providerIdentityId = "f5000000-0000-4000-8000-000000000001";
const consultationId = "f6000000-0000-4000-8000-000000000001";
const reportId = "f9000000-0000-4000-8000-000000000001";
const reportVersionId = "f9000000-0000-4000-8000-000000000002";
const approvalId = "f9000000-0000-4000-8000-000000000003";
const secondApprovalId = "f9000000-0000-4000-8000-000000000004";
const idempotencyKey = "f8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const baseSources = [{ approvalId }, { approvalId: secondApprovalId }];

const baseCreateInput = {
  applicationSessionId,
  consultationId,
  disclosureClass: "internal" as const,
  idempotencyKey,
  providerIdentityId,
  sources: baseSources,
  title: "Alpha consultation report",
};

describe("report server boundary", () => {
  it("creates a report through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      report_number: "GV-RPT-000001",
      version_id: reportVersionId,
      version_number: 1,
    });

    await expect(createReport(transaction, baseCreateInput)).resolves.toEqual({
      isNew: true,
      reportId,
      reportNumber: "GV-RPT-000001",
      reportVersionId,
      versionNumber: 1,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("create_report"),
      expect.arrayContaining([
        applicationSessionId,
        providerIdentityId,
        consultationId,
        "Alpha consultation report",
        "internal",
        expect.stringContaining("approval_id"),
        idempotencyKey,
      ]),
    );
  });

  it("dispatches the sources as snake_case jsonb", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      report_number: "GV-RPT-000001",
      version_id: reportVersionId,
      version_number: 1,
    });

    await createReport(transaction, baseCreateInput);

    const dispatchedCall = query.mock.calls[0] as unknown[] | undefined;
    const dispatchedArgs = dispatchedCall?.[1] as unknown[];
    const payload = dispatchedArgs[5] as string;
    expect(JSON.parse(payload)).toEqual([
      { approval_id: approvalId },
      { approval_id: secondApprovalId },
    ]);
  });

  it("saves a report version through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      version_id: reportVersionId,
      version_number: 2,
    });

    await expect(
      saveReportVersion(transaction, {
        applicationSessionId,
        expectedVersion: 1,
        idempotencyKey,
        providerIdentityId,
        reportId,
        sources: baseSources,
        title: "Alpha consultation report v2",
      }),
    ).resolves.toEqual({
      isNew: true,
      reportId,
      reportVersionId,
      versionNumber: 2,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("save_report_version"),
      expect.arrayContaining([reportId, "Alpha consultation report v2", 1, idempotencyKey]),
    );
  });

  it("approves a report with the doctor reason", async () => {
    const { query, transaction } = transactionReturning({
      report_id: reportId,
      status: "approved",
      version_number: 2,
    });

    await expect(
      approveReport(transaction, {
        applicationSessionId,
        idempotencyKey,
        providerIdentityId,
        reason: "Clinical content reviewed; safe for the record.",
        reportId,
      }),
    ).resolves.toEqual({ reportId, status: "approved", versionNumber: 2 });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("approve_report"),
      expect.arrayContaining([
        reportId,
        "Clinical content reviewed; safe for the record.",
        idempotencyKey,
      ]),
    );
  });

  it("supersedes a report with the doctor reason", async () => {
    const { query, transaction } = transactionReturning({
      report_id: reportId,
      status: "superseded",
      version_number: 2,
    });

    await expect(
      supersedeReport(transaction, {
        applicationSessionId,
        idempotencyKey,
        providerIdentityId,
        reason: "Superseded by a corrected report.",
        reportId,
      }),
    ).resolves.toEqual({ reportId, status: "superseded", versionNumber: 2 });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("supersede_report"),
      expect.arrayContaining([reportId, "Superseded by a corrected report."]),
    );
  });

  it("rejects an unknown disclosure class before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      report_number: "GV-RPT-000001",
      version_id: reportVersionId,
      version_number: 1,
    });

    await expect(
      createReport(transaction, {
        ...baseCreateInput,
        disclosureClass: "clinic_only" as unknown as typeof baseCreateInput.disclosureClass,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects empty sources before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      report_number: "GV-RPT-000001",
      version_id: reportVersionId,
      version_number: 1,
    });

    await expect(
      createReport(transaction, { ...baseCreateInput, sources: [] }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a malformed approval id before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      report_number: "GV-RPT-000001",
      version_id: reportVersionId,
      version_number: 1,
    });

    await expect(
      createReport(transaction, { ...baseCreateInput, sources: [{ approvalId: "not-a-uuid" }] }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an empty title before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      report_number: "GV-RPT-000001",
      version_id: reportVersionId,
      version_number: 1,
    });

    await expect(
      createReport(transaction, { ...baseCreateInput, title: "" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an invalid expected version before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      report_id: reportId,
      version_id: reportVersionId,
      version_number: 2,
    });

    await expect(
      saveReportVersion(transaction, {
        applicationSessionId,
        expectedVersion: 0,
        idempotencyKey,
        providerIdentityId,
        reportId,
        sources: baseSources,
        title: "Alpha consultation report v2",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an empty approval reason before the database call", async () => {
    const { query, transaction } = transactionReturning({
      report_id: reportId,
      status: "approved",
      version_number: 1,
    });

    await expect(
      approveReport(transaction, {
        applicationSessionId,
        idempotencyKey,
        providerIdentityId,
        reason: "   ",
        reportId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a malformed report id before the database call", async () => {
    const { query, transaction } = transactionReturning({
      report_id: reportId,
      status: "approved",
      version_number: 1,
    });

    await expect(
      approveReport(transaction, {
        applicationSessionId,
        idempotencyKey,
        providerIdentityId,
        reason: "Clinical content reviewed.",
        reportId: "bad-id",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("reads the current report with its pinned sources intact", async () => {
    const { transaction } = transactionReturning({
      approval_reason: null,
      current_version_id: reportVersionId,
      disclosure_class: "internal",
      report_id: reportId,
      report_number: "GV-RPT-000001",
      sources_snapshot: [
        {
          approval_id: approvalId,
          decided_at: "2026-09-29T10:00:00+00:00",
          decided_by_platform_user_id: providerIdentityId,
          decision_reason: "Approved for report fixture",
          resource_id: "f9000000-0000-4000-8000-000000000006",
          resource_root_id: "f9000000-0000-4000-8000-000000000005",
          resource_type: "measurement_version",
          source_revision: 1,
        },
      ],
      status: "draft",
      supersede_reason: null,
      title: "Alpha consultation report",
      version_number: 1,
    });

    await expect(readReport(transaction, { reportId })).resolves.toEqual({
      approvalReason: null,
      currentVersionId: reportVersionId,
      disclosureClass: "internal",
      reportId,
      reportNumber: "GV-RPT-000001",
      sources: [
        {
          approvalId,
          decidedAt: "2026-09-29T10:00:00+00:00",
          decidedByPlatformUserId: providerIdentityId,
          decisionReason: "Approved for report fixture",
          resourceId: "f9000000-0000-4000-8000-000000000006",
          resourceRootId: "f9000000-0000-4000-8000-000000000005",
          resourceType: "measurement_version",
          sourceRevision: 1,
        },
      ],
      status: "draft",
      supersedeReason: null,
      title: "Alpha consultation report",
      versionNumber: 1,
    });
  });

  it("returns null for an unknown report", async () => {
    const query = vi.fn(() => Promise.resolve({ rows: [] } as unknown as QueryResult));
    const transaction: TenantTransaction = { query };

    await expect(readReport(transaction, { reportId })).resolves.toBeNull();
  });

  it("rejects a malformed stored report", async () => {
    const { transaction } = transactionReturning({
      approval_reason: null,
      current_version_id: reportVersionId,
      disclosure_class: "internal",
      report_id: reportId,
      report_number: "BAD-NUMBER",
      sources_snapshot: [{ approval_id: approvalId }],
      status: "draft",
      supersede_reason: null,
      title: "Alpha consultation report",
      version_number: 1,
    });

    await expect(readReport(transaction, { reportId })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
  });

  it("wraps database failures in a boundary error", async () => {
    const query = vi.fn(() => Promise.reject(new Error("connection lost")));
    const transaction: TenantTransaction = { query };

    await expect(createReport(transaction, baseCreateInput)).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    await expect(
      saveReportVersion(transaction, {
        applicationSessionId,
        expectedVersion: 1,
        idempotencyKey,
        providerIdentityId,
        reportId,
        sources: baseSources,
        title: "Alpha consultation report v2",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      approveReport(transaction, {
        applicationSessionId,
        idempotencyKey,
        providerIdentityId,
        reason: "Clinical content reviewed.",
        reportId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      supersedeReport(transaction, {
        applicationSessionId,
        idempotencyKey,
        providerIdentityId,
        reason: "Superseded by a corrected report.",
        reportId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(readReport(transaction, { reportId })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
  });

  it("exposes the exact report disclosure class vocabulary", () => {
    expect([...REPORT_DISCLOSURE_CLASSES]).toEqual(["internal", "patient_safe"]);
  });
});
