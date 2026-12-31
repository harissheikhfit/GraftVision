import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

import { ReportSharePanel } from "./report-share";

import type { ReportShareView } from "./report-share";

const base: ReportShareView = {
  reportNumber: "GV-RPT-000001",
  versionNumber: 1,
  recipientLabel: "Patient handoff",
  status: "active",
  expiresAt: "2026-10-06T10:00:00Z",
  maxDownloads: 3,
  downloadCount: 1,
  revokeReason: null,
};

describe("ReportSharePanel", () => {
  it("renders the active share state with remaining downloads", () => {
    render(<ReportSharePanel model={base} />);
    expect(screen.getByRole("heading", { name: "Report share link" })).toBeInTheDocument();
    expect(screen.getByText("Link active")).toBeInTheDocument();
    expect(screen.getByText("Patient handoff")).toBeInTheDocument();
    expect(screen.getByText("1 of 3 used · 2 remaining")).toBeInTheDocument();
  });

  it("never displays the token and notes the one-time issuance", () => {
    render(<ReportSharePanel model={base} />);
    expect(screen.getByText(/issued once at creation and is never shown here/)).toBeInTheDocument();
  });

  it("renders the revoked state with the reason", () => {
    render(
      <ReportSharePanel
        model={{ ...base, status: "revoked", revokeReason: "Patient requested removal." }}
      />,
    );
    expect(screen.getByText("Link revoked")).toBeInTheDocument();
    expect(screen.getByText("Patient requested removal.")).toBeInTheDocument();
    expect(screen.getByText("This link no longer resolves to the report.")).toBeInTheDocument();
  });

  it("renders the expired state", () => {
    render(<ReportSharePanel model={{ ...base, status: "expired" }} />);
    expect(screen.getByText("Link expired")).toBeInTheDocument();
  });

  it("offers revocation only for active links", () => {
    const onRevoke = vi.fn();
    const { rerender } = render(<ReportSharePanel model={base} onRevoke={onRevoke} />);
    expect(screen.getByRole("button", { name: "Revoke link" })).toBeInTheDocument();
    rerender(<ReportSharePanel model={{ ...base, status: "revoked" }} onRevoke={onRevoke} />);
    expect(screen.queryByRole("button", { name: "Revoke link" })).not.toBeInTheDocument();
  });
});
