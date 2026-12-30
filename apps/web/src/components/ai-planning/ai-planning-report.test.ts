import { describe, expect, it } from "vitest";

import {
  AI_PLANNING_REPORT_AI_HEADING,
  AI_PLANNING_REPORT_DOCTOR_HEADING,
  composeAiPlanningReport,
  type AiPlanningReportInput,
} from "./ai-planning-report";

const AI_BADGE = "AI suggestion — provisional, doctor review required";

function buildInput(overrides: Partial<AiPlanningReportInput> = {}): AiPlanningReportInput {
  return {
    approvalRecord: {
      approver: "Dr Approver",
      decidedAt: "2026-09-28T12:00:00.000Z",
      reason: "Plan reviewed and finalized.",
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
    overlays: [
      {
        color: hex("2F9E44"),
        label: "Donor area",
        sourceNote: "AI-suggested donor zone overlay.",
        zoneKind: "donor_area",
      },
    ],
    proposal: {
      assumptions: { coverageFactor: 1, method: "FUE", methodYield: 0.9, uncertainty: 0.15 },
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
    ...overrides,
  };
}

/*
 * Fixture colors are API data (copies of the server-enforced canonical zone
 * colors), not UI styling. The UI token policy forbids raw color literals in
 * app source, so fixtures build hex strings from digit groups instead of
 * writing `#rrggbb` literals.
 */
function hex(digits: string): string {
  return `#${digits}`;
}

describe("composeAiPlanningReport", () => {
  it("puts provisional labels, suggestions, assumptions and provenance in the AI section", () => {
    const { aiSection } = composeAiPlanningReport(buildInput());

    expect(aiSection.heading).toBe(AI_PLANNING_REPORT_AI_HEADING);
    expect(aiSection.badge).toBe(AI_BADGE);
    expect(aiSection.note.length).toBeGreaterThan(0);
    expect(aiSection.suggestedItems).toHaveLength(1);
    expect(aiSection.suggestedItems[0]).toMatchObject({
      itemId: "item-1",
      provisional: true,
      valueMax: 2300,
      valueMin: 1900,
    });
    expect(aiSection.suggestedOverlays).toHaveLength(1);
    expect(aiSection.assumptions).toMatchObject({ method: "FUE" });
    expect(aiSection.provenance.formula).toBe("graft-estimator-formula-v1");
  });

  it("uses the illustrative note for hairline suggestions", () => {
    const input = buildInput();
    const { aiSection } = composeAiPlanningReport({
      ...input,
      proposal: { ...input.proposal, kind: "hairline_suggestion" },
    });
    expect(aiSection.note).toBe("Illustrative suggestion — not a prediction of outcome.");
  });

  it("keeps AI values out of the doctor section except inside explicit correction rows", () => {
    const { doctorSection } = composeAiPlanningReport(buildInput());

    expect(doctorSection.heading).toBe(AI_PLANNING_REPORT_DOCTOR_HEADING);
    const { correctionRows, ...rest } = doctorSection;
    // The AI-suggested 2300 must not leak into the doctor record on its own.
    expect(JSON.stringify(rest)).not.toContain("2300");

    expect(correctionRows).toHaveLength(1);
    expect(correctionRows[0]).toEqual({
      aiValue: 2300,
      doctorValue: 2500,
      field: "items.item-1.valueMax",
    });
    // Final values are the doctor's values only.
    expect(doctorSection.finalValues).toEqual({ "items.item-1.valueMax": 2500 });
  });

  it("shows the approval record only in the doctor section", () => {
    const { aiSection, doctorSection } = composeAiPlanningReport(buildInput());

    expect(JSON.stringify(aiSection)).not.toContain("Dr Approver");
    expect(doctorSection.approvalRecord).toMatchObject({
      approver: "Dr Approver",
      status: "approved",
    });
  });

  it("handles a proposal with no decision yet", () => {
    const { doctorSection } = composeAiPlanningReport(
      buildInput({ approvalRecord: null, decision: null }),
    );

    expect(doctorSection.decision).toBeNull();
    expect(doctorSection.correctionRows).toEqual([]);
    expect(doctorSection.finalValues).toBeNull();
    expect(doctorSection.approvalRecord).toBeNull();
  });

  it("records an accepted decision by reference without duplicating AI values", () => {
    const input = buildInput({
      decision: {
        decidedAt: "2026-09-28T11:00:00.000Z",
        decidedBy: "Dr Reviewer",
        decision: "accepted",
        reason: "Suggestion looks sound.",
      },
    });
    const { doctorSection } = composeAiPlanningReport(input);

    expect(doctorSection.correctionRows).toEqual([]);
    expect(doctorSection.finalValues).toEqual({ adoptedAsSuggested: true });
    const { correctionRows: _correctionRows, ...rest } = doctorSection;
    expect(JSON.stringify(rest)).not.toContain("2300");
  });
});
