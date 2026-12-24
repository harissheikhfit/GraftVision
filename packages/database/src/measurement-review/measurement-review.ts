import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * MEASURE-002 — server-only boundary over the measurement review lifecycle:
 * preliminary -> final_candidate submission, review list with source labels,
 * and staleness invalidation for final candidates whose source versions were
 * superseded. Formal clinical approval stays in the approval domain.
 */

export type MeasurementReviewSourceKind = "region_version" | "measurement_version";

export interface SubmitMeasurementForReviewInput {
  applicationSessionId: string;
  providerIdentityId: string;
  measurementId: string;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface SubmitMeasurementForReviewResult {
  measurementId: string;
  measurementVersionId: string;
  revision: number;
  isNew: boolean;
}

export interface InvalidateMeasurementCandidatesInput {
  applicationSessionId: string;
  providerIdentityId: string;
  consultationId: string;
  sourceKind: MeasurementReviewSourceKind;
  sourceVersionId: string;
  reason: string;
  idempotencyKey: string;
}

export interface InvalidateMeasurementCandidatesResult {
  invalidatedCount: number;
  isNew: boolean;
}

export interface MeasurementReviewListRow {
  measurementId: string;
  versionNumber: number;
  kind: string;
  valueNumeric: string | null;
  valueMin: string | null;
  valueMax: string | null;
  unitCode: string;
  unitLabel: string;
  methodCode: string;
  methodVersion: string | null;
  sourceKind: string;
  sourceLabel: string;
  calibrationState: string;
  measurementStatus: string;
  staleReason: string | null;
  isCurrent: boolean;
  createdAt: string;
  revision: number;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertNonEmpty(value: string, name: string): void {
  if (!value || value.trim() === "") throw new DatabaseBoundaryError(`${name} is required.`);
}

function validateSubmit(input: SubmitMeasurementForReviewInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.measurementId, "measurementId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
}

function validateInvalidate(input: InvalidateMeasurementCandidatesInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  assertUuid(input.sourceVersionId, "sourceVersionId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertNonEmpty(input.reason, "reason");
  if (input.sourceKind !== "region_version" && input.sourceKind !== "measurement_version") {
    throw new DatabaseBoundaryError("sourceKind is invalid.");
  }
}

export async function submitMeasurementForReview(
  tx: TenantTransaction,
  input: SubmitMeasurementForReviewInput,
): Promise<SubmitMeasurementForReviewResult> {
  validateSubmit(input);

  try {
    const { rows } = await tx.query<{
      measurement_id: string;
      measurement_version_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.submit_measurement_for_review($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.measurementId,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("submit_measurement_for_review returned no row.");
    return {
      measurementId: row.measurement_id,
      measurementVersionId: row.measurement_version_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("submit_measurement_for_review failed.");
  }
}

export async function invalidateMeasurementCandidates(
  tx: TenantTransaction,
  input: InvalidateMeasurementCandidatesInput,
): Promise<InvalidateMeasurementCandidatesResult> {
  validateInvalidate(input);

  try {
    const { rows } = await tx.query<{
      invalidated_count: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.invalidate_measurement_candidates($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid, $6::text, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.consultationId,
        input.sourceKind,
        input.sourceVersionId,
        input.reason,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("invalidate_measurement_candidates returned no row.");
    return { invalidatedCount: row.invalidated_count, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("invalidate_measurement_candidates failed.");
  }
}

export async function getMeasurementReviewList(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    consultationId: string;
  },
): Promise<MeasurementReviewListRow[]> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");

  try {
    const { rows } = await tx.query<{
      measurement_id: string;
      version_number: number;
      kind: string;
      value_numeric: string | null;
      value_min: string | null;
      value_max: string | null;
      unit_code: string;
      unit_label: string;
      method_code: string;
      method_version: string | null;
      source_kind: string;
      source_label: string;
      calibration_state: string;
      measurement_status: string;
      stale_reason: string | null;
      is_current: boolean;
      created_at: string;
      revision: number;
    }>(
      "select * from graftvision_private.get_measurement_review_list($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.consultationId],
    );
    return rows.map((row) => ({
      measurementId: row.measurement_id,
      versionNumber: row.version_number,
      kind: row.kind,
      valueNumeric: row.value_numeric,
      valueMin: row.value_min,
      valueMax: row.value_max,
      unitCode: row.unit_code,
      unitLabel: row.unit_label,
      methodCode: row.method_code,
      methodVersion: row.method_version,
      sourceKind: row.source_kind,
      sourceLabel: row.source_label,
      calibrationState: row.calibration_state,
      measurementStatus: row.measurement_status,
      staleReason: row.stale_reason,
      isCurrent: row.is_current,
      createdAt: row.created_at,
      revision: row.revision,
    }));
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_measurement_review_list failed.");
  }
}
