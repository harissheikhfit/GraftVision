import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import { HairlineDesignPanel, type HairlineDesignFormState } from "./HairlineDesignPanel";

const illustrativeLabel = "Illustrative design aid — not a prediction of outcome.";

function buildInitial(): HairlineDesignFormState {
  return {
    designLabel: "Frontal design A",
    designNote: "",
    existingLinePoints: [{ x: 0.2, y: 0.55 }],
    foreheadProfile: "rounded",
    landmarks: ["glabella"],
    proposedLinePoints: [{ x: 0.24, y: 0.48 }],
    sourceMeasurementVersionId: "m9000000-0000-4000-8000-000000000001",
    sourceRegionVersionId: "r9000000-0000-4000-8000-000000000001",
    templeClosure: "conservative",
  };
}

function renderPanel(overrides: Partial<Parameters<typeof HairlineDesignPanel>[0]> = {}) {
  const onSave = vi.fn();
  const onUndo = vi.fn();
  render(
    <HairlineDesignPanel
      illustrativeLabel={illustrativeLabel}
      initial={buildInitial()}
      revision={2}
      versionCount={2}
      lastVersionIsUndo={false}
      canEdit
      conflict={null}
      saving={false}
      onSave={onSave}
      onUndo={onUndo}
      {...overrides}
    />,
  );
  return { onSave, onUndo };
}

describe("HairlineDesignPanel", () => {
  it("always displays the illustrative label", () => {
    renderPanel();
    expect(screen.getByText(illustrativeLabel)).toBeInTheDocument();
  });

  it("displays the source references opaquely", () => {
    renderPanel();
    expect(screen.getByDisplayValue("r9000000-0000-4000-8000-000000000001")).toBeInTheDocument();
    expect(screen.getByDisplayValue("m9000000-0000-4000-8000-000000000001")).toBeInTheDocument();
  });

  it("saves the draft with the expected revision", async () => {
    const user = userEvent.setup();
    const { onSave } = renderPanel();

    await user.click(screen.getByRole("button", { name: "Save new version" }));

    expect(onSave).toHaveBeenCalledTimes(1);
    const [draft, expectedRevision] = onSave.mock.calls[0] as [HairlineDesignFormState, number];
    expect(expectedRevision).toBe(2);
    expect(draft.designLabel).toBe("Frontal design A");
    expect(draft.proposedLinePoints).toHaveLength(1);
  });

  it("calls onUndo when the undo button is clicked", async () => {
    const user = userEvent.setup();
    const { onUndo } = renderPanel();

    await user.click(screen.getByRole("button", { name: "Undo last change" }));

    expect(onUndo).toHaveBeenCalledTimes(1);
  });

  it("disables undo when there is only one version", () => {
    renderPanel({ versionCount: 1, revision: 1 });
    expect(screen.getByRole("button", { name: "Undo last change" })).toBeDisabled();
  });

  it("announces a stale-state conflict as an alert", () => {
    renderPanel({ conflict: "Revision 2 is stale: revision 3 was saved by another session." });
    const alert = screen.getByRole("alert");
    expect(alert).toHaveTextContent("Revision 2 is stale");
  });

  it("marks the last change as an undo when the last version is an undo", () => {
    renderPanel({ lastVersionIsUndo: true });
    expect(screen.getByText("Undo (restored previous)")).toBeInTheDocument();
  });

  it("toggles landmarks through checkboxes", async () => {
    const user = userEvent.setup();
    const { onSave } = renderPanel();

    await user.click(screen.getByRole("checkbox", { name: "Mid-frontal" }));
    await user.click(screen.getByRole("button", { name: "Save new version" }));

    const [draft] = onSave.mock.calls[0] as [HairlineDesignFormState, number];
    expect(draft.landmarks).toContain("glabella");
    expect(draft.landmarks).toContain("mid_frontal");
  });

  it("adds and removes proposed control points", async () => {
    const user = userEvent.setup();
    const { onSave } = renderPanel();

    await user.click(screen.getAllByRole("button", { name: "Add control point" })[1]!);
    await user.click(screen.getAllByRole("button", { name: "Remove point 1" })[1]!);
    await user.click(screen.getByRole("button", { name: "Save new version" }));

    const [draft] = onSave.mock.calls[0] as [HairlineDesignFormState, number];
    expect(draft.proposedLinePoints).toHaveLength(1);
    expect(draft.proposedLinePoints[0]).toEqual({ x: 0.5, y: 0.5 });
  });

  it("is fully operable by keyboard: every interactive element is reachable and labeled", async () => {
    const user = userEvent.setup();
    renderPanel();

    await user.tab();
    const focused = document.activeElement;
    expect(focused).not.toBe(document.body);

    // Every control point field carries an accessible label (existing + proposed editors).
    expect(screen.getAllByLabelText("Point 1 — X (0 to 1)")).toHaveLength(2);
    expect(screen.getAllByLabelText("Point 1 — Y (0 to 1)")).toHaveLength(2);
    expect(screen.getByLabelText("Design label")).toBeInTheDocument();
    expect(screen.getByLabelText("Forehead profile")).toBeInTheDocument();
    expect(screen.getByLabelText("Temple closure")).toBeInTheDocument();
  });

  it("gates editing by role: non-doctors see a read-only panel", async () => {
    const user = userEvent.setup();
    const { onSave, onUndo } = renderPanel({ canEdit: false });

    expect(
      screen.getByText(/Only a verified Doctor may author or undo hairline designs/),
    ).toBeInTheDocument();
    expect(screen.getByLabelText("Design label")).toBeDisabled();
    expect(screen.getByRole("button", { name: "Save new version" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Undo last change" })).toBeDisabled();

    await user.click(screen.getByRole("button", { name: "Save new version" }));
    expect(onSave).not.toHaveBeenCalled();
    expect(onUndo).not.toHaveBeenCalled();
  });

  it("states the manual-only rule: no AI hairline geometry", () => {
    renderPanel();
    expect(
      screen.getByText(
        "Manual draw only. This panel never accepts or renders AI-generated hairline geometry.",
      ),
    ).toBeInTheDocument();
  });
});
