import "server-only";

import { createHash } from "node:crypto";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * REPORT-003 — PDF render job server boundary.
 *
 * PDFs render only from doctor-approved report versions. The render job
 * ledger records the request, the worker's claim/complete/fail/retry
 * transitions, and a deterministic snapshot of exactly the content blocks
 * being rendered — no hidden fields. The job never mutates the report or
 * its versions: success and failure both preserve the approval and the
 * pinned sources.
 *
 * The watermark (stored on the job, applied by the render worker) carries
 * the report number and version, the approving doctor's identity (verified
 * Doctor role + approval timestamp), the disclosure class, and — when the
 * rendered version contains AI-proposal content — a provisional marking.
 * AI/system content stays structurally distinct from clinician-approved
 * information: the watermark names the AI proposal explicitly and the
 * snapshot keeps per-block provenance.
 *
 * Render policy comes from the versioned `report-pdf-v1` clinical rule;
 * the database functions fail closed without it. Render requests are
 * doctor-only; claim/complete/fail/retry are render-worker-only. The worker
 * never approves, edits, or infers clinical content.
 */

export const REPORT_PDF_RULE_KEY = "report-pdf-v1";

export const REPORT_PDF_STATUSES = ["queued", "running", "succeeded", "failed"] as const;

export type ReportPdfStatus = (typeof REPORT_PDF_STATUSES)[number];

export const REPORT_PDF_FAILURE_CODES = [
  "RENDER_TIMEOUT",
  "WORKER_ERROR",
  "SNAPSHOT_MISMATCH",
  "STORAGE_ERROR",
] as const;

export type ReportPdfFailureCode = (typeof REPORT_PDF_FAILURE_CODES)[number];

export const REPORT_PDF_DISCLOSURE_CLASSES = ["internal", "patient_safe"] as const;

export type ReportPdfDisclosureClass = (typeof REPORT_PDF_DISCLOSURE_CLASSES)[number];

export const REPORT_PDF_STORAGE_KEY_MAX_LENGTH = 512;
export const REPORT_PDF_MAX_ATTEMPTS = 3;

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const sha256Pattern = /^[0-9a-f]{64}$/;
const statusSet = new Set<string>(REPORT_PDF_STATUSES);
const failureCodeSet = new Set<string>(REPORT_PDF_FAILURE_CODES);
const disclosureSet = new Set<string>(REPORT_PDF_DISCLOSURE_CLASSES);
const unsafeStorageKeyPattern = /[<>]/;

/** Mirrors the database plain-text guard: C0/C1 control characters are
 * never allowed in watermark or storage-key text. */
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

