import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * EXPORT-001 + EXPORT-002 — governed export server boundary.
 *
 * Request/approval/denial/cancel for export requests, the export job
 * worker lifecycle (claim / progress / prepare / fail / retry / cancel),
 * and expiring delivery (named grants, download audit, expiry sweep,
 * package purge).
 *
 * Fail-closed policy gates (PENDING POLICY, DOC-010 + qualified counsel):
 * approval, package build, grant issuance, and package purge refuse with
 * EXPORT_POLICY_UNDECIDED / EXPORT_PACKAGE_POLICY_UNDECIDED /
 * EXPORT_PURGE_POLICY_UNDECIDED until the versioned `export-policy-v1`
 * clinical rule is registered post-deploy. This boundary never invents
 * retention periods, TTLs, formats, or legal conclusions — the database
 * raises, and the safe error surfaces here as `DatabaseBoundaryError`.
 *
 * Owner/platform views carry operational metadata only (ids, counts,
 * statuses) — never patient clinical content.
 */

export const EXPORT_POLICY_RULE_KEY = "export-policy-v1";

export const EXPORT_REQUEST_STATUSES = ["requested", "approved", "denied", "cancelled"] as const;

export type ExportRequestStatus = (typeof EXPORT_REQUEST_STATUSES)[number];

export const EXPORT_JOB_STATUSES = [
  "queued",
  "claimed",
  "preparing",
  "ready",
  "failed",
  "cancelled",
] as const;

export type ExportJobStatus = (typeof EXPORT_JOB_STATUSES)[number];

export const EXPORT_GRANT_STATUSES = ["active", "revoked", "expired"] as const;

export type ExportGrantStatus = (typeof EXPORT_GRANT_STATUSES)[number];

export const EXPORT_DECISIONS = ["approve", "deny"] as const;

export type ExportDecision = (typeof EXPORT_DECISIONS)[number];

export const EXPORT_REASON_MAX_LENGTH = 1000;
export const EXPORT_RECIPIENT_NAME_MAX_LENGTH = 200;
export const EXPORT_WORKER_IDENTITY_MAX_LENGTH = 120;

export interface ExportScopeItem {
  readonly domain: string;
  readonly patientId?: string;
}

export interface ExportScopeManifest {
  readonly scopeItems: readonly ExportScopeItem[];
  readonly includeAuditTrail?: boolean;
}

export interface ExportAuthorityInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
}

export interface RequestDataExportInput extends ExportAuthorityInput {
  readonly scopeManifest: ExportScopeManifest;
  readonly reason: string;
  readonly idempotencyKey: string;
}

export interface ExportRequestResult {
  readonly requestId: string;
  readonly isNew: boolean;
  readonly status: ExportRequestStatus;
}

export interface DecideDataExportRequestInput extends ExportAuthorityInput {
  readonly requestId: string;
  readonly decision: ExportDecision;
  readonly decisionReason: string;
}

export interface CancelDataExportRequestInput extends ExportAuthorityInput {
  readonly requestId: string;
  readonly reason: string;
}

export interface ExportWorkerInput {
  readonly workerIdentity: string;
}

export interface ClaimDataExportJobResult {
  readonly jobId: string;
  readonly clinicId: string;
  readonly requestId: string;
  readonly attemptCount: number;
}

export interface ProgressDataExportJobInput extends ExportWorkerInput {
  readonly jobId: string;
  readonly detail?: Record<string, unknown>;
}

export interface PrepareDataExportPackageInput extends ExportWorkerInput {
  readonly jobId: string;
  readonly packageStorageKey: string;
}

export interface FailDataExportJobInput extends ExportWorkerInput {
  readonly jobId: string;
  readonly failureCode: string;
  readonly failureDetail?: string;
}

export interface RetryDataExportJobInput extends ExportWorkerInput {
  readonly jobId: string;
}

export interface CancelDataExportJobInput extends ExportAuthorityInput {
  readonly jobId: string;
  readonly reason: string;
}

