import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * COMPARE-003 — server-only boundary over the comparison candidate
 * domain: reviewed candidates with exact source snapshots and mandatory
 * limitations, doctor-only review for report use, and the patient-safe
 * sharing gate (approved candidate + approved patient_safe report).
 */

export type ComparisonCandidateReviewStatus =
  "pending_doctor_review" | "approved_for_report" | "rejected";

const reviewStatuses: readonly ComparisonCandidateReviewStatus[] = [
  "pending_doctor_review",
  "approved_for_report",
  "rejected",
];
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

export interface ComparisonCandidateRow {
  comparisonCandidateId: string;
  comparisonSessionId: string;
  sourcesSnapshot: Record<string, unknown>;
  limitations: string;
  reviewStatus: ComparisonCandidateReviewStatus;
  reviewedBy: string | null;
  reviewedAt: string | null;
  reviewNote: string | null;
  reportDraftId: string | null;
  revision: number;
}

export async function submitComparisonCandidate(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    comparisonSessionId: string;
    limitations: string;
    reportDraftId?: string | null;
    idempotencyKey: string;
  },
): Promise<{ comparisonCandidateId: string; revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.comparisonSessionId, "comparisonSessionId");
  if (
    !input.limitations ||
    input.limitations.trim().length === 0 ||
    input.limitations.length > 4000
  ) {
    throw new DatabaseBoundaryError("limitations must be 1-4000 non-blank characters.");
  }
  if (input.reportDraftId != null) assertUuid(input.reportDraftId, "reportDraftId");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      comparison_candidate_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.submit_comparison_candidate($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.comparisonSessionId,
        input.limitations,
        input.reportDraftId ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("submit_comparison_candidate returned no row.");
    return {
      comparisonCandidateId: row.comparison_candidate_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("submit_comparison_candidate failed.");
  }
}

export async function reviewComparisonCandidate(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    comparisonCandidateId: string;
    decision: "approved_for_report" | "rejected";
    reviewNote?: string | null;
    expectedRevision: number;
    idempotencyKey: string;
  },
): Promise<{ revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.comparisonCandidateId, "comparisonCandidateId");
  if (input.decision !== "approved_for_report" && input.decision !== "rejected") {
    throw new DatabaseBoundaryError("decision must be approved_for_report or rejected.");
  }
  if (
    input.reviewNote != null &&
    (input.reviewNote.length === 0 || input.reviewNote.length > 2000)
  ) {
    throw new DatabaseBoundaryError("reviewNote must be 1-2000 characters.");
  }
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      "select * from graftvision_private.review_comparison_candidate($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::integer, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.comparisonCandidateId,
        input.decision,
        input.reviewNote ?? null,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("review_comparison_candidate returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("review_comparison_candidate failed.");
  }
}

export async function validateComparisonCandidateForSharing(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    comparisonCandidateId: string;
    reportId: string;
  },
): Promise<boolean> {
  assertSession(input);
  assertUuid(input.comparisonCandidateId, "comparisonCandidateId");
  assertUuid(input.reportId, "reportId");

  try {
    const { rows } = await tx.query<{ validate_comparison_candidate_for_sharing: boolean }>(
      "select graftvision_private.validate_comparison_candidate_for_sharing($1::uuid, $2::uuid, $3::uuid, $4::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.comparisonCandidateId,
        input.reportId,
      ],
    );
    const row = rows[0];
    if (!row)
      throw new DatabaseBoundaryError("validate_comparison_candidate_for_sharing returned no row.");
    return row.validate_comparison_candidate_for_sharing === true;
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("validate_comparison_candidate_for_sharing failed.");
  }
}

export async function getComparisonCandidate(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    comparisonCandidateId: string;
  },
): Promise<ComparisonCandidateRow> {
  assertSession(input);
  assertUuid(input.comparisonCandidateId, "comparisonCandidateId");

  try {
    const { rows } = await tx.query<{
      comparison_candidate_id: string;
      comparison_session_id: string;
      sources_snapshot: Record<string, unknown>;
      limitations: string;
      review_status: ComparisonCandidateReviewStatus;
      reviewed_by: string | null;
      reviewed_at: string | null;
      review_note: string | null;
      report_draft_id: string | null;
      revision: number;
    }>("select * from graftvision_private.get_comparison_candidate($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.comparisonCandidateId,
    ]);
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_comparison_candidate returned no row.");
    if (!reviewStatuses.includes(row.review_status)) {
      throw new DatabaseBoundaryError(
        "get_comparison_candidate returned an unknown review status.",
      );
    }
    return {
      comparisonCandidateId: row.comparison_candidate_id,
      comparisonSessionId: row.comparison_session_id,
      sourcesSnapshot: row.sources_snapshot,
      limitations: row.limitations,
      reviewStatus: row.review_status,
      reviewedBy: row.reviewed_by,
      reviewedAt: row.reviewed_at,
      reviewNote: row.review_note,
      reportDraftId: row.report_draft_id,
      revision: row.revision,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_comparison_candidate failed.");
  }
}
