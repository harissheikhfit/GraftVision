import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import {
  AiPlanningEditPanel,
  type AiPlanningProposalSummary,
  type AiPlanningSupersedeInput,
} from "./AiPlanningEditPanel";

const BADGE = "AI suggestion — provisional, doctor review required";

function buildSummary(
  overrides: Partial<AiPlanningProposalSummary> = {},
): AiPlanningProposalSummary {
  return {
    assumptions: { coverageFactor: 1, methodYield: 0.9, uncertainty: 0.15 },
    items: [
      {
        displayNote: "Preliminary estimate range — doctor review required before clinical use.",
        itemId: "item-1",
        label: "Frontal region graft range",
        regionCode: "frontal_recipient_region",
        regionRole: "recipient",
        unitCode: "graft_count",
        valueMax: 2200,
        valueMin: 1800,
      },
    ],
    kind: "graft_estimate",
    labeling: {
      badge: BADGE,
      note: "Preliminary estimate range — doctor review required before clinical use.",
    },
    proposalId: "proposal-1",
    status: "proposed",
    ...overrides,
  };
}

describe("AiPlanningEditPanel", () => {
  it("shows the provisional badge next to AI-originated controls", () => {
    render(<AiPlanningEditPanel mode="supersede" onSupersede={vi.fn()} summary={buildSummary()} />);
    expect(screen.getAllByText(BADGE).length).toBeGreaterThan(0);
  });

  it("disables supersede until a value changes, then emits the edited payload", async () => {
    const user = userEvent.setup();
    const onSupersede = vi.fn();
    render(
      <AiPlanningEditPanel mode="supersede" onSupersede={onSupersede} summary={buildSummary()} />,
    );

    const supersedeButton = screen.getByRole("button", {
      name: "Save as new proposal (supersede)",
    });
    expect(supersedeButton).toBeDisabled();

    const maxInput = screen.getByLabelText("Range maximum");
    await user.clear(maxInput);
    await user.type(maxInput, "2500");

    expect(supersedeButton).toBeEnabled();
    await user.click(supersedeButton);

    expect(onSupersede).toHaveBeenCalledTimes(1);
    const input = onSupersede.mock.calls[0]?.[0] as AiPlanningSupersedeInput;
    expect(input.kind).toBe("graft_estimate");
    expect(input.supersedesProposalId).toBe("proposal-1");
    expect(input.items).toHaveLength(1);
    expect(input.items[0]).toMatchObject({ itemId: "item-1", valueMax: 2500, valueMin: 1800 });
    expect(input.assumptions).toMatchObject({ methodYield: 0.9, uncertainty: 0.15 });
    expect(input.regionRoles).toMatchObject({ frontal_recipient_region: "recipient" });
  });

  it("records region role remapping in the supersede payload", async () => {
    const user = userEvent.setup();
    const onSupersede = vi.fn();
    render(
      <AiPlanningEditPanel mode="supersede" onSupersede={onSupersede} summary={buildSummary()} />,
    );

    await user.selectOptions(screen.getByLabelText("Role for frontal_recipient_region"), "donor");
    await user.click(screen.getByRole("button", { name: "Save as new proposal (supersede)" }));

    const input = onSupersede.mock.calls[0]?.[0] as AiPlanningSupersedeInput;
    expect(input.regionRoles).toMatchObject({ frontal_recipient_region: "donor" });
  });

  it("emits modified values with the reason in decide mode", async () => {
    const user = userEvent.setup();
    const onDecideModified = vi.fn();
    render(
      <AiPlanningEditPanel
        mode="decide"
        onDecideModified={onDecideModified}
        summary={buildSummary()}
      />,
    );

    const decideButton = screen.getByRole("button", { name: "Record decision as modified" });
    expect(decideButton).toBeDisabled();

    const minInput = screen.getByLabelText("Range minimum");
    await user.clear(minInput);
    await user.type(minInput, "1500");

    // Still disabled: a reason is required at decision time.
    expect(decideButton).toBeDisabled();

    await user.type(
      screen.getByLabelText(/Reason for modifying/),
      "Lowered the minimum for conservative coverage.",
    );
    expect(decideButton).toBeEnabled();
    await user.click(decideButton);

    expect(onDecideModified).toHaveBeenCalledTimes(1);
    const [modifiedValues, reason] = onDecideModified.mock.calls[0] as [
      Record<string, unknown>,
      string,
    ];
    expect(reason).toBe("Lowered the minimum for conservative coverage.");
    expect(modifiedValues["items.item-1.valueMin"]).toEqual({ aiValue: 1800, doctorValue: 1500 });
    expect(modifiedValues["items.item-1.valueMax"]).toBeUndefined();
  });

  it("lets the doctor pick a hairline variant", async () => {
    const user = userEvent.setup();
    const onSupersede = vi.fn();
    const summary = buildSummary({
      kind: "hairline_suggestion",
      selectedVariantId: "balanced",
      status: "proposed",
      variants: [
        {
          ageNote: "Not recommended at this age — discuss future loss.",
          controlPoints: [],
          label: "Conservative",
          offsetNote: "Illustrative offset.",
          variantId: "conservative",
        },
        {
          ageNote: "",
          controlPoints: [],
          label: "Balanced",
          offsetNote: "As detected.",
          variantId: "balanced",
        },
      ],
    });
    render(<AiPlanningEditPanel mode="supersede" onSupersede={onSupersede} summary={summary} />);

    await user.click(screen.getByLabelText("Conservative"));
    await user.click(screen.getByRole("button", { name: "Save as new proposal (supersede)" }));

    const input = onSupersede.mock.calls[0]?.[0] as AiPlanningSupersedeInput;
    expect(input.selectedVariantId).toBe("conservative");
  });
});
