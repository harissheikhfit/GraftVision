import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";

import { ReportBuilder } from "./report-builder";

import type { ReportBuilderViewModel } from "./report-builder";

function buildModel(overrides: Partial<ReportBuilderViewModel> = {}): ReportBuilderViewModel {
  return {
    approvalReason: null,
    blocks: [
      {
        blockId: "block-1",
        body: "Consultation reviewed; measurements recorded.",
        provenance: "doctor_authored",
        sectionKind: "summary",
        title: "Consultation summary",
      },
      {
        blockId: "block-2",
        body: "Proposal package P-1001 suggests a graft range for review.",
        provenance: "ai_proposal_reference",
        sectionKind: "ai_proposal",
        title: "AI graft estimate (reference)",
      },
    ],
    checklistComplete: false,
    checklistItems: [
      { complete: true, kind: "summary", label: "Summary" },
      { complete: false, kind: "plan", label: "Treatment plan" },
    ],
    clinicName: "Builder Alpha",
    disclosureClass: "internal",
    doctorName: "builder-doctor@example.test",
    reportNumber: "GV-RPT-000001",
    status: "draft",
    title: "Alpha builder report",
    versionNumber: 2,
    ...overrides,
  };
}

describe("ReportBuilder", () => {
  it("renders the checklist with per-section complete and missing states", () => {
    render(<ReportBuilder model={buildModel()} />);

    expect(screen.getByRole("heading", { name: "Content checklist" })).toBeInTheDocument();
    expect(screen.getByText("Checklist incomplete")).toBeInTheDocument();

    const items = screen.getAllByRole("listitem");
    expect(items).toHaveLength(2);
    expect(screen.getByText("Complete")).toBeInTheDocument();
    expect(screen.getByText("Missing")).toBeInTheDocument();
    expect(screen.getByText("Treatment plan")).toBeInTheDocument();
  });

  it("keeps AI proposal content structurally separated and explicitly labeled", () => {
    render(<ReportBuilder model={buildModel()} />);

    expect(screen.getByRole("heading", { name: "Doctor-authored content" })).toBeInTheDocument();
    expect(screen.getByRole("heading", { name: "AI proposal references" })).toBeInTheDocument();

    const note = screen.getByRole("note");
    expect(note).toHaveTextContent("AI proposal content is shown for reference only");

    const doctorArticle = screen.getByRole("article", { name: "Consultation summary" });
    const aiArticle = screen.getByRole("article", { name: "AI graft estimate (reference)" });
    expect(doctorArticle).toBeInTheDocument();
    expect(aiArticle).toBeInTheDocument();
    expect(aiArticle).toHaveTextContent("AI-assisted");
  });

  it("shows the pinned clinic and doctor snapshots in the preview", () => {
    render(<ReportBuilder model={buildModel()} />);

    expect(screen.getByRole("heading", { name: "Preview — version 2" })).toBeInTheDocument();
    expect(screen.getByText("Builder Alpha")).toBeInTheDocument();
    expect(screen.getByText("builder-doctor@example.test")).toBeInTheDocument();
  });

  it("blocks approval until the checklist is complete and shows the approval reason once approved", () => {
    const { rerender } = render(<ReportBuilder model={buildModel()} />);

    expect(screen.getByRole("heading", { name: "Doctor approval" })).toBeInTheDocument();
    expect(screen.getByText("Not ready for approval")).toBeInTheDocument();
    expect(
      screen.getByText("Approval is blocked until the content checklist is complete."),
    ).toBeInTheDocument();

    rerender(
      <ReportBuilder
        model={buildModel({
          approvalReason: "Version 2 reviewed; content complete.",
          checklistComplete: true,
          checklistItems: [
            { complete: true, kind: "summary", label: "Summary" },
            { complete: true, kind: "plan", label: "Treatment plan" },
          ],
          status: "approved",
        })}
      />,
    );

    expect(screen.getByText("Ready for approval")).toBeInTheDocument();
    expect(screen.getByText("Version 2 reviewed; content complete.")).toBeInTheDocument();
  });

  it("renders no AI proposal section content when no AI blocks exist", () => {
    render(
      <ReportBuilder
        model={buildModel({
          blocks: [
            {
              blockId: "block-1",
              body: "Consultation reviewed; measurements recorded.",
              provenance: "doctor_authored",
              sectionKind: "summary",
              title: "Consultation summary",
            },
          ],
        })}
      />,
    );

    expect(screen.getByText("No AI proposal references attached.")).toBeInTheDocument();
    expect(
      screen.queryByRole("article", { name: "AI graft estimate (reference)" }),
    ).not.toBeInTheDocument();
  });
});
