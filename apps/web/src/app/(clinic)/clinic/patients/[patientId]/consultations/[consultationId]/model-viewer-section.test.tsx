import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

import type { ModelPackageSummary } from "@graftvision/database";

import { ModelViewerSection } from "./model-viewer-section";

vi.mock("./region-editor-actions", () => ({
  readScalpRegionsAction: vi.fn().mockResolvedValue([]),
  saveRegionDraftAction: vi.fn(),
  submitRegionForReviewAction: vi.fn(),
  archiveRegionAction: vi.fn(),
  restoreRegionAction: vi.fn(),
}));

const consultationId = "33333333-3333-4333-8333-333333333333";
const patientId = "22222222-2222-4222-8222-222222222222";

const packages: ModelPackageSummary[] = [
  {
    artifactType: "surface_mesh",
    createdAt: new Date("2026-10-01T10:00:00.000Z"),
    engineName: "COLMAP",
    engineVersion: "4.1.1",
    geometryRevision: 2,
    id: "44444444-4444-4444-8444-444444444444",
    modelMode: "surface_mesh",
  },
  {
    artifactType: "dense_point_cloud",
    createdAt: new Date("2026-09-28T10:00:00.000Z"),
    engineName: "COLMAP",
    engineVersion: "4.1.1",
    geometryRevision: 1,
    id: "55555555-5555-4555-8555-555555555555",
    modelMode: "dense_point_cloud",
  },
];

describe("ModelViewerSection", () => {
  it("shows the upload prompt with an empty state when there are no packages", () => {
    render(
      <ModelViewerSection consultationId={consultationId} packages={[]} patientId={patientId} />,
    );

    expect(screen.getByTestId("model-viewer-section")).toBeInTheDocument();
    expect(screen.getByTestId("model-upload-panel")).toBeInTheDocument();
    expect(screen.getByTestId("model-viewer-empty")).toHaveTextContent("No 3D model yet");
    expect(screen.queryByRole("button", { name: "Load model" })).not.toBeInTheDocument();
  });

  it("mounts the viewer for the newest package with its version line", () => {
    render(
      <ModelViewerSection
        consultationId={consultationId}
        packages={packages}
        patientId={patientId}
      />,
    );

    expect(screen.getByTestId("model-viewer-section")).toBeInTheDocument();
    expect(screen.getByTestId("model-viewer-version")).toHaveTextContent(
      "Surface Mesh · COLMAP 4.1.1 · revision 2",
    );
    // The underlying viewer chrome is present (loading starts on click).
    expect(screen.getByRole("button", { name: "Load model" })).toBeInTheDocument();
  });

  it("switches packages through the selector", () => {
    render(
      <ModelViewerSection
        consultationId={consultationId}
        packages={packages}
        patientId={patientId}
      />,
    );

    fireEvent.change(screen.getByLabelText("Model package"), {
      target: { value: "55555555-5555-4555-8555-555555555555" },
    });

    expect(screen.getByTestId("model-viewer-version")).toHaveTextContent(
      "Dense Point Cloud · COLMAP 4.1.1 · revision 1",
    );
  });

  it("omits the selector when there is a single package", () => {
    render(
      <ModelViewerSection
        consultationId={consultationId}
        packages={packages.slice(0, 1)}
        patientId={patientId}
      />,
    );

    expect(screen.queryByLabelText("Model package")).not.toBeInTheDocument();
    expect(screen.getByTestId("model-viewer-version")).toHaveTextContent("revision 2");
  });

  it("states the calibration state for direct-upload packages", () => {
    const directUpload: ModelPackageSummary = {
      artifactType: "surface_mesh",
      createdAt: new Date("2026-10-02T10:00:00.000Z"),
      engineName: "direct-upload-v1",
      engineVersion: "1.0.0",
      geometryRevision: 1,
      id: "77777777-7777-4777-8777-777777777777",
      modelMode: "surface_mesh",
    };
    render(
      <ModelViewerSection
        consultationId={consultationId}
        packages={[directUpload]}
        patientId={patientId}
      />,
    );

    expect(screen.getByTestId("model-viewer-calibration")).toHaveTextContent(
      "Calibration: not calibrated — model units are relative, not millimetres.",
    );
  });

  it("omits the calibration note for reconstruction packages", () => {
    render(
      <ModelViewerSection
        consultationId={consultationId}
        packages={packages}
        patientId={patientId}
      />,
    );

    expect(screen.queryByTestId("model-viewer-calibration")).not.toBeInTheDocument();
  });

  it("renders the REGION-002 editor panel alongside the viewer", async () => {
    render(
      <ModelViewerSection
        consultationId={consultationId}
        packages={packages}
        patientId={patientId}
      />,
    );

    expect(await screen.findByTestId("region-editor-panel")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Start region" })).toBeInTheDocument();
  });

  it("does not render the editor when there is no model package", () => {
    render(
      <ModelViewerSection consultationId={consultationId} packages={[]} patientId={patientId} />,
    );

    expect(screen.queryByTestId("region-editor-panel")).not.toBeInTheDocument();
  });
});
