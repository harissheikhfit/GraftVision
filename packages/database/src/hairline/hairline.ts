import "server-only";

import { submitApproval, type ApprovalResult } from "../approval/approval";
import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * HAIRLINE-001 — versioned manual hairline design domain boundary.
 *
 * Manual-only: this boundary never accepts or emits AI-generated hairline
 * geometry (AI-PLAN-003 is a separate prototype and is untouched here). Every
 * design version carries the illustrative label so the design can never be
 * mistaken for a prediction of outcome.
 */

export const HAIRLINE_ILLUSTRATIVE_LABEL = "Illustrative design aid — not a prediction of outcome.";

export const HAIRLINE_COORDINATE_FRAME = "hairline.design-frame-v1";

export const HAIRLINE_LANDMARK_CODES = [
  "glabella",
  "mid_frontal",
  "left_frontal",
  "right_frontal",
  "left_temporal_peak",
  "right_temporal_peak",
  "left_temple",
  "right_temple",
] as const;

export type HairlineLandmarkCode = (typeof HAIRLINE_LANDMARK_CODES)[number];

export const HAIRLINE_FOREHEAD_PROFILES = ["rounded", "straight", "m_shape"] as const;
export type HairlineForeheadProfile = (typeof HAIRLINE_FOREHEAD_PROFILES)[number];

export const HAIRLINE_TEMPLE_CLOSURES = ["conservative", "moderate", "full"] as const;
export type HairlineTempleClosure = (typeof HAIRLINE_TEMPLE_CLOSURES)[number];

export interface HairlineControlPoint {
  readonly x: number;
  readonly y: number;
}

export interface HairlineDesignOptions {
  readonly foreheadProfile?: HairlineForeheadProfile;
  readonly templeClosure?: HairlineTempleClosure;
  readonly designNote?: string;
}

export interface SaveHairlineDesignInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly consultationId: string;
  readonly designId?: string;
  readonly designLabel: string;
  readonly existingLinePoints: readonly HairlineControlPoint[];
  readonly proposedLinePoints: readonly HairlineControlPoint[];
  readonly landmarks: readonly HairlineLandmarkCode[];
  readonly designOptions: HairlineDesignOptions;
  readonly sourceRegionVersionId?: string;
  readonly sourceMeasurementVersionId?: string;
  readonly expectedRevision: number;
  readonly idempotencyKey: string;
}

export interface SaveHairlineDesignResult {
  readonly designId: string;
  readonly designVersionId: string;
  readonly revision: number;
  readonly isNew: boolean;
}

export interface UndoHairlineDesignInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly designId: string;
  readonly idempotencyKey: string;
}

