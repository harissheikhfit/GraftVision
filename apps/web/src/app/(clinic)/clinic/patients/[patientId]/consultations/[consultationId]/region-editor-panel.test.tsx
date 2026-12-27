import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { RegionEditorPanel } from "./region-editor-panel";

const readScalpRegionsAction = vi.fn<(...args: Array<unknown>) => Promise<unknown>>();
const saveRegionDraftAction = vi.fn<(...args: Array<unknown>) => Promise<unknown>>();
const submitRegionForReviewAction = vi.fn<(...args: Array<unknown>) => Promise<unknown>>();
const archiveRegionAction = vi.fn<(...args: Array<unknown>) => Promise<unknown>>();
const restoreRegionAction = vi.fn<(...args: Array<unknown>) => Promise<unknown>>();

vi.mock("./region-editor-actions", () => ({
  readScalpRegionsAction: (...args: Array<unknown>): Promise<unknown> =>
    readScalpRegionsAction(...args),
  saveRegionDraftAction: (...args: Array<unknown>): Promise<unknown> =>
    saveRegionDraftAction(...args),
  submitRegionForReviewAction: (...args: Array<unknown>): Promise<unknown> =>
    submitRegionForReviewAction(...args),
  archiveRegionAction: (...args: Array<unknown>): Promise<unknown> => archiveRegionAction(...args),
  restoreRegionAction: (...args: Array<unknown>): Promise<unknown> => restoreRegionAction(...args),
}));

function renderPanel(overrides: Partial<Parameters<typeof RegionEditorPanel>[0]> = {}) {
  const onPickedPointConsumed = vi.fn();
  const onPickingChange = vi.fn();
  const onOverlaysChange = vi.fn();
  const utils = render(
    <RegionEditorPanel
      consultationId="consultation-1"
      geometryRevision={3}
      modelPackageId="model-1"
      onOverlaysChange={onOverlaysChange}
      onPickedPointConsumed={onPickedPointConsumed}
      onPickingChange={onPickingChange}
      patientId="patient-1"
      pickedPoint={null}
      {...overrides}
    />,
  );
  return { ...utils, onPickedPointConsumed, onPickingChange, onOverlaysChange };
}

async function startRegion() {
  await userEvent.click(screen.getByRole("button", { name: "Start region" }));
}

async function addSquareByCoordinates() {
  const points: Array<[string, string, string]> = [
    ["0", "0", "0"],
    ["1", "0", "0"],
    ["1", "1", "0"],
    ["0", "1", "0"],
  ];
  for (const [x, y, z] of points) {
    await userEvent.clear(screen.getByLabelText("New point x"));
    await userEvent.type(screen.getByLabelText("New point x"), x);
    await userEvent.clear(screen.getByLabelText("New point y"));
    await userEvent.type(screen.getByLabelText("New point y"), y);
    await userEvent.clear(screen.getByLabelText("New point z"));
    await userEvent.type(screen.getByLabelText("New point z"), z);
    await userEvent.click(screen.getByRole("button", { name: "Add point" }));
  }
}

beforeEach(() => {
  vi.clearAllMocks();
  readScalpRegionsAction.mockResolvedValue([]);
  saveRegionDraftAction.mockResolvedValue({
    message: "Region draft saved.",
    status: "success",
    revision: 1,
    versionId: "version-1",
  });
  submitRegionForReviewAction.mockResolvedValue({
    message: "Region submitted for review.",
    status: "success",
    revision: 2,
    versionId: "version-2",
  });
});

