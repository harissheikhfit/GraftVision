import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import {
  MeasurementReviewPanel,
  type MeasurementReviewRowViewModel,
} from "./MeasurementReviewPanel";

const preliminaryLabel = "Preliminary measurements — require formal doctor approval.";

function buildRow(
  overrides: Partial<MeasurementReviewRowViewModel> = {},
): MeasurementReviewRowViewModel {
  return {
    measurementId: "m1",
    versionNumber: 1,
    kind: "surface_area",
    displayValue: "42.5",
    unitLabel: "Relative unit (uncalibrated comparison only)",
    methodCode: "manual_entry",
    sourceLabel: "Manual entry",
    calibrationState: "not_applicable",
    measurementStatus: "preliminary",
    staleReason: null,
    isCurrent: true,
    revision: 1,
    ...overrides,
  };
}

function renderPanel(overrides: Partial<Parameters<typeof MeasurementReviewPanel>[0]> = {}) {
  const onSubmit = vi.fn();
  render(
    <MeasurementReviewPanel
      preliminaryLabel={preliminaryLabel}
      rows={[buildRow()]}
      canSubmit
      conflict={null}
      submitting={false}
      onSubmit={onSubmit}
      {...overrides}
    />,
  );
  return { onSubmit };
}

describe("MeasurementReviewPanel", () => {
  it("always shows the preliminary label", () => {
    renderPanel();
    expect(screen.getByText(preliminaryLabel)).toBeInTheDocument();
  });

  it("renders source labels for every row", () => {
    renderPanel({
      rows: [
        buildRow({ measurementId: "m1", sourceLabel: "Manual entry" }),
        buildRow({
          measurementId: "m2",
          kind: "graft_estimate",
          sourceLabel: "Calculated from region crown_region v1",
        }),
      ],
    });
    expect(screen.getByText("Manual entry")).toBeInTheDocument();
    expect(screen.getByText("Calculated from region crown_region v1")).toBeInTheDocument();
  });

  it("offers submit only for a current preliminary row when the doctor may submit", async () => {
    const user = userEvent.setup();
    const { onSubmit } = renderPanel();
    const button = screen.getByRole("button", { name: "Submit as final candidate" });
    await user.click(button);
    expect(onSubmit).toHaveBeenCalledWith("m1", 1);
  });

  it("hides the submit action when the viewer cannot submit", () => {
    renderPanel({ canSubmit: false });
    expect(
      screen.queryByRole("button", { name: "Submit as final candidate" }),
    ).not.toBeInTheDocument();
  });

  it("hides the submit action for draft rows", () => {
    renderPanel({
      rows: [buildRow({ measurementStatus: "draft" })],
    });
    expect(
      screen.queryByRole("button", { name: "Submit as final candidate" }),
    ).not.toBeInTheDocument();
  });

  it("hides the submit action for already-submitted candidates", () => {
    renderPanel({
      rows: [buildRow({ measurementStatus: "final_candidate" })],
    });
    expect(
      screen.queryByRole("button", { name: "Submit as final candidate" }),
    ).not.toBeInTheDocument();
    expect(screen.getByText("final candidate")).toBeInTheDocument();
  });

  it("marks stale candidates with their reason and never offers submit", () => {
    renderPanel({
      rows: [buildRow({ staleReason: "source region superseded" })],
    });
    expect(screen.getByText("stale — source region superseded")).toBeInTheDocument();
    expect(screen.getByText(/must not be approved as current/)).toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "Submit as final candidate" }),
    ).not.toBeInTheDocument();
  });

  it("shows the conflict message when the revision no longer matches", () => {
    renderPanel({ conflict: "Another doctor submitted a newer version." });
    expect(screen.getByText("Another doctor submitted a newer version.")).toBeInTheDocument();
  });

  it("disables submit while a submission is in flight", () => {
    renderPanel({ submitting: true });
    expect(screen.getByRole("button", { name: "Submit as final candidate" })).toBeDisabled();
  });
});
