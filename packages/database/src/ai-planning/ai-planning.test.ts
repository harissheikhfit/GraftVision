import { describe, expect, it } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  DONOR_ASSESSMENT_DEFAULTS,
  DONOR_ASSESSMENT_LIMITS,
  assessDonorCapacity,
} from "./donor-assessment";
import {
  AI_PLANNING_DEFAULT_REGION_ROLES,
  GRAFT_ESTIMATOR_DEFAULTS,
  estimateGraftRange,
} from "./graft-estimator";
import { AGE_HAIRLINE_RULES, suggestHairlineVariants } from "./hairline-suggestions";
import {
  AI_SUGGESTION_BADGE,
  DONOR_LIMITS_NOTE,
  ILLUSTRATIVE_SUGGESTION_NOTE,
  PRELIMINARY_RANGE_NOTE,
  labelPreliminary,
} from "./labels";
import { ZONE_OVERLAY_COLORS } from "./types";

import type { CurveControlPoint } from "../model-annotation";
import type { AiPlanningProvenance } from "./types";

const REGION_A = "d4000000-0000-4000-8000-000000000001";
const REGION_B = "d4000000-0000-4000-8000-000000000002";
const ZONE_A = "d4000000-0000-4000-8000-000000000003";

// Caller-stated area-measurement metadata shared by the graft estimate fixtures.
const AREA_FIELDS = {
  areaMethod: "region-boundary-planimetry-v1",
  areaLimits: ["Uncalibrated areas are approximate."],
  areaCalibration: "unverified" as const,
};

function makeProvenance(formula: string): AiPlanningProvenance {
  return {
    pipeline: "graftvision-ai-planning",
    pipelineVersion: "0.1.0-prototype",
    formula,
    formulaVersion: "1",
    adapter: "synthetic-test-adapter",
    adapterVersion: "1",
    modelName: null,
    modelVersion: null,
    artifactChecksum: null,
    inputContract: "ai-planning-test-v1",
    generatedAt: "2026-09-28T00:00:00.000Z",
  };
}

