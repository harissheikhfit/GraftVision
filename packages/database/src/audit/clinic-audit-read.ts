import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

export const CLINIC_AUDIT_READ_PERMISSION = "AUDIT-PERM-002" as const;
export const CLINIC_AUDIT_READ_DEFAULT_LIMIT = 25 as const;
export const CLINIC_AUDIT_READ_MAX_LIMIT = 50 as const;

export interface ClinicAuditReadContext {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
}

export interface ClinicAuditReadFilters {
  /** Restrict to events whose resource is this patient (resource_type = 'patient'). */
  readonly patientId?: string;
  /** Restrict to one audited action, e.g. 'patient.archive'. */
  readonly action?: string;
  /** ISO-8601 inclusive lower bound on occurred_at. */
  readonly from?: string;
  /** ISO-8601 inclusive upper bound on occurred_at. */
  readonly to?: string;
  /** Cursor for keyset pagination: occurred_at of the last row of the previous page. */
  readonly beforeOccurredAt?: string;
  /** Cursor tie-breaker: id of the last row of the previous page. */
  readonly beforeId?: string;
  /** Page size, 1..50. Defaults to 25. */
  readonly limit?: number;
}

export interface ClinicAuditRow {
  readonly id: string;
  readonly occurredAt: string;
  /** Masked actor label, e.g. "Clinic user 1a2b3c4d" — never a raw identifier. */
  readonly actorReference: string;
  readonly actorRoleSnapshot: string | null;
  readonly action: string;
  readonly resourceType: string;
  readonly resourceId: string | null;
  readonly outcome: string;
  readonly reasonCode: string | null;
  readonly metadata: Record<string, unknown>;
}

export interface OwnClinicAuditRow {
  readonly id: string;
  readonly occurredAt: string;
  readonly action: string;
  readonly resourceType: string;
  readonly resourceId: string | null;
  readonly outcome: string;
  readonly reasonCode: string | null;
  readonly metadata: Record<string, unknown>;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertOptionalUuid(value: string | undefined, name: string): void {
  if (value !== undefined) assertUuid(value, name);
}

function assertTimestamp(value: string | undefined, name: string): void {
  if (value === undefined) return;
  if (Number.isNaN(Date.parse(value))) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function validatedFilters(
  filters: ClinicAuditReadFilters,
): Required<Pick<ClinicAuditReadFilters, "limit">> & ClinicAuditReadFilters {
  const limit = filters.limit ?? CLINIC_AUDIT_READ_DEFAULT_LIMIT;
  if (!Number.isSafeInteger(limit) || limit < 1 || limit > CLINIC_AUDIT_READ_MAX_LIMIT) {
    throw new DatabaseBoundaryError("limit is invalid.");
  }
  assertOptionalUuid(filters.patientId, "patientId");
  assertOptionalUuid(filters.beforeId, "beforeId");
  assertTimestamp(filters.from, "from");
  assertTimestamp(filters.to, "to");
  assertTimestamp(filters.beforeOccurredAt, "beforeOccurredAt");
  if (filters.from !== undefined && filters.to !== undefined && filters.from > filters.to) {
    throw new DatabaseBoundaryError("from must not be after to.");
  }
  if (
    filters.action !== undefined &&
    !/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$/u.test(filters.action)
  ) {
    throw new DatabaseBoundaryError("action is invalid.");
  }
  return { ...filters, limit };
}

function validatedContext(context: ClinicAuditReadContext): void {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
}

interface ClinicAuditRowShape {
  readonly id: string;
  readonly occurred_at: Date;
  readonly actor_reference: string;
  readonly actor_role_snapshot: string | null;
  readonly action: string;
  readonly resource_type: string;
  readonly resource_id: string | null;
  readonly outcome: string;
  readonly reason_code: string | null;
  readonly metadata: Record<string, unknown>;
}

interface OwnClinicAuditRowShape {
  readonly id: string;
  readonly occurred_at: Date;
  readonly action: string;
  readonly resource_type: string;
  readonly resource_id: string | null;
  readonly outcome: string;
  readonly reason_code: string | null;
  readonly metadata: Record<string, unknown>;
}

/**
 * Clinic leadership audit view (AUDIT-002): full clinic-scope events for
 * holders of AUDIT-PERM-002 (Clinic Owner / Clinic Administrator).
 * Tenant, patient, action, and date filters plus cursor pagination; actor
 * identity is masked; every read is itself audited as `audit.read`.
 */
export async function readClinicAudit(
  transaction: TenantTransaction,
  context: ClinicAuditReadContext,
  filters: ClinicAuditReadFilters = {},
): Promise<readonly ClinicAuditRow[]> {
  validatedContext(context);
  const valid = validatedFilters(filters);
  const result = await transaction.query<ClinicAuditRowShape>(
    `select * from graftvision_private.read_filtered_clinic_audit(
      $1::uuid, $2::uuid, $3::uuid, $4::text, $5::timestamptz, $6::timestamptz,
      $7::timestamptz, $8::uuid, $9::integer
    )`,
    [
      context.applicationSessionId,
      context.providerIdentityId,
      valid.patientId ?? null,
      valid.action ?? null,
      valid.from ?? null,
      valid.to ?? null,
      valid.beforeOccurredAt ?? null,
      valid.beforeId ?? null,
      valid.limit,
    ],
  );
  return result.rows.map((row) => ({
    action: row.action,
    actorReference: row.actor_reference,
    actorRoleSnapshot: row.actor_role_snapshot,
    id: row.id,
    metadata: row.metadata,
    occurredAt: row.occurred_at.toISOString(),
    outcome: row.outcome,
    reasonCode: row.reason_code,
    resourceId: row.resource_id,
    resourceType: row.resource_type,
  }));
}

/**
 * Own-event audit view (AUDIT-002): staff roles see only events they
 * authored. Doctors and read-only reviewers need explicit approval
 * (AUDIT_READ_APPROVAL_REQUIRED); patients and presentation users are denied.
 */
export async function readOwnClinicAudit(
  transaction: TenantTransaction,
  context: ClinicAuditReadContext,
  filters: ClinicAuditReadFilters = {},
): Promise<readonly OwnClinicAuditRow[]> {
  validatedContext(context);
  const valid = validatedFilters(filters);
  const result = await transaction.query<OwnClinicAuditRowShape>(
    `select * from graftvision_private.read_own_clinic_audit(
      $1::uuid, $2::uuid, $3::text, $4::timestamptz, $5::timestamptz,
      $6::timestamptz, $7::uuid, $8::integer
    )`,
    [
      context.applicationSessionId,
      context.providerIdentityId,
      valid.action ?? null,
      valid.from ?? null,
      valid.to ?? null,
      valid.beforeOccurredAt ?? null,
      valid.beforeId ?? null,
      valid.limit,
    ],
  );
  return result.rows.map((row) => ({
    action: row.action,
    id: row.id,
    metadata: row.metadata,
    occurredAt: row.occurred_at.toISOString(),
    outcome: row.outcome,
    reasonCode: row.reason_code,
    resourceId: row.resource_id,
    resourceType: row.resource_type,
  }));
}
