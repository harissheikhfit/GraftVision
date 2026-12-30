import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import { AiPlanningIntakeForm, type AiPlanningIntakePayload } from "./AiPlanningIntakeForm";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

async function fillValidRecipient(user: ReturnType<typeof userEvent.setup>) {
  await user.type(screen.getByLabelText(/Patient age/), "45");
  await user.type(screen.getByLabelText(/Region code/), "frontal_recipient_region");
  await user.type(screen.getByLabelText(/^Area$/), "40");
  await user.type(screen.getByLabelText(/Target density/), "35");
  await user.tab();
}

describe("AiPlanningIntakeForm", () => {
  it("starts with the submit button disabled", () => {
    render(<AiPlanningIntakeForm onSubmit={vi.fn()} />);
    expect(screen.getByRole("button", { name: "Continue to estimates" })).toBeDisabled();
  });

  it("rejects an age below 18 with an inline error", async () => {
    const user = userEvent.setup();
    render(<AiPlanningIntakeForm onSubmit={vi.fn()} />);

    await user.type(screen.getByLabelText(/Patient age/), "17");
    await user.tab();

    expect(screen.getByText("Age must be 18 or older.")).toBeVisible();
    expect(screen.getByRole("button", { name: "Continue to estimates" })).toBeDisabled();
  });

  it("rejects an age above 90 with an inline error", async () => {
    const user = userEvent.setup();
    render(<AiPlanningIntakeForm onSubmit={vi.fn()} />);

    const ageInput = screen.getByLabelText(/Patient age/);
    await user.type(ageInput, "91");
    await user.tab();

    expect(screen.getByText("Age must be 90 or younger.")).toBeVisible();
    expect(screen.getByRole("button", { name: "Continue to estimates" })).toBeDisabled();
  });

  it("keeps submit disabled when no recipient area is greater than 0", async () => {
    const user = userEvent.setup();
    render(<AiPlanningIntakeForm onSubmit={vi.fn()} />);

    await user.type(screen.getByLabelText(/Patient age/), "45");
    await user.tab();

    expect(screen.getByRole("button", { name: "Continue to estimates" })).toBeDisabled();
    expect(screen.getByRole("status")).toHaveTextContent("at least one recipient region");
  });

  it("rejects a miniaturization ratio of 1 or more", async () => {
    const user = userEvent.setup();
    render(<AiPlanningIntakeForm onSubmit={vi.fn()} />);

    await user.type(screen.getByLabelText(/Zone code/), "donor_rear_region");
    await user.type(screen.getByLabelText(/Miniaturization ratio/), "1");
    await user.tab();

    expect(
      screen.getByText("Miniaturization ratio must be 0 or more and less than 1."),
    ).toBeVisible();
  });

  it("submits the typed estimator input payload when valid", async () => {
    const user = userEvent.setup();
    const onSubmit = vi.fn();
    render(<AiPlanningIntakeForm onSubmit={onSubmit} />);

    await fillValidRecipient(user);

    const submit = screen.getByRole("button", { name: "Continue to estimates" });
    expect(submit).toBeEnabled();
    await user.click(submit);

    expect(onSubmit).toHaveBeenCalledTimes(1);
    const payload = onSubmit.mock.calls[0]?.[0] as AiPlanningIntakePayload;
    expect(payload.age).toBe(45);
    expect(payload.graftEstimate.method).toBe("FUE");
    expect(payload.graftEstimate.uncertainty).toBe(0.15);
    expect(payload.graftEstimate.methodYield).toBe(0.9);
    expect(payload.graftEstimate.regions).toHaveLength(1);
    const region = payload.graftEstimate.regions[0];
    expect(region).toMatchObject({
      areaCm2: 40,
      regionCode: "frontal_recipient_region",
      regionRole: "recipient",
      targetDensityFuPerCm2: 35,
    });
    expect(region?.regionVersionId).toMatch(UUID_PATTERN);
    expect(payload.graftEstimate.areaMethod).toBe("region-boundary-planimetry-v1-prototype");
    expect(payload.graftEstimate.areaCalibration).toBe("unverified");
    expect(payload.graftEstimate.areaLimits).toEqual(["Uncalibrated areas are approximate."]);
    expect(payload.donorAssessment.zones).toEqual([]);
    expect(payload.donorAssessment.safetyFactor).toBe(0.7);
  });

  it("includes filled donor zones in the payload", async () => {
    const user = userEvent.setup();
    const onSubmit = vi.fn();
    render(<AiPlanningIntakeForm onSubmit={onSubmit} />);

    await fillValidRecipient(user);
    await user.type(screen.getByLabelText(/Zone code/), "donor_rear_region");
    await user.type(screen.getByLabelText(/^Safe area$/), "120");
    await user.type(screen.getByLabelText(/^Density$/), "80");
    await user.type(screen.getByLabelText(/Miniaturization ratio/), "0.2");
    await user.tab();

    await user.click(screen.getByRole("button", { name: "Continue to estimates" }));

    const payload = onSubmit.mock.calls[0]?.[0] as AiPlanningIntakePayload;
    expect(payload.donorAssessment.zones).toHaveLength(1);
    expect(payload.donorAssessment.zones[0]).toMatchObject({
      densityFuPerCm2: 80,
      miniaturizationRatio: 0.2,
      regionCode: "donor_rear_region",
      safeAreaCm2: 120,
    });
  });
});
