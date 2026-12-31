import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";

import { ReportHistoryTimeline } from "./report-history";

import type { ReportHistoryEventView } from "./report-history";

const events: ReportHistoryEventView[] = [
  {
    eventAt: "2026-09-29T10:00:00.000Z",
    eventType: "report.created",
    reportNumber: "GV-RPT-000006",
    versionNumber: null,
    detail: "Report GV-RPT-000006 created as approved",
  },
  {
    eventAt: "2026-09-29T11:00:00.000Z",
    eventType: "report.superseded",
    reportNumber: "GV-RPT-000006",
    versionNumber: 2,
    detail: "Superseded: Dosage note was wrong",
  },
  {
    eventAt: "2026-09-29T11:01:00.000Z",
    eventType: "report.corrected",
    reportNumber: "GV-RPT-000007",
    versionNumber: null,
    detail: "Corrected GV-RPT-000006 -> GV-RPT-000007: Dosage note was wrong",
  },
  {
    eventAt: "2026-09-29T12:00:00.000Z",
    eventType: "report.share_revoked",
    reportNumber: "GV-RPT-000006",
    versionNumber: null,
    detail: "Share revoked: Patient requested removal.",
  },
];

describe("ReportHistoryTimeline", () => {
  it("renders the timeline heading and every event", () => {
    render(<ReportHistoryTimeline events={events} />);
    expect(screen.getByRole("heading", { name: "Report history" })).toBeInTheDocument();
    expect(screen.getAllByText("GV-RPT-000006", { selector: "strong" })).toHaveLength(3);
    expect(screen.getByText("GV-RPT-000007", { selector: "strong" })).toBeInTheDocument();
    expect(screen.getByText("Superseded: Dosage note was wrong")).toBeInTheDocument();
  });

  it("badges superseded versions so they cannot be mistaken for current", () => {
    render(<ReportHistoryTimeline events={events} />);
    expect(screen.getByText("Superseded")).toBeInTheDocument();
    expect(screen.getByText("Corrected")).toBeInTheDocument();
  });

  it("marks ended share links distinctly", () => {
    render(<ReportHistoryTimeline events={events} />);
    expect(screen.getByText("Share ended")).toBeInTheDocument();
    expect(screen.getByText("Share revoked: Patient requested removal.")).toBeInTheDocument();
  });

  it("renders an empty state when there is no history", () => {
    render(<ReportHistoryTimeline events={[]} />);
    expect(screen.getByText("No history recorded for this report.")).toBeInTheDocument();
  });
});