export interface HairlineDesignReadModel {
  readonly designId: string;
  readonly designLabel: string;
  readonly revision: number;
  readonly versionCount: number;
  readonly coordinateFrame: string;
  readonly designMethod: "manual_draw";
  readonly existingLinePoints: readonly HairlineControlPoint[];
  readonly proposedLinePoints: readonly HairlineControlPoint[];
  readonly landmarks: readonly HairlineLandmarkCode[];
  readonly designOptions: HairlineDesignOptions;
  readonly sourceRegionVersionId: string | null;
  readonly sourceMeasurementVersionId: string | null;
  readonly illustrativeLabel: string;
  readonly isUndo: boolean;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const landmarkSet = new Set<string>(HAIRLINE_LANDMARK_CODES);
const foreheadProfileSet = new Set<string>(HAIRLINE_FOREHEAD_PROFILES);
const templeClosureSet = new Set<string>(HAIRLINE_TEMPLE_CLOSURES);

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertOptionalUuid(value: string | undefined, name: string): void {
  if (value !== undefined) {
    assertUuid(value, name);
  }
}

function assertUnitCoordinate(value: number, name: string): void {
  if (!Number.isFinite(value) || value < 0 || value > 1) {
    throw new DatabaseBoundaryError(`${name} must be a number in [0, 1].`);
  }
}

function assertControlPoints(
  points: readonly HairlineControlPoint[],
  name: string,
  required: boolean,
): void {
  if (required && points.length === 0) {
    throw new DatabaseBoundaryError(`${name} requires at least one control point.`);
  }
  for (const [index, point] of points.entries()) {
    assertUnitCoordinate(point.x, `${name}[${index}].x`);
    assertUnitCoordinate(point.y, `${name}[${index}].y`);
  }
}

function assertLandmarks(landmarks: readonly HairlineLandmarkCode[]): void {
  if (landmarks.length === 0) {
    throw new DatabaseBoundaryError("landmarks requires at least one landmark.");
  }
  for (const code of landmarks) {
    if (!landmarkSet.has(code)) {
      throw new DatabaseBoundaryError(`Unknown hairline landmark "${code}".`);
    }
  }
}

function assertDesignOptions(options: HairlineDesignOptions): void {
  if (options.foreheadProfile !== undefined && !foreheadProfileSet.has(options.foreheadProfile)) {
    throw new DatabaseBoundaryError("Unknown forehead profile option.");
  }
  if (options.templeClosure !== undefined && !templeClosureSet.has(options.templeClosure)) {
    throw new DatabaseBoundaryError("Unknown temple closure option.");
  }
  if (
    options.designNote !== undefined &&
    (options.designNote.trim().length === 0 || options.designNote.length > 500)
  ) {
    throw new DatabaseBoundaryError("designNote is invalid.");
  }
}

function validateSaveInput(input: SaveHairlineDesignInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  assertOptionalUuid(input.designId, "designId");
  assertOptionalUuid(input.sourceRegionVersionId, "sourceRegionVersionId");
  assertOptionalUuid(input.sourceMeasurementVersionId, "sourceMeasurementVersionId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!input.designLabel || input.designLabel.length > 120) {
    throw new DatabaseBoundaryError("designLabel is invalid.");
  }
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 0) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  assertControlPoints(input.existingLinePoints, "existingLinePoints", false);
  assertControlPoints(input.proposedLinePoints, "proposedLinePoints", true);
  assertLandmarks(input.landmarks);
  assertDesignOptions(input.designOptions);
}

function toOptionJsonb(options: HairlineDesignOptions): string {
  return JSON.stringify({
    ...(options.foreheadProfile === undefined ? {} : { forehead_profile: options.foreheadProfile }),
    ...(options.templeClosure === undefined ? {} : { temple_closure: options.templeClosure }),
    ...(options.designNote === undefined ? {} : { design_note: options.designNote }),
  });
}

export async function saveHairlineDesign(
  tx: TenantTransaction,
  input: SaveHairlineDesignInput,
): Promise<SaveHairlineDesignResult> {
  validateSaveInput(input);

  try {
    const { rows } = await tx.query<{
      design_id: string;
      version_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.save_hairline_design($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::text, $6::jsonb, $7::jsonb, $8::jsonb, $9::jsonb, $10::uuid, $11::uuid, $12::integer, $13::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.consultationId,
        input.designId ?? null,
        input.designLabel,
        JSON.stringify(input.existingLinePoints),
        JSON.stringify(input.proposedLinePoints),
        JSON.stringify(input.landmarks),
        toOptionJsonb(input.designOptions),
        input.sourceRegionVersionId ?? null,
        input.sourceMeasurementVersionId ?? null,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );

    if (!rows[0] || !uuidPattern.test(rows[0].design_id) || !uuidPattern.test(rows[0].version_id)) {
      throw new DatabaseBoundaryError("Failed to save the hairline design.");
    }
    return {
      designId: rows[0].design_id,
      designVersionId: rows[0].version_id,
      revision: rows[0].revision,
      isNew: rows[0].is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to save the hairline design.");
  }
}

export async function undoHairlineDesign(
  tx: TenantTransaction,
  input: UndoHairlineDesignInput,
): Promise<SaveHairlineDesignResult> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.designId, "designId");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      design_id: string;
      version_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.undo_hairline_design($1::uuid, $2::uuid, $3::uuid, $4::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.designId, input.idempotencyKey],
    );

    if (!rows[0] || !uuidPattern.test(rows[0].design_id) || !uuidPattern.test(rows[0].version_id)) {
      throw new DatabaseBoundaryError("Failed to undo the hairline design.");
    }
    return {
      designId: rows[0].design_id,
      designVersionId: rows[0].version_id,
      revision: rows[0].revision,
      isNew: rows[0].is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to undo the hairline design.");
  }
}

