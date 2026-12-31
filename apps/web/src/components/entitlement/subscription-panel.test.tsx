import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";

import { SubscriptionPanel } from "./subscription-panel";

import type { SubscriptionPanelView } from "./subscription-panel";

const base: SubscriptionPanelView = {
  planCode: "starter-monthly",
  planName: "Starter",
  billingPeriod: "monthly",
  status: "active",
  trialEndsAt: null,
  currentPeriodStart: "2026-09-01T00:00:00Z",
  currentPeriodEnd: "2026-10-01T00:00:00Z",
  graceUntil: null,
};

describe("SubscriptionPanel", () => {
  it("renders the plan metadata and active status", () => {
    render(<SubscriptionPanel model={base} />);
    expect(screen.getByRole("heading", { name: "Subscription" })).toBeInTheDocument();
    expect(screen.getByText("Active")).toBeInTheDocument();
    expect(screen.getByText("Starter · starter-monthly")).toBeInTheDocument();
    expect(screen.getByText("monthly")).toBeInTheDocument();
    expect(screen.getByText("2026-09-01T00:00:00Z → 2026-10-01T00:00:00Z")).toBeInTheDocument();
  });

  it("shows the trial end date for trial subscriptions", () => {
    render(
      <SubscriptionPanel
        model={{ ...base, status: "trial", trialEndsAt: "2026-10-13T00:00:00Z" }}
      />,
    );
    expect(screen.getByText("Trial")).toBeInTheDocument();
    expect(screen.getByText("2026-10-13T00:00:00Z")).toBeInTheDocument();
  });

  it("shows the grace deadline for grace subscriptions", () => {
    render(
      <SubscriptionPanel
        model={{ ...base, status: "grace", graceUntil: "2026-10-08T00:00:00Z" }}
      />,
    );
    expect(screen.getByText("Grace period")).toBeInTheDocument();
    expect(screen.getByText("2026-10-08T00:00:00Z")).toBeInTheDocument();
  });

  it("renders the suspended and blocked states", () => {
    const { rerender } = render(<SubscriptionPanel model={{ ...base, status: "suspended" }} />);
    expect(screen.getByText("Suspended")).toBeInTheDocument();
    rerender(<SubscriptionPanel model={{ ...base, status: "blocked" }} />);
    expect(screen.getByText("Blocked")).toBeInTheDocument();
  });

  it("states the metadata-only and data-retention guarantees", () => {
    render(<SubscriptionPanel model={base} />);
    expect(screen.getByText(/Operational metadata only/)).toBeInTheDocument();
    expect(screen.getByText(/Non-payment never deletes patient data/)).toBeInTheDocument();
  });
});
