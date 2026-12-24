import "server-only";

// Canonical label every hairline version carries ("Illustrative design aid — not a prediction
// of outcome."): the journey never accepts a design without it.
import { HAIRLINE_ILLUSTRATIVE_LABEL } from "../hairline";

/**
 * PLANNING-001 manual-fallback planning journey gates.
 *
 * Defense-in-depth predicates mirroring the database gates so the app layer
 * never presents a planning affordance the database would refuse. The database
 * remains the authoritative enforcer; these predicates exist to keep the UI
 * honest, not to authorize anything.
 *
 * The manual journey completes without 3D or AI: region (manual_draw) ->
 * measurement (manual_entry) -> hairline (manual_draw, illustrative) ->
 * graft plan (manual zones, disclosed formula) -> submitted approval ->
 * Doctor decision. Clinical safety: AI outputs stay provisional proposals and
 * never enter the manual journey; approvals stay doctor-only.
 */

export const MANUAL_REGION_SOURCE_KINDS = ["manual"] as const;
export const MANUAL_REGION_AUTHORING_METHODS = ["manual_draw", "doctor_corrected"] as const;
export const MANUAL_REGION_COORDINATE_FRAME = "graftvision-manual-relative-v1";

export const MANUAL_MEASUREMENT_SOURCE_KINDS = ["manual"] as const;
export const MANUAL_MEASUREMENT_METHODS = ["manual_entry"] as const;

/** Hairline designs are manual-only by schema check; this mirrors that vocabulary. */
export const MANUAL_HAIRLINE_DESIGN_METHODS = ["manual_draw"] as const;

export function isManualRegionSource(sourceKind: string, authoringMethod: string): boolean {
  return (
    (MANUAL_REGION_SOURCE_KINDS as readonly string[]).includes(sourceKind) &&
    (MANUAL_REGION_AUTHORING_METHODS as readonly string[]).includes(authoringMethod)
  );
}

export function isManualMeasurementSource(sourceKind: string, methodCode: string): boolean {
  return (
    (MANUAL_MEASUREMENT_SOURCE_KINDS as readonly string[]).includes(sourceKind) &&
    (MANUAL_MEASUREMENT_METHODS as readonly string[]).includes(methodCode)
  );
}

export function isManualHairlineDesign(designMethod: string): boolean {
  return (MANUAL_HAIRLINE_DESIGN_METHODS as readonly string[]).includes(designMethod);
}

/**
 * Mirrors the manual fallback rule: a measurement with no value is only valid
 * when the unavailable reason is recorded.
 */
export function isValidUnavailableMeasurementFallback(
  valueNumeric: number | null | undefined,
  unavailableReason: string | null | undefined,
): boolean {
  if (valueNumeric === null || valueNumeric === undefined) {
    return typeof unavailableReason === "string" && unavailableReason.trim().length > 0;
  }
  return true;
}

/** Zone formulas the database accepts; anything else is rejected. */
export const DISCLOSED_GRAFT_FORMULAS = ["area_times_density_v1"] as const;

export function isDisclosedGraftFormula(formula: string): boolean {
  return (DISCLOSED_GRAFT_FORMULAS as readonly string[]).includes(formula);
}

/** Only a final_candidate plan may be submitted for approval. */
export const GRAFT_PLAN_SUBMITTABLE_STATES = ["final_candidate"] as const;

export function isSubmittablePlanState(planState: string): boolean {
  return (GRAFT_PLAN_SUBMITTABLE_STATES as readonly string[]).includes(planState);
}

export interface ManualJourneySubmittableInput {
  readonly regionSourceKind: string;
  readonly regionAuthoringMethod: string;
  readonly measurementSourceKind: string;
  readonly measurementMethodCode: string;
  readonly hairlineDesignMethod: string;
  readonly hairlineIllustrativeLabel: string;
  readonly graftZoneFormulas: readonly string[];
  readonly planState: string;
  /** Every upstream stage must pin its exact revision at submit time. */
  readonly pinnedRevisions: Readonly<Record<string, number>>;
  readonly requiredRevisionKeys: readonly string[];
}

/**
 * Mirrors the end-to-end manual journey gate: every stage is manual, the plan
 * is a final candidate with disclosed formulas, and all upstream revisions are
 * pinned exactly. No 3D/AI source may appear anywhere in the chain.
 */
export function isManualJourneySubmittable(input: ManualJourneySubmittableInput): boolean {
  if (!isManualRegionSource(input.regionSourceKind, input.regionAuthoringMethod)) return false;
  if (!isManualMeasurementSource(input.measurementSourceKind, input.measurementMethodCode))
    return false;
  if (!isManualHairlineDesign(input.hairlineDesignMethod)) return false;
  if (input.hairlineIllustrativeLabel !== HAIRLINE_ILLUSTRATIVE_LABEL) return false;
  if (!input.graftZoneFormulas.every(isDisclosedGraftFormula)) return false;
  if (!isSubmittablePlanState(input.planState)) return false;
  return input.requiredRevisionKeys.every(
    (key) =>
      typeof input.pinnedRevisions[key] === "number" &&
      Number.isInteger(input.pinnedRevisions[key]) &&
      input.pinnedRevisions[key] > 0,
  );
}