export interface IssueExportDeliveryGrantInput extends ExportAuthorityInput {
  readonly jobId: string;
  readonly recipientName: string;
  readonly idempotencyKey: string;
}

export interface ExportDeliveryGrantResult {
  readonly grantId: string;
  readonly isNew: boolean;
  /** Plaintext token, revealed exactly once at creation. Never stored. */
  readonly token: string | null;
  readonly expiresAt: string;
}

export interface RecordExportDownloadInput {
  readonly grantTokenHash: string;
  readonly downloadContext?: string;
}

export interface RevokeExportDeliveryGrantInput extends ExportAuthorityInput {
  readonly grantId: string;
  readonly reason: string;
}

export interface RequestExportPackagePurgeInput extends ExportAuthorityInput {
  readonly jobId: string;
  readonly reason: string;
}

export interface PurgeExportPackageInput extends ExportWorkerInput {
  readonly jobId: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const sha256HexPattern = /^[0-9a-f]{64}$/;

function assertUuid(value: string, name: string): void {
  if (typeof value !== "string" || !uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

function assertAuthority(input: ExportAuthorityInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertReason(value: string, name: string): void {
  if (
    typeof value !== "string" ||
    value.trim().length === 0 ||
    value.length > EXPORT_REASON_MAX_LENGTH
  ) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

function assertWorkerIdentity(value: string): void {
  if (
    typeof value !== "string" ||
    value.trim().length === 0 ||
    value.length > EXPORT_WORKER_IDENTITY_MAX_LENGTH
  ) {
    throw new DatabaseBoundaryError("workerIdentity is invalid.");
  }
}

function assertScopeManifest(manifest: ExportScopeManifest): void {
  const items: unknown = (manifest as { scopeItems?: unknown } | null | undefined)?.scopeItems;
  if (!Array.isArray(items) || items.length === 0) {
    throw new DatabaseBoundaryError("scopeManifest is invalid.");
  }
  for (const raw of items) {
    const item = raw as { domain?: unknown; patientId?: unknown } | null;
    if (!item || typeof item.domain !== "string" || item.domain.length === 0) {
      throw new DatabaseBoundaryError("scopeManifest is invalid.");
    }
    if (item.patientId !== undefined) {
      if (typeof item.patientId !== "string") {
        throw new DatabaseBoundaryError("scopeManifest.patientId is invalid.");
      }
      assertUuid(item.patientId, "scopeManifest.patientId");
    }
  }
}

function toScopeManifestJson(manifest: ExportScopeManifest): string {
  return JSON.stringify({
    scope_items: manifest.scopeItems.map((item) => ({
      domain: item.domain,
      ...(item.patientId ? { patient_id: item.patientId } : {}),
    })),
    include_audit_trail: manifest.includeAuditTrail ?? false,
  });
}

function toExportRequestResult(row: unknown): ExportRequestResult {
  const candidate = row as {
    request_id?: unknown;
    is_new?: unknown;
    status?: unknown;
  };
  if (
    typeof candidate?.request_id !== "string" ||
    !uuidPattern.test(candidate.request_id) ||
    typeof candidate?.is_new !== "boolean" ||
    !(EXPORT_REQUEST_STATUSES as readonly string[]).includes(candidate.status as string)
  ) {
    throw new DatabaseBoundaryError("Malformed export request result.");
  }
  return {
    requestId: candidate.request_id,
    isNew: candidate.is_new,
    status: candidate.status as ExportRequestStatus,
  };
}

function wrapDatabaseError(error: unknown, message: string): never {
  if (error instanceof DatabaseBoundaryError) throw error;
  throw new DatabaseBoundaryError(message);
}

/**
 * EXPORT-001: request an export. Owner/admin only. The scope manifest is
 * validated structurally here and against the clinic (cross-tenant proof)
 * in the database. Idempotent on (clinic, actor, idempotencyKey).
 */
export async function requestDataExport(
  tx: TenantTransaction,
  input: RequestDataExportInput,
): Promise<ExportRequestResult> {
  assertAuthority(input);
  assertScopeManifest(input.scopeManifest);
  assertReason(input.reason, "reason");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.request_data_export($1::uuid, $2::uuid, $3::jsonb, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        toScopeManifestJson(input.scopeManifest),
        input.reason,
        input.idempotencyKey,
      ],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to request the export.");
    return toExportRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to request the export.");
  }
}

/**
 * EXPORT-001: approve or deny an export request. Separation of duties is
 * enforced (approver must differ from the requester).
 *
 * PENDING POLICY (EXPORT-001): approval authority, step-up auth, and
 * permitted scopes are DOC-010 decisions requiring qualified counsel.
 * Refuses with EXPORT_POLICY_UNDECIDED until `export-policy-v1` is
 * registered — never assumes a default.
 */
export async function decideDataExportRequest(
  tx: TenantTransaction,
  input: DecideDataExportRequestInput,
): Promise<ExportRequestResult> {
  assertAuthority(input);
  assertUuid(input.requestId, "requestId");
  if (!(EXPORT_DECISIONS as readonly string[]).includes(input.decision)) {
    throw new DatabaseBoundaryError("decision is invalid.");
  }
  assertReason(input.decisionReason, "decisionReason");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.decide_data_export_request($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.requestId,
        input.decision,
        input.decisionReason,
      ],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to decide the export request.");
    return toExportRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to decide the export request.");
  }
}

/** EXPORT-001: cancel a requestable/approved export request. */
export async function cancelDataExportRequest(
  tx: TenantTransaction,
  input: CancelDataExportRequestInput,
): Promise<ExportRequestResult> {
  assertAuthority(input);
  assertUuid(input.requestId, "requestId");
  assertReason(input.reason, "reason");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.cancel_data_export_request($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.requestId, input.reason],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to cancel the export request.");
    return toExportRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to cancel the export request.");
  }
}

/** EXPORT-001: claim the oldest queued export job. Returns null when none is due. */
export async function claimDataExportJob(
  tx: TenantTransaction,
  input: ExportWorkerInput,
): Promise<ClaimDataExportJobResult | null> {
  assertWorkerIdentity(input.workerIdentity);
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.claim_data_export_job($1::text)",
      [input.workerIdentity],
    );
    const row = rows[0] as
      | { job_id?: unknown; clinic_id?: unknown; request_id?: unknown; attempt_count?: unknown }
      | undefined;
    if (!row) return null;
    if (
      typeof row.job_id !== "string" ||
      !uuidPattern.test(row.job_id) ||
      typeof row.clinic_id !== "string" ||
      !uuidPattern.test(row.clinic_id) ||
      typeof row.request_id !== "string" ||
      !uuidPattern.test(row.request_id) ||
      typeof row.attempt_count !== "number"
    ) {
      throw new DatabaseBoundaryError("Malformed export job claim.");
    }
    return {
      jobId: row.job_id,
      clinicId: row.clinic_id,
      requestId: row.request_id,
      attemptCount: row.attempt_count,
    };
  } catch (error) {
    wrapDatabaseError(error, "Failed to claim the export job.");
  }
}

