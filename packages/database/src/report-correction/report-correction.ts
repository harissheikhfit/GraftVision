import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * REPORT-005 — report correction and history server boundary.
 *
 * A doctor may correct an approved report: the approved report is
 * superseded with a mandatory correction reason and a brand-new draft
 * report (new report number, version 1) is opened carrying forward the
 * prior title, disclosure class and re-validated sources. Sources are
 * re-pinned in the database, so a source revoked after approval fails
 * the correction instead of leaking into the new draft.
 *
 * The disclosure/status rule consulted is the versioned
 * `report-disclosure-v1` clinical rule; the database fails closed
 * without it. Every correction is recorded in the append-only
 * `report_correction` ledger and audited. Delivery history (shares,
 * downloads, revocations) stays attached to the report that was
 * actually shared, and the history timeline walks the whole correction
 * chain so superseded reports remain clearly marked.
 */

export const REPORT_CORRECTION_RULE_KEY = "report-disclosure-v1";

export const REPORT_CORRECTION_REASON_MAX_LENGTH = 1000;

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function hasControlChars(value: string): boolean {
  for (const char of value) {
    const code = char.codePointAt(0) ?? 0;
    if (code <= 0x1f || (code >= 0x7f && code <= 0x9f)) {
      return true;
    }
  }
  return false;
}

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertReason(value: string): void {
  if (
    !value ||
    !value.trim() ||
    value.length > REPORT_CORRECTION_REASON_MAX_LENGTH ||
    hasControlChars(value)
  ) {
    throw new DatabaseBoundaryError("reason is invalid.");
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

export interface CorrectReportInput extends AuthorityInput {
  readonly reportId: string;
  readonly reason: string;
  readonly idempotencyKey: string;
}

export interface CorrectReportResult {
  readonly priorReportId: string;
  readonly newReportId: string;
  readonly newVersionId: string;
  readonly newReportNumber: string;
  readonly superseded: boolean;
}

/**
 * Supersedes an approved report and opens a corrected draft.
 * Idempotent on (actor, idempotencyKey): replaying the same key and
 * reason returns the recorded correction.
 */
export async function correctReport(
  tx: TenantTransaction,
  input: CorrectReportInput,
): Promise<CorrectReportResult> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");
  assertReason(input.reason);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      prior_report_id: string;
      new_report_id: string;
      new_version_id: string;
      new_report_number: string;
      superseded: boolean;
    }>(
      "select * from graftvision_private.correct_report($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.reportId,
        input.reason,
        input.idempotencyKey,
      ],
    );

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.prior_report_id) ||
      !uuidPattern.test(row.new_report_id) ||
      !uuidPattern.test(row.new_version_id) ||
      typeof row.new_report_number !== "string" ||
      row.new_report_number.length === 0 ||
      typeof row.superseded !== "boolean"
    ) {
      throw new DatabaseBoundaryError("Failed to correct the report.");
    }
    return {
      priorReportId: row.prior_report_id,
      newReportId: row.new_report_id,
      newVersionId: row.new_version_id,
      newReportNumber: row.new_report_number,
      superseded: row.superseded,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to correct the report.");
  }
}

export const REPORT_HISTORY_EVENT_TYPES = [
  "report.created",
  "report.approved",
  "report.superseded",
  "report.corrected",
  "report.share_created",
  "report.share_downloaded",
  "report.share_revoked",
  "report.share_expired",
] as const;

export type ReportHistoryEventType = (typeof REPORT_HISTORY_EVENT_TYPES)[number];

export interface ReportHistoryEvent {
  readonly eventAt: string;
  readonly eventType: string;
  readonly reportId: string;
  readonly reportNumber: string;
  readonly versionNumber: number | null;
  readonly actorPlatformUserId: string | null;
  readonly detail: string;
}

export interface ReadReportHistoryInput extends AuthorityInput {
  readonly reportId: string;
}

/**
 * Reads the full lifecycle timeline for a report's correction chain:
 * creates, approvals, supersessions, corrections and every share /
 * download / revocation / expiry event. Doctor-only, tenant-scoped in
 * the database.
 */
export async function readReportHistory(
  tx: TenantTransaction,
  input: ReadReportHistoryInput,
): Promise<ReportHistoryEvent[]> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");

  try {
    const { rows } = await tx.query<{
      event_at: string;
      event_type: string;
      report_id: string;
      report_number: string;
      version_number: number | null;
      actor_platform_user_id: string | null;
      detail: string;
    }>("select * from graftvision_private.report_history($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.reportId,
    ]);

    return rows.map((row) => {
      if (
        typeof row.event_at !== "string" ||
        typeof row.event_type !== "string" ||
        !uuidPattern.test(row.report_id) ||
        typeof row.report_number !== "string" ||
        (row.version_number !== null && !Number.isInteger(row.version_number)) ||
        (row.actor_platform_user_id !== null && !uuidPattern.test(row.actor_platform_user_id)) ||
        typeof row.detail !== "string"
      ) {
        throw new DatabaseBoundaryError("Failed to read the report history.");
      }
      return {
        eventAt: row.event_at,
        eventType: row.event_type,
        reportId: row.report_id,
        reportNumber: row.report_number,
        versionNumber: row.version_number,
        actorPlatformUserId: row.actor_platform_user_id,
        detail: row.detail,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the report history.");
  }
}
