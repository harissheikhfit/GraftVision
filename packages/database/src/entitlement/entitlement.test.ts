import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  ENTITLEMENT_LIMIT_KEYS,
  ENTITLEMENT_RULE_KEY,
  checkLimit,
  readSubscriptionSummary,
  recordUsage,
} from "./entitlement";

const SESSION_ID = "81111111-1111-4111-8111-111111111111";
const PROVIDER_ID = "82222222-2222-4222-8222-222222222222";
const CLINIC_ID = "83333333-3333-4333-8333-333333333333";

function stubTx(): { readonly query: ReturnType<typeof vi.fn>; readonly tx: TenantTransaction } {
  const query = vi.fn().mockResolvedValue({ rows: [{}] });
  return { query, tx: { query } };
}

describe("entitlement boundary constants", () => {
  it("pins the versioned rule key", () => {
    expect(ENTITLEMENT_RULE_KEY).toBe("entitlement-v1");
  });

  it("exposes exactly the four supported limit keys", () => {
    expect([...ENTITLEMENT_LIMIT_KEYS]).toEqual([
      "doctors",
      "patients",
      "storage_bytes",
      "consultations_monthly",
    ]);
  });
});

describe("checkLimit validation", () => {
  it("rejects unknown limit keys before they reach the database", async () => {
    const { query, tx } = stubTx();
    await expect(
      checkLimit(tx, {
        applicationSessionId: SESSION_ID,
        providerIdentityId: PROVIDER_ID,
        clinicId: CLINIC_ID,
        limitKey: "bandwidth",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects malformed clinic ids", async () => {
    const { query, tx } = stubTx();
    await expect(
      checkLimit(tx, {
        applicationSessionId: SESSION_ID,
        providerIdentityId: PROVIDER_ID,
        clinicId: "not-a-uuid",
        limitKey: "doctors",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects non-positive deltas", async () => {
    const { query, tx } = stubTx();
    await expect(
      checkLimit(tx, {
        applicationSessionId: SESSION_ID,
        providerIdentityId: PROVIDER_ID,
        clinicId: CLINIC_ID,
        limitKey: "doctors",
        requestedDelta: 0,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("defaults the delta to one and calls the central check", async () => {
    const { query, tx } = stubTx();
    await checkLimit(tx, {
      applicationSessionId: SESSION_ID,
      providerIdentityId: PROVIDER_ID,
      clinicId: CLINIC_ID,
      limitKey: "patients",
    });
    expect(query).toHaveBeenCalledWith(
      "select graftvision_private.check_entitlement_limit($1::uuid, $2::text, $3::integer)",
      [CLINIC_ID, "patients", 1],
    );
  });

  it("maps ENTITLEMENT_LIMIT_EXCEEDED to a safe boundary error", async () => {
    const query = vi.fn().mockRejectedValue(new Error("boom: ENTITLEMENT_LIMIT_EXCEEDED"));
    await expect(
      checkLimit(
        { query },
        {
          applicationSessionId: SESSION_ID,
          providerIdentityId: PROVIDER_ID,
          clinicId: CLINIC_ID,
          limitKey: "doctors",
        },
      ),
    ).rejects.toThrow(/limit exceeded/i);
  });

  it("maps ENTITLEMENT_SUBSCRIPTION_INACTIVE to a billing error", async () => {
    const query = vi.fn().mockRejectedValue(new Error("boom: ENTITLEMENT_SUBSCRIPTION_INACTIVE"));
    await expect(
      checkLimit(
        { query },
        {
          applicationSessionId: SESSION_ID,
          providerIdentityId: PROVIDER_ID,
          clinicId: CLINIC_ID,
          limitKey: "doctors",
        },
      ),
    ).rejects.toThrow(/subscription is not active/i);
  });

  it("wraps unexpected failures without leaking detail", async () => {
    const query = vi.fn().mockRejectedValue(new Error("connection reset by peer"));
    await expect(
      checkLimit(
        { query },
        {
          applicationSessionId: SESSION_ID,
          providerIdentityId: PROVIDER_ID,
          clinicId: CLINIC_ID,
          limitKey: "doctors",
        },
      ),
    ).rejects.toThrow("Failed to check the entitlement limit.");
  });
});

describe("readSubscriptionSummary", () => {
  it("returns null when the clinic has no subscription", async () => {
    const query = vi.fn().mockResolvedValue({ rows: [] });
    const result = await readSubscriptionSummary(
      { query },
      { applicationSessionId: SESSION_ID, providerIdentityId: PROVIDER_ID, clinicId: CLINIC_ID },
    );
    expect(result).toBeNull();
  });

  it("returns the metadata-only summary", async () => {
    const query = vi.fn().mockResolvedValue({
      rows: [
        {
          plan_code: "starter-monthly",
          plan_name: "Starter",
          billing_period: "monthly",
          subscription_status: "grace",
          trial_ends_at: null,
          current_period_start: "2026-09-01T00:00:00Z",
          current_period_end: "2026-10-01T00:00:00Z",
          grace_until: "2026-10-08T00:00:00Z",
        },
      ],
    });
    const result = await readSubscriptionSummary(
      { query },
      { applicationSessionId: SESSION_ID, providerIdentityId: PROVIDER_ID, clinicId: CLINIC_ID },
    );
    expect(result).toEqual({
      planCode: "starter-monthly",
      planName: "Starter",
      billingPeriod: "monthly",
      subscriptionStatus: "grace",
      trialEndsAt: null,
      currentPeriodStart: "2026-09-01T00:00:00Z",
      currentPeriodEnd: "2026-10-01T00:00:00Z",
      graceUntil: "2026-10-08T00:00:00Z",
    });
  });

  it("rejects unknown subscription statuses from the database", async () => {
    const query = vi.fn().mockResolvedValue({
      rows: [
        {
          plan_code: "starter-monthly",
          plan_name: "Starter",
          billing_period: "monthly",
          subscription_status: "comped",
          trial_ends_at: null,
          current_period_start: null,
          current_period_end: null,
          grace_until: null,
        },
      ],
    });
    await expect(
      readSubscriptionSummary(
        { query },
        { applicationSessionId: SESSION_ID, providerIdentityId: PROVIDER_ID, clinicId: CLINIC_ID },
      ),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});

describe("recordUsage", () => {
  it("rejects negative counters before they reach the database", async () => {
    const { query, tx } = stubTx();
    await expect(
      recordUsage(tx, {
        applicationSessionId: SESSION_ID,
        providerIdentityId: PROVIDER_ID,
        clinicId: CLINIC_ID,
        usageDate: "2026-09-29",
        doctors: 2,
        patients: -1,
        reports: 0,
        storageBytes: 0,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects malformed usage dates", async () => {
    const { query, tx } = stubTx();
    await expect(
      recordUsage(tx, {
        applicationSessionId: SESSION_ID,
        providerIdentityId: PROVIDER_ID,
        clinicId: CLINIC_ID,
        usageDate: "29/09/2026",
        doctors: 2,
        patients: 1,
        reports: 0,
        storageBytes: 0,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("upserts the aggregate row with positional args", async () => {
    const { query, tx } = stubTx();
    await recordUsage(tx, {
      applicationSessionId: SESSION_ID,
      providerIdentityId: PROVIDER_ID,
      clinicId: CLINIC_ID,
      usageDate: "2026-09-29",
      doctors: 2,
      patients: 40,
      reports: 5,
      storageBytes: 1048576,
    });
    expect(query).toHaveBeenCalledWith(
      "select graftvision_private.record_usage_event($1::uuid, $2::uuid, $3::uuid, $4::date, $5::integer, $6::integer, $7::integer, $8::bigint)",
      [SESSION_ID, PROVIDER_ID, CLINIC_ID, "2026-09-29", 2, 40, 5, 1048576],
    );
  });
});
