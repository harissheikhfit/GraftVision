import "server-only";

import { submitApproval, type ApprovalResult } from "../approval/approval";
import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * GRAFT-001 — versioned doctor-authored graft-plan domain boundary.
 *
 * Manual/authored only: this boundary never accepts or emits AI-generated
 * graft estimates (AI-PLAN-001 is a separate prototype and is untouched
 * here). Every zone allocation records the disclosed calculation formula and
 * the server-recomputed estimate; there are no hidden defaults. Every plan
 * version carries the preliminary label so a plan can never be mistaken for
 * an approved clinical decision — formal approval flows through APPROVAL-002
 * (resource type 'graft_plan_version'), and staleness flows through the
 * controlled invalidation function (PLAN-002 wiring).
 */

export const GRAFT_PLAN_PRELIMINARY_LABEL =
  "Preliminary graft plan — requires formal doctor approval.";

export const GRAFT_PLAN_FORMULAS = ["area_times_density_v1"] as const;
export type GraftPlanFormula = (typeof GRAFT_PLAN_FORMULAS)[number];

export const GRAFT_PLAN_STATES = ["draft", "final_candidate", "stale"] as const;
export type GraftPlanState = (typeof GRAFT_PLAN_STATES)[number];

export const GRAFT_PLAN_MAX_ZONES = 50;
export const GRAFT_PLAN_LABEL_MAX_LENGTH = 120;
export const GRAFT_PLAN_ZONE_LABEL_MAX_LENGTH = 80;
export const GRAFT_PLAN_REASON_MAX_LENGTH = 1000;
export const GRAFT_PLAN_DONOR_NOTE_MAX_LENGTH = 2000;
export const GRAFT_PLAN_MAX_AREA_CM2 = 10000;
export const GRAFT_PLAN_MAX_DENSITY_PER_CM2 = 1000;

export interface GraftPlanZoneInput {
  readonly regionVersionId: string;
  readonly zoneLabel: string;
  readonly areaCm2: number;
  readonly areaMeasurementVersionId?: string;
  readonly densityPerCm2: number;
  readonly formula: GraftPlanFormula;
  readonly rangeLowGrafts: number;
  readonly rangeHighGrafts: number;
  readonly doctorAdjustedGrafts?: number;
  readonly adjustmentReason?: string;
}

export interface GraftPlanDonorInput {
  readonly donorRegionVersionIds?: readonly string[];
  readonly donorNote: string;
  readonly estimatedCapacityGrafts?: number;
}

export interface SaveGraftPlanInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly consultationId: string;
  readonly planId?: string;
  readonly planLabel: string;
  readonly zones: readonly GraftPlanZoneInput[];
  readonly donor: GraftPlanDonorInput;
  readonly planState: "draft" | "final_candidate";
  readonly sourceHairlineDesignVersionId?: string;
  readonly expectedRevision: number;
  readonly idempotencyKey: string;
}

export interface SaveGraftPlanResult {
  readonly planId: string;
  readonly planVersionId: string;
  readonly revision: number;
  readonly isNew: boolean;
  readonly totalEstimateGrafts: number;
  readonly totalRangeLowGrafts: number;
  readonly totalRangeHighGrafts: number;
}

export interface InvalidateGraftPlanInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly planId: string;
  readonly expectedRevision: number;
  readonly triggeringChange: {
    readonly note: string;
    readonly regionVersionId?: string;
    readonly measurementVersionId?: string;
  };
  readonly idempotencyKey: string;
}

export interface InvalidateGraftPlanResult {
  readonly planId: string;
  readonly planVersionId: string;
  readonly revision: number;
  readonly isNew: boolean;
}

export interface GraftPlanZoneView {
  readonly regionVersionId: string;
  readonly zoneLabel: string;
  readonly areaCm2: number;
  readonly areaMeasurementVersionId: string | null;
  readonly densityPerCm2: number;
  readonly formula: string;
  readonly estimateGrafts: number;
  readonly rangeLowGrafts: number;
  readonly rangeHighGrafts: number;
  readonly effectiveGrafts: number;
  readonly doctorAdjustedGrafts: number | null;
  readonly adjustmentReason: string | null;
}

