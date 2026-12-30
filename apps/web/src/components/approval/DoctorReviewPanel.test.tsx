import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import React from "react";
import { describe, expect, it, vi } from "vitest";

import { DoctorReviewPanel } from "./DoctorReviewPanel";

function renderPanel(overrides: Partial<Parameters<typeof DoctorReviewPanel>[0]> = {}) {
  const onReasonChange = vi.fn();
  const onApprove = vi.fn();
  const onReject = vi.fn();
  render(
    <DoctorReviewPanel
      patientLabel="Synthetic patient A"
      resourceLabel="Hairline design version"
      versionLabel="Revision 2"
      requestedByLabel="Dr A (verified Doctor)"
      requestedAtLabel="2026-09-29 10:00 PKT"
      sources={[{ label: "Measurement", detail: "Revision 1" }]}
      systemContributions={[{ label: "Template suggestion", detail: "Rounded hairline template" }]}
      materialWarnings={[
        { label: "Frontal points", detail: "2 points changed", overridden: false },
      ]}
      overrideReasons={[]}
      consequenceText="Approving marks this version as the current approved clinical version."
      canReview
      staleConflict={false}
      busy={false}
      error={null}
      reason=""
      onReasonChange={onReasonChange}
      onApprove={onApprove}
      onReject={onReject}
      {...overrides}
    />,
  );
  return { onReasonChange, onApprove, onReject };
}

describe("DoctorReviewPanel", () => {
  it("shows patient, version, and source identity", () => {
    renderPanel();
    expect(screen.getByText("Synthetic patient A")).toBeInTheDocument();
    expect(screen.getByText("Revision 2")).toBeInTheDocument();
    expect(screen.getByText("Measurement")).toBeInTheDocument();
  });

  it("keeps system-generated information visually and structurally distinct", () => {
    renderPanel();
    const heading = screen.getByText("System-generated information (not clinician-approved)");
    expect(heading).toBeInTheDocument();
    expect(screen.getByText(/not clinician-approved and must not be treated/)).toBeInTheDocument();
    expect(heading.tagName).not.toBe("P");
  });

  it("marks material warnings that still require re-approval", () => {
    renderPanel();
    expect(screen.getByText(/requires re-approval/)).toBeInTheDocument();
  });

  it("marks overridden material warnings with the doctor-recorded status", () => {
    renderPanel({
      materialWarnings: [{ label: "Frontal points", detail: "2 points changed", overridden: true }],
      overrideReasons: [{ label: "Clinical override", detail: "Temple closure is intentional." }],
    });
    expect(screen.getByText(/overridden by a Doctor/)).toBeInTheDocument();
    expect(
      screen.getByText(
        (_, element) =>
          element?.tagName === "LI" &&
          (element.textContent ?? "").includes("Temple closure is intentional."),
      ),
    ).toBeInTheDocument();
  });

  it("gates the decision on the Doctor role", () => {
    renderPanel({ canReview: false });
    expect(
      screen.getByText("Only a verified Doctor can approve or reject this review."),
    ).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Approve" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Reject" })).toBeDisabled();
    expect(screen.getByLabelText(/Decision reason/)).toBeDisabled();
  });

  it("requires a clinical reason before deciding", () => {
    renderPanel({ reason: "" });
    expect(screen.getByRole("button", { name: "Approve" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Reject" })).toBeDisabled();
  });

  it("blocks the decision while the review is stale", () => {
    renderPanel({ reason: "Looks clinically sound.", staleConflict: true });
    expect(screen.getByText(/changed while you were reading/)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Approve" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Reject" })).toBeDisabled();
  });

  it("approves with the trimmed reason via keyboard", async () => {
    const user = userEvent.setup();
    const onApprove = vi.fn();
    function Stateful() {
      const [reason, setReason] = React.useState("");
      return (
        <DoctorReviewPanel
          patientLabel="Synthetic patient A"
          resourceLabel="Hairline design version"
          versionLabel="Revision 2"
          requestedByLabel="Dr A (verified Doctor)"
          requestedAtLabel="2026-09-29 10:00 PKT"
          sources={[]}
          systemContributions={[]}
          materialWarnings={[]}
          overrideReasons={[]}
          consequenceText="Approving marks this version as the current approved clinical version."
          canReview
          staleConflict={false}
          busy={false}
          error={null}
          reason={reason}
          onReasonChange={setReason}
          onApprove={onApprove}
          onReject={vi.fn()}
        />
      );
    }
    render(<Stateful />);
    const reason = screen.getByLabelText(/Decision reason/);
    await user.click(reason);
    await user.keyboard("  Looks clinically sound.  ");
    expect(screen.getByRole("button", { name: "Approve" })).toBeEnabled();
    await user.tab();
    expect(screen.getByRole("button", { name: "Approve" })).toHaveFocus();
    await user.keyboard("{Enter}");
    expect(onApprove).toHaveBeenCalledWith("Looks clinically sound.");
  });

  it("rejects with the reason", async () => {
    const user = userEvent.setup();
    const { onReject } = renderPanel({ reason: "Temple points need revision." });
    await user.click(screen.getByRole("button", { name: "Reject" }));
    expect(onReject).toHaveBeenCalledWith("Temple points need revision.");
  });

  it("announces errors to assistive technology", () => {
    renderPanel({ error: "Approval failed: revision moved.", reason: "Reason recorded." });
    expect(screen.getByRole("alert")).toHaveTextContent("Approval failed: revision moved.");
  });

  it("exposes the decision as a labeled fieldset", () => {
    renderPanel();
    expect(screen.getByRole("group", { name: "Decision" })).toBeInTheDocument();
  });
});
