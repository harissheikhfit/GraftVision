import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import {
  GRAFT_PLAN_FORMULA_DISCLOSURE,
  GraftPlanPanel,
  type GraftPlanViewModel,
} from "./GraftPlanPanel";

const preliminaryLabel = "Preliminary graft plan — requires formal doctor approval.";

function buildPlan(): GraftPlanViewModel {
  return {
    planLabel: "Frontal restoration",
    revision: 1,
    versionNumber: 1,
    planState: "draft",
    zones: [
      {
        key: "z1",
        zoneLabel: "Frontal",
        areaCm2: 40,
        densityPerCm2: 40,
        formula: "area_times_density_v1",
        estimateGrafts: 1600,
        rangeLowGrafts: 1400,
        rangeHighGrafts: 1800,
        effectiveGrafts: 1700,
        doctorAdjustedGrafts: 1700,
        adjustmentReason: "High density observed on inspection",
      },
    ],
    donorNote: "Occipital donor adequate.",
    estimatedCapacityGrafts: 5000,
    totalEstimateGrafts: 1600,
    totalRangeLowGrafts: 1400,
    totalRangeHighGrafts: 1800,
    staleTriggerNote: null,
  };
}

function renderPanel(overrides: Partial<Parameters<typeof GraftPlanPanel>[0]> = {}) {
  const onSave = vi.fn();
  render(
    <GraftPlanPanel
      preliminaryLabel={preliminaryLabel}
      plan={buildPlan()}
      warnings={[]}
      canEdit
      conflict={null}
      saving={false}
      onSave={onSave}
      {...overrides}
    />,
  );
  return { onSave };
}

describe("GraftPlanPanel", () => {
  it("always displays the preliminary label", () => {
    renderPanel();
    expect(screen.getByText(preliminaryLabel)).toBeInTheDocument();
  });

  it("renders the zone table with the disclosed formula", () => {
    renderPanel();
    expect(
      screen.getByRole("table", { name: "Zone allocations with disclosed formulas" }),
    ).toBeInTheDocument();
    expect(screen.getByRole("cell", { name: "area_times_density_v1" })).toBeInTheDocument();
    expect(screen.getByText(GRAFT_PLAN_FORMULA_DISCLOSURE)).toBeInTheDocument();
  });

  it("shows the doctor adjustment and its reason in the zone table", () => {
    renderPanel();
    expect(
      screen.getByRole("cell", { name: "High density observed on inspection" }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("cell", { name: /1,700 grafts \(doctor-adjusted\)/ }),
    ).toBeInTheDocument();
  });

  it("shows the donor note and estimated capacity", () => {
    renderPanel();
    expect(screen.getAllByText(/Occipital donor adequate/)).toHaveLength(2);
    expect(screen.getByText(/Estimated donor capacity: 5,000 grafts/)).toBeInTheDocument();
  });

  it("keeps the patient-safe summary distinct from actuals", () => {
    renderPanel();
    const summary = screen.getByRole("region", { name: "Patient-safe summary (candidate)" });
    expect(summary).toHaveTextContent("Planned grafts (not actual)");
    expect(summary).toHaveTextContent("Actual transplanted graft counts");
    expect(summary).not.toHaveTextContent("actual results shown");
  });

  it("displays the stale warning and trigger note when the plan is stale", () => {
    renderPanel({
      plan: { ...buildPlan(), planState: "stale", staleTriggerNote: "REGION-001 changed" },
    });
    expect(screen.getByText(/This plan is stale and must not be presented/)).toBeInTheDocument();
    expect(screen.getByText(/Trigger: REGION-001 changed/)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Save new version" })).toBeDisabled();
  });

  it("displays the conflict message", () => {
    renderPanel({ conflict: "Another doctor saved a newer version." });
    expect(screen.getByText("Another doctor saved a newer version.")).toBeInTheDocument();
  });

  it("displays planning warnings", () => {
    renderPanel({
      warnings: [{ code: "DONOR_CAPACITY_LOW", message: "Planned grafts exceed donor capacity." }],
    });
    expect(screen.getByText("Planned grafts exceed donor capacity.")).toBeInTheDocument();
  });

  it("disables editing when the user cannot edit", () => {
    renderPanel({ canEdit: false });
    expect(screen.getByLabelText(/Adjust Frontal — grafts/)).toBeDisabled();
    expect(screen.getByLabelText(/Adjust Frontal — reason/)).toBeDisabled();
    expect(screen.getByRole("button", { name: "Save new version" })).toBeDisabled();
    expect(
      screen.getByText(/Only a verified doctor may author or adjust graft plans/),
    ).toBeInTheDocument();
  });

  it("saves the adjustment draft with the expected revision", async () => {
    const user = userEvent.setup();
    const { onSave } = renderPanel();

    await user.clear(screen.getByLabelText(/Adjust Frontal — grafts/));
    await user.type(screen.getByLabelText(/Adjust Frontal — grafts/), "1750");
    await user.clear(screen.getByLabelText(/Adjust Frontal — reason/));
    await user.type(screen.getByLabelText(/Adjust Frontal — reason/), "Refined estimate");
    await user.click(screen.getByRole("button", { name: "Save new version" }));

    expect(onSave).toHaveBeenCalledTimes(1);
    const [draft, expectedRevision] = onSave.mock.calls[0] as [
      {
        zones: Array<{ key: string; doctorAdjustedGrafts: string; adjustmentReason: string }>;
        donorNote: string;
      },
      number,
    ];
    expect(expectedRevision).toBe(1);
    expect(draft.zones[0]?.key).toBe("z1");
    expect(draft.zones[0]?.doctorAdjustedGrafts).toBe("1750");
    expect(draft.zones[0]?.adjustmentReason).toBe("Refined estimate");
  });

  it("announces banners to assistive technology", () => {
    renderPanel({
      plan: { ...buildPlan(), planState: "stale", staleTriggerNote: null },
      conflict: "Conflict message",
    });
    const alerts = screen.getAllByRole("alert");
    expect(alerts.length).toBeGreaterThanOrEqual(2);
  });
});
