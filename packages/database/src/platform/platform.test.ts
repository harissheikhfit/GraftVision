import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  PLATFORM_ACCESS_REASON_MAX_LENGTH,
  PLATFORM_CLINIC_STATUSES,
  PLATFORM_GRANTABLE_ROLES,
  assignPlan,
  assignPlatformConsoleRole,
  blockClinic,
  getClinicDetail,
  getClinicOverview,
  grantClinicAccess,
  listClinics,
  listPlatformUsers,
  reactivateClinic,
  removePlatformConsoleRole,
  suspendClinic,
} from "./platform";

const SESSION_ID = "91000000-0000-4000-8000-000000000001";
const PROVIDER_ID = "91000000-0000-4000-8000-000000000001";
const CLINIC_ID = "92000000-0000-4000-8000-000000000001";
const USER_ID = "91000000-0000-4000-8000-000000000002";

function stubTx(): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly tx: TenantTransaction;
} {
  const query = vi.fn().mockResolvedValue({ rows: [] });
  return { query, tx: { query } };
}

function firstQueryText(query: ReturnType<typeof vi.fn>): string {
  const first = query.mock.calls[0] as unknown[] | undefined;
  if (!Array.isArray(first) || typeof first[0] !== "string") {
    throw new Error("Expected the boundary to issue a query.");
  }
  return first[0];
}

const authority = { applicationSessionId: SESSION_ID, providerIdentityId: PROVIDER_ID };

describe("platform boundary constants", () => {
  it("pins the clinic status vocabulary including blocked", () => {
    expect(PLATFORM_CLINIC_STATUSES).toEqual(["active", "suspended", "inactive", "blocked"]);
  });

  it("restricts grantable roles to admin and support", () => {
    expect(PLATFORM_GRANTABLE_ROLES).toEqual(["PLATFORM_ADMIN", "PLATFORM_SUPPORT"]);
  });

  it("bounds the operator reason", () => {
    expect(PLATFORM_ACCESS_REASON_MAX_LENGTH).toBe(1000);
  });
});

