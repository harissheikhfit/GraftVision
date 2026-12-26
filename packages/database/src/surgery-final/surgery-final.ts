import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * SURGERY-002 — server-only boundary over the surgery-day final assessment
 * workflow: doctor-only creation with shaved-protocol attestation and
 * rule-versioned calibration, revision-guarded manual recording of final
 * capture sources / regions / measurements / hairline / allocation, explicit
 * plan deviations with mandatory reasons, and a completeness-gated submit.
 * Every write is fail-closed without the versioned
 * `surgery-final-assessment-v1` clinical rule (enforced in SQL).
 */

export interface FinalAssessmentSession {
  applicationSessionId: string;
  providerIdentityId: string;
}

export const deviationDomains = ["regions", "measurements", "hairline", "allocation"] as const;
export type DeviationDomain = (typeof deviationDomains)[number];

export interface CreateSurgeryFinalAssessmentInput extends FinalAssessmentSession {
  episodeId: string;
  /** Surgery-day shaved-protocol attestation timestamp (ISO 8601). */
  shavedAt: string;
  /** Calibration reference object; required fields are versioned by the clinical rule. */
  calibration: Record<string, unknown>;
  idempotencyKey: string;
}

export interface CreateSurgeryFinalAssessmentResult {
  assessmentId: string;
  revision: number;
  isNew: boolean;
}

