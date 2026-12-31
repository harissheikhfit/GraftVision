import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import { OwnerDashboard } from "./owner-dashboard";

import type { ClinicOverviewCard } from "./owner-dashboard";

const activeClinic: ClinicOverviewCard = {
  clinicId: "92000000-0000-4000-8000-000000000001",
  name: "FACE Synthetic Clinic",
  clinicCode: "face-test",
  status: "active",
  subscriptionStatus: "active",
  planCode: "growth-quarterly",
  planName: "Growth",
  billingPeriod: "quarterly",
  onboardingStage: "ready",
  doctorCount: 3,
  maxDoctors: 5,
  patientCount: 120,
  maxPatients: 1000,
  reportsGenerated: 40,
  maxConsultationsPerMonth: 500,
  dataVolumeBytes: "8589934592",
  maxStorageBytes: "107374182400",
  backupCoveragePct: "92.5",
  lastSuccessfulBackupAt: "2026-09-28T22:00:00Z",
  graceUntil: null,
  daysUntilPeriodEnd: 12,
};

const suspendedClinic: ClinicOverviewCard = {
  ...activeClinic,
  clinicId: "92000000-0000-4000-8000-000000000002",
  name: "Second Clinic",
  clinicCode: "second-test",
  status: "suspended",
  subscriptionStatus: "grace",
  backupCoveragePct: null,
  graceUntil: "2026-10-06T00:00:00Z",
  daysUntilPeriodEnd: -2,
};

describe("OwnerDashboard", () => {
  it("renders the operational overview with metadata-only columns", () => {
    render(<OwnerDashboard clinics={[activeClinic]} />);

    expect(screen.getByText("Platform overview")).toBeInTheDocument();
    expect(screen.getByText("FACE Synthetic Clinic")).toBeInTheDocument();
    expect(screen.getByText("face-test")).toBeInTheDocument();
    expect(screen.getByText(/Growth \(growth-quarterly\) · quarterly/)).toBeInTheDocument();
    expect(screen.getByText("3 / 5 doctors")).toBeInTheDocument();
    expect(screen.getByText("120 / 1000 patients")).toBeInTheDocument();
    expect(screen.getByText("8.0 GB of 100.0 GB")).toBeInTheDocument();
    expect(screen.getByText("92.5% coverage")).toBeInTheDocument();
    expect(screen.getByText(/active · 12 days left in period/)).toBeInTheDocument();
    expect(screen.getByText(/Operational metadata only/, { exact: false })).toBeInTheDocument();
  });

  it("labels a never-backed-up clinic without implying coverage", () => {
    render(<OwnerDashboard clinics={[suspendedClinic]} />);
    expect(screen.getByText("Never backed up")).toBeInTheDocument();
    expect(screen.getByText(/grace · grace until/, { exact: false })).toBeInTheDocument();
    expect(screen.getByText(/2 days past period end/, { exact: false })).toBeInTheDocument();
  });

  it("offers suspend and block for active clinics", () => {
    const onSuspendAccess = vi.fn();
    const onBlockAccess = vi.fn();
    const onReactivateAccess = vi.fn();
    render(
      <OwnerDashboard
        clinics={[activeClinic]}
        onSuspendAccess={onSuspendAccess}
        onBlockAccess={onBlockAccess}
        onReactivateAccess={onReactivateAccess}
      />,
    );
    expect(screen.getByRole("button", { name: "Suspend access" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Block access" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Reactivate access" })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Grant access" })).not.toBeInTheDocument();
  });

  it("offers reactivation for suspended clinics and wires the callback", async () => {
    const onReactivateAccess = vi.fn();
    const user = userEvent.setup();
    render(<OwnerDashboard clinics={[suspendedClinic]} onReactivateAccess={onReactivateAccess} />);
    await user.click(screen.getByRole("button", { name: "Reactivate access" }));
    expect(onReactivateAccess).toHaveBeenCalledWith(suspendedClinic.clinicId);
    expect(screen.queryByRole("button", { name: "Suspend access" })).not.toBeInTheDocument();
  });

  it("renders an empty state when no clinics are enrolled", () => {
    render(<OwnerDashboard clinics={[]} />);
    expect(screen.getByText("No clinics are enrolled yet.")).toBeInTheDocument();
  });

  it("never renders patient or clinical record identifiers", () => {
    const { container } = render(<OwnerDashboard clinics={[activeClinic, suspendedClinic]} />);
    expect(container.textContent).not.toMatch(
      /patient_number|consultation_id|scan_session|report_number|diagnosis_code|patient_id/i,
    );
  });
});