describe("RegionEditorPanel", () => {
  it("loads with no saved regions and starts a region", async () => {
    const { onPickingChange } = renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    expect(readScalpRegionsAction).toHaveBeenCalledWith(
      { consultationId: "consultation-1", patientId: "patient-1" },
      "consultation-1",
    );

    await startRegion();
    expect(
      await screen.findByText(/Tap the model to place points, or type coordinates below/),
    ).toBeInTheDocument();
    expect(onPickingChange).toHaveBeenCalledWith(true);
  });

  it("draws by coordinates, closes, and saves a draft bound to the model", async () => {
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();
    await userEvent.click(screen.getByRole("button", { name: "Close region" }));
    expect(await screen.findByText(/closed\. Save the draft/)).toBeInTheDocument();

    await userEvent.click(screen.getByRole("button", { name: "Save draft" }));
    await waitFor(() => {
      expect(saveRegionDraftAction).toHaveBeenCalledTimes(1);
    });
    const formData = saveRegionDraftAction.mock.calls[0]?.[2] as FormData;
    expect(formData.get("regionCode")).toBe("frontal_recipient_region");
    expect(formData.get("modelPackageId")).toBe("model-1");
    expect(formData.get("geometryRevision")).toBe("3");
    expect(formData.get("expectedRevision")).toBe("0");
    const points = JSON.parse(formData.get("points") as string) as Array<{ x: number }>;
    expect(points).toHaveLength(4);
    expect(await screen.findByText("Region draft saved.")).toBeInTheDocument();
  });

  it("submits a closed region for review", async () => {
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();
    await userEvent.click(screen.getByRole("button", { name: "Close region" }));
    await userEvent.click(screen.getByRole("button", { name: "Submit for review" }));
    await waitFor(() => {
      expect(submitRegionForReviewAction).toHaveBeenCalledTimes(1);
    });
    expect(await screen.findByText("Region submitted for review.")).toBeInTheDocument();
  });

  it("refuses to save an open region", async () => {
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();
    expect(screen.queryByRole("button", { name: "Save draft" })).toBeDisabled();
    expect(screen.getByText("Close the region before saving.")).toBeInTheDocument();
  });

  it("adds a point tapped on the 3D model and consumes it", async () => {
    const { onPickedPointConsumed, rerender } = renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    rerender(
      <RegionEditorPanel
        consultationId="consultation-1"
        geometryRevision={3}
        modelPackageId="model-1"
        onOverlaysChange={vi.fn()}
        onPickedPointConsumed={onPickedPointConsumed}
        onPickingChange={vi.fn()}
        patientId="patient-1"
        pickedPoint={{ x: 0.5, y: 0.25, z: 0 }}
      />,
    );
    await waitFor(() => {
      expect(onPickedPointConsumed).toHaveBeenCalled();
    });
    expect(screen.getByLabelText("Point 1 x")).toHaveValue(0.5);
    expect(screen.getByLabelText("Point 1 y")).toHaveValue(0.25);
  });

  it("edits a point numerically and nudges the selected point with the keyboard", async () => {
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();

    const xInput = screen.getByLabelText("Point 2 x");
    fireEvent.change(xInput, { target: { value: "0.5" } });
    expect(screen.getByLabelText("Point 2 x")).toHaveValue(0.5);

    // Select point 2, then arrow keys nudge it (Shift = large step).
    const selectButtons = screen.getAllByRole("button", { name: "Select" });
    const selectPoint2 = selectButtons[1];
    expect(selectPoint2).toBeDefined();
    await userEvent.click(selectPoint2!);
    fireEvent.keyDown(selectPoint2!, { key: "ArrowRight" });
    expect(screen.getByLabelText("Point 2 x")).toHaveValue(0.55);
    fireEvent.keyDown(selectPoint2!, { key: "ArrowRight", shiftKey: true });
    expect(screen.getByLabelText("Point 2 x")).toHaveValue(0.8);
  });

  it("undoes a point add and redoes it", async () => {
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();
    expect(screen.getByLabelText("Point 4 x")).toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Undo" }));
    expect(screen.queryByLabelText("Point 4 x")).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "Redo" }));
    expect(screen.getByLabelText("Point 4 x")).toBeInTheDocument();
  });

  it("undoes with Ctrl+Z from the keyboard", async () => {
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();
    expect(screen.getByLabelText("Point 4 x")).toBeInTheDocument();
    const selectButtons = screen.getAllByRole("button", { name: "Select" });
    fireEvent.keyDown(selectButtons[0]!, { key: "z", ctrlKey: true });
    expect(screen.queryByLabelText("Point 4 x")).not.toBeInTheDocument();
  });

  it("hides and shows a region", async () => {
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();
    await userEvent.click(screen.getByRole("button", { name: "Hide" }));
    expect(screen.getByRole("button", { name: "Show" })).toBeInTheDocument();
  });

  it("surfaces a revision conflict instead of pretending the save worked", async () => {
    saveRegionDraftAction.mockResolvedValue({
      message: "REGION_REVISION_CONFLICT",
      status: "conflict",
    });
    renderPanel();
    await screen.findByRole("heading", { name: "Region editor" });
    await startRegion();
    await addSquareByCoordinates();
    await userEvent.click(screen.getByRole("button", { name: "Close region" }));
    await userEvent.click(screen.getByRole("button", { name: "Save draft" }));
    expect(
      await screen.findByText(/updated by someone else\. Refresh the page/),
    ).toBeInTheDocument();
  });

  it("loads saved regions and archives one with a reason", async () => {
    readScalpRegionsAction.mockResolvedValue([
      {
        regionId: "saved-1",
        regionCode: "crown_region",
        revision: 1,
        lifecycleState: "active",
        currentVersionId: "version-1",
        regionStatus: "draft",
        sourceKind: "model",
        sourceReferenceId: "model-1",
        boundaryPoints: [
          { id: "p1", order_index: 0, x: 0, y: 0, z: 0 },
          { id: "p2", order_index: 1, x: 1, y: 0, z: 0 },
          { id: "p3", order_index: 2, x: 1, y: 1, z: 0 },
          { id: "p4", order_index: 3, x: 0, y: 1, z: 0 },
        ],
      },
    ]);
    archiveRegionAction.mockResolvedValue({
      message: "Region archived.",
      status: "success",
      revision: 2,
    });
    renderPanel();
    // Wait for the loaded region to settle: the async load re-renders the
    // panel, so assert on a fresh query inside the retry loop.
    await waitFor(() => {
      expect(screen.getByText(/Crown — Dotted fill/)).toBeInTheDocument();
    });
    await userEvent.click(screen.getByRole("button", { name: "Delete (archive)" }));
    await waitFor(() => {
      expect(archiveRegionAction).toHaveBeenCalledTimes(1);
    });
    const formData = archiveRegionAction.mock.calls[0]?.[2] as FormData;
    expect(formData.get("regionId")).toBe("saved-1");
    expect(formData.get("reasonCode")).toBe("marked_in_error");
    expect(await screen.findByText("Crown archived.")).toBeInTheDocument();
  });

  it("states the manual-only rule and the relative-units limit", async () => {
    renderPanel();
    expect(
      await screen.findByText(/Manual marking only — every boundary point is placed by the doctor/),
    ).toBeInTheDocument();
    expect(screen.getByText(/model units are relative, not millimetres/)).toBeInTheDocument();
  });
});
