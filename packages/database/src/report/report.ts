import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * REPORT-001 — internal and patient-safe report/version server boundary.
 *
 * Doctor-authored only: a report is a clinical document for one
 * patient/consultation with a disclosure class chosen once at creation
 * (`internal` is clinic-only and can never become `patient_safe`).
 * Versions are immutable and each carries a sources snapshot that pins the
 * exact doctor-approved records the version was built from. The controlled
 * database functions reject unapproved, foreign, unknown, and malformed
 * sources; status moves only draft -> approved -> superseded (or
 * draft -> superseded), approval and supersession are doctor-only with a
 * mandatory reason, and every write is audited. This boundary never
 * authors, edits, or infers clinical content. REPORT-002 (builder) and
 * REPORT-003 (PDF) build on this domain.
 */

export const REPORT_DISCLOSURE_CLASSES = ["internal", "patient_safe"] as const;

export type ReportDisclosureClass = (typeof REPORT_DISCLOSURE_CLASSES)[number];

export const REPORT_STATUSES = ["draft", "approved", "superseded"] as const;

export type ReportStatus = (typeof REPORT_STATUSES)[number];

export const REPORT_TITLE_MAX_LENGTH = 160;
export const REPORT_REASON_MAX_LENGTH = 1000;
export const REPORT_SOURCES_MAX_COUNT = 50;

export interface ReportSourceInput {
  readonly approvalId: string;
}

export interface CreateReportInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly consultationId: string;
  readonly title: string;
  readonly disclosureClass: ReportDisclosureClass;
  readonly sources: readonly ReportSourceInput[];
  readonly idempotencyKey: string;
}

export interface CreateReportResult {
  readonly reportId: string;
  readonly reportVersionId: string;
  readonly versionNumber: number;
  readonly reportNumber: string;
  readonly isNew: boolean;
}

export interface SaveReportVersionInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly reportId: string;
  readonly title: string;
  readonly sources: readonly ReportSourceInput[];
  readonly expectedVersion: number;
  readonly idempotencyKey: string;
}

export interface SaveReportVersionResult {
  readonly reportId: string;
  readonly reportVersionId: string;
  readonly versionNumber: number;
  readonly isNew: boolean;
}

export interface ApproveReportInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly reportId: string;
  readonly reason: string;
  readonly idempotencyKey: string;
}

export interface SupersedeReportInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly reportId: string;
  readonly reason: string;
  readonly idempotencyKey: string;
}

export interface ReportTransitionResult {
  readonly reportId: string;
  readonly status: ReportStatus;
  readonly versionNumber: number;
}

export interface PinnedReportSource {
  readonly approvalId: string;
  readonly resourceType: string;
  readonly resourceRootId: string;
  readonly resourceId: string;
  readonly sourceRevision: number;
  readonly decidedByPlatformUserId: string | null;
  readonly decidedAt: string | null;
  readonly decisionReason: string | null;
}

export interface ReportReadModel {
  readonly reportId: string;
  readonly reportNumber: string;
  readonly title: string;
  readonly disclosureClass: ReportDisclosureClass;
  readonly status: ReportStatus;
  readonly versionNumber: number;
  readonly currentVersionId: string;
  readonly sources: readonly PinnedReportSource[];
  readonly approvalReason: string | null;
  readonly supersedeReason: string | null;
}

export interface ReadReportInput {
  readonly reportId: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const disclosureClassSet = new Set<string>(REPORT_DISCLOSURE_CLASSES);
const statusSet = new Set<string>(REPORT_STATUSES);

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertTitle(title: string): void {
  if (!title || title.length > REPORT_TITLE_MAX_LENGTH) {
    throw new DatabaseBoundaryError("title is invalid.");
  }
}

function assertReason(reason: string): void {
  if (!reason || !reason.trim() || reason.length > REPORT_REASON_MAX_LENGTH) {
    throw new DatabaseBoundaryError("reason is invalid.");
  }
}

function assertSources(sources: readonly ReportSourceInput[]): void {
  if (sources.length === 0 || sources.length > REPORT_SOURCES_MAX_COUNT) {
    throw new DatabaseBoundaryError(
      "sources must be a non-empty array of at most 50 approved references.",
    );
  }
  sources.forEach((source, index) => {
    assertUuid(source.approvalId, `sources[${index}].approvalId`);
  });
}

function toSourcesJsonb(sources: readonly ReportSourceInput[]): string {
  return JSON.stringify(sources.map((source) => ({ approval_id: source.approvalId })));
}

interface AuthorityInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
}

