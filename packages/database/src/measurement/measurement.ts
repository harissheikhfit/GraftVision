import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

export type MeasurementSourceKind = "manual" | "calculated";
export type MeasurementStatus = "draft" | "preliminary";
export type MeasurementCalibrationState = "verified" | "unverified" | "not_applicable";

export interface SaveMeasurementInput {
  applicationSessionId: string;
  providerIdentityId: string;
  consultationId: string;
  measurementId?: string;
  scalpRegionId?: string;
  kind: string;
  valueNumeric?: number | null;
  valueMin?: number | null;
  valueMax?: number | null;
  unitCode: string;
  methodCode: string;
  methodVersion?: string;
  sourceKind: MeasurementSourceKind;
  sourceRegionVersionId?: string;
  sourceMeasurementVersionId?: string;
  sourceRevision?: number;
  calibrationState: MeasurementCalibrationState;
  calibrationRecordId?: string;
  precisionLabel?: string;
  measurementStatus: MeasurementStatus;
  unavailableReason?: string;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface SaveMeasurementResult {
  measurementId: string;
  measurementVersionId: string;
  revision: number;
  isNew: boolean;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertOptionalUuid(value: string | undefined, name: string): void {
  if (value !== undefined) assertUuid(value, name);
}

function assertOptionalFiniteNumber(value: number | null | undefined, name: string): void {
  if (value === undefined || value === null) return;
  if (!Number.isFinite(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function validateInput(input: SaveMeasurementInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  assertOptionalUuid(input.measurementId, "measurementId");
  assertOptionalUuid(input.scalpRegionId, "scalpRegionId");
  assertOptionalUuid(input.sourceRegionVersionId, "sourceRegionVersionId");
  assertOptionalUuid(input.sourceMeasurementVersionId, "sourceMeasurementVersionId");
  assertOptionalUuid(input.calibrationRecordId, "calibrationRecordId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!input.kind || !input.unitCode || !input.methodCode) {
    throw new DatabaseBoundaryError("kind, unitCode, and methodCode are required.");
  }
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 0) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (
    input.sourceRevision !== undefined &&
    (!Number.isInteger(input.sourceRevision) || input.sourceRevision < 1)
  ) {
    throw new DatabaseBoundaryError("sourceRevision is invalid.");
  }
  assertOptionalFiniteNumber(input.valueNumeric, "valueNumeric");
  assertOptionalFiniteNumber(input.valueMin, "valueMin");
  assertOptionalFiniteNumber(input.valueMax, "valueMax");
  if (input.valueNumeric !== undefined && input.valueNumeric !== null && input.valueNumeric < 0) {
    throw new DatabaseBoundaryError("valueNumeric is invalid.");
  }
  if (input.valueNumeric === null && !input.unavailableReason) {
    throw new DatabaseBoundaryError("unavailableReason is required when no value is recorded.");
  }
  if (
    input.sourceKind === "calculated" &&
    !input.sourceRegionVersionId &&
    !input.sourceMeasurementVersionId
  ) {
    throw new DatabaseBoundaryError("A calculated measurement requires a source version.");
  }
}

export async function saveMeasurement(
  tx: TenantTransaction,
  input: SaveMeasurementInput,
): Promise<SaveMeasurementResult> {
  validateInput(input);

  try {
    const { rows } = await tx.query<{
      measurement_id: string;
      measurement_version_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.save_measurement($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, $6::text, $7::numeric, $8::numeric, $9::numeric, $10::text, $11::text, $12::text, $13::text, $14::uuid, $15::uuid, $16::integer, $17::text, $18::uuid, $19::text, $20::text, $21::text, $22::integer, $23::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.consultationId,
        input.measurementId ?? null,
        input.scalpRegionId ?? null,
        input.kind,
        input.valueNumeric ?? null,
        input.valueMin ?? null,
        input.valueMax ?? null,
        input.unitCode,
        input.methodCode,
        input.methodVersion ?? null,
        input.sourceKind,
        input.sourceRegionVersionId ?? null,
        input.sourceMeasurementVersionId ?? null,
        input.sourceRevision ?? null,
        input.calibrationState,
        input.calibrationRecordId ?? null,
        input.precisionLabel ?? null,
        input.measurementStatus,
        input.unavailableReason ?? null,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );

    if (
      !rows[0] ||
      !uuidPattern.test(rows[0].measurement_id) ||
      !uuidPattern.test(rows[0].measurement_version_id)
    ) {
      throw new DatabaseBoundaryError("Failed to save measurement.");
    }
    return {
      measurementId: rows[0].measurement_id,
      measurementVersionId: rows[0].measurement_version_id,
      revision: rows[0].revision,
      isNew: rows[0].is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to save measurement.");
  }
}