export interface GraftPlanReadModel {
  readonly planId: string;
  readonly planLabel: string;
  readonly revision: number;
  readonly versionId: string;
  readonly versionNumber: number;
  readonly zones: readonly GraftPlanZoneView[];
  readonly donorNote: string;
  readonly donorRegionVersionIds: readonly string[];
  readonly estimatedCapacityGrafts: number | null;
  readonly totalEstimateGrafts: number;
  readonly totalRangeLowGrafts: number;
  readonly totalRangeHighGrafts: number;
  readonly planState: GraftPlanState;
  readonly staleTriggerNote: string | null;
  readonly sourceHairlineDesignVersionId: string | null;
  readonly preliminaryLabel: string;
}

export interface SubmitGraftPlanApprovalInput {
  readonly applicationSessionId: string;
  readonly clinicId: string;
  readonly patientId?: string;
  readonly planId: string;
  readonly planVersionId: string;
  readonly revision: number;
  readonly dependencyRevisions?: Record<string, number>;
  readonly idempotencyKey: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const formulaSet = new Set<string>(GRAFT_PLAN_FORMULAS);
const planStateSet = new Set<string>(GRAFT_PLAN_STATES);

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

function assertPositiveNumber(value: number, name: string, max: number): void {
  if (!Number.isFinite(value) || value <= 0 || value > max) {
    throw new DatabaseBoundaryError(`${name} must be a number in (0, ${max}].`);
  }
}

function assertNonNegativeInteger(value: number, name: string): void {
  if (!Number.isInteger(value) || value < 0) {
    throw new DatabaseBoundaryError(`${name} must be a non-negative integer.`);
  }
}

function assertZone(zone: GraftPlanZoneInput, index: number): void {
  const name = `zones[${index}]`;
  assertUuid(zone.regionVersionId, `${name}.regionVersionId`);
  assertOptionalUuid(zone.areaMeasurementVersionId, `${name}.areaMeasurementVersionId`);
  if (!zone.zoneLabel || zone.zoneLabel.length > GRAFT_PLAN_ZONE_LABEL_MAX_LENGTH) {
    throw new DatabaseBoundaryError(`${name}.zoneLabel is invalid.`);
  }
  assertPositiveNumber(zone.areaCm2, `${name}.areaCm2`, GRAFT_PLAN_MAX_AREA_CM2);
  assertPositiveNumber(zone.densityPerCm2, `${name}.densityPerCm2`, GRAFT_PLAN_MAX_DENSITY_PER_CM2);
  if (!formulaSet.has(zone.formula)) {
    throw new DatabaseBoundaryError(`${name}.formula must name a versioned calculation formula.`);
  }
  assertNonNegativeInteger(zone.rangeLowGrafts, `${name}.rangeLowGrafts`);
  assertNonNegativeInteger(zone.rangeHighGrafts, `${name}.rangeHighGrafts`);
  if (zone.rangeLowGrafts > zone.rangeHighGrafts) {
    throw new DatabaseBoundaryError(`${name} range is inverted.`);
  }
  if (zone.doctorAdjustedGrafts !== undefined) {
    assertNonNegativeInteger(zone.doctorAdjustedGrafts, `${name}.doctorAdjustedGrafts`);
    if (!zone.adjustmentReason || zone.adjustmentReason.length > GRAFT_PLAN_REASON_MAX_LENGTH) {
      throw new DatabaseBoundaryError(
        `${name}.adjustmentReason is required when the doctor adjusts the estimate.`,
      );
    }
  }
}

function assertDonor(donor: GraftPlanDonorInput): void {
  if (!donor.donorNote || donor.donorNote.length > GRAFT_PLAN_DONOR_NOTE_MAX_LENGTH) {
    throw new DatabaseBoundaryError("donor.donorNote is invalid.");
  }
  for (const [index, regionVersionId] of (donor.donorRegionVersionIds ?? []).entries()) {
    assertUuid(regionVersionId, `donor.donorRegionVersionIds[${index}]`);
  }
  if (donor.estimatedCapacityGrafts !== undefined) {
    assertNonNegativeInteger(donor.estimatedCapacityGrafts, "donor.estimatedCapacityGrafts");
  }
}

function toZoneJsonb(zone: GraftPlanZoneInput): Record<string, unknown> {
  return {
    region_version_id: zone.regionVersionId,
    zone_label: zone.zoneLabel,
    area_cm2: zone.areaCm2,
    ...(zone.areaMeasurementVersionId === undefined
      ? {}
      : { area_measurement_version_id: zone.areaMeasurementVersionId }),
    density_per_cm2: zone.densityPerCm2,
    formula: zone.formula,
    range_low_grafts: zone.rangeLowGrafts,
    range_high_grafts: zone.rangeHighGrafts,
    ...(zone.doctorAdjustedGrafts === undefined
      ? {}
      : { doctor_adjusted_grafts: zone.doctorAdjustedGrafts }),
    ...(zone.adjustmentReason === undefined ? {} : { adjustment_reason: zone.adjustmentReason }),
  };
}

function toDonorJsonb(donor: GraftPlanDonorInput): string {
  return JSON.stringify({
    ...(donor.donorRegionVersionIds === undefined
      ? {}
      : { donor_region_version_ids: donor.donorRegionVersionIds }),
    donor_note: donor.donorNote,
    ...(donor.estimatedCapacityGrafts === undefined
      ? {}
      : { estimated_capacity_grafts: donor.estimatedCapacityGrafts }),
  });
}

function validateSaveInput(input: SaveGraftPlanInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  assertOptionalUuid(input.planId, "planId");
  assertOptionalUuid(input.sourceHairlineDesignVersionId, "sourceHairlineDesignVersionId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!input.planLabel || input.planLabel.length > GRAFT_PLAN_LABEL_MAX_LENGTH) {
    throw new DatabaseBoundaryError("planLabel is invalid.");
  }
  if (input.planState !== "draft" && input.planState !== "final_candidate") {
    throw new DatabaseBoundaryError("planState must be draft or final_candidate.");
  }
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 0) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (input.zones.length === 0 || input.zones.length > GRAFT_PLAN_MAX_ZONES) {
    throw new DatabaseBoundaryError(
      `zones must contain 1 to ${GRAFT_PLAN_MAX_ZONES} zone allocations.`,
    );
  }
  input.zones.forEach(assertZone);
  assertDonor(input.donor);
}

