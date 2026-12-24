import "server-only";

import { randomInt } from "node:crypto";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * MEDIA-004 — Resumable failure recovery for clinical media uploads.
 *
 * - `retryWithBoundedBackoff`: bounded retries with exponential backoff and
 *   jitter for transient upload failures. Pure and injectable for tests.
 * - `withMediaUploadAttempt`: traces a pipeline stage into the append-only
 *   attempt ledger without ever failing the upload for telemetry.
 * - `reconcileMediaUpload` / `deleteDraftMediaAsset`: server-authoritative
 *   recovery primitives. Draft deletion can never remove a validated,
 *   quarantined or rejected asset ("no permanent clinical deletion").
 */

export interface RetryPolicy {
  /** Total attempts including the first; must be >= 1. */
  readonly maxAttempts: number;
  readonly baseDelayMs: number;
  readonly maxDelayMs: number;
  /** Proportion of jitter applied to each delay, 0..1. Defaults to 0.2. */
  readonly jitterRatio?: number;
}

export interface RetryHooks {
  readonly sleep?: (ms: number) => Promise<void>;
  readonly random?: () => number;
  readonly onAttempt?: (attempt: number, error: unknown) => void;
}

const DEFAULT_JITTER_RATIO = 0.2;

/** Cryptographically secure default randomness for retry jitter. */
function secureRandom(): number {
  return randomInt(0, 1_000_000) / 1_000_000;
}

function assertRetryPolicy(policy: RetryPolicy): void {
  if (
    !Number.isInteger(policy.maxAttempts) ||
    policy.maxAttempts < 1 ||
    !(policy.baseDelayMs >= 0) ||
    !(policy.maxDelayMs >= policy.baseDelayMs) ||
    (policy.jitterRatio !== undefined && !(policy.jitterRatio >= 0 && policy.jitterRatio <= 1))
  ) {
    throw new DatabaseBoundaryError("Retry policy is invalid.");
  }
}

/** Delay before the next attempt: exponential, capped, jittered. Never negative. */
export function retryDelayMs(
  attempt: number,
  policy: RetryPolicy,
  random: () => number = secureRandom,
): number {
  assertRetryPolicy(policy);
  const jitterRatio = policy.jitterRatio ?? DEFAULT_JITTER_RATIO;
  const exponential = policy.baseDelayMs * 2 ** Math.max(0, attempt - 1);
  const capped = Math.min(policy.maxDelayMs, exponential);
  const jitter = capped * jitterRatio * (random() * 2 - 1);
  return Math.max(0, Math.round(capped + jitter));
}

/**
 * Runs `operation` until it succeeds or the attempt budget is exhausted.
 * The operation receives the 1-based attempt number. The final error is
 * rethrown unchanged after `maxAttempts` attempts — retries are bounded,
 * never infinite.
 */