function validateAuthority(input: AuthorityInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

/**
 * Creates a draft report (version 1) through the controlled database
 * function. The disclosure class is fixed at creation; every source must
 * resolve to a doctor-approved record in the same clinic.
 */
export async function createReport(
  tx: TenantTransaction,
  input: CreateReportInput,
): Promise<CreateReportResult> {
  validateAuthority(input);
  assertUuid(input.consultationId, "consultationId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertTitle(input.title);
  if (!disclosureClassSet.has(input.disclosureClass)) {
    throw new DatabaseBoundaryError("disclosureClass is invalid.");
  }
  assertSources(input.sources);

  try {
    const { rows } = await tx.query<{
      report_id: string;
      version_id: string;
      version_number: number;
      report_number: string;
      is_new: boolean;
    }>(
      "select * from graftvision_private.create_report($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::jsonb, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.consultationId,
        input.title,
        input.disclosureClass,
        toSourcesJsonb(input.sources),
        input.idempotencyKey,
      ],
    );

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.report_id) ||
      !uuidPattern.test(row.version_id) ||
      !Number.isInteger(row.version_number) ||
      row.version_number < 1 ||
      !/^GV-RPT-[0-9]{6}$/.test(row.report_number)
    ) {
      throw new DatabaseBoundaryError("Failed to create the report.");
    }
    return {
      reportId: row.report_id,
      reportVersionId: row.version_id,
      versionNumber: row.version_number,
      reportNumber: row.report_number,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to create the report.");
  }
}

/**
 * Appends a new immutable report version through the controlled database
 * function. Only draft reports accept new versions; the disclosure class
 * is never an input here and cannot change.
 */
export async function saveReportVersion(
  tx: TenantTransaction,
  input: SaveReportVersionInput,
): Promise<SaveReportVersionResult> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertTitle(input.title);
  assertSources(input.sources);
  if (!Number.isInteger(input.expectedVersion) || input.expectedVersion < 1) {
    throw new DatabaseBoundaryError("expectedVersion is invalid.");
  }

  try {
    const { rows } = await tx.query<{
      report_id: string;
      version_id: string;
      version_number: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.save_report_version($1::uuid, $2::uuid, $3::uuid, $4::text, $5::jsonb, $6::integer, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.reportId,
        input.title,
        toSourcesJsonb(input.sources),
        input.expectedVersion,
        input.idempotencyKey,
      ],
    );

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.report_id) ||
      !uuidPattern.test(row.version_id) ||
      !Number.isInteger(row.version_number) ||
      row.version_number < 1
    ) {
      throw new DatabaseBoundaryError("Failed to save the report version.");
    }
    return {
      reportId: row.report_id,
      reportVersionId: row.version_id,
      versionNumber: row.version_number,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to save the report version.");
  }
}

function assertTransitionResult(
  row: { report_id: string; status: string; version_number: number } | undefined,
  failureMessage: string,
): ReportTransitionResult {
  if (
    !row ||
    !uuidPattern.test(row.report_id) ||
    !statusSet.has(row.status) ||
    !Number.isInteger(row.version_number) ||
    row.version_number < 1
  ) {
    throw new DatabaseBoundaryError(failureMessage);
  }
  return {
    reportId: row.report_id,
    status: row.status as ReportStatus,
    versionNumber: row.version_number,
  };
}

/**
 * Approves a draft report through the controlled database function.
 * Doctor-only with a mandatory reason; the database enforces the
 * registry-driven status transition.
 */
export async function approveReport(
  tx: TenantTransaction,
  input: ApproveReportInput,
): Promise<ReportTransitionResult> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertReason(input.reason);

  try {
    const { rows } = await tx.query<{
      report_id: string;
      status: string;
      version_number: number;
    }>(
      "select * from graftvision_private.approve_report($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.reportId,
        input.reason,
        input.idempotencyKey,
      ],
    );

    return assertTransitionResult(rows[0], "Failed to approve the report.");
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to approve the report.");
  }
}