describe("graft estimator", () => {
  it("computes a known hand calculation", () => {
    const result = estimateGraftRange(
      {
        regions: [
          {
            regionVersionId: REGION_A,
            regionCode: "frontal_recipient_region",
            regionRole: "recipient",
            areaCm2: 50,
            targetDensityFuPerCm2: 60,
          },
          {
            regionVersionId: REGION_B,
            regionCode: "mid_scalp_region",
            regionRole: "recipient",
            areaCm2: 25,
            targetDensityFuPerCm2: 60,
          },
        ],
        method: "FUE",
        methodYield: 0.9,
        coverageFactor: 1.0,
        ...AREA_FIELDS,
        uncertainty: 0.15,
      },
      makeProvenance("graft-estimator-formula-v1"),
    );

    // per region: 50×60×0.9 = 2700, 25×60×0.9 = 1350; total 4050
    expect(result.totalGrafts).toBe(4050);
    // min: 4050×0.85 = 3442.5 → down to 3400; max: 4050×1.15 = 4665.5 → up to 4700
    expect(result.rangeMin).toBe(3400);
    expect(result.rangeMax).toBe(4700);
    expect(result.unit).toBe("graft_count");
    expect(result.perRegion).toHaveLength(2);
    expect(result.perRegion[0]).toMatchObject({
      regionVersionId: REGION_A,
      regionCode: "frontal_recipient_region",
      grafts: 2700,
    });
    expect(result.assumptions).toMatchObject({
      formulaId: "graft-estimator-formula-v1",
      method: "FUE",
      methodYield: 0.9,
      coverageFactor: 1.0,
      ...AREA_FIELDS,
      uncertainty: 0.15,
    });
    expect(result.provenance.formula).toBe("graft-estimator-formula-v1");
  });

  it("rounds min down and max up to the nearest 50 grafts", () => {
    const result = estimateGraftRange(
      {
        regions: [
          {
            regionVersionId: REGION_A,
            regionCode: "frontal_recipient_region",
            regionRole: "recipient",
            areaCm2: 50,
            targetDensityFuPerCm2: 60,
          },
        ],
        method: "FUE",
        methodYield: 0.9,
        coverageFactor: 1.0,
        ...AREA_FIELDS,
        uncertainty: 0.15,
      },
      makeProvenance("graft-estimator-formula-v1"),
    );

    // total 2700; 2700×0.85 = 2295 → 2250; 2700×1.15 = 3105 → 3150
    expect(result.rangeMin).toBe(2250);
    expect(result.rangeMax).toBe(3150);
    expect(result.rangeMin % 50).toBe(0);
    expect(result.rangeMax % 50).toBe(0);
    expect(result.rangeMin).toBeLessThanOrEqual(result.totalGrafts);
    expect(result.rangeMax).toBeGreaterThanOrEqual(result.totalGrafts);
  });

  it("is deterministic: same input gives the same output", () => {
    const input = {
      regions: [
        {
          regionVersionId: REGION_A,
          regionCode: "frontal_recipient_region",
          regionRole: "recipient" as const,
          areaCm2: 42.5,
          targetDensityFuPerCm2: 55,
        },
      ],
      method: "FUE" as const,
      methodYield: 0.9,
      coverageFactor: 1.0,
      ...AREA_FIELDS,
      uncertainty: 0.15,
    };
    const first = estimateGraftRange(input, makeProvenance("x"));
    const second = estimateGraftRange(input, makeProvenance("x"));
    expect(second).toEqual(first);
  });

  it("uses the caller-supplied regionRole, not a hardcoded code map", () => {
    const result = estimateGraftRange(
      {
        regions: [
          {
            regionVersionId: REGION_A,
            regionCode: "donor_rear_region",
            regionRole: "recipient",
            areaCm2: 10,
            targetDensityFuPerCm2: 50,
          },
        ],
        method: "FUE",
        methodYield: 1,
        coverageFactor: 1,
        ...AREA_FIELDS,
        uncertainty: 0,
      },
      makeProvenance("x"),
    );
    expect(result.totalGrafts).toBe(500);
  });

  it("skips donor and excluded regions in the graft estimate", () => {
    const result = estimateGraftRange(
      {
        regions: [
          {
            regionVersionId: REGION_A,
            regionCode: "frontal_recipient_region",
            regionRole: "recipient",
            areaCm2: 10,
            targetDensityFuPerCm2: 50,
          },
          {
            regionVersionId: REGION_B,
            regionCode: "donor_rear_region",
            regionRole: "donor",
            areaCm2: 100,
            targetDensityFuPerCm2: 80,
          },
        ],
        method: "FUE",
        methodYield: 1,
        coverageFactor: 1,
        ...AREA_FIELDS,
        uncertainty: 0,
      },
      makeProvenance("x"),
    );
    expect(result.perRegion).toHaveLength(1);
    expect(result.totalGrafts).toBe(500);
  });

  it("rejects invalid inputs with DatabaseBoundaryError", () => {
    const base = {
      method: "FUE" as const,
      methodYield: 0.9,
      coverageFactor: 1.0,
      uncertainty: 0.15,
      ...AREA_FIELDS,
    };
    const goodRegion = {
      regionVersionId: REGION_A,
      regionCode: "frontal_recipient_region",
      regionRole: "recipient" as const,
      areaCm2: 10,
      targetDensityFuPerCm2: 50,
    };

    expect(() =>
      estimateGraftRange(
        { ...base, regions: [{ ...goodRegion, areaCm2: -1 }] },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      estimateGraftRange(
        { ...base, regions: [{ ...goodRegion, regionVersionId: "not-a-uuid" }] },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      estimateGraftRange({ ...base, regions: [goodRegion], uncertainty: 0.6 }, makeProvenance("x")),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      estimateGraftRange({ ...base, regions: [goodRegion], methodYield: 0 }, makeProvenance("x")),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      estimateGraftRange(
        {
          ...base,
          regions: [
            {
              ...goodRegion,
              regionRole: "donor" as const,
            },
          ],
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);
  });

  it("carries the provisional badge and note", () => {
    const result = estimateGraftRange(
      {
        regions: [
          {
            regionVersionId: REGION_A,
            regionCode: "frontal_recipient_region",
            regionRole: "recipient",
            areaCm2: 10,
            targetDensityFuPerCm2: 50,
          },
        ],
        method: "FUE",
        methodYield: 0.9,
        coverageFactor: 1.0,
        uncertainty: 0.15,
        ...AREA_FIELDS,
      },
      makeProvenance("x"),
    );
    expect(result.labeling.badge).toContain("provisional");
    expect(result.labeling.note).toBe(PRELIMINARY_RANGE_NOTE);
  });

  it("reports recipient bald area with method, calibration, and limits", () => {
    const result = estimateGraftRange(
      {
        regions: [
          {
            regionVersionId: REGION_A,
            regionCode: "frontal_recipient_region",
            regionRole: "recipient",
            areaCm2: 42.54,
            targetDensityFuPerCm2: 60,
          },
          {
            regionVersionId: REGION_B,
            regionCode: "mid_scalp_region",
            regionRole: "recipient",
            areaCm2: 25,
            targetDensityFuPerCm2: 60,
          },
          {
            regionVersionId: ZONE_A,
            regionCode: "donor_rear_region",
            regionRole: "donor",
            areaCm2: 100,
            targetDensityFuPerCm2: 80,
          },
        ],
        method: "FUE",
        methodYield: 0.9,
        coverageFactor: 1.0,
        uncertainty: 0.15,
        ...AREA_FIELDS,
      },
      makeProvenance("graft-estimator-formula-v1"),
    );

    // 42.54 + 25 = 67.54 → 67.5; donor region excluded from the area report
    expect(result.areaReport.totalRecipientCm2).toBe(67.5);
    expect(result.areaReport.perRegion).toEqual([
      { regionCode: "frontal_recipient_region", areaCm2: 42.5 },
      { regionCode: "mid_scalp_region", areaCm2: 25 },
    ]);
    expect(result.areaReport.method).toBe("region-boundary-planimetry-v1");
    expect(result.areaReport.calibration).toBe("unverified");
    expect(result.areaReport.limits).toEqual(["Uncalibrated areas are approximate."]);
  });

  it("rejects an empty area method or unknown area calibration", () => {
    const goodRegion = {
      regionVersionId: REGION_A,
      regionCode: "frontal_recipient_region",
      regionRole: "recipient" as const,
      areaCm2: 10,
      targetDensityFuPerCm2: 50,
    };

    expect(() =>
      estimateGraftRange(
        {
          regions: [goodRegion],
          method: "FUE",
          methodYield: 0.9,
          coverageFactor: 1.0,
          uncertainty: 0.15,
          areaMethod: "",
          areaLimits: [],
          areaCalibration: "unverified",
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      estimateGraftRange(
        {
          regions: [goodRegion],
          method: "FUE",
          methodYield: 0.9,
          coverageFactor: 1.0,
          uncertainty: 0.15,
          ...AREA_FIELDS,
          areaCalibration: "rough_guess" as "unverified",
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);
  });

  it("exposes prototype defaults and a 9-code default region-role map", () => {
    expect(GRAFT_ESTIMATOR_DEFAULTS.methodYieldFUE).toBe(0.9);
    expect(GRAFT_ESTIMATOR_DEFAULTS.methodYieldFUT).toBe(0.95);
    expect(GRAFT_ESTIMATOR_DEFAULTS.coverageFactor).toBe(1.0);
    expect(GRAFT_ESTIMATOR_DEFAULTS.uncertainty).toBe(0.15);
    expect(Object.keys(AI_PLANNING_DEFAULT_REGION_ROLES)).toHaveLength(9);
    expect(AI_PLANNING_DEFAULT_REGION_ROLES["frontal_recipient_region"]).toBe("recipient");
    expect(AI_PLANNING_DEFAULT_REGION_ROLES["donor_rear_region"]).toBe("donor");
    expect(AI_PLANNING_DEFAULT_REGION_ROLES["exclusion_region"]).toBe("excluded");
  });
});

describe("donor assessment", () => {
  it("computes a known hand calculation", () => {
    const result = assessDonorCapacity(
      {
        zones: [
          {
            regionVersionId: ZONE_A,
            regionCode: "donor_rear_region",
            safeAreaCm2: 100,
            densityFuPerCm2: 70,
            miniaturizationRatio: 0.1,
          },
        ],
        safetyFactor: 0.7,
        uncertainty: 0.15,
      },
      makeProvenance("donor-assessment-formula-v1"),
    );

    // 100×70×0.9×0.7 = 4410
    expect(result.totalHarvestable).toBeCloseTo(4410, 6);
    // min: 4410×0.85 = 3748.5 → 3700; max: 4410×1.15 = 5071.5 → 5100
    expect(result.rangeMin).toBe(3700);
    expect(result.rangeMax).toBe(5100);
    expect(result.unit).toBe("graft_count");
    expect(result.limits).toEqual(DONOR_ASSESSMENT_LIMITS);
    expect(result.assumptions).toMatchObject({
      formulaId: "donor-assessment-formula-v1",
      safetyFactor: 0.7,
      uncertainty: 0.15,
    });
  });

  it("is deterministic: same input gives the same output", () => {
    const input = {
      zones: [
        {
          regionVersionId: ZONE_A,
          regionCode: "donor_rear_region",
          safeAreaCm2: 83.3,
          densityFuPerCm2: 61.2,
          miniaturizationRatio: 0.12,
        },
      ],
      safetyFactor: 0.7,
      uncertainty: 0.15,
    };
    expect(assessDonorCapacity(input, makeProvenance("x"))).toEqual(
      assessDonorCapacity(input, makeProvenance("x")),
    );
  });

  it("rejects invalid inputs with DatabaseBoundaryError", () => {
    const goodZone = {
      regionVersionId: ZONE_A,
      regionCode: "donor_rear_region",
      safeAreaCm2: 100,
      densityFuPerCm2: 70,
      miniaturizationRatio: 0.1,
    };

    expect(() =>
      assessDonorCapacity(
        {
          zones: [{ ...goodZone, miniaturizationRatio: 1 }],
          safetyFactor: 0.7,
          uncertainty: 0.15,
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      assessDonorCapacity(
        {
          zones: [{ ...goodZone, miniaturizationRatio: -0.2 }],
          safetyFactor: 0.7,
          uncertainty: 0.15,
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      assessDonorCapacity(
        {
          zones: [goodZone],
          safetyFactor: 1.5,
          uncertainty: 0.15,
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      assessDonorCapacity(
        {
          zones: [goodZone],
          safetyFactor: 0.7,
          uncertainty: 0.75,
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      assessDonorCapacity({ zones: [], safetyFactor: 0.7, uncertainty: 0.15 }, makeProvenance("x")),
    ).toThrow(DatabaseBoundaryError);
  });

  it("carries the provisional badge, note, and stated limits", () => {
    const result = assessDonorCapacity(
      {
        zones: [
          {
            regionVersionId: ZONE_A,
            regionCode: "donor_rear_region",
            safeAreaCm2: 100,
            densityFuPerCm2: 70,
            miniaturizationRatio: 0.1,
          },
        ],
        safetyFactor: 0.7,
        uncertainty: 0.15,
      },
      makeProvenance("x"),
    );
    expect(result.labeling.badge).toContain("provisional");
    expect(result.labeling.note).toBe(PRELIMINARY_RANGE_NOTE);
    expect(result.limits.join(" ")).toContain("scarring");
  });

  it("exposes prototype defaults", () => {
    expect(DONOR_ASSESSMENT_DEFAULTS.safetyFactor).toBe(0.7);
    expect(DONOR_ASSESSMENT_DEFAULTS.uncertainty).toBe(0.15);
  });
});

describe("hairline suggestions", () => {
  const baseCurve = [
    { id: "p0", order_index: 0, x: 0.2, y: 0.5, z: 0 },
    { id: "p1", order_index: 1, x: 0.4, y: 0.48, z: 0 },
    { id: "p2", order_index: 2, x: 0.6, y: 0.48, z: 0 },
    { id: "p3", order_index: 3, x: 0.8, y: 0.5, z: 0 },
  ];

  it("returns three variants with stable ids", () => {
    const result = suggestHairlineVariants(
      {
        baseCurve,
        sourceDescription: "synthetic test curve",
        patientAgeYears: 30,
        coordinateFrame: "graftvision-model-normalization-v1",
      },
      makeProvenance("hairline-variants-formula-v1"),
    );

    expect(result.variants).toHaveLength(3);
    expect(result.variants.map((variant) => variant.variantId)).toEqual([
      "conservative",
      "balanced",
      "lowered",
    ]);
  });

  it("keeps balanced identical and offsets conservative/lowered by ±0.02 in y", () => {
    const result = suggestHairlineVariants(
      {
        baseCurve,
        sourceDescription: "synthetic test curve",
        patientAgeYears: 30,
        coordinateFrame: "graftvision-model-normalization-v1",
      },
      makeProvenance("x"),
    );

    const byId = new Map(result.variants.map((variant) => [variant.variantId, variant] as const));
    const getVariant = (id: "conservative" | "balanced" | "lowered") => {
      const found = byId.get(id);
      if (!found) {
        throw new Error(`missing variant ${id}`);
      }
      return found;
    };
    const pointAt = (points: CurveControlPoint[], index: number) => {
      const point = points[index];
      if (!point) {
        throw new Error(`missing control point at index ${index}`);
      }
      return point;
    };
    for (let index = 0; index < baseCurve.length; index += 1) {
      const basePoint = pointAt(baseCurve, index);
      const balancedPoint = pointAt(getVariant("balanced").controlPoints, index);
      const conservativePoint = pointAt(getVariant("conservative").controlPoints, index);
      const loweredPoint = pointAt(getVariant("lowered").controlPoints, index);
      expect(balancedPoint.y).toBeCloseTo(basePoint.y, 10);
      expect(conservativePoint.y).toBeCloseTo(basePoint.y + 0.02, 10);
      expect(loweredPoint.y).toBeCloseTo(basePoint.y - 0.02, 10);
      expect(conservativePoint.x).toBe(basePoint.x);
    }
  });

  it("is deterministic: same input gives the same output", () => {
    const input = {
      baseCurve,
      sourceDescription: "synthetic test curve",
      patientAgeYears: 30,
      coordinateFrame: "graftvision-model-normalization-v1",
    };
    expect(suggestHairlineVariants(input, makeProvenance("x"))).toEqual(
      suggestHairlineVariants(input, makeProvenance("x")),
    );
  });

  it("rejects too few points or non-finite coordinates", () => {
    expect(() =>
      suggestHairlineVariants(
        {
          baseCurve: baseCurve.slice(0, 3),
          sourceDescription: "synthetic test curve",
          patientAgeYears: 30,
          coordinateFrame: "graftvision-model-normalization-v1",
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);

    expect(() =>
      suggestHairlineVariants(
        {
          baseCurve: [...baseCurve.slice(0, 3), { id: "p3", order_index: 3, x: NaN, y: 0.5, z: 0 }],
          sourceDescription: "synthetic test curve",
          patientAgeYears: 30,
          coordinateFrame: "graftvision-model-normalization-v1",
        },
        makeProvenance("x"),
      ),
    ).toThrow(DatabaseBoundaryError);
  });

  it("carries the provisional badge and illustrative note with offset caveats", () => {
    const result = suggestHairlineVariants(
      {
        baseCurve,
        sourceDescription: "synthetic test curve",
        patientAgeYears: 30,
        coordinateFrame: "graftvision-model-normalization-v1",
      },
      makeProvenance("x"),
    );
    expect(result.labeling.badge).toContain("provisional");
    expect(result.labeling.note).toBe(ILLUSTRATIVE_SUGGESTION_NOTE);
    expect(result.labeling.note).toContain("Illustrative");
    const conservative = result.variants.find((variant) => variant.variantId === "conservative");
    expect(conservative?.offsetNote).toContain("not a measured distance");
    const balanced = result.variants.find((variant) => variant.variantId === "balanced");
    expect(balanced?.offsetNote).toContain("As detected");
  });

  it("defaults to conservative under age 25 and flags lowered", () => {
    const result = suggestHairlineVariants(
      {
        baseCurve,
        sourceDescription: "synthetic test curve",
        patientAgeYears: 22,
        coordinateFrame: "graftvision-model-normalization-v1",
      },
      makeProvenance("x"),
    );
    expect(result.defaultVariantId).toBe("conservative");
    const lowered = result.variants.find((variant) => variant.variantId === "lowered");
    expect(lowered?.ageNote).toContain("Not recommended at this age");
    const conservative = result.variants.find((variant) => variant.variantId === "conservative");
    expect(conservative?.ageNote.length).toBeGreaterThan(0);
  });

  it("defaults to balanced for ages 25+ and keeps lowered available", () => {
    const adult = suggestHairlineVariants(
      {
        baseCurve,
        sourceDescription: "synthetic test curve",
        patientAgeYears: 30,
        coordinateFrame: "graftvision-model-normalization-v1",
      },
      makeProvenance("x"),
    );
    expect(adult.defaultVariantId).toBe("balanced");

    const older = suggestHairlineVariants(
      {
        baseCurve,
        sourceDescription: "synthetic test curve",
        patientAgeYears: 60,
        coordinateFrame: "graftvision-model-normalization-v1",
      },
      makeProvenance("x"),
    );
    expect(older.defaultVariantId).toBe("balanced");
    const lowered = older.variants.find((variant) => variant.variantId === "lowered");
    expect(lowered?.ageNote).toContain("caution");
  });

  it("rejects ages outside 18–90", () => {
    for (const age of [17, 91, Number.NaN]) {
      expect(() =>
        suggestHairlineVariants(
          {
            baseCurve,
            sourceDescription: "synthetic test curve",
            patientAgeYears: age,
            coordinateFrame: "graftvision-model-normalization-v1",
          },
          makeProvenance("x"),
        ),
      ).toThrow(DatabaseBoundaryError);
    }
  });

  it("documents the provisional age-hairline rule id", () => {
    expect(AGE_HAIRLINE_RULES.ruleId).toBe("age-hairline-default-v1-prototype");
    expect(AGE_HAIRLINE_RULES.bands).toHaveLength(4);
  });
});

describe("zone overlays", () => {
  it("uses the canonical overlay colors", () => {
    expect(ZONE_OVERLAY_COLORS).toEqual({
      donor_area: "#2F9E44",
      implantation_area: "#1C7ED6",
      front_hairline: "#F08C00",
    });
  });
});

describe("labels", () => {
  it("exposes the single source of provisional UI strings", () => {
    expect(AI_SUGGESTION_BADGE).toContain("provisional");
    expect(AI_SUGGESTION_BADGE).toContain("doctor review required");
    expect(ILLUSTRATIVE_SUGGESTION_NOTE).toContain("Illustrative");
    expect(PRELIMINARY_RANGE_NOTE).toContain("Preliminary");
    expect(DONOR_LIMITS_NOTE.length).toBeGreaterThan(0);
  });

  it("labelPreliminary returns the badge and the kind-appropriate note", () => {
    expect(labelPreliminary("graft_estimate")).toEqual({
      badge: AI_SUGGESTION_BADGE,
      note: PRELIMINARY_RANGE_NOTE,
    });
    expect(labelPreliminary("donor_assessment").note).toBe(PRELIMINARY_RANGE_NOTE);
    expect(labelPreliminary("hairline_suggestion").note).toBe(ILLUSTRATIVE_SUGGESTION_NOTE);
  });
});
