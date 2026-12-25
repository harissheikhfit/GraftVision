import "server-only";

/**
 * REPORT-006 report security gates.
 *
 * Defense-in-depth predicates mirroring the database gates so the app layer
 * never presents a share or render affordance the database would refuse.
 * The database remains the authoritative enforcer; these predicates exist to
 * keep the UI honest, not to authorize anything.
 *
 * Clinical gate: AI/system content stays structurally separate; doctors make
 * all formal clinical decisions.
 */

export const REPORT_SHARE_ELIGIBLE_STATUS = "approved";
export const REPORT_SHARE_ELIGIBLE_DISCLOSURE_CLASS = "patient_safe";

export interface ShareEligibleReportInput {
  readonly status: string;
  readonly disclosureClass: string;
}

/**
 * Mirrors the REPORT-004 creation gate: only approved patient_safe reports
 * may cross a share link. Internal content never qualifies.
 */
export function isShareEligibleReport(input: ShareEligibleReportInput): boolean {
  return (
    input.status === REPORT_SHARE_ELIGIBLE_STATUS &&
    input.disclosureClass === REPORT_SHARE_ELIGIBLE_DISCLOSURE_CLASS
  );
}

export interface PdfRenderEligibleReportInput {
  readonly status: string;
}

/** Mirrors the REPORT-003 gate: PDFs render only from approved reports. */
export function isPdfRenderEligibleReport(input: PdfRenderEligibleReportInput): boolean {
  return input.status === REPORT_SHARE_ELIGIBLE_STATUS;
}

/**
 * The fixed redeem contract: share links resolve to identifiers and counters
 * only. No title, no sources, no clinical content may ever cross a link.
 * Must stay in sync with redeem_report_share's RETURNS TABLE list.
 */
export const REPORT_SHARE_REDEEM_COLUMNS = [
  "share_id",
  "report_id",
  "report_version_id",
  "report_number",
  "version_number",
  "downloads_remaining",
] as const;

export type ReportShareRedeemColumn = (typeof REPORT_SHARE_REDEEM_COLUMNS)[number];

/** Share audit metadata must never carry a recipient label or content. */
export const REPORT_SHARE_AUDIT_FORBIDDEN_KEYS = ["recipient_label"] as const;

export function hasForbiddenShareAuditKey(metadata: Record<string, unknown>): boolean {
  return REPORT_SHARE_AUDIT_FORBIDDEN_KEYS.some((key) => key in metadata);
}

/** Roles permitted to resolve clinical report content: doctors only. */
export const REPORT_CLINICAL_READER_ROLES = ["DOCTOR"] as const;

export function canReadClinicalReport(roleCode: string): boolean {
  return (REPORT_CLINICAL_READER_ROLES as readonly string[]).includes(roleCode);
}
