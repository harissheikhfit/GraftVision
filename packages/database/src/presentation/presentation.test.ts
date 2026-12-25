import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  PRESENTATION_ITEM_KINDS,
  readPresentationManifest,
  savePresentationManifest,
} from "./presentation";

import type { QueryResult } from "pg";

const applicationSessionId = "e4000000-0000-4000-8000-000000000001";
const providerIdentityId = "e5000000-0000-4000-8000-000000000001";
const consultationId = "e6000000-0000-4000-8000-000000000001";
const manifestId = "e9000000-0000-4000-8000-000000000001";
const manifestVersionId = "e9000000-0000-4000-8000-000000000002";
const approvalId = "e9000000-0000-4000-8000-000000000003";
const secondApprovalId = "e9000000-0000-4000-8000-000000000004";
const idempotencyKey = "e8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const baseItem = {
  approvalId,
  displayOrder: 0,
  itemKind: "hairline_design_version" as const,
  label: "Approved hairline v1",
};

const baseInput = {
  applicationSessionId,
  consultationId,
  expectedRevision: 0,
  idempotencyKey,
  items: [
    baseItem,
    {
      approvalId: secondApprovalId,
      displayOrder: 1,
      itemKind: "measurement_version" as const,
      label: "Approved measurement v1",
    },
  ],
  manifestLabel: "Alpha visit manifest",
  providerIdentityId,
};

describe("presentation manifest server boundary", () => {
  it("saves a manifest version through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await expect(savePresentationManifest(transaction, baseInput)).resolves.toEqual({
      isNew: true,
      manifestId,
      manifestVersionId,
      revision: 1,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("save_presentation_manifest"),
      expect.arrayContaining([
        applicationSessionId,
        providerIdentityId,
        consultationId,
        null,
        "Alpha visit manifest",
        expect.stringContaining("hairline_design_version"),
        0,
        idempotencyKey,
      ]),
    );
  });

  it("dispatches the items as ordered snake_case jsonb", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await savePresentationManifest(transaction, baseInput);

    const dispatchedCall = query.mock.calls[0] as unknown[] | undefined;
    const dispatchedArgs = dispatchedCall?.[1] as unknown[];
    const payload = dispatchedArgs[5] as string;
    expect(JSON.parse(payload)).toEqual([
      {
        approval_id: approvalId,
        display_order: 0,
        item_kind: "hairline_design_version",
        label: "Approved hairline v1",
      },
      {
        approval_id: secondApprovalId,
        display_order: 1,
        item_kind: "measurement_version",
        label: "Approved measurement v1",
      },
    ]);
  });

  it("rejects empty items before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await expect(
      savePresentationManifest(transaction, { ...baseInput, items: [] }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an unknown item kind before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await expect(
      savePresentationManifest(transaction, {
        ...baseInput,
        items: [{ ...baseItem, itemKind: "draft_note" } as unknown as typeof baseItem],
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a duplicate display order before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await expect(
      savePresentationManifest(transaction, {
        ...baseInput,
        items: [baseItem, { ...baseItem, approvalId: secondApprovalId }],
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a malformed approval id before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await expect(
      savePresentationManifest(transaction, {
        ...baseInput,
        items: [{ ...baseItem, approvalId: "not-a-uuid" }],
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an empty label before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await expect(
      savePresentationManifest(transaction, {
        ...baseInput,
        items: [{ ...baseItem, label: "" }],
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a malformed manifest id before the database call", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      manifest_id: manifestId,
      revision: 1,
      version_id: manifestVersionId,
    });

    await expect(
      savePresentationManifest(transaction, { ...baseInput, manifestId: "bad-id" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("reads the current manifest with its items intact", async () => {
    const { transaction } = transactionReturning({
      items: [
        {
          approval_id: approvalId,
          display_order: 0,
          item_kind: "hairline_design_version",
          label: "Approved hairline v1",
        },
      ],
      manifest_id: manifestId,
      manifest_label: "Alpha visit manifest",
      revision: 2,
      version_number: 2,
    });

    await expect(readPresentationManifest(transaction, { manifestId })).resolves.toEqual({
      items: [baseItem],
      manifestId,
      manifestLabel: "Alpha visit manifest",
      revision: 2,
      versionNumber: 2,
    });
  });

  it("returns null for an unknown manifest", async () => {
    const query = vi.fn(() => Promise.resolve({ rows: [] } as unknown as QueryResult));
    const transaction: TenantTransaction = { query };

    await expect(readPresentationManifest(transaction, { manifestId })).resolves.toBeNull();
  });

  it("wraps database failures in a boundary error", async () => {
    const query = vi.fn(() => Promise.reject(new Error("connection lost")));
    const transaction: TenantTransaction = { query };

    await expect(savePresentationManifest(transaction, baseInput)).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    await expect(readPresentationManifest(transaction, { manifestId })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
  });

  it("exposes the exact presentation item kind vocabulary", () => {
    expect([...PRESENTATION_ITEM_KINDS]).toEqual([
      "graft_plan_version",
      "measurement_version",
      "hairline_design_version",
      "report_version",
    ]);
  });
});
