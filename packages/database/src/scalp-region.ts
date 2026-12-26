import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "./server";

export const SCALP_REGION_CODES = [
  "frontal_recipient_region",
  "mid_scalp_region",
  "crown_region",
  "left_temporal_region",
  "right_temporal_region",
  "donor_rear_region",
  "donor_left_region",
  "donor_right_region",
  "exclusion_region",
] as const;

export type ScalpRegionCode = (typeof SCALP_REGION_CODES)[number];
export type ScalpRegionSourceKind = "model" | "image" | "manual";
export type ScalpRegionStatus = "draft" | "review";
export type ScalpRegionAuthoringMethod = "manual_draw" | "doctor_corrected";
export type ScalpRegionCoordinateFrame =
  | "graftvision-model-normalization-v1"
  | "graftvision-image-coordinate-v1"
  | "graftvision-manual-relative-v1";

export interface ScalpRegionBoundaryPoint {
  id: string;
  order_index: number;
  x: number;
  y: number;
  z: number;
}

export interface SaveScalpRegionInput {
  applicationSessionId: string;
  providerIdentityId: string;
  consultationId: string;
  regionId?: string;
  regionCode: ScalpRegionCode;
  sourceKind: ScalpRegionSourceKind;
  sourceReferenceId?: string;
  sourceRevision?: number;
  coordinateFrameVersion: ScalpRegionCoordinateFrame;
  authoringMethod: ScalpRegionAuthoringMethod;
  regionStatus: ScalpRegionStatus;
  boundaryPoints: ScalpRegionBoundaryPoint[];
  expectedRevision: number;
  idempotencyKey: string;
}

export interface SaveScalpRegionResult {
  regionId: string;
  regionVersionId: string;
  revision: number;
  isNew: boolean;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function validateInput(input: SaveScalpRegionInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  if (input.regionId) assertUuid(input.regionId, "regionId");
  if (input.sourceReferenceId) assertUuid(input.sourceReferenceId, "sourceReferenceId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 0) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (
    input.sourceRevision !== undefined &&
    (!Number.isInteger(input.sourceRevision) || input.sourceRevision < 1)
  ) {
    throw new DatabaseBoundaryError("sourceRevision is invalid.");
  }
  if (input.boundaryPoints.length < 4 || input.boundaryPoints.length > 128) {
    throw new DatabaseBoundaryError("boundaryPoints are invalid.");
  }
  const orderIndexes = input.boundaryPoints.map((point) => point.order_index);
  const pointIds = input.boundaryPoints.map((point) => point.id);
  if (
    orderIndexes.some((orderIndex) => !Number.isInteger(orderIndex)) ||
    new Set(orderIndexes).size !== orderIndexes.length ||
    Math.min(...orderIndexes) !== 0 ||
    Math.max(...orderIndexes) !== orderIndexes.length - 1 ||
    pointIds.some((id) => !uuidPattern.test(id)) ||
    new Set(pointIds).size !== pointIds.length ||
    input.boundaryPoints.some(
      ({ x, y, z }) =>
        ![x, y, z].every(Number.isFinite) ||
        [x, y, z].some((coordinate) => coordinate < -2 || coordinate > 2),
    )
  ) {
    throw new DatabaseBoundaryError("boundaryPoints are invalid.");
  }
}

export async function saveScalpRegion(
  tx: TenantTransaction,
  input: SaveScalpRegionInput,
): Promise<SaveScalpRegionResult> {
  validateInput(input);
  const { rows } = await tx.query<{
    region_id: string;
    region_version_id: string;
    revision: number;
    is_new: boolean;
  }>(
    "select * from graftvision_private.save_scalp_region($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::text, $6::text, $7::uuid, $8::integer, $9::text, $10::text, $11::text, $12::jsonb, $13::integer, $14::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.consultationId,
      input.regionId ?? null,
      input.regionCode,
      input.sourceKind,
      input.sourceReferenceId ?? null,
      input.sourceRevision ?? null,
      input.coordinateFrameVersion,
      input.authoringMethod,
      input.regionStatus,
      JSON.stringify(input.boundaryPoints),
      input.expectedRevision,
      input.idempotencyKey,
    ],
  );

