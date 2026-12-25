import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  REPORT_CHECKLIST_RULE_KEY,
  REPORT_CONTENT_PROVENANCES,
  addReportContentBlock,
  approveBuiltReport,
  escapeHtml,
  readReportBuilderPreview,
} from "./report-builder";

import type { QueryResult } from "pg";

const applicationSessionId = "f4000000-0000-4000-8000-000000000001";
const providerIdentityId = "f5000000-0000-4000-8000-000000000001";
const reportId = "f9000000-0000-4000-8000-000000000001";
const reportVersionId = "f9000000-0000-4000-8000-000000000002";
const blockId = "f9000000-0000-4000-8000-000000000005";
const idempotencyKey = "f8000000-0000-4000-8000-000000000001";

function transactionReturning(rows: unknown[]): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const baseBlockInput = {
  applicationSessionId,
  body: "Consultation reviewed; measurements recorded.",
  displayOrder: 0,
  idempotencyKey,
  provenance: "doctor_authored" as const,
  providerIdentityId,
  reportVersionId,
  sectionKind: "summary",
  title: "Consultation summary",
};

const previewJson = {
  approval_reason: null,
  blocks: [
    {
      block_id: blockId,
      body: "Consultation reviewed; measurements recorded.",
      display_order: 0,
      provenance: "doctor_authored",
      section_kind: "summary",
      title: "Consultation summary",
    },
  ],
  checklist: {
    complete: true,
    missing: [],
    present: ["summary", "findings", "measurements", "plan"],
    required: ["summary", "findings", "measurements", "plan"],
    rule_registered: true,
  },
  clinic_branding_snapshot: { clinic_name: "Builder Alpha" },
  disclosure_class: "internal",
  doctor_snapshot: { external_identity_id: "builder-doctor@example.test" },
  report_id: reportId,
  report_number: "GV-RPT-000001",
  status: "draft",
  supersede_reason: null,
  title: "Alpha builder report",
  version_id: reportVersionId,
  version_number: 2,
};

