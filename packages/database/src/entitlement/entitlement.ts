import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * ENTITLEMENT-002 / ENTITLEMENT-003 — subscription entitlement server boundary.
 *
 * Capacity enforcement has one choke point: `checkLimit` calls the central
 * `graftvision_private.check_entitlement_limit` before a boundary commits a
 * capacity-consuming write (new doctor, new patient, stored bytes, monthly
 * consultation). The database raises ENTITLEMENT_LIMIT_EXCEEDED with safe
 * numeric detail (limit, current, requested) — never patient data.
 *
 * Limit policy comes from the versioned `entitlement-v1` clinical rule via
 * the plan catalogue; the database functions fail closed without it. Owner
 * capacity overrides raise limits only and are honored by the same check.
 *
 * `readSubscriptionSummary` backs the owner subscription panel: plan and
 * period metadata only. `recordUsage` upserts the daily aggregate row used by
 * the storage_bytes limit and the owner overview.
 */

export const ENTITLEMENT_RULE_KEY = "entitlement-v1";

export const ENTITLEMENT_LIMIT_KEYS = [
  "doctors",
  "patients",
  "storage_bytes",
  "consultations_monthly",
] as const;

export type EntitlementLimitKey = (typeof ENTITLEMENT_LIMIT_KEYS)[number];

export const ENTITLEMENT_SUBSCRIPTION_STATUSES = [
  "trial",
  "active",
  "grace",
  "suspended",
  "blocked",
] as const;

export type EntitlementSubscriptionStatus = (typeof ENTITLEMENT_SUBSCRIPTION_STATUSES)[number];

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const limitKeySet = new Set<string>(ENTITLEMENT_LIMIT_KEYS);
const statusSet = new Set<string>(ENTITLEMENT_SUBSCRIPTION_STATUSES);

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertLimitKey(value: string): asserts value is EntitlementLimitKey {
  if (!limitKeySet.has(value)) {
    throw new DatabaseBoundaryError(`limitKey is invalid: ${value}.`);
  }
}

function assertPositiveInt(value: number, name: string): void {
  if (!Number.isInteger(value) || value < 1) {
    throw new DatabaseBoundaryError(`${name} must be a positive integer.`);
  }
}

function assertNonNegativeInt(value: number, name: string): void {
  if (!Number.isInteger(value) || value < 0) {
    throw new DatabaseBoundaryError(`${name} must be a non-negative integer.`);
  }
}

function assertDate(value: string, name: string): void {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || Number.isNaN(Date.parse(value))) {
    throw new DatabaseBoundaryError(`${name} must be a YYYY-MM-DD date.`);
  }
}

interface AuthorityInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
}

function validateAuthority(input: AuthorityInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

export interface CheckLimitInput extends AuthorityInput {
  readonly clinicId: string;
  readonly limitKey: string;
  readonly requestedDelta?: number;
}

/**
 * Asserts capacity headroom for one limit key. Resolves when the requested
 * delta fits the effective limit; throws DatabaseBoundaryError otherwise.
 * Call this inside the same tenant transaction, before the write it guards.
 */
export async function checkLimit(tx: TenantTransaction, input: CheckLimitInput): Promise<void> {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");
  assertLimitKey(input.limitKey);
  const requestedDelta = input.requestedDelta ?? 1;
  assertPositiveInt(requestedDelta, "requestedDelta");

  try {
    await tx.query(
      "select graftvision_private.check_entitlement_limit($1::uuid, $2::text, $3::integer)",
      [input.clinicId, input.limitKey, requestedDelta],
    );
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    const message = error instanceof Error ? error.message : "";
    if (message.includes("ENTITLEMENT_LIMIT_EXCEEDED")) {
      throw new DatabaseBoundaryError(
        `Entitlement limit exceeded for ${input.limitKey}. The clinic plan does not cover the requested change.`,
      );
    }
    if (message.includes("ENTITLEMENT_SUBSCRIPTION_INACTIVE")) {
      throw new DatabaseBoundaryError(
        "The clinic subscription is not active. Resolve billing access before retrying.",
      );
    }
    throw new DatabaseBoundaryError("Failed to check the entitlement limit.");
  }
}

export interface SubscriptionSummary {
  readonly planCode: string;
  readonly planName: string;
  readonly billingPeriod: string;
  readonly subscriptionStatus: EntitlementSubscriptionStatus;
  readonly trialEndsAt: string | null;
  readonly currentPeriodStart: string | null;
  readonly currentPeriodEnd: string | null;
  readonly graceUntil: string | null;
}

/**
 * Reads the owner subscription panel model: plan code, billing period,
 * status, and period dates. Metadata only — no clinical content.
 */
export async function readSubscriptionSummary(
  tx: TenantTransaction,
  input: AuthorityInput & { readonly clinicId: string },
): Promise<SubscriptionSummary | null> {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");

  try {
    const { rows } = await tx.query<{
      plan_code: string;
      plan_name: string;
      billing_period: string;
      subscription_status: string;
      trial_ends_at: string | null;
      current_period_start: string | null;
      current_period_end: string | null;
      grace_until: string | null;
    }>(
      "select * from graftvision_private.read_clinic_subscription_summary($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.clinicId],
    );

    const row = rows[0];
    if (!row) return null;
    if (
      typeof row.plan_code !== "string" ||
      row.plan_code.length === 0 ||
      typeof row.plan_name !== "string" ||
      typeof row.billing_period !== "string" ||
      !statusSet.has(row.subscription_status)
    ) {
      throw new DatabaseBoundaryError("Failed to read the subscription summary.");
    }
    return {
      planCode: row.plan_code,
      planName: row.plan_name,
      billingPeriod: row.billing_period,
      subscriptionStatus: row.subscription_status as EntitlementSubscriptionStatus,
      trialEndsAt: row.trial_ends_at,
      currentPeriodStart: row.current_period_start,
      currentPeriodEnd: row.current_period_end,
      graceUntil: row.grace_until,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the subscription summary.");
  }
}

export interface RecordUsageInput extends AuthorityInput {
  readonly clinicId: string;
  readonly usageDate: string;
  readonly doctors: number;
  readonly patients: number;
  readonly reports: number;
  readonly storageBytes: number;
}

/**
 * Upserts the daily aggregate usage row (idempotent per clinic + day).
 * Aggregates only — the boundary never accepts patient content.
 */
export async function recordUsage(tx: TenantTransaction, input: RecordUsageInput): Promise<void> {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");
  assertDate(input.usageDate, "usageDate");
  assertNonNegativeInt(input.doctors, "doctors");
  assertNonNegativeInt(input.patients, "patients");
  assertNonNegativeInt(input.reports, "reports");
  assertNonNegativeInt(input.storageBytes, "storageBytes");

  try {
    await tx.query(
      "select graftvision_private.record_usage_event($1::uuid, $2::uuid, $3::uuid, $4::date, $5::integer, $6::integer, $7::integer, $8::bigint)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.usageDate,
        input.doctors,
        input.patients,
        input.reports,
        input.storageBytes,
      ],
    );
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to record usage.");
  }
}
