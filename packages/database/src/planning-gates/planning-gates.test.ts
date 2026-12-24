import { describe, expect, it } from "vitest";

import { HAIRLINE_ILLUSTRATIVE_LABEL } from "../hairline";

import {
  DISCLOSED_GRAFT_FORMULAS,
  GRAFT_PLAN_SUBMITTABLE_STATES,
  MANUAL_HAIRLINE_DESIGN_METHODS,
  MANUAL_MEASUREMENT_METHODS,
  MANUAL_MEASUREMENT_SOURCE_KINDS,
  MANUAL_REGION_AUTHORING_METHODS,
  MANUAL_REGION_COORDINATE_FRAME,
  MANUAL_REGION_SOURCE_KINDS,
  isDisclosedGraftFormula,
  isManualHairlineDesign,
  isManualJourneySubmittable,
  isManualMeasurementSource,
  isManualRegionSource,
  isSubmittablePlanState,
  isValidUnavailableMeasurementFallback,
} from "./planning-gates";

const manualJourney = {
  regionSourceKind: "manual",
  regionAuthoringMethod: "manual_draw",
  measurementSourceKind: "manual",
  measurementMethodCode: "manual_entry",
  hairlineDesignMethod: "manual_draw",
  hairlineIllustrativeLabel: HAIRLINE_ILLUSTRATIVE_LABEL,
  graftZoneFormulas: ["area_times_density_v1"],
  planState: "final_candidate",
  pinnedRevisions: { region_revision: 2, measurement_revision: 1, hairline_revision: 1 },
  requiredRevisionKeys: ["region_revision", "measurement_revision", "hairline_revision"],
};

describe("manual-fallback planning journey gates", () => {
  describe("manual source vocabulary mirrors the database domains", () => {
    it("admits manual region sources only", () => {
      expect([...MANUAL_REGION_SOURCE_KINDS]).toEqual(["manual"]);
      expect([...MANUAL_REGION_AUTHORING_METHODS]).toEqual(["manual_draw", "doctor_corrected"]);
      expect(MANUAL_REGION_COORDINATE_FRAME).toBe("graftvision-manual-relative-v1");
      expect(isManualRegionSource("manual", "manual_draw")).toBe(true);
      expect(isManualRegionSource("model", "manual_draw")).toBe(false);
      expect(isManualRegionSource("manual", "auto_segment")).toBe(false);
    });

    it("admits manual measurement sources only", () => {
      expect([...MANUAL_MEASUREMENT_SOURCE_KINDS]).toEqual(["manual"]);
      expect([...MANUAL_MEASUREMENT_METHODS]).toEqual(["manual_entry"]);
      expect(isManualMeasurementSource("manual", "manual_entry")).toBe(true);
      expect(isManualMeasurementSource("calculated", "geometry_calculated")).toBe(false);
    });

    it("admits manual hairline designs only", () => {
      expect([...MANUAL_HAIRLINE_DESIGN_METHODS]).toEqual(["manual_draw"]);
      expect(isManualHairlineDesign("manual_draw")).toBe(true);
      expect(isManualHairlineDesign("ai_generated")).toBe(false);
    });

    it("keeps the disclosed graft formula catalogue fixed", () => {
      expect([...DISCLOSED_GRAFT_FORMULAS]).toEqual(["area_times_density_v1"]);
      expect(isDisclosedGraftFormula("area_times_density_v1")).toBe(true);
      expect(isDisclosedGraftFormula("mystery_v9")).toBe(false);
    });

    it("submits only final_candidate plans", () => {
      expect([...GRAFT_PLAN_SUBMITTABLE_STATES]).toEqual(["final_candidate"]);
      expect(isSubmittablePlanState("final_candidate")).toBe(true);
      expect(isSubmittablePlanState("draft")).toBe(false);
      expect(isSubmittablePlanState("stale")).toBe(false);
    });
  });

  describe("unavailable-measurement manual fallback", () => {
    it("accepts a missing value with a recorded reason", () => {
      expect(isValidUnavailableMeasurementFallback(null, "Donor area not assessable.")).toBe(true);
    });

    it("refuses a missing value without a reason", () => {
      expect(isValidUnavailableMeasurementFallback(null, null)).toBe(false);
      expect(isValidUnavailableMeasurementFallback(null, "  ")).toBe(false);
    });

    it("accepts a recorded value regardless of reason", () => {
      expect(isValidUnavailableMeasurementFallback(38.5, null)).toBe(true);
    });
  });

  describe("end-to-end journey gate", () => {
    it("admits a complete manual journey for submission", () => {
      expect(isManualJourneySubmittable(manualJourney)).toBe(true);
    });

    it("refuses any 3D or AI source in the chain", () => {
      expect(isManualJourneySubmittable({ ...manualJourney, regionSourceKind: "model" })).toBe(
        false,
      );
      expect(
        isManualJourneySubmittable({ ...manualJourney, measurementSourceKind: "calculated" }),
      ).toBe(false);
      expect(
        isManualJourneySubmittable({ ...manualJourney, hairlineDesignMethod: "ai_generated" }),
      ).toBe(false);
    });

    it("refuses a missing illustrative label", () => {
      expect(isManualJourneySubmittable({ ...manualJourney, hairlineIllustrativeLabel: "" })).toBe(
        false,
      );
    });

    it("refuses undisclosed formulas and non-candidate plans", () => {
      expect(
        isManualJourneySubmittable({ ...manualJourney, graftZoneFormulas: ["mystery_v9"] }),
      ).toBe(false);
      expect(isManualJourneySubmittable({ ...manualJourney, planState: "draft" })).toBe(false);
    });

    it("refuses unpinned or invalid upstream revisions", () => {
      expect(
        isManualJourneySubmittable({
          ...manualJourney,
          pinnedRevisions: { region_revision: 2, measurement_revision: 1 },
        }),
      ).toBe(false);
      expect(
        isManualJourneySubmittable({
          ...manualJourney,
          pinnedRevisions: { region_revision: 0, measurement_revision: 1, hairline_revision: 1 },
        }),
      ).toBe(false);
    });
  });
});
