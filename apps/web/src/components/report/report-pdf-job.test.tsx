import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";

import { ReportPdfJobStatus } from "./report-pdf-job";

import type { ReportPdfJobStatusView } from "./report-pdf-job";

const base: ReportPdfJobStatusView = {
  reportNumber: "GV-RPT-000001",
  versionNumber: 1,
  disclosureClass: "internal",
  status: "queued",
  attemptCount: 0,
  maxAttempts: 3,
  retryEligible: false,
  failureCode: null,
  watermarkLines: [
    "GraftVision report GV-RPT-000001 · version 1",
    "Approved by verified Doctor 66666666-6666-4666-8666-666666666666 · 2026-09-29T10:00:00Z",
    "Disclosure: INTERNAL — clinic use only",
  ],
  artifactReady: false,
  reportSuperseded: false,
};

describe("ReportPdfJobStatus", () => {
  it("renders the queued state with the report identity", () => {
    render(<ReportPdfJobStatus model={base} />);
    expect(screen.getByRole("heading", { name: "Report PDF" })).toBeInTheDocument();
    expect(screen.getByText("Queued for rendering")).toBeInTheDocument();
    expect(screen.getByText("GV-RPT-000001 · version 1")).toBeInTheDocument();
  });

  it("renders every watermark line", () => {
    render(<ReportPdfJobStatus model={base} />);
    for (const line of base.watermarkLines) {
      expect(screen.getByText(line)).toBeInTheDocument();
    }
  });

  it("shows the failure code and retry availability when a render fails", () => {
    render(
      <ReportPdfJobStatus
        model={{
          ...base,
          status: "failed",
          attemptCount: 1,
          failureCode: "WORKER_ERROR",
          retryEligible: true,
        }}
      />,
    );
    expect(screen.getByText("Render failed")).toBeInTheDocument();
    expect(screen.getByText("WORKER_ERROR")).toBeInTheDocument();
    expect(screen.getByText("A retry is available for this render.")).toBeInTheDocument();
  });

  it("announces the ready artifact and the superseded warning", () => {
    render(<ReportPdfJobStatus model={{ ...base, status: "succeeded", artifactReady: true }} />);
    expect(screen.getByText("The watermarked PDF is ready for download.")).toBeInTheDocument();

    render(
      <ReportPdfJobStatus
        model={{ ...base, status: "succeeded", artifactReady: true, reportSuperseded: true }}
      />,
    );
    expect(screen.getByText("Superseded")).toBeInTheDocument();
    expect(
      screen.getByText(/must not be presented as current/, { exact: false }),
    ).toBeInTheDocument();
  });

  it("shows the attempt count against the maximum", () => {
    render(<ReportPdfJobStatus model={{ ...base, status: "running", attemptCount: 2 }} />);
    expect(screen.getByText("Rendering")).toBeInTheDocument();
    expect(screen.getByText("2 of 3")).toBeInTheDocument();
  });
});
