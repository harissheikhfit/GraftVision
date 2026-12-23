import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * DELETE-002 + DELETE-003 — governed deletion server boundary.
 *
 * Multi-stage deletion: request -> hold -> approval -> schedule ->
 * execution (claim / rehearse / item execution / fail / retry / complete),
 * with separation of duties, idempotency keys, archived-first scope
 * validation (DELETE-001 hook), and backup/tombstone reconciliation.
 *
 * Fail-closed policy gates (PENDING POLICY, DOC-010 + qualified counsel):
 * approval, scheduling, and per-item execution refuse with
 * DELETION_POLICY_UNDECIDED until the versioned `deletion-policy-v1`
 * clinical rule is registered post-deploy. This boundary never invents
 * retention periods, lead times, approval quorums, or legal conclusions —
 * the database raises, and the safe error surfaces here as
 * `DatabaseBoundaryError`.
 *
 * DELETE-SEC-001 / SD-008: no permanent deletion occurs from one ordinary
 * action — archive, holds, separation, manifests, and reconciliation are
 * structural. Owner/platform views carry operational metadata only —
 * never patient clinical content.
 */

export const DELETION_POLICY_RULE_KEY = "deletion-policy-v1";

export const DELETION_REQUEST_STATUSES = [
  "requested",
  "on_hold",
  "approved",
  "denied",
  "cancelled",
  "scheduled",
  "executing",
  "completed",
] as const;

export type DeletionRequestStatus = (typeof DELETION_REQUEST_STATUSES)[number];

export const DELETION_EXECUTION_STATUSES = [
  "queued",
  "claimed",
  "rehearsed",
  "executing",
  "completed",
  "failed",
  "cancelled",
] as const;

export type DeletionExecutionStatus = (typeof DELETION_EXECUTION_STATUSES)[number];

/** Resources eligible for deletion scopes: only DELETE-001 archived states. */
export const DELETION_ELIGIBLE_DOMAINS = ["patient", "scalp_region"] as const;

export type DeletionEligibleDomain = (typeof DELETION_ELIGIBLE_DOMAINS)[number];

export const DELETION_CLEANUP_CATEGORIES = [
  "derived",
  "storage",
  "share",
  "session",
  "tombstone",
] as const;

export type DeletionCleanupCategory = (typeof DELETION_CLEANUP_CATEGORIES)[number];

export const DELETION_DECISIONS = ["approve", "deny"] as const;

export type DeletionDecision = (typeof DELETION_DECISIONS)[number];

export const DELETION_REASON_MAX_LENGTH = 1000;
export const DELETION_WORKER_IDENTITY_MAX_LENGTH = 120;

export interface DeletionScopeItem {
  readonly domain: string;
  readonly resourceId: string;
}

export interface DeletionScopeManifest {
  readonly scopeItems: readonly DeletionScopeItem[];
}

export interface DeletionAuthorityInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
}

export interface RequestDeletionInput extends DeletionAuthorityInput {
  readonly scopeManifest: DeletionScopeManifest;
  readonly reason: string;
  readonly idempotencyKey: string;
}

export interface DeletionRequestResult {
  readonly requestId: string;
  readonly isNew: boolean;
  readonly status: DeletionRequestStatus;
}

export interface PlaceDeletionHoldInput extends DeletionAuthorityInput {
  readonly requestId: string;
  readonly holdReason: string;
}

export interface ReleaseDeletionHoldInput extends DeletionAuthorityInput {
  readonly requestId: string;
}

export interface DecideDeletionRequestInput extends DeletionAuthorityInput {
  readonly requestId: string;
  readonly decision: DeletionDecision;
  readonly decisionReason: string;
}

export interface ScheduleDeletionRequestInput extends DeletionAuthorityInput {
  readonly requestId: string;
  /** ISO timestamp. The policy-derived minimum lead time is enforced in the database. */
  readonly scheduledFor: string;
}

export interface CancelDeletionRequestInput extends DeletionAuthorityInput {
  readonly requestId: string;
  readonly reason: string;
}

export interface DeletionWorkerInput {
  readonly workerIdentity: string;
}

export interface ClaimDeletionExecutionResult {
  readonly executionId: string;
  readonly clinicId: string;
  readonly requestId: string;
  readonly itemCount: number;
}

export interface RehearseDeletionExecutionInput extends DeletionAuthorityInput {
  readonly executionId: string;
}