/** EXPORT-001: worker heartbeat / progress note for a claimed job. */
export async function progressDataExportJob(
  tx: TenantTransaction,
  input: ProgressDataExportJobInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.jobId, "jobId");
  try {
    await tx.query(
      "select graftvision_private.progress_data_export_job($1::text, $2::uuid, $3::jsonb)",
      [input.workerIdentity, input.jobId, JSON.stringify(input.detail ?? {})],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to record export job progress.");
  }
}

/**
 * EXPORT-001: mark a claimed job's package as built.
 *
 * PENDING POLICY (EXPORT-001): export file format, privacy scrubbing, and
 * packaging rules are DOC-010 decisions requiring qualified counsel.
 * Refuses with EXPORT_PACKAGE_POLICY_UNDECIDED until `export-policy-v1`
 * is registered — no package is ever built on an assumed format.
 */
export async function prepareDataExportPackage(
  tx: TenantTransaction,
  input: PrepareDataExportPackageInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.jobId, "jobId");
  if (
    typeof input.packageStorageKey !== "string" ||
    input.packageStorageKey.length === 0 ||
    input.packageStorageKey.length > 512
  ) {
    throw new DatabaseBoundaryError("packageStorageKey is invalid.");
  }
  try {
    await tx.query(
      "select graftvision_private.prepare_data_export_package($1::text, $2::uuid, $3::text)",
      [input.workerIdentity, input.jobId, input.packageStorageKey],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to prepare the export package.");
  }
}

