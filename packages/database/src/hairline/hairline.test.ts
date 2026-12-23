import { describe, expect, it, vi } from "vitest";

import {
  HAIRLINE_ILLUSTRATIVE_LABEL,
  readHairlineDesign,
  saveHairlineDesign,
  submitHairlineDesignForApproval,
  undoHairlineDesign,
  type TenantTransaction,
} from "../index";
import { DatabaseBoundaryError } from "../server";

import type { QueryResult } from "pg";

const applicationSessionId = "e4000000-0000-4000-8000-000000000001";
const providerIdentityId = "e5000000-0000-4000-8000-000000000001";
const clinicId = "e2000000-0000-4000-8000-000000000001";
const consultationId = "e6000000-0000-4000-8000-000000000001";
const designId = "e9000000-0000-4000-8000-000000000001";
const designVersionId = "e9000000-0000-4000-8000-000000000002";
const idempotencyKey = "e8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const baseInput = {
  applicationSessionId,
  consultationId,
  designId,
  designLabel: "Frontal design A",
  designOptions: { foreheadProfile: "rounded" as const, templeClosure: "conservative" as const },
  existingLinePoints: [{ x: 0.2, y: 0.55 }],
  expectedRevision: 1,
  idempotencyKey,
  landmarks: ["glabella", "mid_frontal"] as const,
  proposedLinePoints: [{ x: 0.24, y: 0.48 }],
  providerIdentityId,
};

describe("hairline domain server boundary", () => {
  it("saves a design version through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      design_id: designId,
      is_new: true,
      revision: 2,
      version_id: designVersionId,
    });

    await expect(saveHairlineDesign(transaction, baseInput)).resolves.toEqual({
      designId,
      designVersionId,
      isNew: true,
      revision: 2,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("save_hairline_design"),
      expect.arrayContaining([
        applicationSessionId,
        providerIdentityId,
        consultationId,
        designId,
        "Frontal design A",
        idempotencyKey,
      ]),
    );
  });

  it("rejects an empty proposed line before the database call", async () => {
    const { transaction } = transactionReturning({
      design_id: designId,
      is_new: true,
      revision: 1,
      version_id: designVersionId,
    });

    await expect(
      saveHairlineDesign(transaction, { ...baseInput, proposedLinePoints: [] }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("rejects an out-of-range control point before the database call", async () => {
    const { transaction } = transactionReturning({
      design_id: designId,
      is_new: true,
      revision: 1,
      version_id: designVersionId,
    });

    await expect(
      saveHairlineDesign(transaction, {
        ...baseInput,
        proposedLinePoints: [{ x: 1.4, y: 0.5 }],
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("rejects an unknown landmark before the database call", async () => {
    const { transaction } = transactionReturning({
      design_id: designId,
      is_new: true,
      revision: 1,
      version_id: designVersionId,
    });

    await expect(
      saveHairlineDesign(transaction, {
        ...baseInput,
        landmarks: ["nose_tip"] as unknown as typeof baseInput.landmarks,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("rejects an unknown design option before the database call", async () => {
    const { transaction } = transactionReturning({
      design_id: designId,
      is_new: true,
      revision: 1,
      version_id: designVersionId,
    });

    await expect(
      saveHairlineDesign(transaction, {
        ...baseInput,
        designOptions: { foreheadProfile: "spiky" } as unknown as typeof baseInput.designOptions,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("undoes a design through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      design_id: designId,
      is_new: true,
      revision: 3,
      version_id: designVersionId,
    });

    await expect(
      undoHairlineDesign(transaction, {
        applicationSessionId,
        designId,
        idempotencyKey,
        providerIdentityId,
      }),
    ).resolves.toEqual({
      designId,
      designVersionId,
      isNew: true,
      revision: 3,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("undo_hairline_design"),
      expect.arrayContaining([applicationSessionId, providerIdentityId, designId, idempotencyKey]),
    );
  });

  it("reads the current design with its illustrative label intact", async () => {
    const { query, transaction } = transactionReturning({
      coordinate_frame: "hairline.design-frame-v1",
      design_id: designId,
      design_label: "Frontal design A",
      design_method: "manual_draw",
      design_options: { forehead_profile: "rounded", temple_closure: "conservative" },
      existing_line_points: [{ x: 0.2, y: 0.55 }],
      illustrative_label: HAIRLINE_ILLUSTRATIVE_LABEL,
      is_undo: false,
      landmarks: ["glabella", "mid_frontal"],
      proposed_line_points: [{ x: 0.24, y: 0.48 }],
      revision: 2,
      source_measurement_version_id: null,
      source_region_version_id: null,
      version_count: "2",
    });

    const model = await readHairlineDesign(transaction, designId);

    expect(model).toMatchObject({
      designId,
      designLabel: "Frontal design A",
      designMethod: "manual_draw",
      illustrativeLabel: HAIRLINE_ILLUSTRATIVE_LABEL,
      isUndo: false,
      revision: 2,
      versionCount: 2,
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("hairline_design"), [designId]);
  });

  it("refuses a design whose illustrative label is missing", async () => {
    const { transaction } = transactionReturning({
      coordinate_frame: "hairline.design-frame-v1",
      design_id: designId,
      design_label: "Frontal design A",
      design_method: "manual_draw",
      design_options: {},
      existing_line_points: [],
      illustrative_label: "Some other label",
      is_undo: false,
      landmarks: ["glabella"],
      proposed_line_points: [{ x: 0.24, y: 0.48 }],
      revision: 1,
      source_measurement_version_id: null,
      source_region_version_id: null,
      version_count: "1",
    });

    await expect(readHairlineDesign(transaction, designId)).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
  });

  it("submits the design version as a hairline_design_version approval resource", async () => {
    const { query, transaction } = transactionReturning({
      approval_id: "a7000000-0000-4000-8000-000000000001",
      approval_status: "submitted",
      is_new: true,
    });

    await submitHairlineDesignForApproval(transaction, {
      applicationSessionId,
      clinicId,
      dependencyRevisions: { region_revision: 5, measurement_revision: 2 },
      designId,
      designVersionId,
      idempotencyKey,
      revision: 2,
    });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("submit_approval"),
      expect.arrayContaining([
        applicationSessionId,
        clinicId,
        "hairline_design_version",
        designId,
        designVersionId,
        2,
      ]),
    );
  });

  it("wraps database failures in a boundary error", async () => {
    const query = vi.fn(() => Promise.reject(new Error("synthetic database failure")));
    const transaction: TenantTransaction = { query };

    await expect(saveHairlineDesign(transaction, baseInput)).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    await expect(
      undoHairlineDesign(transaction, {
        applicationSessionId,
        designId,
        idempotencyKey,
        providerIdentityId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