export interface DeletionRehearsalVerdict {
  readonly scopeIndex: number;
  readonly domain: string;
  readonly resourceId: string;
  readonly verdict: string;
  readonly notes: string;
}

export interface ExecuteDeletionItemInput extends DeletionWorkerInput {
  readonly executionId: string;
  readonly scopeIndex: number;
  readonly cleanupCategory: DeletionCleanupCategory;
  /** Worker attestation: { cleanup_channel, cleanup_reference }. */
  readonly cleanupAttestation: Record<string, unknown>;
}

export interface FailDeletionExecutionInput extends DeletionWorkerInput {
  readonly executionId: string;
  readonly failureCode: string;
  readonly failureDetail?: string;
}

export interface RetryDeletionExecutionInput extends DeletionWorkerInput {
  readonly executionId: string;
}

export interface CompleteDeletionExecutionInput extends DeletionWorkerInput {
  readonly executionId: string;
}

export interface RecordDeletionReconciliationInput extends DeletionAuthorityInput {
  readonly executionId: string;
  readonly subjectReference: Record<string, unknown>;
  readonly finding:
    "tombstoned" | "backup_residual" | "share_revoked" | "derived_cleaned" | "orphan_found";
  readonly outcome: "resolved" | "pending_decision";
  readonly detail?: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (typeof value !== "string" || !uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

function assertAuthority(input: DeletionAuthorityInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertReason(value: string, name: string): void {
  if (
    typeof value !== "string" ||
    value.trim().length === 0 ||
    value.length > DELETION_REASON_MAX_LENGTH
  ) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

function assertWorkerIdentity(value: string): void {
  if (
    typeof value !== "string" ||
    value.trim().length === 0 ||
    value.length > DELETION_WORKER_IDENTITY_MAX_LENGTH
  ) {
    throw new DatabaseBoundaryError("workerIdentity is invalid.");
  }
}

function assertScopeManifest(manifest: DeletionScopeManifest): void {
  const items: unknown = (manifest as { scopeItems?: unknown } | null | undefined)?.scopeItems;
  if (!Array.isArray(items) || items.length === 0) {
    throw new DatabaseBoundaryError("scopeManifest is invalid.");
  }
  for (const raw of items) {
    const item = raw as { domain?: unknown; resourceId?: unknown } | null;
    if (!item || typeof item.domain !== "string" || item.domain.length === 0) {
      throw new DatabaseBoundaryError("scopeManifest is invalid.");
    }
    if (typeof item.resourceId !== "string") {
      throw new DatabaseBoundaryError("scopeManifest.resourceId is invalid.");
    }
    assertUuid(item.resourceId, "scopeManifest.resourceId");
  }
}

function toScopeManifestJson(manifest: DeletionScopeManifest): string {
  return JSON.stringify({
    scope_items: manifest.scopeItems.map((item) => ({
      domain: item.domain,
      resource_id: item.resourceId,
    })),
  });
}

function toDeletionRequestResult(row: unknown): DeletionRequestResult {
  const candidate = row as {
    request_id?: unknown;
    is_new?: unknown;
    status?: unknown;
  };
  if (
    typeof candidate?.request_id !== "string" ||
    !uuidPattern.test(candidate.request_id) ||
    typeof candidate?.is_new !== "boolean" ||
    !(DELETION_REQUEST_STATUSES as readonly string[]).includes(candidate.status as string)
  ) {
    throw new DatabaseBoundaryError("Malformed deletion request result.");
  }
  return {
    requestId: candidate.request_id,
    isNew: candidate.is_new,
    status: candidate.status as DeletionRequestStatus,
  };
}

function wrapDatabaseError(error: unknown, message: string): never {
  if (error instanceof DatabaseBoundaryError) throw error;
  throw new DatabaseBoundaryError(message);
}

/**
 * DELETE-002: request a deletion. Owner/admin only. Only archived
 * resources (DELETE-001 lifecycle states) are eligible; foreign and
 * ineligible scopes are rejected in the database. Idempotent on
 * (clinic, actor, idempotencyKey).
 */
export async function requestDeletion(
  tx: TenantTransaction,
  input: RequestDeletionInput,
): Promise<DeletionRequestResult> {
  assertAuthority(input);
  assertScopeManifest(input.scopeManifest);
  assertReason(input.reason, "reason");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.request_deletion($1::uuid, $2::uuid, $3::jsonb, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        toScopeManifestJson(input.scopeManifest),
        input.reason,
        input.idempotencyKey,
      ],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to request the deletion.");
    return toDeletionRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to request the deletion.");
  }
}

/**
 * DELETE-002: place a hold — the safety brake. Owner, admin, or doctor
 * may place one on a requested/approved/scheduled request.
 */
export async function placeDeletionHold(
  tx: TenantTransaction,
  input: PlaceDeletionHoldInput,
): Promise<DeletionRequestResult> {
  assertAuthority(input);
  assertUuid(input.requestId, "requestId");
  assertReason(input.holdReason, "holdReason");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.place_deletion_hold($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.requestId, input.holdReason],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to place the deletion hold.");
    return toDeletionRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to place the deletion hold.");
  }
}

/** DELETE-002: release a hold (owner/admin only), restoring the previous status. */
export async function releaseDeletionHold(
  tx: TenantTransaction,
  input: ReleaseDeletionHoldInput,
): Promise<DeletionRequestResult> {
  assertAuthority(input);
  assertUuid(input.requestId, "requestId");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.release_deletion_hold($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.requestId],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to release the deletion hold.");
    return toDeletionRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to release the deletion hold.");
  }
}

/**
 * DELETE-002: approve or deny a deletion request. Separation of duties is
 * enforced (approver must differ from the requester).
 *
 * PENDING POLICY (DELETE-002): retention periods per data class, approval
 * authority/quorum, and notice requirements are DOC-010 decisions
 * requiring qualified counsel. Refuses with DELETION_POLICY_UNDECIDED
 * until `deletion-policy-v1` is registered — never assumes a default.
 */
export async function decideDeletionRequest(
  tx: TenantTransaction,
  input: DecideDeletionRequestInput,
): Promise<DeletionRequestResult> {
  assertAuthority(input);
  assertUuid(input.requestId, "requestId");
  if (!(DELETION_DECISIONS as readonly string[]).includes(input.decision)) {
    throw new DatabaseBoundaryError("decision is invalid.");
  }
  assertReason(input.decisionReason, "decisionReason");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.decide_deletion_request($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.requestId,
        input.decision,
        input.decisionReason,
      ],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to decide the deletion request.");
    return toDeletionRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to decide the deletion request.");
  }
}