export interface RecordSurgeryFinalCaptureInput extends FinalAssessmentSession {
  assessmentId: string;
  captureAssetId: string;
  captureAngle: string;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface RecordSurgeryFinalRegionInput extends FinalAssessmentSession {
  assessmentId: string;
  regionCode: string;
  geometry: Record<string, unknown>;
  areaMm2: number;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface RecordSurgeryFinalMeasurementInput extends FinalAssessmentSession {
  assessmentId: string;
  measurementType: string;
  valueNumeric: number;
  unit: string;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface RecordSurgeryFinalHairlineInput extends FinalAssessmentSession {
  assessmentId: string;
  design: Record<string, unknown>;
  midlineHeightMm?: number | null;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface RecordSurgeryFinalAllocationInput extends FinalAssessmentSession {
  assessmentId: string;
  regionCode: string;
  graftsFinal: number;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface RecordSurgeryPlanDeviationInput extends FinalAssessmentSession {
  assessmentId: string;
  domain: DeviationDomain;
  fieldPath: string;
  preliminaryValue?: unknown;
  finalValue?: unknown;
  /** Mandatory 1-1000 char reason: no silent changes. */
  reason: string;
  expectedRevision: number;
  idempotencyKey: string;
}

export interface RecordSurgeryPlanDeviationResult {
  deviationId: string;
  revision: number;
  isNew: boolean;
}

export interface RecordSurgeryFinalValueResult {
  revision: number;
  isNew: boolean;
}

export interface SubmitSurgeryFinalAssessmentInput extends FinalAssessmentSession {
  assessmentId: string;
  expectedRevision: number;
  /** Mandatory 1-1000 char reason for submitting the assessment. */
  reason: string;
  idempotencyKey: string;
}

export interface SurgeryFinalAssessmentView {
  assessmentId: string;
  episodeId: string;
  assessmentState: "draft" | "submitted";
  shavedAt: string;
  calibration: Record<string, unknown>;
  captureCount: number;
  regionCount: number;
  measurementCount: number;
  hairlinePresent: boolean;
  allocationCount: number;
  deviationCount: number;
  revision: number;
  createdAt: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: FinalAssessmentSession): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertRevision(value: number): void {
  if (!Number.isInteger(value) || value < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
}

function assertNonEmpty(value: string, name: string): void {
  if (value.trim().length === 0) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertObject(value: unknown, name: string): asserts value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new DatabaseBoundaryError(`${name} must be an object.`);
  }
}

function assertReason(value: string, name: string): void {
  const trimmed = value.trim();
  if (trimmed.length === 0 || value.length > 1000) {
    throw new DatabaseBoundaryError(`${name} must be 1-1000 characters.`);
  }
}

function assertRecordBase(
  input: FinalAssessmentSession & {
    assessmentId: string;
    expectedRevision: number;
    idempotencyKey: string;
  },
): void {
  assertSession(input);
  assertUuid(input.assessmentId, "assessmentId");
  assertRevision(input.expectedRevision);
  assertUuid(input.idempotencyKey, "idempotencyKey");
}

async function recordFinalValue(
  tx: TenantTransaction,
  functionName: string,
  args: unknown[],
): Promise<RecordSurgeryFinalValueResult> {
  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      `select * from graftvision_private.${functionName}`,
      args,
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError(`${functionName} returned no row.`);
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError(`${functionName} failed.`);
  }
}

export async function createSurgeryFinalAssessment(
  tx: TenantTransaction,
  input: CreateSurgeryFinalAssessmentInput,
): Promise<CreateSurgeryFinalAssessmentResult> {
  assertSession(input);
  assertUuid(input.episodeId, "episodeId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (Number.isNaN(Date.parse(input.shavedAt))) {
    throw new DatabaseBoundaryError("shavedAt is invalid.");
  }
  assertObject(input.calibration, "calibration");

  try {
    const { rows } = await tx.query<{
      assessment_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.create_surgery_final_assessment($1::uuid, $2::uuid, $3::uuid, $4::timestamptz, $5::jsonb, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.episodeId,
        input.shavedAt,
        JSON.stringify(input.calibration),
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("create_surgery_final_assessment returned no row.");
    return { assessmentId: row.assessment_id, revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("create_surgery_final_assessment failed.");
  }
}

export async function recordSurgeryFinalCapture(
  tx: TenantTransaction,
  input: RecordSurgeryFinalCaptureInput,
): Promise<RecordSurgeryFinalValueResult> {
  assertRecordBase(input);
  assertUuid(input.captureAssetId, "captureAssetId");
  assertNonEmpty(input.captureAngle, "captureAngle");
  return recordFinalValue(
    tx,
    "record_surgery_final_capture($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::text, $6::integer, $7::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.assessmentId,
      input.captureAssetId,
      input.captureAngle,
      input.expectedRevision,
      input.idempotencyKey,
    ],
  );
}

export async function recordSurgeryFinalRegion(
  tx: TenantTransaction,
  input: RecordSurgeryFinalRegionInput,
): Promise<RecordSurgeryFinalValueResult> {
  assertRecordBase(input);
  assertNonEmpty(input.regionCode, "regionCode");
  assertObject(input.geometry, "geometry");
  if (!Number.isFinite(input.areaMm2) || input.areaMm2 < 0) {
    throw new DatabaseBoundaryError("areaMm2 is invalid.");
  }
  return recordFinalValue(
    tx,
    "record_surgery_final_region($1::uuid, $2::uuid, $3::uuid, $4::text, $5::jsonb, $6::numeric, $7::integer, $8::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.assessmentId,
      input.regionCode,
      JSON.stringify(input.geometry),
      input.areaMm2,
      input.expectedRevision,
      input.idempotencyKey,
    ],
  );
}

export async function recordSurgeryFinalMeasurement(
  tx: TenantTransaction,
  input: RecordSurgeryFinalMeasurementInput,
): Promise<RecordSurgeryFinalValueResult> {
  assertRecordBase(input);
  assertNonEmpty(input.measurementType, "measurementType");
  if (!Number.isFinite(input.valueNumeric)) {
    throw new DatabaseBoundaryError("valueNumeric is invalid.");
  }
  assertNonEmpty(input.unit, "unit");
  return recordFinalValue(
    tx,
    "record_surgery_final_measurement($1::uuid, $2::uuid, $3::uuid, $4::text, $5::numeric, $6::text, $7::integer, $8::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.assessmentId,
      input.measurementType,
      input.valueNumeric,
      input.unit,
      input.expectedRevision,
      input.idempotencyKey,
    ],
  );
}

export async function recordSurgeryFinalHairline(
  tx: TenantTransaction,
  input: RecordSurgeryFinalHairlineInput,
): Promise<RecordSurgeryFinalValueResult> {
  assertRecordBase(input);
  assertObject(input.design, "design");
  if (
    input.midlineHeightMm != null &&
    (!Number.isFinite(input.midlineHeightMm) || input.midlineHeightMm < 0)
  ) {
    throw new DatabaseBoundaryError("midlineHeightMm is invalid.");
  }
  return recordFinalValue(
    tx,
    "record_surgery_final_hairline($1::uuid, $2::uuid, $3::uuid, $4::jsonb, $5::numeric, $6::integer, $7::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.assessmentId,
      JSON.stringify(input.design),
      input.midlineHeightMm ?? null,
      input.expectedRevision,
      input.idempotencyKey,
    ],
  );
}

export async function recordSurgeryFinalAllocation(
  tx: TenantTransaction,
  input: RecordSurgeryFinalAllocationInput,
): Promise<RecordSurgeryFinalValueResult> {
  assertRecordBase(input);
  assertNonEmpty(input.regionCode, "regionCode");
  if (!Number.isInteger(input.graftsFinal) || input.graftsFinal < 0) {
    throw new DatabaseBoundaryError("graftsFinal is invalid.");
  }
  return recordFinalValue(
    tx,
    "record_surgery_final_allocation($1::uuid, $2::uuid, $3::uuid, $4::text, $5::integer, $6::integer, $7::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.assessmentId,
      input.regionCode,
      input.graftsFinal,
      input.expectedRevision,
      input.idempotencyKey,
    ],
  );
}

export async function recordSurgeryPlanDeviation(
  tx: TenantTransaction,
  input: RecordSurgeryPlanDeviationInput,
): Promise<RecordSurgeryPlanDeviationResult> {
  assertRecordBase(input);
  if (!deviationDomains.includes(input.domain)) {
    throw new DatabaseBoundaryError("domain is invalid.");
  }
  assertNonEmpty(input.fieldPath, "fieldPath");
  assertReason(input.reason, "reason");

  try {
    const { rows } = await tx.query<{
      deviation_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.record_surgery_plan_deviation($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::jsonb, $7::jsonb, $8::text, $9::integer, $10::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.assessmentId,
        input.domain,
        input.fieldPath,
        JSON.stringify(input.preliminaryValue ?? null),
        JSON.stringify(input.finalValue ?? null),
        input.reason,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("record_surgery_plan_deviation returned no row.");
    return { deviationId: row.deviation_id, revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("record_surgery_plan_deviation failed.");
  }
}

export async function submitSurgeryFinalAssessment(
  tx: TenantTransaction,
  input: SubmitSurgeryFinalAssessmentInput,
): Promise<RecordSurgeryFinalValueResult> {
  assertRecordBase(input);
  assertReason(input.reason, "reason");
  return recordFinalValue(
    tx,
    "submit_surgery_final_assessment($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.assessmentId,
      input.expectedRevision,
      input.reason,
      input.idempotencyKey,
    ],
  );
}

export async function getSurgeryFinalAssessment(
  tx: TenantTransaction,
  input: FinalAssessmentSession & { assessmentId: string },
): Promise<SurgeryFinalAssessmentView> {
  assertSession(input);
  assertUuid(input.assessmentId, "assessmentId");

  try {
    const { rows } = await tx.query<{
      assessment_id: string;
      episode_id: string;
      assessment_state: "draft" | "submitted";
      shaved_at: string;
      calibration: Record<string, unknown>;
      capture_count: string;
      region_count: string;
      measurement_count: string;
      hairline_present: boolean;
      allocation_count: string;
      deviation_count: string;
      revision: number;
      created_at: string;
    }>(
      "select * from graftvision_private.get_surgery_final_assessment($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.assessmentId],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_surgery_final_assessment returned no row.");
    return {
      assessmentId: row.assessment_id,
      episodeId: row.episode_id,
      assessmentState: row.assessment_state,
      shavedAt: row.shaved_at,
      calibration: row.calibration,
      captureCount: Number(row.capture_count),
      regionCount: Number(row.region_count),
      measurementCount: Number(row.measurement_count),
      hairlinePresent: row.hairline_present,
      allocationCount: Number(row.allocation_count),
      deviationCount: Number(row.deviation_count),
      revision: row.revision,
      createdAt: row.created_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_surgery_final_assessment failed.");
  }
}
