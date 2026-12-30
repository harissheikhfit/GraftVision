import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";

import { AiPlanningReportView } from "./AiPlanningReportView";

import type { AiPlanningReportInput } from "./ai-planning-report";

function buildReport(): AiPlanningReportInput {
  return {
    approvalRecord: {
      approver: "Dr Approver",
      decidedAt: "2026-09-28T12:00:00.000Z",
      status: "approved",
    },
    decision: {
      decidedAt: "2026-09-28T11:00:00.000Z",
      decidedBy: "Dr Reviewer",
      decision: "modified",
      modifiedValues: {
        "items.item-1.valueMax": { aiValue: 2300, doctorValue: 2500 },
      },
      reason: "Raised the maximum for the crown region.",
    },
    items: [
      {
        displayNote: "Preliminary estimate range — doctor review required before clinical use.",
        itemId: "item-1",
        label: "Total graft range",
        unitCode: "graft_count",
        valueMax: 2300,
        valueMin: 1900,
      },
    ],
    proposal: {
      assumptions: { method: "FUE", uncertainty: 0.15 },
      id: "proposal-1",
      kind: "graft_estimate",
      provenance: {
        adapter: "prototype-adapter",
        adapterVersion: "0.1.0",
        artifactChecksum: null,
        formula: "graft-estimator-formula-v1",
        formulaVersion: "1",
        generatedAt: "2026-09-28T10:00:00.000Z",
        inputContract: "ai-planning-intake-v1",
        modelName: null,
        modelVersion: null,
        pipeline: "graftvision-ai-planning",
        pipelineVersion: "0.1.0",
      },
      status: "modified",
    },
  };
}

describe("AiPlanningReportView", () => {
  it("renders both sections under unmistakable headings with corrections and the approval record", () => {
    render(<AiPlanningReportView report={buildReport()} />);

    expect(
      screen.getByRole("heading", { name: "AI proposal summary (provisional — not clinical)" }),
    ).toBeVisible();
    expect(screen.getByRole("heading", { name: "Doctor record" })).toBeVisible();

    // AI section carries the provisional badge and the suggested range.
    expect(screen.getByText("AI suggestion — provisional, doctor review required")).toBeVisible();
    expect(screen.getByText("1,900 – 2,300 graft_count")).toBeVisible();

    // Doctor section carries the decision, the correction row, and the approval record.
    expect(screen.getByText("Raised the maximum for the crown region.")).toBeVisible();
    // The corrected field appears in the corrections table and in final values.
    expect(screen.getAllByText("items.item-1.valueMax")).toHaveLength(2);
    expect(screen.getByText("Dr Approver")).toBeVisible();
  });
});