/**
 * DELETE-002: schedule an approved request for execution.
 *
 * PENDING POLICY (DELETE-002): the minimum scheduling lead time is a
 * DOC-010 decision requiring qualified counsel. Refuses with
 * DELETION_POLICY_UNDECIDED until `deletion-policy-v1` carries
 * minimum_scheduled_lead_hours — never invents a notice window.
 */
export async function scheduleDeletionRequest(
  tx: TenantTransaction,
  input: ScheduleDeletionRequestInput,
): Promise<{ requestId: string; status: DeletionRequestStatus; scheduledFor: string }> {
  assertAuthority(input);
  assertUuid(input.requestId, "requestId");
  if (typeof input.scheduledFor !== "string" || Number.isNaN(Date.parse(input.scheduledFor))) {
    throw new DatabaseBoundaryError("scheduledFor is invalid.");
  }
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.schedule_deletion_request($1::uuid, $2::uuid, $3::uuid, $4::timestamptz)",
      [input.applicationSessionId, input.providerIdentityId, input.requestId, input.scheduledFor],
    );
    const row = rows[0] as
      { request_id?: unknown; status?: unknown; scheduled_for?: unknown } | undefined;
    if (
      !row ||
      typeof row.request_id !== "string" ||
      !uuidPattern.test(row.request_id) ||
      !(DELETION_REQUEST_STATUSES as readonly string[]).includes(row.status as string)
    ) {
      throw new DatabaseBoundaryError("Malformed deletion schedule result.");
    }
    return {
      requestId: row.request_id,
      status: row.status as DeletionRequestStatus,
      scheduledFor:
        row.scheduled_for instanceof Date
          ? row.scheduled_for.toISOString()
          : String(row.scheduled_for),
    };
  } catch (error) {
    wrapDatabaseError(error, "Failed to schedule the deletion request.");
  }
}

