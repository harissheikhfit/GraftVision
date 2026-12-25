import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PROC-005 — server-only boundary over Doctor review and the immutable
 * procedure snapshot: doctor-only completeness review; approval seals a
 * hash-pinned immutable snapshot of the exact counts, reconciliation,
 * deviations and post-op version; changes_requested reopens the procedure.
 */

export type ReviewDecision = "approved" | "changes_requested";

export interface SubmitProcedureReviewInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  decision: ReviewDecision;
  /**
   * Optional for approval; mandatory (1-2000 chars) for changes_requested.
   * Enforced in SQL too.
   */
  comment?: string | null;
  idempotencyKey: string;
}

export interface SubmitProcedureReviewResult {
  reviewId: string;
  reviewVersion: number;
  decision: ReviewDecision;
  snapshotId: string | null;
  snapshotHash: string | null;
  procedureRevision: number;
}

export interface ProcedureSnapshotView {
  snapshotId: string;
  reviewId: string;
  payload: Record<string, unknown>;
  snapshotHash: string;
  reviewedBy: string;
  reviewedAt: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const hashPattern = /^[0-9a-f]{64}$/;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

export async function submitProcedureReview(
  tx: TenantTransaction,
  input: SubmitProcedureReviewInput,
): Promise<SubmitProcedureReviewResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (input.decision !== "approved" && input.decision !== "changes_requested") {
    throw new DatabaseBoundaryError("decision is invalid.");
  }
  if (input.comment != null) {
    if (input.comment.trim().length === 0 || input.comment.length > 2000) {
      throw new DatabaseBoundaryError("comment must be 1-2000 characters.");
    }
  }
  if (
    input.decision === "changes_requested" &&
    (input.comment == null || input.comment.trim().length === 0)
  ) {
    throw new DatabaseBoundaryError("comment is required for changes_requested.");
  }

  try {
    const { rows } = await tx.query<{
      review_id: string;
      review_version: number;
      decision: ReviewDecision;
      snapshot_id: string | null;
      snapshot_hash: string | null;
      procedure_revision: number;
    }>(
      "select * from graftvision_private.submit_procedure_review($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.decision,
        input.comment ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("submit_procedure_review returned no row.");
    if (row.decision === "approved") {
      if (!row.snapshot_id || !row.snapshot_hash || !hashPattern.test(row.snapshot_hash)) {
        throw new DatabaseBoundaryError("submit_procedure_review returned a malformed snapshot.");
      }
    }
    return {
      reviewId: row.review_id,
      reviewVersion: row.review_version,
      decision: row.decision,
      snapshotId: row.snapshot_id,
      snapshotHash: row.snapshot_hash,
      procedureRevision: row.procedure_revision,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("submit_procedure_review failed.");
  }
}

export async function getProcedureSnapshot(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    procedureRecordId: string;
  },
): Promise<ProcedureSnapshotView> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");

  try {
    const { rows } = await tx.query<{
      snapshot_id: string;
      review_id: string;
      payload: Record<string, unknown>;
      snapshot_hash: string;
      reviewed_by: string;
      reviewed_at: string;
    }>("select * from graftvision_private.get_procedure_snapshot($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.procedureRecordId,
    ]);
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_procedure_snapshot returned no row.");
    if (!hashPattern.test(row.snapshot_hash)) {
      throw new DatabaseBoundaryError("get_procedure_snapshot returned a malformed snapshot hash.");
    }
    return {
      snapshotId: row.snapshot_id,
      reviewId: row.review_id,
      payload: row.payload,
      snapshotHash: row.snapshot_hash,
      reviewedBy: row.reviewed_by,
      reviewedAt: row.reviewed_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_procedure_snapshot failed.");
  }
}
