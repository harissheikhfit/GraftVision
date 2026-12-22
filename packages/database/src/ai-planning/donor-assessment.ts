import "server-only";

import { DatabaseBoundaryError } from "../server";

import { AI_SUGGESTION_BADGE, PRELIMINARY_RANGE_NOTE } from "./labels";

import type { DonorAssessmentInput, DonorZoneCapacity, ProvisionalDonorAssessment } from "./types";

/**
 * Prototype placeholder assumptions for the donor capacity assessment.
 * Not clinical guidance: the caller supplies the actual values per call.
 */
export const DONOR_ASSESSMENT_DEFAULTS = {
  safetyFactor: 0.7,
  uncertainty: 0.15,
} as const;

/**
 * Stated limits of the provisional donor capacity assessment. These are
 * part of the output (and its display labeling) so they travel with the
 * numbers and cannot be silently dropped.
 */
export const DONOR_ASSESSMENT_LIMITS: string[] = [
  "Excludes prior scarring and donor-area depletion.",
  "Requires doctor-confirmed scalp laxity before clinical use.",
  "Requires doctor-confirmed miniaturization assessment before clinical use.",
  "Areas without calibrated measurements are approximate.",
];

const FORMULA_ID = "donor-assessment-formula-v1";

/** Mirrors the uuidPattern used by the tenant boundary in ../server. */
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

const RANGE_STEP = 50;

function assertFinite(value: number, field: string): void {
  if (!Number.isFinite(value)) {
    throw new DatabaseBoundaryError(`${field} must be a finite number.`);
  }
}

function assertUuid(value: string, field: string): void {
  if (typeof value !== "string" || !UUID_PATTERN.test(value)) {
    throw new DatabaseBoundaryError(`${field} must be a valid UUID.`);
  }
}

/**
 * Deterministic provisional donor capacity assessment.
 *
 *   harvestable = safeAreaCm2 × densityFuPerCm2
 *                 × (1 − miniaturizationRatio) × safetyFactor
 *
 * Summed across zones and widened to a range by ± uncertainty, rounded
 * coarsely (min down, max up, nearest 50). Pure: no I/O, deterministic
 * for a given input.
 */
export function assessDonorCapacity(
  input: DonorAssessmentInput,
  provenance: ProvisionalDonorAssessment["provenance"],
): ProvisionalDonorAssessment {
  if (!input || !Array.isArray(input.zones) || input.zones.length === 0) {
    throw new DatabaseBoundaryError("Donor assessment requires at least one zone.");
  }

  assertFinite(input.safetyFactor, "safetyFactor");
  if (!(input.safetyFactor > 0 && input.safetyFactor <= 1)) {
    throw new DatabaseBoundaryError("safetyFactor must be in (0, 1].");
  }
  assertFinite(input.uncertainty, "uncertainty");
  if (!(input.uncertainty >= 0 && input.uncertainty <= 0.5)) {
    throw new DatabaseBoundaryError("uncertainty must be in [0, 0.5].");
  }

  const perZone: DonorZoneCapacity[] = [];
  for (const zone of input.zones) {
    assertUuid(zone.regionVersionId, "regionVersionId");
    if (typeof zone.regionCode !== "string" || zone.regionCode.length === 0) {
      throw new DatabaseBoundaryError("regionCode must be a non-empty string.");
    }
    assertFinite(zone.safeAreaCm2, "safeAreaCm2");
    if (zone.safeAreaCm2 < 0) {
      throw new DatabaseBoundaryError("safeAreaCm2 must be >= 0.");
    }
    assertFinite(zone.densityFuPerCm2, "densityFuPerCm2");
    if (zone.densityFuPerCm2 < 0) {
      throw new DatabaseBoundaryError("densityFuPerCm2 must be >= 0.");
    }
    assertFinite(zone.miniaturizationRatio, "miniaturizationRatio");
    if (!(zone.miniaturizationRatio >= 0 && zone.miniaturizationRatio < 1)) {
      throw new DatabaseBoundaryError("miniaturizationRatio must be in [0, 1).");
    }
    perZone.push({
      regionVersionId: zone.regionVersionId,
      regionCode: zone.regionCode,
      harvestableGrafts:
        zone.safeAreaCm2 *
        zone.densityFuPerCm2 *
        (1 - zone.miniaturizationRatio) *
        input.safetyFactor,
    });
  }

  const totalHarvestable = perZone.reduce((sum, zone) => sum + zone.harvestableGrafts, 0);
  const rangeMin =
    Math.floor((totalHarvestable * (1 - input.uncertainty)) / RANGE_STEP) * RANGE_STEP;
  const rangeMax =
    Math.ceil((totalHarvestable * (1 + input.uncertainty)) / RANGE_STEP) * RANGE_STEP;

  return {
    perZone,
    totalHarvestable,
    rangeMin,
    rangeMax,
    unit: "graft_count",
    limits: [...DONOR_ASSESSMENT_LIMITS],
    assumptions: {
      formulaId: FORMULA_ID,
      safetyFactor: input.safetyFactor,
      uncertainty: input.uncertainty,
      zones: input.zones.map((zone) => ({
        regionVersionId: zone.regionVersionId,
        regionCode: zone.regionCode,
        safeAreaCm2: zone.safeAreaCm2,
        densityFuPerCm2: zone.densityFuPerCm2,
        miniaturizationRatio: zone.miniaturizationRatio,
      })),
    },
    provenance,
    labeling: {
      badge: AI_SUGGESTION_BADGE,
      note: PRELIMINARY_RANGE_NOTE,
    },
  };
}