/** DELETE-002: cancel a request at any pre-execution stage. */
export async function cancelDeletionRequest(
  tx: TenantTransaction,
  input: CancelDeletionRequestInput,
): Promise<DeletionRequestResult> {
  assertAuthority(input);
  assertUuid(input.requestId, "requestId");
  assertReason(input.reason, "reason");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.cancel_deletion_request($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.requestId, input.reason],
    );
    if (!rows[0]) throw new DatabaseBoundaryError("Failed to cancel the deletion request.");
    return toDeletionRequestResult(rows[0]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to cancel the deletion request.");
  }
}

/**
 * DELETE-003: claim the oldest due execution and expand its scope into
 * the per-dimension item ledger. Returns null when nothing is due.
 */
export async function claimDeletionExecution(
  tx: TenantTransaction,
  input: DeletionWorkerInput,
): Promise<ClaimDeletionExecutionResult | null> {
  assertWorkerIdentity(input.workerIdentity);
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.claim_deletion_execution($1::text)",
      [input.workerIdentity],
    );
    const row = rows[0] as
      | { execution_id?: unknown; clinic_id?: unknown; request_id?: unknown; item_count?: unknown }
      | undefined;
    if (!row) return null;
    if (
      typeof row.execution_id !== "string" ||
      !uuidPattern.test(row.execution_id) ||
      typeof row.clinic_id !== "string" ||
      !uuidPattern.test(row.clinic_id) ||
      typeof row.request_id !== "string" ||
      !uuidPattern.test(row.request_id) ||
      typeof row.item_count !== "number"
    ) {
      throw new DatabaseBoundaryError("Malformed deletion execution claim.");
    }
    return {
      executionId: row.execution_id,
      clinicId: row.clinic_id,
      requestId: row.request_id,
      itemCount: row.item_count,
    };
  } catch (error) {
    wrapDatabaseError(error, "Failed to claim the deletion execution.");
  }
}

/**
 * DELETE-003: read-only rehearsal proving every scope unit is
 * same-clinic, exists, and is still archived. Raises on any non-ok
 * verdict (DELETION_REHEARSAL_FAILED) — nothing destructive can proceed
 * past a failed rehearsal.
 */
export async function rehearseDeletionExecution(
  tx: TenantTransaction,
  input: RehearseDeletionExecutionInput,
): Promise<readonly DeletionRehearsalVerdict[]> {
  assertAuthority(input);
  assertUuid(input.executionId, "executionId");
  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.rehearse_deletion_execution($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.executionId],
    );
    return rows.map((row) => {
      const candidate = row as {
        scope_index?: unknown;
        domain?: unknown;
        resource_id?: unknown;
        verdict?: unknown;
        notes?: unknown;
      };
      if (
        typeof candidate.scope_index !== "number" ||
        typeof candidate.domain !== "string" ||
        typeof candidate.resource_id !== "string" ||
        typeof candidate.verdict !== "string" ||
        typeof candidate.notes !== "string"
      ) {
        throw new DatabaseBoundaryError("Malformed deletion rehearsal verdict.");
      }
      return {
        scopeIndex: candidate.scope_index,
        domain: candidate.domain,
        resourceId: candidate.resource_id,
        verdict: candidate.verdict,
        notes: candidate.notes,
      };
    });
  } catch (error) {
    wrapDatabaseError(error, "Failed to rehearse the deletion execution.");
  }
}

/**
 * DELETE-003: record one cleanup-dimension item as executed with the
 * worker's attestation reference.
 *
 * PENDING POLICY (DELETE-003): per-category physical cleanup mechanics
 * and approved residual backup handling are DOC-010 / SD-007 decisions
 * requiring qualified counsel. Refuses with DELETION_POLICY_UNDECIDED
 * until `deletion-policy-v1` is registered — never deletes on an assumed
 * policy.
 */
export async function executeDeletionItem(
  tx: TenantTransaction,
  input: ExecuteDeletionItemInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.executionId, "executionId");
  if (!Number.isInteger(input.scopeIndex) || input.scopeIndex < 0) {
    throw new DatabaseBoundaryError("scopeIndex is invalid.");
  }
  if (!(DELETION_CLEANUP_CATEGORIES as readonly string[]).includes(input.cleanupCategory)) {
    throw new DatabaseBoundaryError("cleanupCategory is invalid.");
  }
  if (!input.cleanupAttestation || typeof input.cleanupAttestation !== "object") {
    throw new DatabaseBoundaryError("cleanupAttestation is invalid.");
  }
  try {
    await tx.query(
      "select graftvision_private.execute_deletion_item($1::text, $2::uuid, $3::integer, $4::text, $5::jsonb)",
      [
        input.workerIdentity,
        input.executionId,
        input.scopeIndex,
        input.cleanupCategory,
        JSON.stringify(input.cleanupAttestation),
      ],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to execute the deletion item.");
  }
}