describe("platform boundary validation", () => {
  it("rejects malformed session ids before they reach the database", async () => {
    const { query, tx } = stubTx();
    await expect(
      listClinics(tx, { applicationSessionId: "not-a-uuid", providerIdentityId: PROVIDER_ID }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects unknown status filters", async () => {
    const { query, tx } = stubTx();
    await expect(
      listClinics(tx, { ...authority, statusFilter: "archived" as never }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("accepts a null status filter", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({ rows: [] });
    await listClinics(tx, { ...authority, statusFilter: null });
    expect(query).toHaveBeenCalledTimes(1);
    const [, params] = query.mock.calls[0] as [string, [string, string, null]];
    expect(params[2]).toBeNull();
  });

  it("rejects blank reasons on lifecycle actions", async () => {
    const { query, tx } = stubTx();
    for (const action of [grantClinicAccess, suspendClinic, blockClinic, reactivateClinic]) {
      await expect(
        action(tx, { ...authority, clinicId: CLINIC_ID, reason: "   " }),
      ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    }
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects over-long reasons", async () => {
    const { query, tx } = stubTx();
    await expect(
      suspendClinic(tx, { ...authority, clinicId: CLINIC_ID, reason: "x".repeat(1001) }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects malformed plan codes", async () => {
    const { query, tx } = stubTx();
    await expect(
      assignPlan(tx, { ...authority, clinicId: CLINIC_ID, planCode: "Starter!!", reason: "ok" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects PLATFORM_OWNER as a grantable role", async () => {
    const { query, tx } = stubTx();
    await expect(
      assignPlatformConsoleRole(tx, {
        ...authority,
        targetUserId: USER_ID,
        roleCode: "PLATFORM_OWNER" as never,
        reason: "ownership",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      removePlatformConsoleRole(tx, {
        ...authority,
        targetUserId: USER_ID,
        roleCode: "PLATFORM_OWNER" as never,
        reason: "ownership",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects unknown role codes", async () => {
    const { query, tx } = stubTx();
    await expect(
      assignPlatformConsoleRole(tx, {
        ...authority,
        targetUserId: USER_ID,
        roleCode: "DOCTOR" as never,
        reason: "nope",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects malformed clinic ids on detail reads", async () => {
    const { query, tx } = stubTx();
    await expect(getClinicDetail(tx, { ...authority, clinicId: "nope" })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });
});

describe("platform boundary mapping", () => {
  it("maps clinic list rows and passes the status filter through", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({
      rows: [
        {
          clinic_id: CLINIC_ID,
          name: "FACE Synthetic",
          status: "active",
          subscription_status: "active",
          plan_code: "growth-quarterly",
          billing_period: "quarterly",
          created_at: "2026-09-29T10:00:00Z",
        },
      ],
    });
    const rows = await listClinics(tx, { ...authority, statusFilter: "active" });
    expect(rows).toHaveLength(1);
    expect(rows[0]!).toMatchObject({
      clinicId: CLINIC_ID,
      name: "FACE Synthetic",
      status: "active",
      subscriptionStatus: "active",
      planCode: "growth-quarterly",
      billingPeriod: "quarterly",
    });
    expect(firstQueryText(query)).toContain("list_clinics_for_platform");
  });

  it("maps overview rows with usage, backup, and payment fields", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({
      rows: [
        {
          clinic_id: CLINIC_ID,
          name: "FACE Synthetic",
          clinic_code: "face-test",
          status: "active",
          subscription_status: "grace",
          plan_code: "growth-quarterly",
          plan_name: "Growth",
          billing_period: "quarterly",
          onboarding_stage: "ready",
          doctor_count: 3,
          max_doctors: 5,
          patient_count: 120,
          max_patients: 1000,
          reports_generated: 40,
          max_consultations_per_month: 500,
          data_volume_bytes: "8589934592",
          max_storage_bytes: "107374182400",
          backup_coverage_pct: "92.5",
          last_successful_backup_at: "2026-09-28T22:00:00Z",
          grace_until: "2026-10-06T00:00:00Z",
          days_until_period_end: 12,
        },
      ],
    });
    const rows = await getClinicOverview(tx, authority);
    expect(rows).toHaveLength(1);
    expect(rows[0]!).toMatchObject({
      clinicId: CLINIC_ID,
      onboardingStage: "ready",
      doctorCount: 3,
      maxDoctors: 5,
      backupCoveragePct: "92.5",
      graceUntil: "2026-10-06T00:00:00Z",
      daysUntilPeriodEnd: 12,
    });
    expect(firstQueryText(query)).toContain("platform_clinic_overview");
  });

  it("rejects overview rows that fail shape validation", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({ rows: [{ clinic_id: "not-a-uuid" }] });
    await expect(getClinicOverview(tx, authority)).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("maps lifecycle transitions with idempotency flags", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValue({
      rows: [
        {
          is_new: true,
          clinic_id: CLINIC_ID,
          previous_status: "active",
          new_status: "suspended",
        },
      ],
    });
    const result = await suspendClinic(tx, {
      ...authority,
      clinicId: CLINIC_ID,
      reason: "Non-payment hold",
    });
    expect(result).toMatchObject({
      isNew: true,
      clinicId: CLINIC_ID,
      previousStatus: "active",
      newStatus: "suspended",
    });
    expect(firstQueryText(query)).toContain("platform_suspend_clinic");
  });

  it("maps plan assignment results", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({
      rows: [{ is_new: false, clinic_id: CLINIC_ID, plan_code: "growth-quarterly" }],
    });
    const result = await assignPlan(tx, {
      ...authority,
      clinicId: CLINIC_ID,
      planCode: "growth-quarterly",
      reason: "Renewal",
    });
    expect(result).toMatchObject({
      isNew: false,
      clinicId: CLINIC_ID,
      planCode: "growth-quarterly",
    });
    expect(firstQueryText(query)).toContain("platform_assign_plan");
  });

  it("maps platform users with role arrays", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({
      rows: [
        {
          id: USER_ID,
          external_identity_id: "support@example.test",
          status: "active",
          role_codes: ["PLATFORM_SUPPORT"],
          created_at: "2026-09-29T10:00:00Z",
        },
      ],
    });
    const users = await listPlatformUsers(tx, authority);
    expect(users).toHaveLength(1);
    expect(users[0]!).toMatchObject({
      id: USER_ID,
      externalIdentityId: "support@example.test",
      roleCodes: ["PLATFORM_SUPPORT"],
    });
    expect(firstQueryText(query)).toContain("list_platform_users");
  });

  it("maps role changes", async () => {
    const { query, tx } = stubTx();
    query.mockResolvedValueOnce({
      rows: [{ is_new: true, platform_user_id: USER_ID, role_code: "PLATFORM_ADMIN" }],
    });
    const result = await assignPlatformConsoleRole(tx, {
      ...authority,
      targetUserId: USER_ID,
      roleCode: "PLATFORM_ADMIN",
      reason: "New administrator",
    });
    expect(result).toMatchObject({
      isNew: true,
      platformUserId: USER_ID,
      roleCode: "PLATFORM_ADMIN",
    });
    expect(firstQueryText(query)).toContain("assign_platform_role");
  });

  it("wraps database failures without leaking internals", async () => {
    const { query, tx } = stubTx();
    query.mockRejectedValueOnce(new Error("connection reset"));
    await expect(
      grantClinicAccess(tx, { ...authority, clinicId: CLINIC_ID, reason: "Approved" }),
    ).rejects.toThrow("Failed to change the clinic access state.");
  });
});
