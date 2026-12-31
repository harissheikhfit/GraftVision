import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

import {
  comparisonAngleGroup,
  ComparisonWorkspace,
  type ComparisonWorkspaceProps,
} from "./ComparisonWorkspace";

const baseline = {
  assetId: "55555555-5555-4555-8555-555555555555",
  captureStep: "front",
  capturedAt: "2026-01-10T09:00:00.000Z",
  stage: "pre_procedure",
  imageUrl: "https://baseline.example.test/baseline.jpg",
  imageAlt: "Baseline front view captured 10 January 2026",
};

const followup = {
  assetId: "66666666-6666-4666-8666-666666666666",
  captureStep: "front",
  capturedAt: "2026-07-10T09:00:00.000Z",
  stage: "month_6",
  imageUrl: "https://followup.example.test/followup.jpg",
  imageAlt: "Follow-up front view captured 10 July 2026",
};

const suitable = {
  verdict: "suitable" as const,
  angleMatched: true,
  angleGroupMatched: true,
  baselineCaptureStep: "front",
  followupCaptureStep: "front",
  daysBetween: 181,
  reasons: [] as readonly string[],
};

function renderWorkspace(overrides: Partial<ComparisonWorkspaceProps> = {}) {
  const props: ComparisonWorkspaceProps = {
    baseline,
    followup,
    suitability: suitable,
    alignmentNotes: null,
    ...overrides,
  };
  return render(<ComparisonWorkspace {...props} />);
}

describe("comparisonAngleGroup", () => {
  it("groups the seven standard capture steps", () => {
    expect(comparisonAngleGroup("front")).toBe("frontal");
    expect(comparisonAngleGroup("left_profile")).toBe("profile");
    expect(comparisonAngleGroup("right_profile")).toBe("profile");
    expect(comparisonAngleGroup("crown")).toBe("crown");
    expect(comparisonAngleGroup("donor_rear")).toBe("donor");
    expect(comparisonAngleGroup("donor_left")).toBe("donor");
    expect(comparisonAngleGroup("donor_right")).toBe("donor");
    expect(comparisonAngleGroup("mystery")).toBe("unknown");
  });
});

describe("ComparisonWorkspace", () => {
  it("renders side-by-side by default with labeled sources", () => {
    renderWorkspace();
    expect(screen.getByTestId("comparison-workspace")).toBeInTheDocument();
    expect(screen.getByTestId("comparison-view-side-by-side")).toBeInTheDocument();
    expect(screen.getByTestId("comparison-figure-Baseline")).toBeInTheDocument();
    expect(screen.getByTestId("comparison-figure-Follow-up")).toBeInTheDocument();
    expect(screen.getByAltText(baseline.imageAlt)).toBeInTheDocument();
    expect(screen.getByAltText(followup.imageAlt)).toBeInTheDocument();
  });

  it("switches to the slider mode with a keyboard-operable reveal control", () => {
    renderWorkspace();
    fireEvent.click(screen.getByTestId("comparison-mode-slider"));
    expect(screen.getByTestId("comparison-view-slider")).toBeInTheDocument();
    const slider = screen.getByTestId("comparison-slider");
    expect(slider).toHaveAttribute("type", "range");
    fireEvent.change(slider, { target: { value: "75" } });
    expect(slider).toHaveValue("75");
  });

  it("switches to the overlay mode with an opacity control", () => {
    renderWorkspace();
    fireEvent.click(screen.getByTestId("comparison-mode-overlay"));
    expect(screen.getByTestId("comparison-view-overlay")).toBeInTheDocument();
    const opacity = screen.getByTestId("comparison-overlay-opacity");
    fireEvent.change(opacity, { target: { value: "25" } });
    expect(opacity).toHaveValue("25");
  });

  it("offers a static alternative for keyboard-only review and print", () => {
    renderWorkspace();
    fireEvent.click(screen.getByTestId("comparison-mode-static"));
    expect(screen.getByTestId("comparison-view-static")).toBeInTheDocument();
    expect(screen.getByText(/Static alternative/)).toBeInTheDocument();
  });

  it("warns loudly when sources are unsuitable, with reasons", () => {
    renderWorkspace({
      suitability: {
        ...suitable,
        verdict: "unsuitable",
        angleMatched: false,
        angleGroupMatched: false,
        baselineCaptureStep: "front",
        followupCaptureStep: "crown",
        reasons: ["capture angles are from different angle groups"],
      },
    });
    const warning = screen.getByTestId("comparison-unsuitable-warning");
    expect(warning).toHaveTextContent("unsuitable for comparison");
    expect(warning).toHaveTextContent("different angle groups");
  });

  it("warns on reduced reliability for partially comparable sources", () => {
    renderWorkspace({
      suitability: {
        ...suitable,
        verdict: "partial",
        angleMatched: false,
        angleGroupMatched: true,
        baselineCaptureStep: "left_profile",
        followupCaptureStep: "right_profile",
        reasons: ["capture angles differ within the same angle group"],
      },
    });
    expect(screen.getByTestId("comparison-partial-warning")).toHaveTextContent(
      "Reduced comparison reliability",
    );
  });

  it("warns when capture angles differ even without a verdict", () => {
    renderWorkspace({
      suitability: null,
      followup: { ...followup, captureStep: "crown" },
    });
    expect(screen.getByTestId("comparison-angle-warning")).toHaveTextContent(
      "Capture angles differ",
    );
  });

  it("shows the suitability verdict, days between and alignment notes", () => {
    renderWorkspace({ alignmentNotes: "Both frames level." });
    expect(screen.getByTestId("comparison-suitability-verdict")).toHaveTextContent(
      "suitable · 181 days between captures",
    );
    expect(screen.getByText("Both frames level.")).toBeInTheDocument();
  });

  it("always states that the workspace makes no outcome assessment", () => {
    renderWorkspace();
    expect(screen.getByTestId("comparison-disclaimer")).toHaveTextContent(
      "makes no assessment of treatment outcome",
    );
  });

  it("respects prefers-reduced-motion by dropping transitions", () => {
    const matchMedia = vi.fn().mockReturnValue({
      matches: true,
      addEventListener: vi.fn(),
      removeEventListener: vi.fn(),
    });
    vi.stubGlobal("matchMedia", matchMedia);
    try {
      const { container } = renderWorkspace();
      fireEvent.click(screen.getByTestId("comparison-mode-slider"));
      expect(screen.getByTestId("comparison-slider")).toBeInTheDocument();
      expect(container.querySelector(".transition-\\[clip-path\\,opacity\\]")).toBeNull();
    } finally {
      vi.unstubAllGlobals();
    }
  });
});