/** EXPORT-001: fail a claimed job (attempt counted, retryable). */
export async function failDataExportJob(
  tx: TenantTransaction,
  input: FailDataExportJobInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.jobId, "jobId");
  if (
    typeof input.failureCode !== "string" ||
    input.failureCode.length === 0 ||
    input.failureCode.length > 64
  ) {
    throw new DatabaseBoundaryError("failureCode is invalid.");
  }
  try {
    await tx.query(
      "select graftvision_private.fail_data_export_job($1::text, $2::uuid, $3::text, $4::text)",
      [input.workerIdentity, input.jobId, input.failureCode, input.failureDetail ?? null],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to fail the export job.");
  }
}

/** EXPORT-001: requeue a failed job (attempt budget enforced in the database). */
export async function retryDataExportJob(
  tx: TenantTransaction,
  input: RetryDataExportJobInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.jobId, "jobId");
  try {
    await tx.query("select graftvision_private.retry_data_export_job($1::text, $2::uuid)", [
      input.workerIdentity,
      input.jobId,
    ]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to retry the export job.");
  }
}

/** EXPORT-001: cancel a non-terminal export job. */
export async function cancelDataExportJob(
  tx: TenantTransaction,
  input: CancelDataExportJobInput,
): Promise<void> {
  assertAuthority(input);
  assertUuid(input.jobId, "jobId");
  assertReason(input.reason, "reason");
  try {
    await tx.query(
      "select graftvision_private.cancel_data_export_job($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.jobId, input.reason],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to cancel the export job.");
  }
}

/**
 * EXPORT-002: issue a named, expiring delivery grant for a ready job.
 * The plaintext token is revealed exactly once (never stored — only its
 * SHA-256 hash). A named notification record is written alongside.
 *
 * PENDING POLICY (EXPORT-002): the delivery window (grant TTL) and
 * notification channels are DOC-010 decisions requiring qualified
 * counsel. Refuses with EXPORT_POLICY_UNDECIDED until `export-policy-v1`
 * carries delivery_grant_ttl_hours — never invents a TTL.
 */
export async function issueExportDeliveryGrant(
  tx: TenantTransaction,
  input: IssueExportDeliveryGrantInput,
): Promise<ExportDeliveryGrantResult> {
  assertAuthority(input);
  assertUuid(input.jobId, "jobId");
  if (
    typeof input.recipientName !== "string" ||
    input.recipientName.trim().length === 0 ||
    input.recipientName.length > EXPORT_RECIPIENT_NAME_MAX_LENGTH
  ) {
    throw new DatabaseBoundaryError("recipientName is invalid.");
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.issue_export_delivery_grant($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.jobId,
        input.recipientName,
        input.idempotencyKey,
      ],
    );
    const row = rows[0] as
      { grant_id?: unknown; is_new?: unknown; token?: unknown; expires_at?: unknown } | undefined;
    if (
      !row ||
      typeof row.grant_id !== "string" ||
      !uuidPattern.test(row.grant_id) ||
      typeof row.is_new !== "boolean" ||
      (row.token !== null && typeof row.token !== "string")
    ) {
      throw new DatabaseBoundaryError("Malformed export delivery grant.");
    }
    return {
      grantId: row.grant_id,
      isNew: row.is_new,
      token: row.token,
      expiresAt:
        row.expires_at instanceof Date ? row.expires_at.toISOString() : String(row.expires_at),
    };
  } catch (error) {
    wrapDatabaseError(error, "Failed to issue the export delivery grant.");
  }
}

