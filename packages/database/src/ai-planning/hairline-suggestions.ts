import "server-only";

import { DatabaseBoundaryError } from "../server";

import { AI_SUGGESTION_BADGE, ILLUSTRATIVE_SUGGESTION_NOTE } from "./labels";

import type { CurveControlPoint } from "../model-annotation";
import type {
  HairlineCurveVariant,
  HairlineSuggestionInput,
  HairlineSuggestionSet,
  HairlineVariantId,
} from "./types";

/**
 * Illustrative vertical offset applied in uncalibrated normalized
 * coordinates. This is a design-space nudge for suggestion variants, not
 * a measured clinical distance.
 */
const ILLUSTRATIVE_OFFSET = 0.02;

const VARIANT_DEFINITIONS: Array<{
  variantId: HairlineVariantId;
  label: string;
  offsetNote: string;
  yOffset: number;
}> = [
  {
    variantId: "conservative",
    label: "Conservative",
    offsetNote:
      "Illustrative offset in uncalibrated normalized coordinates — not a measured distance.",
    yOffset: ILLUSTRATIVE_OFFSET,
  },
  {
    variantId: "balanced",
    label: "Balanced",
    offsetNote: "As detected, smoothed presentation.",
    yOffset: 0,
  },
  {
    variantId: "lowered",
    label: "Lowered",
    offsetNote:
      "Illustrative offset in uncalibrated normalized coordinates — not a measured distance.",
    yOffset: -ILLUSTRATIVE_OFFSET,
  },
];

function assertFiniteCoordinate(value: number, field: string): void {
  if (!Number.isFinite(value)) {
    throw new DatabaseBoundaryError(`${field} must be a finite number in normalized coordinates.`);
  }
}

/**
 * Age-aware hairline default rules. Encodes the standard principle of
 * age-appropriate, conservative hairline design in younger patients with
 * likely progressive loss. Rule id "age-hairline-default-v1-prototype" —
 * PROVISIONAL, pending Dr Sheraz clinical validation.
 *
 * The rule only chooses the preselected default variant and annotates
 * guidance; every variant still requires an explicit doctor decision.
 */
export interface AgeHairlineBand {
  minAge: number;
  maxAge: number;
  defaultVariantId: HairlineVariantId;
  ageNotes: Record<HairlineVariantId, string>;
}

export interface AgeHairlineRules {
  ruleId: string;
  bands: AgeHairlineBand[];
}

export const AGE_HAIRLINE_RULES: AgeHairlineRules = {
  ruleId: "age-hairline-default-v1-prototype",
  bands: [
    {
      minAge: 18,
      maxAge: 24,
      defaultVariantId: "conservative",
      ageNotes: {
        conservative:
          "Default at this age: conservative design is appropriate for younger patients with likely progressive loss.",
        balanced: "",
        lowered: "Not recommended at this age — discuss future loss.",
      },
    },
    {
      minAge: 25,
      maxAge: 35,
      defaultVariantId: "balanced",
      ageNotes: {
        conservative: "",
        balanced: "Default at this age.",
        lowered: "",
      },
    },
    {
      minAge: 36,
      maxAge: 50,
      defaultVariantId: "balanced",
      ageNotes: {
        conservative: "",
        balanced: "Default at this age.",
        lowered: "Lowered variant is available; discuss long-term progression with the patient.",
      },
    },
    {
      minAge: 51,
      maxAge: 90,
      defaultVariantId: "balanced",
      ageNotes: {
        conservative: "",
        balanced: "Default at this age.",
        lowered:
          "Lowered variant is available — review with caution given age-related progression.",
      },
    },
  ],
};

/**
 * Derives three labeled hairline suggestion variants from a base curve.
 *
 * - `balanced`: base control points unchanged ("as detected, smoothed
 *   presentation")
 * - `conservative`: control points offset +0.02 in y
 * - `lowered`: control points offset −0.02 in y
 *
 * Offsets are in uncalibrated normalized coordinates and carry an
 * illustrative offset note; they are not measured distances. The
 * patient's age selects the default variant and annotates each variant
 * with age-specific guidance. Pure: no I/O, deterministic for a given
 * input.
 */
export function suggestHairlineVariants(
  input: HairlineSuggestionInput,
  provenance: HairlineSuggestionSet["provenance"],
): HairlineSuggestionSet {
  if (!input || !Array.isArray(input.baseCurve) || input.baseCurve.length < 4) {
    throw new DatabaseBoundaryError("Hairline suggestion requires at least 4 base control points.");
  }
  if (typeof input.sourceDescription !== "string" || input.sourceDescription.length === 0) {
    throw new DatabaseBoundaryError("sourceDescription must be a non-empty string.");
  }
  if (typeof input.coordinateFrame !== "string" || input.coordinateFrame.length === 0) {
    throw new DatabaseBoundaryError("coordinateFrame must be a non-empty string.");
  }
  if (!Number.isFinite(input.patientAgeYears)) {
    throw new DatabaseBoundaryError("patientAgeYears must be a finite number.");
  }
  if (!(input.patientAgeYears >= 18 && input.patientAgeYears <= 90)) {
    throw new DatabaseBoundaryError("patientAgeYears must be in [18, 90].");
  }

  const band = AGE_HAIRLINE_RULES.bands.find(
    (candidate) =>
      input.patientAgeYears >= candidate.minAge && input.patientAgeYears <= candidate.maxAge,
  );
  if (!band) {
    throw new DatabaseBoundaryError("patientAgeYears falls outside the age rule bands.");
  }

  for (const point of input.baseCurve) {
    if (typeof point.id !== "string" || point.id.length === 0) {
      throw new DatabaseBoundaryError("Control point id must be a non-empty string.");
    }
    assertFiniteCoordinate(point.order_index, "order_index");
    assertFiniteCoordinate(point.x, "x");
    assertFiniteCoordinate(point.y, "y");
    assertFiniteCoordinate(point.z, "z");
  }

  const variants: HairlineCurveVariant[] = VARIANT_DEFINITIONS.map((definition) => {
    const controlPoints: CurveControlPoint[] = input.baseCurve.map((point) => ({
      id: point.id,
      order_index: point.order_index,
      x: point.x,
      y: point.y + definition.yOffset,
      z: point.z,
    }));
    return {
      variantId: definition.variantId,
      label: definition.label,
      controlPoints,
      offsetNote: definition.offsetNote,
      ageNote: band.ageNotes[definition.variantId],
    };
  });

  return {
    variants,
    defaultVariantId: band.defaultVariantId,
    provenance,
    labeling: {
      badge: AI_SUGGESTION_BADGE,
      note: ILLUSTRATIVE_SUGGESTION_NOTE,
    },
  };
}