/** DELETE-003: fail an execution (attempt counted, retryable). */
export async function failDeletionExecution(
  tx: TenantTransaction,
  input: FailDeletionExecutionInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.executionId, "executionId");
  if (
    typeof input.failureCode !== "string" ||
    input.failureCode.length === 0 ||
    input.failureCode.length > 64
  ) {
    throw new DatabaseBoundaryError("failureCode is invalid.");
  }
  try {
    await tx.query(
      "select graftvision_private.fail_deletion_execution($1::text, $2::uuid, $3::text, $4::text)",
      [input.workerIdentity, input.executionId, input.failureCode, input.failureDetail ?? null],
    );
  } catch (error) {
    wrapDatabaseError(error, "Failed to fail the deletion execution.");
  }
}

/** DELETE-003: requeue a failed execution (attempt budget enforced in the database). */
export async function retryDeletionExecution(
  tx: TenantTransaction,
  input: RetryDeletionExecutionInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.executionId, "executionId");
  try {
    await tx.query("select graftvision_private.retry_deletion_execution($1::text, $2::uuid)", [
      input.workerIdentity,
      input.executionId,
    ]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to retry the deletion execution.");
  }
}

/**
 * DELETE-003: terminal completion. Refuses while any item is incomplete
 * or any backup_residual reconciliation is pending_decision (counsel
 * gate, SD-007 / SD-O3).
 */
export async function completeDeletionExecution(
  tx: TenantTransaction,
  input: CompleteDeletionExecutionInput,
): Promise<void> {
  assertWorkerIdentity(input.workerIdentity);
  assertUuid(input.executionId, "executionId");
  try {
    await tx.query("select graftvision_private.complete_deletion_execution($1::text, $2::uuid)", [
      input.workerIdentity,
      input.executionId,
    ]);
  } catch (error) {
    wrapDatabaseError(error, "Failed to complete the deletion execution.");
  }
}

/**
 * DELETE-003: record a backup/tombstone reconciliation finding.
 * 'pending_decision' outcomes are the counsel-gated residual-handling
 * queue (SD-007 / SD-O3).
 */
export async function recordDeletionReconciliation(
  tx: TenantTransaction,
  input: RecordDeletionReconciliationInput,
): Promise<{ reconciliationId: string }> {
  assertAuthority(input);
  assertUuid(input.executionId, "executionId");
  if (!input.subjectReference || typeof input.subjectReference !== "object") {
    throw new DatabaseBoundaryError("subjectReference is invalid.");
  }
  const findings = [
    "tombstoned",
    "backup_residual",
    "share_revoked",
    "derived_cleaned",
    "orphan_found",
  ] as const;
  if (!(findings as readonly string[]).includes(input.finding)) {
    throw new DatabaseBoundaryError("finding is invalid.");
  }
  if (input.outcome !== "resolved" && input.outcome !== "pending_decision") {
    throw new DatabaseBoundaryError("outcome is invalid.");
  }
  if (input.detail !== undefined && input.detail.length > 2000) {
    throw new DatabaseBoundaryError("detail is invalid.");
  }
  try {
    const { rows } = await tx.query(
      "select graftvision_private.record_deletion_reconciliation($1::uuid, $2::uuid, $3::uuid, $4::jsonb, $5::text, $6::text, $7::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.executionId,
        JSON.stringify(input.subjectReference),
        input.finding,
        input.outcome,
        input.detail ?? null,
      ],
    );
    const row = rows[0] as { reconciliation_id?: unknown } | undefined;
    if (
      !row ||
      typeof row.reconciliation_id !== "string" ||
      !uuidPattern.test(row.reconciliation_id)
    ) {
      throw new DatabaseBoundaryError("Malformed deletion reconciliation record.");
    }
    return { reconciliationId: row.reconciliation_id };
  } catch (error) {
    wrapDatabaseError(error, "Failed to record the deletion reconciliation.");
  }
}
