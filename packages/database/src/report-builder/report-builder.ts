import "server-only";

import { readReport, type ReportTransitionResult } from "../report/report";
import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * REPORT-002 â report builder server boundary.
 *
 * Builds on REPORT-001's report/version domain: doctors assemble immutable
 * plain-text content blocks into a report version, the versioned
 * `report-content-checklist-v1` clinical rule drives the required section
 * vocabulary (never hard-coded), and approval is only possible on the
 * exact checklist-complete version the doctor reviewed, with branding and
 * doctor snapshots pinned at build time.
 *
 * AI proposal content is structurally separated: it may only appear inside
 * `ai_proposal_reference` blocks with the dedicated AI section kind and can
 * never merge into doctor-authored sections. All text is plain text â
 * markup is rejected before the database call and again by the controlled
 * functions. This boundary never authors, edits, or infers clinical
 * content.
 */

export const REPORT_CONTENT_PROVENANCES = ["doctor_authored", "ai_proposal_reference"] as const;

export type ReportContentProvenance = (typeof REPORT_CONTENT_PROVENANCES)[number];

export const REPORT_CHECKLIST_RULE_KEY = "report-content-checklist-v1";

export const REPORT_CONTENT_SECTION_KIND_MAX_LENGTH = 80;
export const REPORT_CONTENT_TITLE_MAX_LENGTH = 120;
export const REPORT_CONTENT_BODY_MAX_LENGTH = 2000;
export const REPORT_CONTENT_MAX_DISPLAY_ORDER = 99;
export const REPORT_BUILDER_REASON_MAX_LENGTH = 1000;

export interface ReportContentBlockInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly reportVersionId: string;
  readonly sectionKind: string;
  readonly title: string;
  readonly body: string;
  readonly displayOrder: number;
  readonly provenance: ReportContentProvenance;
  readonly idempotencyKey: string;
}

export interface AddReportContentBlockResult {
  readonly blockId: string;
  readonly reportVersionId: string;
  readonly displayOrder: number;
  readonly checklistComplete: boolean;
  readonly isNew: boolean;
}

export interface ReportBuilderChecklistStatus {
  readonly complete: boolean;
  readonly ruleRegistered: boolean;
  readonly required: readonly string[];
  readonly present: readonly string[];
  readonly missing: readonly string[];
}

export interface ReportBuilderBlock {
  readonly blockId: string;
  readonly sectionKind: string;
  readonly title: string;
  readonly body: string;
  readonly displayOrder: number;
  readonly provenance: ReportContentProvenance;
}

export interface ReportBuilderPreview {
  readonly reportId: string;
  readonly reportNumber: string;
  readonly title: string;
  readonly disclosureClass: string;
  readonly status: string;
  readonly versionNumber: number;
  readonly versionId: string;
  readonly clinicName: string | null;
  readonly doctorName: string | null;
  readonly blocks: readonly ReportBuilderBlock[];
  readonly checklist: ReportBuilderChecklistStatus;
  readonly approvalReason: string | null;
  readonly supersedeReason: string | null;
}

export interface ReadReportBuilderPreviewInput {
  readonly reportId: string;
}

export interface ApproveBuiltReportInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly reportId: string;
  /** The exact version number the doctor reviewed; a mismatch rejects the approval. */
  readonly expectedVersionNumber: number;
  readonly reason: string;
  readonly idempotencyKey: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const provenanceSet = new Set<string>(REPORT_CONTENT_PROVENANCES);
const unsafeTextPattern = /[<>]/;
/** Mirrors the database plain-text guard: C0/C1 control characters are
 * never allowed in block text. Implemented over code points so no regex
 * control escapes are needed. */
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

function assertSafeText(value: string, name: string, maxLength: number): void {
  if (!value || value.length > maxLength) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  if (unsafeTextPattern.test(value) || hasControlChars(value)) {
    throw new DatabaseBoundaryError(`${name} must be plain text without markup.`);
  }
}