/**
 * Supersedes a draft or approved report through the controlled database
 * function. Doctor-only with a mandatory reason; version history stays
 * immutable and the disclosure class cannot change.
 */
export async function supersedeReport(
  tx: TenantTransaction,
  input: SupersedeReportInput,
): Promise<ReportTransitionResult> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertReason(input.reason);

  try {
    const { rows } = await tx.query<{
      report_id: string;
      status: string;
      version_number: number;
    }>(
      "select * from graftvision_private.supersede_report($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.reportId,
        input.reason,
        input.idempotencyKey,
      ],
    );

    return assertTransitionResult(rows[0], "Failed to supersede the report.");
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to supersede the report.");
  }
}

interface ReportReadRow {
  readonly report_id: string;
  readonly report_number: string;
  readonly title: string;
  readonly disclosure_class: ReportDisclosureClass;
  readonly status: ReportStatus;
  readonly version_number: number;
  readonly current_version_id: string;
  readonly sources_snapshot: readonly {
    readonly approval_id: string;
    readonly resource_type: string;
    readonly resource_root_id: string;
    readonly resource_id: string;
    readonly source_revision: number;
    readonly decided_by_platform_user_id: string | null;
    readonly decided_at: string | null;
    readonly decision_reason: string | null;
  }[];
  readonly approval_reason: string | null;
  readonly supersede_reason: string | null;
}

function toPinnedSource(
  source: ReportReadRow["sources_snapshot"][number],
  index: number,
): PinnedReportSource {
  if (
    !uuidPattern.test(source.approval_id) ||
    !source.resource_type ||
    !uuidPattern.test(source.resource_root_id) ||
    !uuidPattern.test(source.resource_id) ||
    !Number.isInteger(source.source_revision) ||
    (source.decided_by_platform_user_id !== null &&
      !uuidPattern.test(source.decided_by_platform_user_id))
  ) {
    throw new DatabaseBoundaryError(`Stored report source ${index} is malformed.`);
  }
  return {
    approvalId: source.approval_id,
    resourceType: source.resource_type,
    resourceRootId: source.resource_root_id,
    resourceId: source.resource_id,
    sourceRevision: source.source_revision,
    decidedByPlatformUserId: source.decided_by_platform_user_id,
    decidedAt: source.decided_at,
    decisionReason: source.decision_reason,
  };
}

/**
 * Server-side read projection for the current report version. The sources
 * snapshot is carried verbatim from the controlled tables; no patient
 * identifiers leave the boundary.
 */
export async function readReport(
  tx: TenantTransaction,
  input: ReadReportInput,
): Promise<ReportReadModel | null> {
  assertUuid(input.reportId, "reportId");

  try {
    const { rows } = await tx.query<ReportReadRow>(
      `select r.id as report_id, r.report_number, r.title, r.disclosure_class, r.status,
              r.version_count as version_number, r.current_version_id,
              r.approval_reason, r.supersede_reason, v.sources_snapshot
         from public.report r
         join public.report_version v on v.id = r.current_version_id
        where r.id = $1::uuid`,
      [input.reportId],
    );

    const row = rows[0];
    if (!row) {
      return null;
    }
    if (
      !disclosureClassSet.has(row.disclosure_class) ||
      !statusSet.has(row.status) ||
      !uuidPattern.test(row.current_version_id) ||
      !/^GV-RPT-[0-9]{6}$/.test(row.report_number) ||
      !Array.isArray(row.sources_snapshot) ||
      row.sources_snapshot.length === 0
    ) {
      throw new DatabaseBoundaryError("Stored report is malformed.");
    }

    return {
      reportId: row.report_id,
      reportNumber: row.report_number,
      title: row.title,
      disclosureClass: row.disclosure_class,
      status: row.status,
      versionNumber: row.version_number,
      currentVersionId: row.current_version_id,
      sources: row.sources_snapshot.map(toPinnedSource),
      approvalReason: row.approval_reason,
      supersedeReason: row.supersede_reason,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the report.");
  }
}
