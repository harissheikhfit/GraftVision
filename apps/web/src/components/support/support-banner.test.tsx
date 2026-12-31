import { render, screen } from "@testing-library/react";
import React from "react";
import { describe, expect, it } from "vitest";

import { SupportBanner, type ActiveSupportGrantView } from "./support-banner";

const grant: ActiveSupportGrantView = {
  grantId: "66666666-6666-4666-8666-666666666666",
  engineerLabel: "Support engineer 44444444",
  moduleScope: "clinic_settings",
  permittedActions: ["view", "diagnose"],
  expiresAtLabel: "2026-09-30 10:00 PKT",
};

describe("SupportBanner", () => {
  it("renders nothing when no grant is active", () => {
    const { container } = render(<SupportBanner activeGrants={[]} />);
    expect(container).toBeEmptyDOMElement();
  });

  it("renders one banner per active grant with metadata only", () => {
    render(
      <SupportBanner
        activeGrants={[grant, { ...grant, grantId: "77777777-7777-4777-8777-777777777777" }]}
      />,
    );
    expect(screen.getAllByRole("status")).toHaveLength(2);
    expect(screen.getAllByText("Support engineer 44444444")).toHaveLength(2);
    expect(screen.getAllByText("clinic_settings")).toHaveLength(2);
    expect(screen.getAllByText("view, diagnose")).toHaveLength(2);
    expect(screen.getAllByText("2026-09-30 10:00 PKT")).toHaveLength(2);
  });

  it("announces the banner to assistive technology", () => {
    render(<SupportBanner activeGrants={[grant]} />);
    const banners = screen.getAllByRole("status");
    expect(banners).toHaveLength(1);
    expect(banners[0]?.getAttribute("aria-label")).toBe("Support access active");
  });

  it("carries no patient data", () => {
    render(<SupportBanner activeGrants={[grant]} />);
    expect(screen.queryByText(/patient/i)).toBeNull();
  });
});
