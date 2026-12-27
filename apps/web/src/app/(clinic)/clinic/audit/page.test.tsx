import { render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

const auth = vi.hoisted(() => ({
  createRequestAuthClient: vi.fn(),
  getActiveApplicationSession: vi.fn(),
  getCurrentUser: vi.fn(),
  requireVerifiedAuthSession: vi.fn(),
}));
const database = vi.hoisted(() => ({
  createDatabasePool: vi.fn(),
  DatabaseBoundaryError: class extends Error {},
  readClinicAudit: vi.fn(),
}));

vi.mock("@graftvision/auth/server", () => auth);
vi.mock("@graftvision/database", () => database);
vi.mock("next/navigation", () => ({ redirect: vi.fn() }));
vi.mock("../../../session-activity-boundary", () => ({
  SessionActivityBoundary: ({ children }: { readonly children: React.ReactNode }) => children,
}));

import ClinicAuditPage from "./page";

const events = [
  {
    id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
    occurredAt: "2026-10-14T10:00:00.000Z",
    actorReference: "Clinic user 22222222",
    actorRoleSnapshot: null,
    action: "patient.archive",
    resourceType: "patient",
    resourceId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
    outcome: "success",
    reasonCode: "administrative_cleanup",
    metadata: {},
  },
];

describe("clinic audit log page", () => {
  beforeEach(() => {
    auth.createRequestAuthClient.mockResolvedValue({});
    auth.requireVerifiedAuthSession.mockResolvedValue(undefined);
    auth.getCurrentUser.mockResolvedValue({
      clinicId: "11111111-1111-4111-8111-111111111111",
      platformUserId: "22222222-2222-4222-8222-222222222222",
    });
    auth.getActiveApplicationSession.mockResolvedValue({
      authorityScope: "clinic",
      clinicId: "11111111-1111-4111-8111-111111111111",
      id: "33333333-3333-4333-8333-333333333333",
      lastActivityAt: new Date("2026-10-14T00:00:00Z"),
    });
    database.createDatabasePool.mockReturnValue({ end: vi.fn().mockResolvedValue(undefined) });
    database.readClinicAudit.mockResolvedValue(events);
  });

  it("renders masked events with filters and the audit navigation item", async () => {
    render(await ClinicAuditPage({ searchParams: Promise.resolve({}) }));

    expect(screen.getByRole("heading", { name: "Clinic audit log" })).toBeInTheDocument();
    expect(screen.getByRole("navigation", { name: "Clinic navigation" }).textContent).toContain(
      "Audit log",
    );
    expect(screen.getByLabelText("Action")).toBeInTheDocument();
    expect(screen.getByLabelText("From date")).toBeInTheDocument();
    expect(screen.getByText("Clinic user 22222222")).toBeInTheDocument();
    expect(screen.getByText("patient archive")).toBeInTheDocument();
    // Resource IDs are masked to a short suffix, never shown in full.
    expect(screen.queryByText("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")).not.toBeInTheDocument();
    // The read itself is disclosed.
    expect(screen.getByText(/itself recorded/iu)).toBeInTheDocument();
  });

  it("passes search-param filters through to the read boundary", async () => {
    render(
      await ClinicAuditPage({
        searchParams: Promise.resolve({ action: "patient.archive", from: "2026-10-01" }),
      }),
    );

    expect(database.readClinicAudit).toHaveBeenCalledWith(
      expect.anything(),
      {
        applicationSessionId: "33333333-3333-4333-8333-333333333333",
        providerIdentityId: "22222222-2222-4222-8222-222222222222",
      },
      expect.objectContaining({ action: "patient.archive", from: "2026-10-01", limit: 25 }),
    );
  });

  it("offers cursor pagination when the page is full", async () => {
    const fullPage = Array.from({ length: 25 }, (_, index) => ({
      ...events[0]!,
      id: `00000000-0000-4000-8000-0000000000${String(index).padStart(2, "0")}`,
    }));
    database.readClinicAudit.mockResolvedValue(fullPage);

    render(await ClinicAuditPage({ searchParams: Promise.resolve({}) }));

    const older = screen.getByRole("link", { name: "Show older events" });
    expect(older.getAttribute("href")).toContain("beforeOccurredAt=");
    expect(older.getAttribute("href")).toContain("beforeId=");
  });

  it("shows an empty state when no events match", async () => {
    database.readClinicAudit.mockResolvedValue([]);
    render(await ClinicAuditPage({ searchParams: Promise.resolve({}) }));
    expect(screen.getByText("No audit events")).toBeInTheDocument();
  });

  it("explains the denial when the role lacks the audit permission", async () => {
    database.readClinicAudit.mockRejectedValue(new database.DatabaseBoundaryError("denied"));
    render(await ClinicAuditPage({ searchParams: Promise.resolve({}) }));
    expect(screen.getByText("Audit log unavailable for your role")).toBeInTheDocument();
    expect(screen.getByText(/Clinic Owner and Clinic Administrator/iu)).toBeInTheDocument();
  });
});
