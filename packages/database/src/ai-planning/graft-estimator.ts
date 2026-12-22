import "server-only";

import { DatabaseBoundaryError } from "../server";

import { AI_SUGGESTION_BADGE, PRELIMINARY_RANGE_NOTE } from "./labels";

import type {
  GraftAreaReport,
  GraftEstimateInput,
  GraftRegionEstimate,
  PreliminaryGraftRange,
  RegionRole,
} from "./types";

/**
 * Prototype placeholder assumptions for the deterministic graft estimator.
 * Not clinical guidance: the caller supplies the actual values per call,
 * these defaults exist only so callers may omit them.
 */
export const GRAFT_ESTIMATOR_DEFAULTS = {
  methodYieldFUE: 0.9,
  methodYieldFUT: 0.95,
  coverageFactor: 1.0,
  uncertainty: 0.15,
} as const;

/**
 * Prototype default mapping from REGION-001 codes to planning roles.
 * Clinical review of REGION-001 is pending: callers must pass regionRole
 * per region (this map is only a fallback hint for the doctor-driven UI).
 */
export const AI_PLANNING_DEFAULT_REGION_ROLES: Record<string, RegionRole> = {
  frontal_recipient_region: "recipient",
  mid_scalp_region: "recipient",
  crown_region: "recipient",
  left_temporal_region: "recipient",
  right_temporal_region: "recipient",
  donor_rear_region: "donor",
  donor_left_region: "donor",
  donor_right_region: "donor",
  exclusion_region: "excluded",
};

const FORMULA_ID = "graft-estimator-formula-v1";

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
 * Deterministic per-recipient-region graft estimate.
 *
 *   grafts = areaCm2 × targetDensityFuPerCm2 × methodYield × coverageFactor
 *
 * Summed to a total and widened to a range by ± uncertainty. The range is
 * rounded coarsely (min down, max up, nearest 50) — precision beyond the
 * nearest 50 grafts is never claimed. Pure: no I/O, deterministic for a
 * given input.
 */
export function estimateGraftRange(
  input: GraftEstimateInput,
  provenance: PreliminaryGraftRange["provenance"],
): PreliminaryGraftRange {
  if (!input || !Array.isArray(input.regions) || input.regions.length === 0) {
    throw new DatabaseBoundaryError("Graft estimate requires at least one region.");
  }
  if (input.method !== "FUE" && input.method !== "FUT") {
    throw new DatabaseBoundaryError('method must be "FUE" or "FUT".');
  }

  assertFinite(input.methodYield, "methodYield");
  if (!(input.methodYield > 0 && input.methodYield <= 1)) {
    throw new DatabaseBoundaryError("methodYield must be in (0, 1].");
  }
  assertFinite(input.coverageFactor, "coverageFactor");
  if (!(input.coverageFactor > 0 && input.coverageFactor <= 2)) {
    throw new DatabaseBoundaryError("coverageFactor must be in (0, 2].");
  }
  assertFinite(input.uncertainty, "uncertainty");
  if (!(input.uncertainty >= 0 && input.uncertainty <= 0.5)) {
    throw new DatabaseBoundaryError("uncertainty must be in [0, 0.5].");
  }
  if (typeof input.areaMethod !== "string" || input.areaMethod.length === 0) {
    throw new DatabaseBoundaryError("areaMethod must be a non-empty string.");
  }
  if (!Array.isArray(input.areaLimits)) {
    throw new DatabaseBoundaryError("areaLimits must be an array of strings.");
  }
  for (const limit of input.areaLimits) {
    if (typeof limit !== "string" || limit.length === 0) {
      throw new DatabaseBoundaryError("areaLimits must be an array of non-empty strings.");
    }
  }
  if (
    input.areaCalibration !== "verified" &&
    input.areaCalibration !== "unverified" &&
    input.areaCalibration !== "not_applicable"
  ) {
    throw new DatabaseBoundaryError(
      'areaCalibration must be "verified", "unverified", or "not_applicable".',
    );
  }

  const perRegion: GraftRegionEstimate[] = [];
  const recipientAreas: Array<{ regionCode: string; areaCm2: number }> = [];
  let hasRecipientWithArea = false;
  for (const region of input.regions) {
    assertUuid(region.regionVersionId, "regionVersionId");
    if (typeof region.regionCode !== "string" || region.regionCode.length === 0) {
      throw new DatabaseBoundaryError("regionCode must be a non-empty string.");
    }
    if (
      region.regionRole !== "recipient" &&
      region.regionRole !== "donor" &&
      region.regionRole !== "excluded"
    ) {
      throw new DatabaseBoundaryError('regionRole must be "recipient", "donor", or "excluded".');
    }
    assertFinite(region.areaCm2, "areaCm2");
    if (region.areaCm2 < 0) {
      throw new DatabaseBoundaryError("areaCm2 must be >= 0.");
    }
    assertFinite(region.targetDensityFuPerCm2, "targetDensityFuPerCm2");
    if (region.targetDensityFuPerCm2 < 0) {
      throw new DatabaseBoundaryError("targetDensityFuPerCm2 must be >= 0.");
    }
    if (region.regionRole === "recipient") {
      if (region.areaCm2 > 0) {
        hasRecipientWithArea = true;
      }
      recipientAreas.push({ regionCode: region.regionCode, areaCm2: region.areaCm2 });
      perRegion.push({
        regionVersionId: region.regionVersionId,
        regionCode: region.regionCode,
        grafts:
          region.areaCm2 * region.targetDensityFuPerCm2 * input.methodYield * input.coverageFactor,
      });
    }
  }
  if (!hasRecipientWithArea) {
    throw new DatabaseBoundaryError(
      "Graft estimate requires at least one recipient region with area > 0.",
    );
  }

  const totalGrafts = perRegion.reduce((sum, region) => sum + region.grafts, 0);
  const rangeMin = Math.floor((totalGrafts * (1 - input.uncertainty)) / RANGE_STEP) * RANGE_STEP;
  const rangeMax = Math.ceil((totalGrafts * (1 + input.uncertainty)) / RANGE_STEP) * RANGE_STEP;

  // Honest precision: areas are reported to one decimal place; the UI never claims "exact".
  const roundToTenth = (value: number): number => Math.round(value * 10) / 10;
  const areaReport: GraftAreaReport = {
    totalRecipientCm2: roundToTenth(
      recipientAreas.reduce((sum, region) => sum + (region.areaCm2 > 0 ? region.areaCm2 : 0), 0),
    ),
    perRegion: recipientAreas.map((region) => ({
      regionCode: region.regionCode,
      areaCm2: roundToTenth(region.areaCm2),
    })),
    method: input.areaMethod,
    calibration: input.areaCalibration,
    limits: [...input.areaLimits],
  };

  return {
    perRegion,
    totalGrafts,
    rangeMin,
    rangeMax,
    unit: "graft_count",
    areaReport,
    assumptions: {
      formulaId: FORMULA_ID,
      method: input.method,
      methodYield: input.methodYield,
      coverageFactor: input.coverageFactor,
      uncertainty: input.uncertainty,
      areaMethod: input.areaMethod,
      areaLimits: [...input.areaLimits],
      areaCalibration: input.areaCalibration,
      regions: input.regions.map((region) => ({
        regionVersionId: region.regionVersionId,
        regionCode: region.regionCode,
        regionRole: region.regionRole,
        areaCm2: region.areaCm2,
        targetDensityFuPerCm2: region.targetDensityFuPerCm2,
      })),
    },
    provenance,
    labeling: {
      badge: AI_SUGGESTION_BADGE,
      note: PRELIMINARY_RANGE_NOTE,
    },
  };
}
