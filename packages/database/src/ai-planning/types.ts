import "server-only";

import type { CurveControlPoint } from "../model-annotation";

/**
 * Kind of AI-assisted planning proposal the pure calculation library can
 * produce. These are pre-clinical, provisional suggestions; they never
 * become clinical state without a recorded doctor decision.
 */
export type AiPlanningProposalKind = "graft_estimate" | "donor_assessment" | "hairline_suggestion";

/**
 * Proposal lifecycle status. Note: there is deliberately no "approved"
 * status — a doctor accepting a suggestion is not a clinical approval
 * (clinical finality belongs to the approval domain).
 */
export type AiPlanningProposalStatus =
  "proposed" | "accepted" | "modified" | "rejected" | "imported" | "superseded";

/** Decision a doctor may record on a proposal. */
export type AiPlanningDecision = "accepted" | "rejected" | "modified";

/**
 * Provenance envelope attached to every AI-planning output, so the source
 * and assumptions of a suggestion are always traceable.
 */
export interface AiPlanningProvenance {
  pipeline: "graftvision-ai-planning";
  pipelineVersion: string;
  formula: string;
  formulaVersion: string;
  adapter: string;
  adapterVersion: string;
  modelName: string | null;
  modelVersion: string | null;
  artifactChecksum: string | null;
  inputContract: string;
  generatedAt: string;
}

export type RegionRole = "recipient" | "donor" | "excluded";

/** Shared provisional labeling carried on every AI-planning output. */
export interface AiPlanningLabeling {
  badge: string;
  note: string;
}

export interface GraftEstimateRegionInput {
  regionVersionId: string;
  regionCode: string;
  regionRole: RegionRole;
  areaCm2: number;
  targetDensityFuPerCm2: number;
}

export interface GraftEstimateInput {
  regions: GraftEstimateRegionInput[];
  method: "FUE" | "FUT";
  methodYield: number;
  coverageFactor: number;
  uncertainty: number;
  /** Caller-stated method used to obtain the region areas, e.g. "region-boundary-planimetry-v1". */
  areaMethod: string;
  /** Caller-stated limits of the area measurement, e.g. uncalibrated areas are approximate. */
  areaLimits: string[];
  areaCalibration: AreaCalibration;
}

export type AreaCalibration = "verified" | "unverified" | "not_applicable";

/** Bald-area (recipient) reporting bundled with the graft estimate. */
export interface GraftAreaReport {
  totalRecipientCm2: number;
  perRegion: Array<{
    regionCode: string;
    areaCm2: number;
  }>;
  method: string;
  calibration: AreaCalibration;
  limits: string[];
}

export interface GraftRegionEstimate {
  regionVersionId: string;
  regionCode: string;
  grafts: number;
}

export interface PreliminaryGraftRange {
  perRegion: GraftRegionEstimate[];
  totalGrafts: number;
  rangeMin: number;
  rangeMax: number;
  unit: "graft_count";
  areaReport: GraftAreaReport;
  assumptions: Record<string, unknown>;
  provenance: AiPlanningProvenance;
  labeling: AiPlanningLabeling;
}

export interface DonorZoneInput {
  regionVersionId: string;
  regionCode: string;
  safeAreaCm2: number;
  densityFuPerCm2: number;
  miniaturizationRatio: number;
}

export interface DonorAssessmentInput {
  zones: DonorZoneInput[];
  safetyFactor: number;
  uncertainty: number;
}

export interface DonorZoneCapacity {
  regionVersionId: string;
  regionCode: string;
  harvestableGrafts: number;
}

export interface ProvisionalDonorAssessment {
  perZone: DonorZoneCapacity[];
  totalHarvestable: number;
  rangeMin: number;
  rangeMax: number;
  unit: "graft_count";
  limits: string[];
  assumptions: Record<string, unknown>;
  provenance: AiPlanningProvenance;
  labeling: AiPlanningLabeling;
}

export interface HairlineSuggestionInput {
  baseCurve: CurveControlPoint[];
  sourceDescription: string;
  coordinateFrame: string;
  /** Required; drives age-aware hairline defaults (validated 18–90). */
  patientAgeYears: number;
}

export type HairlineVariantId = "conservative" | "balanced" | "lowered";

export interface HairlineCurveVariant {
  variantId: HairlineVariantId;
  label: string;
  controlPoints: CurveControlPoint[];
  offsetNote: string;
  /** Age-specific guidance for this variant (may be empty). */
  ageNote: string;
}

export interface HairlineSuggestionSet {
  variants: HairlineCurveVariant[];
  /** Preselected default per the age-aware rules; every variant still needs an explicit doctor decision. */
  defaultVariantId: HairlineVariantId;
  provenance: AiPlanningProvenance;
  labeling: AiPlanningLabeling;
}

/**
 * Kind of AI zone overlay shown on the scalp viewer.
 */
export type ZoneOverlayKind = "donor_area" | "implantation_area" | "front_hairline";

/**
 * Translucent zone overlay for the scalp viewer: a closed boundary loop in
 * normalized coordinates with a canonical zone color. AI suggestions carry
 * the same provisional labeling and decision gating as other proposal
 * items.
 */
export interface ZoneOverlay {
  zoneKind: ZoneOverlayKind;
  label: string;
  color: string;
  opacity: number;
  boundaryPoints: CurveControlPoint[];
  sourceNote: string;
}

/**
 * Canonical overlay colors for the AI zone overlays. These are the single
 * source of zone colors used by the viewer and any rendered overlay.
 */
export const ZONE_OVERLAY_COLORS: Record<ZoneOverlayKind, string> = {
  donor_area: "#2F9E44",
  implantation_area: "#1C7ED6",
  front_hairline: "#F08C00",
};