interface HairlineDesignReadRow {
  readonly design_id: string;
  readonly design_label: string;
  readonly revision: number;
  readonly version_count: string;
  readonly coordinate_frame: string;
  readonly design_method: string;
  readonly existing_line_points: readonly HairlineControlPoint[];
  readonly proposed_line_points: readonly HairlineControlPoint[];
  readonly landmarks: readonly HairlineLandmarkCode[];
  readonly design_options: {
    readonly forehead_profile?: HairlineForeheadProfile;
    readonly temple_closure?: HairlineTempleClosure;
    readonly design_note?: string;
  };
  readonly source_region_version_id: string | null;
  readonly source_measurement_version_id: string | null;
  readonly illustrative_label: string;
  readonly is_undo: boolean;
}

/**
 * Server-side read projection for the current hairline design version.
 * Geometry is carried verbatim from the controlled tables; no patient
 * identifiers leave the boundary.
 */
export async function readHairlineDesign(
  tx: TenantTransaction,
  designId: string,
): Promise<HairlineDesignReadModel | null> {
  assertUuid(designId, "designId");

  try {
    const { rows } = await tx.query<HairlineDesignReadRow>(
      `select d.id as design_id, d.design_label, d.revision,
              (select count(*) from public.hairline_design_version v where v.hairline_design_id = d.id) as version_count,
              v.coordinate_frame, v.design_method,
              v.existing_line_points, v.proposed_line_points, v.landmarks, v.design_options,
              v.source_region_version_id, v.source_measurement_version_id,
              v.illustrative_label, v.is_undo
         from public.hairline_design d
         join public.hairline_design_version v on v.id = d.current_version_id
        where d.id = $1::uuid`,
      [designId],
    );

    const row = rows[0];
    if (!row) {
      return null;
    }
    if (row.design_method !== "manual_draw") {
      throw new DatabaseBoundaryError("Unexpected hairline design method.");
    }
    if (row.illustrative_label !== HAIRLINE_ILLUSTRATIVE_LABEL) {
      throw new DatabaseBoundaryError("Hairline design is missing its illustrative label.");
    }

    return {
      designId: row.design_id,
      designLabel: row.design_label,
      revision: row.revision,
      versionCount: Number(row.version_count),
      coordinateFrame: row.coordinate_frame,
      designMethod: "manual_draw",
      existingLinePoints: row.existing_line_points,
      proposedLinePoints: row.proposed_line_points,
      landmarks: row.landmarks,
      designOptions: {
        ...(row.design_options.forehead_profile === undefined
          ? {}
          : { foreheadProfile: row.design_options.forehead_profile }),
        ...(row.design_options.temple_closure === undefined
          ? {}
          : { templeClosure: row.design_options.temple_closure }),
        ...(row.design_options.design_note === undefined
          ? {}
          : { designNote: row.design_options.design_note }),
      },
      sourceRegionVersionId: row.source_region_version_id,
      sourceMeasurementVersionId: row.source_measurement_version_id,
      illustrativeLabel: row.illustrative_label,
      isUndo: row.is_undo,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the hairline design.");
  }
}

export interface SubmitHairlineDesignApprovalInput {
  readonly applicationSessionId: string;
  readonly clinicId: string;
  readonly patientId?: string;
  readonly designId: string;
  readonly designVersionId: string;
  readonly revision: number;
  readonly dependencyRevisions?: Record<string, number>;
  readonly idempotencyKey: string;
}

/**
 * Wires the manual hairline design domain into the APPROVAL-002 approval
 * domain: a hairline design version is submitted as a
 * `hairline_design_version` resource with the exact source revision and
 * pinned dependency revisions. Finality stays with the approval record;
 * this function never approves anything.
 */
export async function submitHairlineDesignForApproval(
  tx: TenantTransaction,
  input: SubmitHairlineDesignApprovalInput,
): Promise<ApprovalResult> {
  assertUuid(input.designId, "designId");
  assertUuid(input.designVersionId, "designVersionId");
  if (!Number.isInteger(input.revision) || input.revision < 1) {
    throw new DatabaseBoundaryError("revision must be a positive integer.");
  }

  return submitApproval(tx, {
    applicationSessionId: input.applicationSessionId,
    clinicId: input.clinicId,
    ...(input.patientId === undefined ? {} : { patientId: input.patientId }),
    ...(input.dependencyRevisions === undefined
      ? {}
      : { dependencyRevisions: input.dependencyRevisions }),
    idempotencyKey: input.idempotencyKey,
    resourceId: input.designVersionId,
    resourceRootId: input.designId,
    resourceType: "hairline_design_version",
    sourceRevision: input.revision,
  });
}