function assertSha256(value: string, name: string): void {
  if (!sha256Pattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a 64-character lowercase hex SHA-256.`);
  }
}

function assertStorageKey(value: string): void {
  if (
    !value ||
    value.length > REPORT_PDF_STORAGE_KEY_MAX_LENGTH ||
    unsafeStorageKeyPattern.test(value) ||
    hasControlChars(value)
  ) {
    throw new DatabaseBoundaryError("artifactStorageKey is invalid.");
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

export interface WatermarkInput {
  readonly reportNumber: string;
  readonly versionNumber: number;
  readonly approverPlatformUserId: string;
  /** ISO-8601 instant of the doctor's approval. */
  readonly approvedAt: string;
  readonly disclosureClass: ReportPdfDisclosureClass;
  readonly hasAiProposalContent: boolean;
  /** Preliminary marking text from the effective report-pdf-v1 rule. */
  readonly preliminaryMarking: string | null;
}

/**
 * Builds the watermark lines for a rendered report version. The format
 * mirrors the database function exactly: report number + version, the
 * approving doctor's identity (verified Doctor role + approval instant),
 * the disclosure class, and the provisional AI marking where applicable.
 */
export function buildWatermarkLines(input: WatermarkInput): readonly string[] {
  if (!/^GV-RPT-[0-9]{6}$/.test(input.reportNumber)) {
    throw new DatabaseBoundaryError("reportNumber is invalid.");
  }
  if (!Number.isInteger(input.versionNumber) || input.versionNumber < 1) {
    throw new DatabaseBoundaryError("versionNumber is invalid.");
  }
  assertUuid(input.approverPlatformUserId, "approverPlatformUserId");
  const approvedInstant = new Date(input.approvedAt);
  if (Number.isNaN(approvedInstant.getTime())) {
    throw new DatabaseBoundaryError("approvedAt is invalid.");
  }
  if (!disclosureSet.has(input.disclosureClass)) {
    throw new DatabaseBoundaryError("disclosureClass is invalid.");
  }
  const approvedAtUtc = approvedInstant.toISOString().replace(/\.\d{3}Z$/, "Z");
  const lines = [
    `GraftVision report ${input.reportNumber} · version ${input.versionNumber}`,
    `Approved by verified Doctor ${input.approverPlatformUserId} · ${approvedAtUtc}`,
    input.disclosureClass === "internal"
      ? "Disclosure: INTERNAL — clinic use only"
      : "Disclosure: PATIENT-SAFE",
  ];
  if (input.hasAiProposalContent && input.preliminaryMarking) {
    lines.push(input.preliminaryMarking);
  }
  return lines;
}

export interface RenderSnapshotBlock {
  readonly blockId: string;
  readonly displayOrder: number;
  readonly sectionKind: string;
  readonly provenance: string;
  readonly title: string;
  readonly body: string;
}

const SNAPSHOT_HEADER = "graftvision-report-pdf-snapshot-v1";
const SNAPSHOT_FIELD_SEPARATOR = "\u001f";
const SNAPSHOT_LINE_SEPARATOR = "\n";

/**
 * Builds the canonical snapshot text for a version's content blocks. The
 * format is byte-identical to `report_pdf_canonical_snapshot` in the
 * database: a header line, then one line per block ordered by
 * display_order (then block id), fields joined by the ASCII unit separator
 * (U+001F). Block titles and bodies are plain text with control characters
 * rejected at write time, so the format is unambiguous.
 */
export function canonicalRenderSnapshot(blocks: readonly RenderSnapshotBlock[]): string {
  const ordered = [...blocks].sort((a, b) => {
    if (a.displayOrder !== b.displayOrder) return a.displayOrder - b.displayOrder;
    return a.blockId < b.blockId ? -1 : a.blockId > b.blockId ? 1 : 0;
  });
  const lines = [SNAPSHOT_HEADER];
  for (const block of ordered) {
    assertUuid(block.blockId, "blockId");
    if (!Number.isInteger(block.displayOrder) || block.displayOrder < 0) {
      throw new DatabaseBoundaryError("displayOrder is invalid.");
    }
    for (const [name, value] of [
      ["sectionKind", block.sectionKind],
      ["provenance", block.provenance],
      ["title", block.title],
      ["body", block.body],
    ] as const) {
      if (!value || hasControlChars(value)) {
        throw new DatabaseBoundaryError(`${name} is invalid.`);
      }
    }
    lines.push(
      [
        "block",
        block.blockId,
        String(block.displayOrder),
        block.sectionKind,
        block.provenance,
        block.title,
        block.body,
      ].join(SNAPSHOT_FIELD_SEPARATOR),
    );
  }
  return lines.join(SNAPSHOT_LINE_SEPARATOR);
}

/** Hex SHA-256 of the canonical snapshot text. */
export function sha256Hex(text: string): string {
  return createHash("sha256").update(text, "utf8").digest("hex");
}

export interface RequestReportPdfInput extends AuthorityInput {
  readonly reportId: string;
  readonly idempotencyKey: string;
}

export interface RequestReportPdfResult {
  readonly jobId: string;
  readonly isNew: boolean;
  readonly status: ReportPdfStatus;
  readonly watermarkLines: readonly string[];
  readonly renderSnapshotSha256: string;
}

/**
 * Requests a PDF render for a doctor-approved report through the
 * controlled database function. The report must be approved; the function
 * pins the current version, snapshots its content blocks, and stores the
 * watermark. Fails closed without the registered report-pdf-v1 rule.
 */
export async function requestReportPdf(
  tx: TenantTransaction,
  input: RequestReportPdfInput,
): Promise<RequestReportPdfResult> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      job_id: string;
      is_new: boolean;
      status: string;
      watermark_lines: string[];
      render_snapshot_sha256: string;
    }>(
      "select * from graftvision_private.request_report_pdf($1::uuid, $2::uuid, $3::uuid, $4::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.reportId, input.idempotencyKey],
    );

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.job_id) ||
      typeof row.is_new !== "boolean" ||
      !statusSet.has(row.status) ||
      !Array.isArray(row.watermark_lines) ||
      row.watermark_lines.length < 3 ||
      !sha256Pattern.test(row.render_snapshot_sha256)
    ) {
      throw new DatabaseBoundaryError("Failed to request the report PDF.");
    }
    return {
      jobId: row.job_id,
      isNew: row.is_new,
      status: row.status as ReportPdfStatus,
      watermarkLines: row.watermark_lines,
      renderSnapshotSha256: row.render_snapshot_sha256,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to request the report PDF.");
  }
}

export interface ClaimReportPdfResult {
  readonly jobId: string;
  readonly attemptCount: number;
  readonly watermarkLines: readonly string[];
  readonly renderSnapshot: readonly RenderSnapshotBlock[];
  readonly renderSnapshotSha256: string;
}

interface RenderSnapshotJson {
  readonly block_id: string;
  readonly display_order: number;
  readonly section_kind: string;
  readonly provenance: string;
  readonly title: string;
  readonly body: string;
}

function parseRenderSnapshot(value: unknown): readonly RenderSnapshotBlock[] {
  if (!Array.isArray(value)) {
    throw new DatabaseBoundaryError("Failed to claim the report PDF job.");
  }
  return (value as RenderSnapshotJson[]).map((block) => {
    if (
      !block ||
      !uuidPattern.test(block.block_id) ||
      !Number.isInteger(block.display_order) ||
      typeof block.section_kind !== "string" ||
      typeof block.provenance !== "string" ||
      typeof block.title !== "string" ||
      typeof block.body !== "string"
    ) {
      throw new DatabaseBoundaryError("Failed to claim the report PDF job.");
    }
    return {
      blockId: block.block_id,
      displayOrder: block.display_order,
      sectionKind: block.section_kind,
      provenance: block.provenance,
      title: block.title,
      body: block.body,
    };
  });
}

/**
 * Claims a queued job for the render worker. The worker recomputes the
 * canonical snapshot SHA over the blocks it renders; `completeReportPdfJob`
 * rejects any mismatch.
 */
export async function claimReportPdfJob(
  tx: TenantTransaction,
  jobId: string,
): Promise<ClaimReportPdfResult> {
  assertUuid(jobId, "jobId");

  try {
    const { rows } = await tx.query<{
      job_id: string;
      attempt_count: number;
      watermark_lines: string[];
      render_snapshot: unknown;
      render_snapshot_sha256: string;
    }>("select * from graftvision_private.claim_report_pdf_job($1::uuid)", [jobId]);

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.job_id) ||
      !Number.isInteger(row.attempt_count) ||
      row.attempt_count < 1 ||
      row.attempt_count > REPORT_PDF_MAX_ATTEMPTS ||
      !Array.isArray(row.watermark_lines) ||
      !sha256Pattern.test(row.render_snapshot_sha256)
    ) {
      throw new DatabaseBoundaryError("Failed to claim the report PDF job.");
    }
    return {
      jobId: row.job_id,
      attemptCount: row.attempt_count,
      watermarkLines: row.watermark_lines,
      renderSnapshot: parseRenderSnapshot(row.render_snapshot),
      renderSnapshotSha256: row.render_snapshot_sha256,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to claim the report PDF job.");
  }
}

export interface CompleteReportPdfInput {
  readonly jobId: string;
  /** SHA-256 the worker computed over the canonical snapshot of the blocks it rendered. */
  readonly renderSha256: string;
  /** SHA-256 of the produced PDF bytes. */
  readonly artifactSha256: string;
  readonly artifactStorageKey: string;
  /** Attestation that the worker sanitised the PDF metadata. */
  readonly metadataSanitized: boolean;
}

/**
 * Completes a running job. The database verifies the worker's snapshot SHA
 * against the pinned snapshot, validates the artifact SHA, and requires
 * the metadata-sanitization attestation. Completion never touches the
 * report or its versions.
 */
export async function completeReportPdfJob(
  tx: TenantTransaction,
  input: CompleteReportPdfInput,
): Promise<{ readonly jobId: string; readonly status: ReportPdfStatus }> {
  assertUuid(input.jobId, "jobId");
  assertSha256(input.renderSha256, "renderSha256");
  assertSha256(input.artifactSha256, "artifactSha256");
  assertStorageKey(input.artifactStorageKey);
  if (input.metadataSanitized !== true) {
    throw new DatabaseBoundaryError("metadataSanitized must be true.");
  }

  try {
    const { rows } = await tx.query<{ job_id: string; status: string }>(
      "select * from graftvision_private.complete_report_pdf_job($1::uuid, $2::text, $3::text, $4::text, $5::boolean)",
      [
        input.jobId,
        input.renderSha256,
        input.artifactSha256,
        input.artifactStorageKey,
        input.metadataSanitized,
      ],
    );

    const row = rows[0];
    if (!row || !uuidPattern.test(row.job_id) || row.status !== "succeeded") {
      throw new DatabaseBoundaryError("Failed to complete the report PDF job.");
    }
    return { jobId: row.job_id, status: row.status };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to complete the report PDF job.");
  }
}

export interface FailReportPdfResult {
  readonly jobId: string;
  readonly status: ReportPdfStatus;
  readonly retryEligible: boolean;
}

/**
 * Fails a running job with a code from the rule's closed vocabulary.
 * Failure closes the attempt without touching the report: approval and
 * sources are preserved; only the job moves.
 */
export async function failReportPdfJob(
  tx: TenantTransaction,
  jobId: string,
  failureCode: ReportPdfFailureCode,
): Promise<FailReportPdfResult> {
  assertUuid(jobId, "jobId");
  if (!failureCodeSet.has(failureCode)) {
    throw new DatabaseBoundaryError("failureCode is invalid.");
  }

  try {
    const { rows } = await tx.query<{
      job_id: string;
      status: string;
      retry_eligible: boolean;
    }>("select * from graftvision_private.fail_report_pdf_job($1::uuid, $2::text)", [
      jobId,
      failureCode,
    ]);

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.job_id) ||
      row.status !== "failed" ||
      typeof row.retry_eligible !== "boolean"
    ) {
      throw new DatabaseBoundaryError("Failed to fail the report PDF job.");
    }
    return { jobId: row.job_id, status: row.status, retryEligible: row.retry_eligible };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to fail the report PDF job.");
  }
}

/**
 * Re-queues a failed job while attempts remain under the pinned
 * max_attempts.
 */
export async function retryReportPdfJob(
  tx: TenantTransaction,
  jobId: string,
): Promise<{ readonly jobId: string; readonly status: ReportPdfStatus }> {
  assertUuid(jobId, "jobId");

  try {
    const { rows } = await tx.query<{ job_id: string; status: string }>(
      "select * from graftvision_private.retry_report_pdf_job($1::uuid)",
      [jobId],
    );

    const row = rows[0];
    if (!row || !uuidPattern.test(row.job_id) || row.status !== "queued") {
      throw new DatabaseBoundaryError("Failed to retry the report PDF job.");
    }
    return { jobId: row.job_id, status: row.status };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to retry the report PDF job.");
  }
}

export interface ReadReportPdfJobResult {
  readonly jobId: string;
  readonly reportId: string;
  readonly reportVersionId: string;
  readonly reportNumber: string;
  readonly versionNumber: number;
  readonly disclosureClass: ReportPdfDisclosureClass;
  readonly status: ReportPdfStatus;
  readonly attemptCount: number;
  readonly maxAttempts: number;
  readonly watermarkLines: readonly string[];
  readonly artifactSha256: string | null;
  readonly artifactStorageKey: string | null;
  readonly metadataSanitized: boolean;
  readonly failureCode: ReportPdfFailureCode | null;
  readonly retryEligible: boolean;
  readonly reportSuperseded: boolean;
}

/**
 * Reads a job for a doctor-authorized caller. `reportSuperseded` tells the
 * caller whether the report has moved on since the render, so a stale PDF
 * is never presented as current.
 */
export async function readReportPdfJob(
  tx: TenantTransaction,
  input: AuthorityInput & { readonly jobId: string },
): Promise<ReadReportPdfJobResult | null> {
  validateAuthority(input);
  assertUuid(input.jobId, "jobId");

  try {
    const { rows } = await tx.query<{
      job_id: string;
      report_id: string;
      report_version_id: string;
      report_number: string;
      version_number: number;
      disclosure_class: string;
      status: string;
      attempt_count: number;
      max_attempts: number;
      watermark_lines: string[];
      artifact_sha256: string | null;
      artifact_storage_key: string | null;
      metadata_sanitized: boolean;
      failure_code: string | null;
      retry_eligible: boolean;
      report_superseded: boolean;
      requested_at: string;
      completed_at: string | null;
    }>("select * from graftvision_private.read_report_pdf_job($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.jobId,
    ]);

    const row = rows[0];
    if (!row) return null;
    if (
      !uuidPattern.test(row.job_id) ||
      !uuidPattern.test(row.report_id) ||
      !uuidPattern.test(row.report_version_id) ||
      !/^GV-RPT-[0-9]{6}$/.test(row.report_number) ||
      !Number.isInteger(row.version_number) ||
      !disclosureSet.has(row.disclosure_class) ||
      !statusSet.has(row.status) ||
      !Number.isInteger(row.attempt_count) ||
      !Number.isInteger(row.max_attempts) ||
      !Array.isArray(row.watermark_lines) ||
      (row.artifact_sha256 !== null && !sha256Pattern.test(row.artifact_sha256)) ||
      typeof row.metadata_sanitized !== "boolean" ||
      (row.failure_code !== null && !failureCodeSet.has(row.failure_code)) ||
      typeof row.retry_eligible !== "boolean" ||
      typeof row.report_superseded !== "boolean"
    ) {
      throw new DatabaseBoundaryError("Failed to read the report PDF job.");
    }
    return {
      jobId: row.job_id,
      reportId: row.report_id,
      reportVersionId: row.report_version_id,
      reportNumber: row.report_number,
      versionNumber: row.version_number,
      disclosureClass: row.disclosure_class as ReportPdfDisclosureClass,
      status: row.status as ReportPdfStatus,
      attemptCount: row.attempt_count,
      maxAttempts: row.max_attempts,
      watermarkLines: row.watermark_lines,
      artifactSha256: row.artifact_sha256,
      artifactStorageKey: row.artifact_storage_key,
      metadataSanitized: row.metadata_sanitized,
      failureCode: row.failure_code as ReportPdfFailureCode | null,
      retryEligible: row.retry_eligible,
      reportSuperseded: row.report_superseded,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the report PDF job.");
  }
}
