import type {
  AiPlanningDecision,
  AiPlanningProposalKind,
  AiPlanningProposalStatus,
  AiPlanningProvenance,
} from "@graftvision/database";

/**
 * Pure report composer for AI-assisted planning (AI-PLAN-006). No React, no
 * I/O: it structurally separates the AI proposal summary (provisional) from
 * the doctor record. AI-suggested values never appear in `doctorSection`
 * except inside explicit correction rows ("AI proposed X → doctor set Y");
 * the approval record appears only in `doctorSection`.
 *
 * Provisional label strings below mirror the single source of truth in
 * `@graftvision/database` (`AI_SUGGESTION_BADGE`, `PRELIMINARY_RANGE_NOTE`,
 * `ILLUSTRATIVE_SUGGESTION_NOTE`). They are copied here — not value-imported —
 * because the database package is server-only and this module is consumed by
 * client bundles. Keep the strings in sync with
 * `packages/database/src/ai-planning/labels.ts`.
 */
const AI_SUGGESTION_BADGE_TEXT = "AI suggestion — provisional, doctor review required";
const PRELIMINARY_RANGE_NOTE_TEXT =
  "Preliminary estimate range — doctor review required before clinical use.";
const ILLUSTRATIVE_SUGGESTION_NOTE_TEXT = "Illustrative suggestion — not a prediction of outcome.";

export const AI_PLANNING_REPORT_AI_HEADING =
  "AI proposal summary (provisional — not clinical)" as const;
export const AI_PLANNING_REPORT_DOCTOR_HEADING = "Doctor record" as const;

export interface AiPlanningReportItemInput {
  readonly itemId: string;
  readonly label: string;
  readonly valueMin: number | null;
  readonly valueMax: number | null;
  readonly unitCode: string | null;
  readonly displayNote: string;
}

export interface AiPlanningReportOverlayInput {
  readonly zoneKind: string;
  readonly label: string;
  readonly color: string;
  readonly sourceNote: string;
}

export interface AiPlanningReportDecisionInput {
  readonly decision: AiPlanningDecision;
  readonly reason: string;
  readonly decidedBy: string;
  readonly decidedAt: string;
  readonly modifiedValues?: Record<string, unknown> | null;
}

export interface AiPlanningReportApprovalInput {
  readonly status: string;
  readonly approver: string;
  readonly decidedAt: string;
  readonly reason?: string | null;
}

export interface AiPlanningReportInput {
  readonly proposal: {
    readonly id: string;
    readonly kind: AiPlanningProposalKind;
    readonly status: AiPlanningProposalStatus;
    readonly assumptions: Record<string, unknown>;
    readonly provenance: AiPlanningProvenance;
  };
  readonly items: readonly AiPlanningReportItemInput[];
  readonly overlays?: readonly AiPlanningReportOverlayInput[];
  readonly decision: AiPlanningReportDecisionInput | null;
  readonly approvalRecord?: AiPlanningReportApprovalInput | null;
}

export interface AiPlanningReportSuggestedItem {
  readonly itemId: string;
  readonly label: string;
  readonly valueMin: number | null;
  readonly valueMax: number | null;
  readonly unitCode: string | null;
  readonly displayNote: string;
  /** Always true in the AI section: these numbers are suggestions, not clinical values. */
  readonly provisional: true;
}

export interface AiPlanningReportAiSection {
  readonly heading: typeof AI_PLANNING_REPORT_AI_HEADING;
  readonly badge: string;
  readonly note: string;
  readonly proposalId: string;
  readonly kind: AiPlanningProposalKind;
  readonly status: AiPlanningProposalStatus;
  readonly suggestedItems: readonly AiPlanningReportSuggestedItem[];
  readonly suggestedOverlays: readonly AiPlanningReportOverlayInput[];
  readonly assumptions: Record<string, unknown>;
  readonly provenance: AiPlanningProvenance;
}

/** One explicit correction row: "AI proposed X → doctor set Y". */
export interface AiPlanningReportCorrectionRow {
  readonly field: string;
  readonly aiValue: unknown;
  readonly doctorValue: unknown;
}