/**
 * EXPORT-002: record one download against a grant token hash. The
 * download endpoint verifies the bearer token and passes only its
 * SHA-256 hash here. Expired/revoked grants are rejected.
 */
export async function recordExportDownload(
  tx: TenantTransaction,
  input: RecordExportDownloadInput,
): Promise<{ grantId: string; downloadCount: number }> {
  if (typeof input.grantTokenHash !== "string" || !sha256HexPattern.test(input.grantTokenHash)) {
    throw new DatabaseBoundaryError("grantTokenHash is invalid.");
  }
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.record_export_download($1::text, $2::text)",
      [input.grantTokenHash, input.downloadContext ?? null],
    );
    const row = rows[0] as { grant_id?: unknown; download_count?: unknown } | undefined;
    if (
      !row ||
      typeof row.grant_id !== "string" ||
      !uuidPattern.test(row.grant_id) ||
      typeof row.download_count !== "number"
    ) {
      throw new DatabaseBoundaryError("Malformed export download record.");
    }
    return { grantId: row.grant_id, downloadCount: row.download_count };
  } catch (error) {
    wrapDatabaseError(error, "Failed to record the export download.");
  }
}

/** EXPORT-002: revoke an active delivery grant. */
export async function revokeExportDeliveryGrant(
  tx: TenantTransaction,
  input: RevokeExportDeliveryGrantInput,
): Promise<void> {
  assertAuthority(input);
  assertUuid(input.grantId, "grantId");
  assertReason(input.reason, "reason");
  try {
    await tx.query(
      "select graftvision_private.revoke_export_delivery_grant($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.grantId, input.reason],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to revoke the export delivery grant.");
  }
}

/** EXPORT-002: mechanical expiry sweep for delivery grants. Returns the expired count. */
export async function sweepExpiredExportDeliveryGrants(tx: TenantTransaction): Promise<number> {
  try {
    const { rows } = await tx.query(
      "select graftvision_private.sweep_expired_export_delivery_grants() as expired_count",
    );
    const count = (rows[0] as { expired_count?: unknown } | undefined)?.expired_count;
    if (typeof count !== "number") {
      throw new DatabaseBoundaryError("Malformed expiry sweep result.");
    }
    return count;
  } catch (error) {
    wrapDatabaseError(error, "Failed to sweep expired export delivery grants.");
  }
}

/** EXPORT-002: request purge of a built package (storage removal stays worker-side). */
export async function requestExportPackagePurge(
  tx: TenantTransaction,
  input: RequestExportPackagePurgeInput,
): Promise<void> {
  assertAuthority(input);
  assertUuid(input.jobId, "jobId");
  assertReason(input.reason, "reason");
  try {
    await tx.query(
      "select graftvision_private.request_export_package_purge($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.jobId, input.reason],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to request the export package purge.");
  }
}

/**
 * EXPORT-002: record a package purge after the worker removed the private
 * storage object. Refuses while any grant for the job is still active.
 *
 * PENDING POLICY (EXPORT-002): package file retention after grant expiry
 * is a DOC-010 / SD-O3 decision requiring qualified counsel. Refuses
 * with EXPORT_PURGE_POLICY_UNDECIDED until `export-policy-v1` carries
 * package_retention_after_expiry_hours.
 */
export async function purgeExportPackage(
  tx: TenantTransaction,
  input: PurgeExportPackageInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.jobId, "jobId");
  try {
    await tx.query("select graftvision_private.purge_export_package($1::text, $2::uuid)", [
      input.workerIdentity,
      input.jobId,
    ]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to purge the export package.");
  }
}