  if (!rows[0]) throw new DatabaseBoundaryError("Failed to save scalp region.");
  return {
    regionId: rows[0].region_id,
    regionVersionId: rows[0].region_version_id,
    revision: rows[0].revision,
    isNew: rows[0].is_new,
  };
}

export interface ScalpRegionReadRow {
  regionId: string;
  regionCode: ScalpRegionCode;
  revision: number;
  lifecycleState: "active" | "superseded" | "archived";
  currentVersionId: string;
  versionNumber: number;
  regionStatus: "draft" | "review" | "approved" | "rejected" | "superseded";
  sourceKind: ScalpRegionSourceKind;
  sourceReferenceId: string | null;
  sourceRevision: number | null;
  coordinateFrameVersion: ScalpRegionCoordinateFrame;
  authoringMethod: ScalpRegionAuthoringMethod;
  boundaryPoints: ScalpRegionBoundaryPoint[];
  geometryStatus: "valid" | "invalidated";
  createdAt: string;
  updatedAt: string;
}

/**
 * REGION-002: read the current version of every region for a consultation.
 * Doctor-only (assigned verified doctor), tenant-scoped, read-only — the
 * editor loads saved regions through this boundary for edit/move/hide/
 * delete/submit. Returns rows ordered by region code.
 */
export async function readScalpRegions(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    consultationId: string;
  },
): Promise<readonly ScalpRegionReadRow[]> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  const { rows } = await tx.query<{
    region_id: string;
    region_code: string;
    revision: number;
    lifecycle_state: string;
    current_version_id: string;
    version_number: number;
    region_status: string;
    source_kind: string;
    source_reference_id: string | null;
    source_revision: number | null;
    coordinate_frame_version: string;
    authoring_method: string;
    boundary_points: ScalpRegionBoundaryPoint[];
    geometry_status: string;
    created_at: Date;
    updated_at: Date;
  }>("select * from graftvision_private.read_scalp_regions($1::uuid, $2::uuid, $3::uuid)", [
    input.applicationSessionId,
    input.providerIdentityId,
    input.consultationId,
  ]);
  return rows.map((row) => ({
    regionId: row.region_id,
    regionCode: row.region_code as ScalpRegionCode,
    revision: row.revision,
    lifecycleState: row.lifecycle_state as ScalpRegionReadRow["lifecycleState"],
    currentVersionId: row.current_version_id,
    versionNumber: row.version_number,
    regionStatus: row.region_status as ScalpRegionReadRow["regionStatus"],
    sourceKind: row.source_kind as ScalpRegionSourceKind,
    sourceReferenceId: row.source_reference_id,
    sourceRevision: row.source_revision,
    coordinateFrameVersion: row.coordinate_frame_version as ScalpRegionCoordinateFrame,
    authoringMethod: row.authoring_method as ScalpRegionAuthoringMethod,
    boundaryPoints: row.boundary_points,
    geometryStatus: row.geometry_status as ScalpRegionReadRow["geometryStatus"],
    createdAt: row.created_at.toISOString(),
    updatedAt: row.updated_at.toISOString(),
  }));
}

export const SCALP_REGION_ARCHIVE_REASON_CODES = [
  "marked_in_error",
  "duplicate_region",
  "excluded_from_plan",
  "administrative_cleanup",
  "other_controlled",
] as const;

export const SCALP_REGION_RESTORE_REASON_CODES = [
  "archived_in_error",
  "reinstated_to_plan",
  "administrative_restore",
] as const;

export type ScalpRegionLifecycleState = "active" | "archived";
export type ScalpRegionArchiveReasonCode = (typeof SCALP_REGION_ARCHIVE_REASON_CODES)[number];
export type ScalpRegionRestoreReasonCode = (typeof SCALP_REGION_RESTORE_REASON_CODES)[number];

export interface TransitionScalpRegionLifecycleInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly regionId: string;
  readonly expectedRevision: number;
  readonly targetState: ScalpRegionLifecycleState;
  readonly reasonCode: ScalpRegionArchiveReasonCode | ScalpRegionRestoreReasonCode;
  readonly idempotencyKey: string;
}

export interface ScalpRegionLifecycleProjection {
  readonly regionId: string;
  readonly lifecycleState: ScalpRegionLifecycleState;
  readonly revision: number;
}

export interface ScalpRegionLifecycleEvent {
  readonly historyId: string;
  readonly previousState: ScalpRegionLifecycleState;
  readonly newState: ScalpRegionLifecycleState;
  readonly previousRevision: number;
  readonly newRevision: number;
  readonly reasonCode: string;
  readonly actorReference: string;
  readonly occurredAt: string;
  readonly auditReferenceId: string | null;
}

/**
 * DELETE-001: controlled region archive/restore. Only the consultation's
 * assigned verified doctor may transition a region; transitions are
 * revision-pinned, idempotent, and audited (region.archive / region.restore).
 * Archive never deletes: region versions and graft-plan version pins stay
 * intact and the transition is reversible.
 */
export async function transitionScalpRegionLifecycle(
  tx: TenantTransaction,
  input: TransitionScalpRegionLifecycleInput,
): Promise<ScalpRegionLifecycleProjection> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.regionId, "regionId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!Number.isSafeInteger(input.expectedRevision) || input.expectedRevision < 0) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  const allowedReasons =
    input.targetState === "archived"
      ? SCALP_REGION_ARCHIVE_REASON_CODES
      : SCALP_REGION_RESTORE_REASON_CODES;
  if (!(allowedReasons as readonly string[]).includes(input.reasonCode)) {
    throw new DatabaseBoundaryError("reasonCode is invalid.");
  }
  const { rows } = await tx.query<{
    region_id: string;
    lifecycle_state: ScalpRegionLifecycleState;
    revision: number;
  }>(
    "select * from graftvision_private.transition_scalp_region_lifecycle($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::text, $7::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.regionId,
      input.expectedRevision,
      input.targetState,
      input.reasonCode,
      input.idempotencyKey,
    ],
  );
  if (!rows[0]) throw new DatabaseBoundaryError("Failed to transition region lifecycle.");
  return {
    regionId: rows[0].region_id,
    lifecycleState: rows[0].lifecycle_state,
    revision: rows[0].revision,
  };
}

/**
 * DELETE-001: archive/restore timeline for one region. Same
 * assigned-verified-doctor gate as the transition; actor identity is masked.
 */
export async function listScalpRegionLifecycleEvents(
  tx: TenantTransaction,
  input: {
    readonly applicationSessionId: string;
    readonly providerIdentityId: string;
    readonly regionId: string;
  },
): Promise<readonly ScalpRegionLifecycleEvent[]> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.regionId, "regionId");
  const { rows } = await tx.query<{
    history_id: string;
    previous_state: ScalpRegionLifecycleState;
    new_state: ScalpRegionLifecycleState;
    previous_revision: number;
    new_revision: number;
    reason_code: string;
    actor_reference: string;
    occurred_at: Date;
    audit_reference_id: string | null;
  }>(
    "select * from graftvision_private.list_scalp_region_lifecycle_events($1::uuid, $2::uuid, $3::uuid)",
    [input.applicationSessionId, input.providerIdentityId, input.regionId],
  );
  return rows.map((row) => ({
    historyId: row.history_id,
    previousState: row.previous_state,
    newState: row.new_state,
    previousRevision: row.previous_revision,
    newRevision: row.new_revision,
    reasonCode: row.reason_code,
    actorReference: row.actor_reference,
    occurredAt: row.occurred_at.toISOString(),
    auditReferenceId: row.audit_reference_id,
  }));
}