export async function retryWithBoundedBackoff<T>(
  operation: (attempt: number) => Promise<T>,
  policy: RetryPolicy,
  hooks: RetryHooks = {},
): Promise<T> {
  assertRetryPolicy(policy);
  const sleep = hooks.sleep ?? ((ms: number) => new Promise((resolve) => setTimeout(resolve, ms)));
  const random = hooks.random ?? secureRandom;
  let lastError: unknown = null;
  for (let attempt = 1; attempt <= policy.maxAttempts; attempt++) {
    try {
      const result = await operation(attempt);
      hooks.onAttempt?.(attempt, null);
      return result;
    } catch (error) {
      lastError = error;
      hooks.onAttempt?.(attempt, error);
      if (attempt < policy.maxAttempts) {
        await sleep(retryDelayMs(attempt, policy, random));
      }
    }
  }
  throw lastError;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

export type MediaUploadStage = "authorise" | "upload" | "register" | "finalise";
export type MediaUploadOutcome = "started" | "succeeded" | "failed" | "timeout";

export interface MediaRecoveryContext {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly scanSessionId: string;
}

function assertRecoveryContext(context: MediaRecoveryContext): void {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
  assertUuid(context.scanSessionId, "scanSessionId");
}

/** Appends an attempt record; telemetry must never fail the upload itself. */
export async function recordMediaUploadAttempt(
  transaction: TenantTransaction,
  context: MediaRecoveryContext & {
    readonly assetId: string | null;
    readonly errorCode?: string | null;
    readonly idempotencyKey: string;
    readonly outcome: MediaUploadOutcome;
    readonly stage: MediaUploadStage;
  },
): Promise<number> {
  assertRecoveryContext(context);
  if (context.assetId !== null) assertUuid(context.assetId, "assetId");
  assertUuid(context.idempotencyKey, "idempotencyKey");
  const result = await transaction.query<{ readonly record_media_upload_attempt: number }>(
    "select graftvision_private.record_media_upload_attempt($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::text,$7::text,$8::text) as record_media_upload_attempt",
    [
      context.applicationSessionId,
      context.providerIdentityId,
      context.scanSessionId,
      context.assetId,
      context.idempotencyKey,
      context.stage,
      context.outcome,
      context.errorCode ?? null,
    ],
  );
  const attemptNumber = result.rows[0]?.record_media_upload_attempt;
  if (!attemptNumber) throw new DatabaseBoundaryError("Media attempt recording failed.");
  return attemptNumber;
}

/**
 * Traces one pipeline stage into the attempt ledger. Records `started`,
 * then `succeeded` or `failed`/`timeout`. Telemetry errors are swallowed so
 * they can never break the upload; stage errors are rethrown unchanged.
 */
export async function withMediaUploadAttempt<T>(
  transaction: TenantTransaction,
  context: MediaRecoveryContext & {
    readonly assetId: string | null;
    readonly idempotencyKey: string;
  },
  stage: MediaUploadStage,
  operation: () => Promise<T>,
): Promise<T> {
  const trace = (outcome: MediaUploadOutcome, errorCode?: string | null) =>
    recordMediaUploadAttempt(
      transaction,
      errorCode === undefined
        ? { ...context, outcome, stage }
        : { ...context, errorCode, outcome, stage },
    ).catch(() => -1);
  await trace("started");
  try {
    const result = await operation();
    await trace("succeeded");
    return result;
  } catch (error) {
    const message = error instanceof Error ? `${error.name}:${error.message}` : "unknown";
    const outcome: MediaUploadOutcome = /timeout/i.test(message) ? "timeout" : "failed";
    await trace(outcome, message.slice(0, 200));
    throw error;
  }
}

export type ReconciliationNextAction =
  | "resume_authorise"
  | "resume_upload"
  | "resume_register"
  | "resume_finalise"
  | "complete"
  | "retake_required";

export interface MediaReconciliation {
  readonly assetId: string | null;
  readonly nextAction: ReconciliationNextAction;
  readonly phase: string;
  readonly validationStatus: string | null;
}

const NEXT_ACTION_LABELS: Record<ReconciliationNextAction, string> = {
  complete: "Upload complete — nothing to resume.",
  resume_authorise: "Resume from authorisation.",
  resume_finalise: "Resume from validation.",
  resume_register: "Resume from registration.",
  resume_upload: "Resume the upload.",
  retake_required: "This photo was rejected — take it again.",
};

/** Human label for a reconciliation action, for the review UX. */
export function describeNextAction(action: ReconciliationNextAction): string {
  return NEXT_ACTION_LABELS[action];
}

/** Server-authoritative answer to "where does this idempotency key stand?". */
export async function reconcileMediaUpload(
  transaction: TenantTransaction,
  context: MediaRecoveryContext & { readonly idempotencyKey: string },
): Promise<MediaReconciliation> {
  assertRecoveryContext(context);
  assertUuid(context.idempotencyKey, "idempotencyKey");
  const result = await transaction.query<{
    readonly phase: string;
    readonly asset_id: string | null;
    readonly validation_status: string | null;
    readonly next_action: string;
  }>(
    "select * from graftvision_private.reconcile_media_upload($1::uuid,$2::uuid,$3::uuid,$4::text)",
    [
      context.applicationSessionId,
      context.providerIdentityId,
      context.scanSessionId,
      context.idempotencyKey,
    ],
  );
  const row = result.rows[0];
  if (!row) throw new DatabaseBoundaryError("Media reconciliation failed.");
  return {
    assetId: row.asset_id,
    nextAction: row.next_action as ReconciliationNextAction,
    phase: row.phase,
    validationStatus: row.validation_status,
  };
}

/**
 * Deletes an upload draft that never reached a validation verdict.
 * Throws (via the database) for any asset with a validation receipt —
 * validated, quarantined and rejected assets are clinical records.
 */
export async function deleteDraftMediaAsset(
  transaction: TenantTransaction,
  context: MediaRecoveryContext & { readonly assetId: string },
): Promise<{ readonly deleted: boolean; readonly storageCleanupRequired: boolean }> {
  assertRecoveryContext(context);
  assertUuid(context.assetId, "assetId");
  const result = await transaction.query<{
    readonly deleted: boolean;
    readonly storage_cleanup_required: boolean;
  }>(
    "select * from graftvision_private.delete_draft_media_asset($1::uuid,$2::uuid,$3::uuid,$4::uuid)",
    [
      context.applicationSessionId,
      context.providerIdentityId,
      context.scanSessionId,
      context.assetId,
    ],
  );
  const row = result.rows[0];
  if (!row) throw new DatabaseBoundaryError("Draft deletion failed.");
  return { deleted: row.deleted, storageCleanupRequired: row.storage_cleanup_required };
}
