import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * COMPARE-001 — server-only boundary over the comparison session domain:
 * exact baseline/follow-up source selection on completed (Doctor-reviewed)
 * procedure records with explicit suitability metadata. Suitability
 * describes source compatibility only — never a growth or outcome claim.
 */

export type ComparisonSessionStatus = "pending_assessment" | "assessed";
export type SuitabilityVerdict = "suitable" | "partial" | "unsuitable";

const sessionStatuses: readonly ComparisonSessionStatus[] = ["pending_assessment", "assessed"];
const verdicts: readonly SuitabilityVerdict[] = ["suitable", "partial", "unsuitable"];
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertStage(value: string, name: string): void {
  if (!value || value.trim().length === 0 || value.length > 64) {
    throw new DatabaseBoundaryError(`${name} must be 1-64 non-blank characters.`);
  }
}

function assertConditions(
  value: unknown,
): asserts value is Record<string, unknown> | null | undefined {
  if (value == null) return;
  if (typeof value !== "object" || Array.isArray(value)) {
    throw new DatabaseBoundaryError("conditions must be a JSON object.");
  }
}

export interface CreateComparisonSessionInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  baselineScanCaptureAssetId: string;
  followupScanCaptureAssetId: string;
  baselineStage: string;
  followupStage: string;
  conditions?: Record<string, unknown> | null;
  idempotencyKey: string;
}

export interface SuitabilityMetadata {
  verdict: SuitabilityVerdict;
  angleMatched: boolean;
  angleGroupMatched: boolean;
  baselineCaptureStep: string;
  followupCaptureStep: string;
  daysBetween: number;
  reasons: string[];
}

export interface ComparisonSessionRow {
  comparisonSessionId: string;
  procedureRecordId: string;
  baselineScanCaptureAssetId: string;
  baselineCaptureStep: string;
  baselineCaptureRevision: number;
  baselineCapturedAt: string;
  baselineStage: string;
  followupScanCaptureAssetId: string;
  followupCaptureStep: string;
  followupCaptureRevision: number;
  followupCapturedAt: string;
  followupStage: string;
  conditions: Record<string, unknown> | null;
  alignmentNotes: string | null;
  suitability: SuitabilityMetadata | null;
  suitabilityAssessedAt: string | null;
  sessionStatus: ComparisonSessionStatus;
  revision: number;
}

function mapSuitability(value: unknown): SuitabilityMetadata | null {
  if (value == null) return null;
  if (typeof value !== "object" || Array.isArray(value)) {
    throw new DatabaseBoundaryError(
      "get_comparison_session returned invalid suitability metadata.",
    );
  }
  const record = value as Record<string, unknown>;
  if (!verdicts.includes(record.verdict as SuitabilityVerdict)) {
    throw new DatabaseBoundaryError(
      "get_comparison_session returned an unknown suitability verdict.",
    );
  }
  const baselineStep =
    typeof record.baseline_capture_step === "string" ? record.baseline_capture_step : "";
  const followupStep =
    typeof record.followup_capture_step === "string" ? record.followup_capture_step : "";
  return {
    verdict: record.verdict as SuitabilityVerdict,
    angleMatched: record.angle_matched === true,
    angleGroupMatched: record.angle_group_matched === true,
    baselineCaptureStep: baselineStep,
    followupCaptureStep: followupStep,
    daysBetween: Number(record.days_between ?? 0),
    reasons: Array.isArray(record.reasons) ? record.reasons.map(String) : [],
  };
}

export async function createComparisonSession(
  tx: TenantTransaction,
  input: CreateComparisonSessionInput,
): Promise<{ comparisonSessionId: string; revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertUuid(input.baselineScanCaptureAssetId, "baselineScanCaptureAssetId");
  assertUuid(input.followupScanCaptureAssetId, "followupScanCaptureAssetId");
  if (input.baselineScanCaptureAssetId === input.followupScanCaptureAssetId) {
    throw new DatabaseBoundaryError("baseline and follow-up sources must be different assets.");
  }
  assertStage(input.baselineStage, "baselineStage");
  assertStage(input.followupStage, "followupStage");
  assertConditions(input.conditions);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      comparison_session_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.create_comparison_session($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, $6::text, $7::text, $8::jsonb, $9::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.baselineScanCaptureAssetId,
        input.followupScanCaptureAssetId,
        input.baselineStage,
        input.followupStage,
        input.conditions == null ? null : JSON.stringify(input.conditions),
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("create_comparison_session returned no row.");
    return {
      comparisonSessionId: row.comparison_session_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("create_comparison_session failed.");
  }
}

export async function assessComparisonSuitability(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    comparisonSessionId: string;
    expectedRevision: number;
    alignmentNotes?: string | null;
    idempotencyKey: string;
  },
): Promise<{ revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.comparisonSessionId, "comparisonSessionId");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (input.alignmentNotes != null) {
    if (input.alignmentNotes.length === 0 || input.alignmentNotes.length > 2000) {
      throw new DatabaseBoundaryError("alignmentNotes must be 1-2000 characters.");
    }
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      "select * from graftvision_private.assess_comparison_suitability($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.comparisonSessionId,
        input.expectedRevision,
        input.alignmentNotes ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("assess_comparison_suitability returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("assess_comparison_suitability failed.");
  }
}

export async function getComparisonSession(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    comparisonSessionId: string;
  },
): Promise<ComparisonSessionRow> {
  assertSession(input);
  assertUuid(input.comparisonSessionId, "comparisonSessionId");

  try {
    const { rows } = await tx.query<{
      comparison_session_id: string;
      procedure_record_id: string;
      baseline_scan_capture_asset_id: string;
      baseline_capture_step: string;
      baseline_capture_revision: number;
      baseline_captured_at: string;
      baseline_stage: string;
      followup_scan_capture_asset_id: string;
      followup_capture_step: string;
      followup_capture_revision: number;
      followup_captured_at: string;
      followup_stage: string;
      conditions: Record<string, unknown> | null;
      alignment_notes: string | null;
      suitability: unknown;
      suitability_assessed_at: string | null;
      session_status: ComparisonSessionStatus;
      revision: number;
    }>("select * from graftvision_private.get_comparison_session($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.comparisonSessionId,
    ]);
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_comparison_session returned no row.");
    if (!sessionStatuses.includes(row.session_status)) {
      throw new DatabaseBoundaryError("get_comparison_session returned an unknown status.");
    }
    return {
      comparisonSessionId: row.comparison_session_id,
      procedureRecordId: row.procedure_record_id,
      baselineScanCaptureAssetId: row.baseline_scan_capture_asset_id,
      baselineCaptureStep: row.baseline_capture_step,
      baselineCaptureRevision: row.baseline_capture_revision,
      baselineCapturedAt: row.baseline_captured_at,
      baselineStage: row.baseline_stage,
      followupScanCaptureAssetId: row.followup_scan_capture_asset_id,
      followupCaptureStep: row.followup_capture_step,
      followupCaptureRevision: row.followup_capture_revision,
      followupCapturedAt: row.followup_captured_at,
      followupStage: row.followup_stage,
      conditions: row.conditions,
      alignmentNotes: row.alignment_notes,
      suitability: mapSuitability(row.suitability),
      suitabilityAssessedAt: row.suitability_assessed_at,
      sessionStatus: row.session_status,
      revision: row.revision,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_comparison_session failed.");
  }
}