function assertReason(reason: string): void {
  if (!reason || !reason.trim() || reason.length > REPORT_BUILDER_REASON_MAX_LENGTH) {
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

/**
 * Escapes a plain-text value for embedding in an HTML context. The preview
 * projection already rejects markup at write and read time, so this is a
 * final encoding layer for non-React consumers; the React builder renders
 * validated plain text and never injects raw HTML.
 */
export function escapeHtml(value: string): string {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

/**
 * Adds one immutable plain-text content block to a report version through
 * the controlled database function. The version must be the report's
 * current draft version; the section vocabulary and AI/doctor separation
 * come from the registered checklist rule.
 */
export async function addReportContentBlock(
  tx: TenantTransaction,
  input: ReportContentBlockInput,
): Promise<AddReportContentBlockResult> {
  validateAuthority(input);
  assertUuid(input.reportVersionId, "reportVersionId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (
    !input.sectionKind ||
    input.sectionKind.length > REPORT_CONTENT_SECTION_KIND_MAX_LENGTH ||
    hasControlChars(input.sectionKind)
  ) {
    throw new DatabaseBoundaryError("sectionKind is invalid.");
  }
  assertSafeText(input.title, "title", REPORT_CONTENT_TITLE_MAX_LENGTH);
  assertSafeText(input.body, "body", REPORT_CONTENT_BODY_MAX_LENGTH);
  if (
    !Number.isInteger(input.displayOrder) ||
    input.displayOrder < 0 ||
    input.displayOrder > REPORT_CONTENT_MAX_DISPLAY_ORDER
  ) {
    throw new DatabaseBoundaryError("displayOrder is invalid.");
  }
  if (!provenanceSet.has(input.provenance)) {
    throw new DatabaseBoundaryError("provenance is invalid.");
  }

  try {
    const { rows } = await tx.query<{
      block_id: string;
      report_version_id: string;
      display_order: number;
      checklist_complete: boolean;
      is_new: boolean;
    }>(
      "select * from graftvision_private.add_report_content_block($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::text, $7::integer, $8::text, $9::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.reportVersionId,
        input.sectionKind,
        input.title,
        input.body,
        input.displayOrder,
        input.provenance,
        input.idempotencyKey,
      ],
    );

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.block_id) ||
      !uuidPattern.test(row.report_version_id) ||
      !Number.isInteger(row.display_order) ||
      row.display_order < 0 ||
      typeof row.checklist_complete !== "boolean" ||
      typeof row.is_new !== "boolean"
    ) {
      throw new DatabaseBoundaryError("Failed to add the report content block.");
    }
    return {
      blockId: row.block_id,
      reportVersionId: row.report_version_id,
      displayOrder: row.display_order,
      checklistComplete: row.checklist_complete,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to add the report content block.");
  }
}

interface BuilderPreviewJson {
  readonly report_id: string;
  readonly report_number: string;
  readonly title: string;
  readonly disclosure_class: string;
  readonly status: string;
  readonly version_number: number;
  readonly version_id: string;
  readonly clinic_branding_snapshot: { readonly clinic_name?: unknown } | null;
  readonly doctor_snapshot: { readonly external_identity_id?: unknown } | null;
  readonly blocks: readonly {
    readonly block_id: string;
    readonly section_kind: string;
    readonly title: string;
    readonly body: string;
    readonly display_order: number;
    readonly provenance: string;
  }[];
  readonly checklist: {
    readonly complete: unknown;
    readonly rule_registered: unknown;
    readonly required: unknown;
    readonly present: unknown;
    readonly missing: unknown;
  };
  readonly approval_reason: string | null;
  readonly supersede_reason: string | null;
}

function toStringArray(value: unknown): readonly string[] {
  if (!Array.isArray(value) || !value.every((item) => typeof item === "string")) {
    throw new DatabaseBoundaryError("Stored report preview is malformed.");
  }
  return value;
}

function toPreviewBlock(
  block: BuilderPreviewJson["blocks"][number],
  index: number,
): ReportBuilderBlock {
  if (
    !uuidPattern.test(block.block_id) ||
    typeof block.section_kind !== "string" ||
    !block.section_kind ||
    typeof block.title !== "string" ||
    !block.title ||
    typeof block.body !== "string" ||
    !block.body ||
    unsafeTextPattern.test(block.title) ||
    unsafeTextPattern.test(block.body) ||
    !Number.isInteger(block.display_order) ||
    block.display_order < 0 ||
    !provenanceSet.has(block.provenance)
  ) {
    throw new DatabaseBoundaryError(`Stored report preview block ${index} is malformed.`);
  }
  return {
    blockId: block.block_id,
    sectionKind: block.section_kind,
    title: block.title,
    body: block.body,
    displayOrder: block.display_order,
    provenance: block.provenance as ReportContentProvenance,
  };
}

function toChecklistStatus(
  checklist: BuilderPreviewJson["checklist"],
): ReportBuilderChecklistStatus {
  if (typeof checklist.complete !== "boolean" || typeof checklist.rule_registered !== "boolean") {
    throw new DatabaseBoundaryError("Stored report preview checklist is malformed.");
  }
  return {
    complete: checklist.complete,
    ruleRegistered: checklist.rule_registered,
    required: toStringArray(checklist.required),
    present: toStringArray(checklist.present),
    missing: toStringArray(checklist.missing),
  };
}

/**
 * Server-side sanitized preview projection for the current report version:
 * report meta, pinned snapshots, blocks in display order, and checklist
 * status. Every text field is validated â no raw HTML can leave through
 * this projection.
 */
export async function readReportBuilderPreview(
  tx: TenantTransaction,
  input: ReadReportBuilderPreviewInput,
): Promise<ReportBuilderPreview | null> {
  assertUuid(input.reportId, "reportId");

  try {
    const { rows } = await tx.query<{ preview: BuilderPreviewJson | null }>(
      "select graftvision_private.read_report_builder_preview($1::uuid) as preview",
      [input.reportId],
    );

    const preview = rows[0]?.preview;
    if (!preview) {
      return null;
    }
    if (
      !uuidPattern.test(preview.report_id) ||
      !/^GV-RPT-[0-9]{6}$/.test(preview.report_number) ||
      !preview.title ||
      !preview.disclosure_class ||
      !preview.status ||
      !Number.isInteger(preview.version_number) ||
      preview.version_number < 1 ||
      !uuidPattern.test(preview.version_id) ||
      !Array.isArray(preview.blocks)
    ) {
      throw new DatabaseBoundaryError("Stored report preview is malformed.");
    }

    const clinicName = preview.clinic_branding_snapshot?.clinic_name;
    const doctorName = preview.doctor_snapshot?.external_identity_id;

    return {
      reportId: preview.report_id,
      reportNumber: preview.report_number,
      title: preview.title,
      disclosureClass: preview.disclosure_class,
      status: preview.status,
      versionNumber: preview.version_number,
      versionId: preview.version_id,
      clinicName: typeof clinicName === "string" ? clinicName : null,
      doctorName: typeof doctorName === "string" ? doctorName : null,
      blocks: preview.blocks.map(toPreviewBlock),
      checklist: toChecklistStatus(preview.checklist),
      approvalReason: preview.approval_reason,
      supersedeReason: preview.supersede_reason,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the report preview.");
  }
}

/**
 * Approves the exact version the doctor reviewed. The boundary first reads
 * the current version and rejects a stale expected version before the
 * database call; the controlled function then independently requires a
 * checklist-complete version with pinned snapshots for versions that carry
 * builder content blocks, and records the exact version number on the
 * approval.
 */
export async function approveBuiltReport(
  tx: TenantTransaction,
  input: ApproveBuiltReportInput,
): Promise<ReportTransitionResult> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertReason(input.reason);
  if (!Number.isInteger(input.expectedVersionNumber) || input.expectedVersionNumber < 1) {
    throw new DatabaseBoundaryError("expectedVersionNumber is invalid.");
  }

  const current = await readReport(tx, { reportId: input.reportId });
  if (!current) {
    throw new DatabaseBoundaryError("Report not found.");
  }
  if (current.versionNumber !== input.expectedVersionNumber) {
    throw new DatabaseBoundaryError(
      "The report version changed since it was reviewed; approval rejected.",
    );
  }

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

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.report_id) ||
      row.status !== "approved" ||
      row.version_number !== input.expectedVersionNumber
    ) {
      throw new DatabaseBoundaryError("Failed to approve the built report.");
    }
    return {
      reportId: row.report_id,
      status: "approved",
      versionNumber: row.version_number,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to approve the built report.");
  }
}