export async function saveGraftPlan(
  tx: TenantTransaction,
  input: SaveGraftPlanInput,
): Promise<SaveGraftPlanResult> {
  validateSaveInput(input);

  try {
    const { rows } = await tx.query<{
      plan_id: string;
      version_id: string;
      revision: number;
      is_new: boolean;
      total_estimate_grafts: number;
      total_range_low_grafts: number;
      total_range_high_grafts: number;
    }>(
      "select * from graftvision_private.save_graft_plan($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::text, $6::jsonb, $7::jsonb, $8::text, $9::uuid, $10::integer, $11::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.consultationId,
        input.planId ?? null,
        input.planLabel,
        JSON.stringify(input.zones.map(toZoneJsonb)),
        toDonorJsonb(input.donor),
        input.planState,
        input.sourceHairlineDesignVersionId ?? null,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );

    const row = rows[0];
    if (!row || !uuidPattern.test(row.plan_id) || !uuidPattern.test(row.version_id)) {
      throw new DatabaseBoundaryError("Failed to save the graft plan.");
    }
    return {
      planId: row.plan_id,
      planVersionId: row.version_id,
      revision: row.revision,
      isNew: row.is_new,
      totalEstimateGrafts: Number(row.total_estimate_grafts),
      totalRangeLowGrafts: Number(row.total_range_low_grafts),
      totalRangeHighGrafts: Number(row.total_range_high_grafts),
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to save the graft plan.");
  }
}

interface GraftPlanZoneRow {
  region_version_id: string;
  zone_label: string;
  area_cm2: number;
  area_measurement_version_id: string | null;
  density_per_cm2: number;
  formula: string;
  estimate_grafts: number;
  range_low_grafts: number;
  range_high_grafts: number;
  effective_grafts: number;
  doctor_adjusted_grafts: string | null;
  adjustment_reason: string | null;
}

interface GraftPlanReadRow {
  plan_id: string;
  plan_label: string;
  revision: number;
  version_id: string;
  version_number: number;
  zones: GraftPlanZoneRow[];
  donor: {
    donor_region_version_ids?: string[];
    donor_note: string;
    estimated_capacity_grafts?: number;
  };
  total_estimate_grafts: number;
  total_range_low_grafts: number;
  total_range_high_grafts: number;
  plan_state: string;
  stale_trigger: { note: string } | null;
  source_hairline_design_version_id: string | null;
  preliminary_label: string;
}

export async function readGraftPlan(
  tx: TenantTransaction,
  planId: string,
): Promise<GraftPlanReadModel | null> {
  assertUuid(planId, "planId");

  try {
    const { rows } = await tx.query<GraftPlanReadRow>(
      `select p.id as plan_id, p.plan_label, p.revision,
              v.id as version_id, v.version_number, v.zones, v.donor,
              v.total_estimate_grafts, v.total_range_low_grafts, v.total_range_high_grafts,
              v.plan_state, v.stale_trigger, v.source_hairline_design_version_id,
              v.preliminary_label
         from public.graft_plan p
         join public.graft_plan_version v on v.id = p.current_version_id
        where p.id = $1::uuid`,
      [planId],
    );

    const row = rows[0];
    if (!row) {
      return null;
    }
    if (!planStateSet.has(row.plan_state)) {
      throw new DatabaseBoundaryError("Unexpected graft plan state.");
    }
    if (row.preliminary_label !== GRAFT_PLAN_PRELIMINARY_LABEL) {
      throw new DatabaseBoundaryError("Graft plan is missing its preliminary label.");
    }

    return {
      planId: row.plan_id,
      planLabel: row.plan_label,
      revision: row.revision,
      versionId: row.version_id,
      versionNumber: Number(row.version_number),
      zones: row.zones.map((zone) => ({
        regionVersionId: zone.region_version_id,
        zoneLabel: zone.zone_label,
        areaCm2: Number(zone.area_cm2),
        areaMeasurementVersionId: zone.area_measurement_version_id,
        densityPerCm2: Number(zone.density_per_cm2),
        formula: zone.formula,
        estimateGrafts: Number(zone.estimate_grafts),
        rangeLowGrafts: Number(zone.range_low_grafts),
        rangeHighGrafts: Number(zone.range_high_grafts),
        effectiveGrafts: Number(zone.effective_grafts),
        doctorAdjustedGrafts:
          zone.doctor_adjusted_grafts === null ? null : Number(zone.doctor_adjusted_grafts),
        adjustmentReason: zone.adjustment_reason,
      })),
      donorNote: row.donor.donor_note,
      donorRegionVersionIds: row.donor.donor_region_version_ids ?? [],
      estimatedCapacityGrafts:
        row.donor.estimated_capacity_grafts === undefined
          ? null
          : Number(row.donor.estimated_capacity_grafts),
      totalEstimateGrafts: Number(row.total_estimate_grafts),
      totalRangeLowGrafts: Number(row.total_range_low_grafts),
      totalRangeHighGrafts: Number(row.total_range_high_grafts),
      planState: row.plan_state as GraftPlanState,
      staleTriggerNote: row.stale_trigger?.note ?? null,
      sourceHairlineDesignVersionId: row.source_hairline_design_version_id,
      preliminaryLabel: row.preliminary_label,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the graft plan.");
  }
}

export async function invalidateGraftPlan(
  tx: TenantTransaction,
  input: InvalidateGraftPlanInput,
): Promise<InvalidateGraftPlanResult> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.planId, "planId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (!input.triggeringChange.note || input.triggeringChange.note.length > 1000) {
    throw new DatabaseBoundaryError("triggeringChange.note is invalid.");
  }
  assertOptionalUuid(input.triggeringChange.regionVersionId, "triggeringChange.regionVersionId");
  assertOptionalUuid(
    input.triggeringChange.measurementVersionId,
    "triggeringChange.measurementVersionId",
  );

  try {
    const { rows } = await tx.query<{
      plan_id: string;
      version_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.invalidate_graft_plan($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::jsonb, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.planId,
        input.expectedRevision,
        JSON.stringify({
          note: input.triggeringChange.note,
          ...(input.triggeringChange.regionVersionId === undefined
            ? {}
            : { region_version_id: input.triggeringChange.regionVersionId }),
          ...(input.triggeringChange.measurementVersionId === undefined
            ? {}
            : { measurement_version_id: input.triggeringChange.measurementVersionId }),
        }),
        input.idempotencyKey,
      ],
    );

    const row = rows[0];
    if (!row || !uuidPattern.test(row.plan_id) || !uuidPattern.test(row.version_id)) {
      throw new DatabaseBoundaryError("Failed to invalidate the graft plan.");
    }
    return {
      planId: row.plan_id,
      planVersionId: row.version_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to invalidate the graft plan.");
  }
}

export async function submitGraftPlanForApproval(
  tx: TenantTransaction,
  input: SubmitGraftPlanApprovalInput,
): Promise<ApprovalResult> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.clinicId, "clinicId");
  assertOptionalUuid(input.patientId, "patientId");
  assertUuid(input.planId, "planId");
  assertUuid(input.planVersionId, "planVersionId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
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
    resourceId: input.planVersionId,
    resourceRootId: input.planId,
    resourceType: "graft_plan_version",
    sourceRevision: input.revision,
  });
}