export interface AiPlanningReportDoctorSection {
  readonly heading: typeof AI_PLANNING_REPORT_DOCTOR_HEADING;
  readonly decision: {
    readonly decision: AiPlanningDecision;
    readonly reason: string;
    readonly decidedBy: string;
    readonly decidedAt: string;
  } | null;
  /**
   * Explicit correction rows. This is the ONLY place in the doctor section
   * where AI-suggested values may appear, always paired with the doctor's
   * replacement value.
   */
  readonly correctionRows: readonly AiPlanningReportCorrectionRow[];
  /**
   * Final values the doctor stands behind. For `modified` decisions these are
   * the doctor's replacement values (never raw AI numbers); for `accepted`
   * the section records adoption-by-reference without duplicating AI values.
   */
  readonly finalValues: Record<string, unknown> | null;
  /** The APPROVAL-002 approval record, when the plan was formally approved. */
  readonly approvalRecord: AiPlanningReportApprovalInput | null;
}

export interface AiPlanningReport {
  readonly aiSection: AiPlanningReportAiSection;
  readonly doctorSection: AiPlanningReportDoctorSection;
}

function isPairedCorrection(value: unknown): value is { aiValue: unknown; doctorValue: unknown } {
  return (
    typeof value === "object" && value !== null && "aiValue" in value && "doctorValue" in value
  );
}

function toCorrectionRows(
  modifiedValues: Record<string, unknown> | null | undefined,
): AiPlanningReportCorrectionRow[] {
  if (!modifiedValues) {
    return [];
  }
  return Object.entries(modifiedValues).map(([field, value]) => {
    if (isPairedCorrection(value)) {
      return { aiValue: value.aiValue, doctorValue: value.doctorValue, field };
    }
    return { aiValue: null, doctorValue: value, field };
  });
}

function toFinalValues(
  decision: AiPlanningReportDecisionInput | null,
  correctionRows: readonly AiPlanningReportCorrectionRow[],
): Record<string, unknown> | null {
  if (decision === null) {
    return null;
  }
  if (decision.decision === "rejected") {
    return null;
  }
  if (decision.decision === "modified") {
    return Object.fromEntries(correctionRows.map((row) => [row.field, row.doctorValue]));
  }
  // Accepted: the doctor adopted the suggestion. Record adoption by reference
  // so AI numbers are not duplicated into the doctor's record.
  return { adoptedAsSuggested: true };
}

export function composeAiPlanningReport(input: AiPlanningReportInput): AiPlanningReport {
  const note =
    input.proposal.kind === "hairline_suggestion"
      ? ILLUSTRATIVE_SUGGESTION_NOTE_TEXT
      : PRELIMINARY_RANGE_NOTE_TEXT;

  const aiSection: AiPlanningReportAiSection = {
    assumptions: { ...input.proposal.assumptions },
    badge: AI_SUGGESTION_BADGE_TEXT,
    heading: AI_PLANNING_REPORT_AI_HEADING,
    kind: input.proposal.kind,
    note,
    proposalId: input.proposal.id,
    provenance: { ...input.proposal.provenance },
    status: input.proposal.status,
    suggestedItems: input.items.map((item) => ({
      displayNote: item.displayNote,
      itemId: item.itemId,
      label: item.label,
      provisional: true as const,
      unitCode: item.unitCode,
      valueMax: item.valueMax,
      valueMin: item.valueMin,
    })),
    suggestedOverlays: (input.overlays ?? []).map((overlay) => ({ ...overlay })),
  };

  const correctionRows = toCorrectionRows(input.decision?.modifiedValues);
  const doctorSection: AiPlanningReportDoctorSection = {
    approvalRecord: input.approvalRecord ? { ...input.approvalRecord } : null,
    correctionRows,
    decision: input.decision
      ? {
          decidedAt: input.decision.decidedAt,
          decidedBy: input.decision.decidedBy,
          decision: input.decision.decision,
          reason: input.decision.reason,
        }
      : null,
    finalValues: toFinalValues(input.decision, correctionRows),
    heading: AI_PLANNING_REPORT_DOCTOR_HEADING,
  };

  return { aiSection, doctorSection };
}
