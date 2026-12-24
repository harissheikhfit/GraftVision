import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * OBSERVE-004 — backup monitoring and restore-drill server boundary.
 *
 * Server-only wrappers around the controlled backup functions in
 * `20260929240401_platform_backup.sql`. Backup outcomes are reported by the
 * platform backup worker (or the platform owner); synthetic restore drills
 * and restore requests are platform-owner-only.
 *
 * Coverage semantics live in the migration header: coverage_pct is the
 * percent of the clinic's two protected datasets (database snapshot +
 * storage buckets) with a successful backup inside the retention window
 * from the effective `observe.backup_v1` rule. The rule is deliberately
 * unseeded; the functions fail closed with OBSERVE_RULE_UNAVAILABLE until
 * the platform owner registers it.
 *
 * Key spelling: the task text names `observe-backup-v1`, but the
 * clinical_rule registry only accepts ^[a-z0-9_.]{3,80}$ (no hyphens), so
 * the hyphenated form is unregistrable. `observe.backup_v1` is the closest
 * registrable transliteration.
 */

export const OBSERVE_BACKUP_RULE_KEY = "observe.backup_v1";

export const BACKUP_TYPES = ["database", "storage"] as const;
export type BackupType = (typeof BACKUP_TYPES)[number];

export const BACKUP_STATUSES = ["success", "failed"] as const;
export type BackupStatus = (typeof BACKUP_STATUSES)[number];

export const BACKUP_ERROR_CODES = [
  "BACKUP_STORAGE_UNREACHABLE",
  "BACKUP_CHECKSUM_MISMATCH",
  "BACKUP_TIMEOUT",
] as const;
export type BackupErrorCode = (typeof BACKUP_ERROR_CODES)[number];

export interface BackupAuthorityInput {
  /** Null when the backup worker reports via its session flag. */
  readonly applicationSessionId: string | null;
  readonly providerIdentityId: string | null;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const backupTypeSet: ReadonlySet<string> = new Set(BACKUP_TYPES);
const backupStatusSet: ReadonlySet<string> = new Set(BACKUP_STATUSES);
const backupErrorCodeSet: ReadonlySet<string> = new Set(BACKUP_ERROR_CODES);

function assertUuid(value: string, name: string): void {
  if (typeof value !== "string" || !uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertNullableUuid(value: string | null | undefined, name: string): void {
  if (value === null || value === undefined) {
    return;
  }
  assertUuid(value, name);
}

function validateBackupAuthority(input: BackupAuthorityInput): void {
  // The backup worker authenticates via the `graftvision.backup_worker`
  // session flag and passes null session ids; the owner passes a live
  // platform session. The database gate decides.
  assertNullableUuid(input.applicationSessionId, "applicationSessionId");
  assertNullableUuid(input.providerIdentityId, "providerIdentityId");
}

export interface RecordBackupResultInput extends BackupAuthorityInput {
  readonly clinicId: string;
  readonly backupType: BackupType;
  readonly status: BackupStatus;
  readonly bytes?: number | null;
  readonly checksum?: string | null;
  readonly durationMs: number;
  readonly errorCode?: BackupErrorCode | null;
}

export interface RecordBackupResultOutput {
  readonly backupEventId: string;
  readonly coveragePct: number;
  readonly consecutiveFailures: number;
}

export async function recordBackupResult(
  tx: TenantTransaction,
  input: RecordBackupResultInput,
): Promise<RecordBackupResultOutput> {
  validateBackupAuthority(input);
  assertUuid(input.clinicId, "clinicId");
  if (!backupTypeSet.has(input.backupType)) {
    throw new DatabaseBoundaryError("backupType must be 'database' or 'storage'.");
  }
  if (!backupStatusSet.has(input.status)) {
    throw new DatabaseBoundaryError("status must be 'success' or 'failed'.");
  }
  if (
    typeof input.durationMs !== "number" ||
    !Number.isInteger(input.durationMs) ||
    input.durationMs < 0
  ) {
    throw new DatabaseBoundaryError("durationMs must be a non-negative integer.");
  }
  if (
    input.bytes !== undefined &&
    input.bytes !== null &&
    (!Number.isInteger(input.bytes) || input.bytes < 0)
  ) {
    throw new DatabaseBoundaryError("bytes must be a non-negative integer when provided.");
  }
  if (input.errorCode !== undefined && input.errorCode !== null) {
    if (!backupErrorCodeSet.has(input.errorCode)) {
      throw new DatabaseBoundaryError(
        "errorCode must be one of BACKUP_STORAGE_UNREACHABLE, BACKUP_CHECKSUM_MISMATCH, BACKUP_TIMEOUT.",
      );
    }
    if (input.status === "success") {
      throw new DatabaseBoundaryError("errorCode must be absent on a successful backup.");
    }
  }

  try {
    const { rows } = await tx.query<{
      backup_event_id: string;
      coverage_pct: string;
      consecutive_failures: number;
    }>(
      "select * from graftvision_private.record_backup_result($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::bigint, $7::text, $8::integer, $9::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.backupType,
        input.status,
        input.bytes ?? null,
        input.checksum ?? null,
        input.durationMs,
        input.errorCode ?? null,
      ],
    );
    const row = rows[0];
    const coveragePct = row ? Number(row.coverage_pct) : Number.NaN;
    if (
      !row ||
      !uuidPattern.test(row.backup_event_id) ||
      !Number.isFinite(coveragePct) ||
      coveragePct < 0 ||
      coveragePct > 100 ||
      !Number.isInteger(row.consecutive_failures) ||
      row.consecutive_failures < 0
    ) {
      throw new DatabaseBoundaryError("Failed to record the backup result.");
    }
    return {
      backupEventId: row.backup_event_id,
      coveragePct,
      consecutiveFailures: row.consecutive_failures,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to record the backup result.");
  }
}

export interface RecordRestoreDrillInput extends BackupAuthorityInput {
  readonly clinicId: string;
  readonly status: BackupStatus;
  readonly tenantIntegrityOk: boolean;
  readonly notes?: string | null;
}

export interface RecordRestoreDrillOutput {
  readonly drillId: string;
}

/**
 * Records a synthetic restore drill with its tenant-integrity attestation.
 * Platform-owner-only; the database enforces it.
 */
export async function recordRestoreDrill(
  tx: TenantTransaction,
  input: RecordRestoreDrillInput,
): Promise<RecordRestoreDrillOutput> {
  validateBackupAuthority(input);
  assertUuid(input.clinicId, "clinicId");
  if (!backupStatusSet.has(input.status)) {
    throw new DatabaseBoundaryError("status must be 'success' or 'failed'.");
  }
  if (typeof input.tenantIntegrityOk !== "boolean") {
    throw new DatabaseBoundaryError("tenantIntegrityOk must be a boolean.");
  }
  if (input.notes !== undefined && input.notes !== null && typeof input.notes !== "string") {
    throw new DatabaseBoundaryError("notes must be a string when provided.");
  }

  try {
    const { rows } = await tx.query<{ record_restore_drill: string }>(
      "select graftvision_private.record_restore_drill($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::boolean, $7::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        "synthetic",
        input.status,
        input.tenantIntegrityOk,
        input.notes ?? null,
      ],
    );
    const drillId = rows[0]?.record_restore_drill;
    if (typeof drillId !== "string" || !uuidPattern.test(drillId)) {
      throw new DatabaseBoundaryError("Failed to record the restore drill.");
    }
    return { drillId };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to record the restore drill.");
  }
}