describe("report builder server boundary", () => {
  it("adds a content block through the controlled function", async () => {
    const { query, transaction } = transactionReturning([
      {
        block_id: blockId,
        checklist_complete: false,
        display_order: 0,
        is_new: true,
        report_version_id: reportVersionId,
      },
    ]);

    await expect(addReportContentBlock(transaction, baseBlockInput)).resolves.toEqual({
      blockId,
      checklistComplete: false,
      displayOrder: 0,
      isNew: true,
      reportVersionId,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("add_report_content_block"),
      expect.arrayContaining([
        applicationSessionId,
        providerIdentityId,
        reportVersionId,
        "summary",
        "Consultation summary",
        "Consultation reviewed; measurements recorded.",
        0,
        "doctor_authored",
        idempotencyKey,
      ]),
    );
  });

  it("rejects unsafe markup before the database call", async () => {
    const { query, transaction } = transactionReturning([]);

    await expect(
      addReportContentBlock(transaction, {
        ...baseBlockInput,
        title: "<b>Markup</b>",
      }),
    ).rejects.toEqual(new DatabaseBoundaryError("title must be plain text without markup."));
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an unknown provenance before the database call", async () => {
    const { query, transaction } = transactionReturning([]);

    await expect(
      addReportContentBlock(transaction, {
        ...baseBlockInput,
        provenance: "system_generated" as never,
      }),
    ).rejects.toEqual(new DatabaseBoundaryError("provenance is invalid."));
    expect(query).not.toHaveBeenCalled();
  });

  it("reads the builder preview with blocks and checklist", async () => {
    const { query, transaction } = transactionReturning([{ preview: previewJson }]);

    await expect(readReportBuilderPreview(transaction, { reportId })).resolves.toEqual({
      approvalReason: null,
      blocks: [
        {
          blockId,
          body: "Consultation reviewed; measurements recorded.",
          displayOrder: 0,
          provenance: "doctor_authored",
          sectionKind: "summary",
          title: "Consultation summary",
        },
      ],
      checklist: {
        complete: true,
        missing: [],
        present: ["summary", "findings", "measurements", "plan"],
        required: ["summary", "findings", "measurements", "plan"],
        ruleRegistered: true,
      },
      clinicName: "Builder Alpha",
      disclosureClass: "internal",
      doctorName: "builder-doctor@example.test",
      reportId,
      reportNumber: "GV-RPT-000001",
      status: "draft",
      supersedeReason: null,
      title: "Alpha builder report",
      versionId: reportVersionId,
      versionNumber: 2,
    });

    expect(query).toHaveBeenCalledWith(expect.stringContaining("read_report_builder_preview"), [
      reportId,
    ]);
  });

  it("returns null when the preview is missing", async () => {
    const { transaction } = transactionReturning([{ preview: null }]);

    await expect(readReportBuilderPreview(transaction, { reportId })).resolves.toBeNull();
  });

  it("rejects a malformed report id before the database call", async () => {
    const { query, transaction } = transactionReturning([]);

    await expect(readReportBuilderPreview(transaction, { reportId: "not-a-uuid" })).rejects.toEqual(
      new DatabaseBoundaryError("reportId must be a valid UUID."),
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("approves the exact reviewed version", async () => {
    const readRow = {
      approval_reason: null,
      current_version_id: reportVersionId,
      disclosure_class: "internal",
      report_id: reportId,
      report_number: "GV-RPT-000001",
      sources_snapshot: [
        {
          approval_id: "f9000000-0000-4000-8000-000000000003",
          decided_at: null,
          decided_by_platform_user_id: null,
          decision_reason: null,
          resource_id: "f9000000-0000-4000-8000-000000000013",
          resource_root_id: "f9000000-0000-4000-8000-000000000012",
          resource_type: "measurement_version",
          source_revision: 1,
        },
      ],
      status: "draft",
      supersede_reason: null,
      title: "Alpha builder report",
      version_number: 2,
    };
    const query = vi
      .fn()
      .mockResolvedValueOnce({ rows: [readRow] })
      .mockResolvedValueOnce({
        rows: [{ report_id: reportId, status: "approved", version_number: 2 }],
      });
    const transaction: TenantTransaction = { query };

    await expect(
      approveBuiltReport(transaction, {
        applicationSessionId,
        expectedVersionNumber: 2,
        idempotencyKey,
        providerIdentityId,
        reason: "Version 2 reviewed; content complete.",
        reportId,
      }),
    ).resolves.toEqual({ reportId, status: "approved", versionNumber: 2 });

    expect(query).toHaveBeenNthCalledWith(2, expect.stringContaining("approve_report"), [
      applicationSessionId,
      providerIdentityId,
      reportId,
      "Version 2 reviewed; content complete.",
      idempotencyKey,
    ]);
  });

  it("rejects a stale expected version before the database call", async () => {
    const readRow = {
      approval_reason: null,
      current_version_id: reportVersionId,
      disclosure_class: "internal",
      report_id: reportId,
      report_number: "GV-RPT-000001",
      sources_snapshot: [
        {
          approval_id: "f9000000-0000-4000-8000-000000000003",
          decided_at: null,
          decided_by_platform_user_id: null,
          decision_reason: null,
          resource_id: "f9000000-0000-4000-8000-000000000013",
          resource_root_id: "f9000000-0000-4000-8000-000000000012",
          resource_type: "measurement_version",
          source_revision: 1,
        },
      ],
      status: "draft",
      supersede_reason: null,
      title: "Alpha builder report",
      version_number: 3,
    };
    const query = vi.fn(() => Promise.resolve({ rows: [readRow] } as unknown as QueryResult));
    const transaction: TenantTransaction = { query };

    await expect(
      approveBuiltReport(transaction, {
        applicationSessionId,
        expectedVersionNumber: 2,
        idempotencyKey,
        providerIdentityId,
        reason: "Approving the reviewed version.",
        reportId,
      }),
    ).rejects.toEqual(
      new DatabaseBoundaryError(
        "The report version changed since it was reviewed; approval rejected.",
      ),
    );
    expect(query).toHaveBeenCalledTimes(1);
  });

  it("rejects an empty approval reason before the database call", async () => {
    const { query, transaction } = transactionReturning([]);

    await expect(
      approveBuiltReport(transaction, {
        applicationSessionId,
        expectedVersionNumber: 2,
        idempotencyKey,
        providerIdentityId,
        reason: "   ",
        reportId,
      }),
    ).rejects.toEqual(new DatabaseBoundaryError("reason is invalid."));
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database failures in a boundary error", async () => {
    const query = vi.fn(() => Promise.reject(new Error("connection lost")));
    const transaction: TenantTransaction = { query };

    await expect(addReportContentBlock(transaction, baseBlockInput)).rejects.toEqual(
      new DatabaseBoundaryError("Failed to add the report content block."),
    );
  });

  it("exposes the exact content provenance vocabulary", () => {
    expect(REPORT_CONTENT_PROVENANCES).toEqual(["doctor_authored", "ai_proposal_reference"]);
  });

  it("names the versioned checklist rule key", () => {
    expect(REPORT_CHECKLIST_RULE_KEY).toBe("report-content-checklist-v1");
  });

  it("escapes HTML special characters", () => {
    expect(escapeHtml("<b>&\"'</b>")).toBe("&lt;b&gt;&amp;&quot;&#39;&lt;/b&gt;");
  });
});
