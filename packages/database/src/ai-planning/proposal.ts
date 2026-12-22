import "server-only";

import { createHash } from "node:crypto";

import { saveMeasurement } from "../measurement";
import { saveModelCurve, type CurveControlPoint } from "../model-annotation";
import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import type {
  AiPlanningDecision,
  AiPlanningProposalKind,
  AiPlanningProposalStatus,
  AiPlanningProvenance,
} from "./types";

/**
 * Boundary for the AI-assisted planning proposal ledger (docs/AI_ASSISTED_PLANNING.md).
 *
 * Orchestration only: the pure calculation library (estimators, labels) is
 * never imported here. Proposals are always provisional; a recorded doctor
 * decision is required before import, and import writes preliminary
 * measurements and draft curves only.
 */

export const AI_PLANNING_PROPOSAL_KINDS = [
  "graft_estimate",
  "donor_assessment",
  "hairline_suggestion",
] as const;

export const AI_PLANNING_PROPOSAL_STATUSES = [
  "proposed",
  "accepted",
  "modified",
  "rejected",
  "imported",
  "superseded",
] as const;

export const AI_PLANNING_DECISIONS = ["accepted", "rejected", "modified"] as const;

export const AI_PLANNING_ZONE_KINDS = [
  "donor_area",
  "implantation_area",
  "front_hairline",
] as const;

export type AiPlanningZoneKind = (typeof AI_PLANNING_ZONE_KINDS)[number];

/** Canonical overlay colors: clinical language, derived server-side, never client-chosen. */
export const AI_PLANNING_ZONE_COLORS: Record<AiPlanningZoneKind, string> = {
  donor_area: "#2F9E44",
  implantation_area: "#1C7ED6",
  front_hairline: "#F08C00",
};

const proposalKindSet = new Set<string>(AI_PLANNING_PROPOSAL_KINDS);
const proposalStatusSet = new Set<string>(AI_PLANNING_PROPOSAL_STATUSES);
const decisionSet = new Set<string>(AI_PLANNING_DECISIONS);
const zoneKindSet = new Set<string>(AI_PLANNING_ZONE_KINDS);

export interface AiPlanningActorContext {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly clinicId: string;
}

export interface AiPlanningProposalItemInput {
  readonly itemKind: string;
  readonly label: string;
  readonly valueMin?: number | null;
  readonly valueMax?: number | null;
  readonly unitCode?: string;
  readonly curvePoints?: CurveControlPoint[];
  readonly displayNote: string;
}

export interface AiPlanningZoneOverlayInput {
  readonly zoneKind: AiPlanningZoneKind;
  readonly label: string;
  readonly boundaryPoints: CurveControlPoint[];
  readonly sourceNote: string;
}

export interface ProposeAiPlanningInput extends AiPlanningActorContext {
  readonly consultationId: string;
  readonly patientId?: string;
  readonly kind: AiPlanningProposalKind;
  readonly assumptions: Record<string, unknown>;
  readonly provenance: AiPlanningProvenance;
  readonly inputRef: Record<string, unknown>;
  readonly items: AiPlanningProposalItemInput[];
  readonly overlays?: AiPlanningZoneOverlayInput[];
  readonly idempotencyKey: string;
}

export interface DecideAiPlanningProposalInput {
  readonly applicationSessionId: string;
  readonly clinicId: string;
  readonly proposalId: string;
  readonly decision: AiPlanningDecision;
  readonly decisionReason?: string;
  readonly modifiedValues?: Record<string, unknown>;
  readonly idempotencyKey: string;
}

export interface ImportAiPlanningProposalInput extends AiPlanningActorContext {
  readonly proposalId: string;
  readonly consultationId: string;
  readonly regionVersionIds?: string[];
  readonly annotationPackageId?: string;
  readonly expectedPackageRevision?: number;
  readonly expectedPointerRevision?: number;
  readonly idempotencyKey: string;
}

export interface ReadAiPlanningProposalInput extends AiPlanningActorContext {
  readonly proposalId: string;
}

export interface AiPlanningProposalItem {
  readonly itemId: string;
  readonly itemKind: string;
  readonly label: string;
  readonly valueMin: number | null;
  readonly valueMax: number | null;
  readonly unitCode: string | null;
  readonly curvePoints: CurveControlPoint[] | null;
  readonly displayNote: string;
}

export interface AiPlanningProposalDecisionRecord {
  readonly decisionId: string;
  readonly decision: AiPlanningDecision;
  readonly decidedByProvider: string;
  readonly decisionReason: string | null;
  readonly modifiedValues: Record<string, unknown> | null;
  readonly decidedAt: string;
}

export interface AiPlanningProposalImportRecord {
  readonly importId: string;
  readonly importedMeasurementVersionIds: string[];
  readonly importedCurveVersionIds: string[];
  readonly importedAt: string;
}

export interface AiPlanningZoneOverlay {
  readonly overlayId: string;
  readonly zoneKind: AiPlanningZoneKind;
  readonly label: string;
  readonly color: string;
  readonly opacity: number;
  readonly boundaryPoints: CurveControlPoint[];
  readonly sourceNote: string;
}

export interface RecordAiPlanningFeedbackInput extends AiPlanningActorContext {
  readonly consultationId: string;
  readonly proposalId: string;
  readonly itemId?: string;
  readonly fieldName: string;
  readonly aiValue: unknown;
  readonly doctorValue: unknown;
  readonly idempotencyKey: string;
}

export interface RecordAiPlanningFeedbackResult {
  readonly feedbackId: string;
  readonly isNew: boolean;
}

export interface SupersedeAiPlanningProposalInput extends AiPlanningActorContext {
  readonly proposalId: string;
  readonly supersedingProposalId: string;
  readonly idempotencyKey: string;
}

export interface SupersedeAiPlanningProposalResult {
  readonly proposalId: string;
  readonly status: AiPlanningProposalStatus;
  readonly isNew: boolean;
}

export interface AiPlanningProposal {
  readonly proposalId: string;
  readonly clinicId: string;
  readonly consultationId: string;
  readonly patientId: string | null;
  readonly kind: AiPlanningProposalKind;
  readonly status: AiPlanningProposalStatus;
  readonly assumptions: Record<string, unknown>;
  readonly provenance: AiPlanningProvenance;
  readonly inputRef: Record<string, unknown>;
  readonly createdAt: string;
  readonly items: AiPlanningProposalItem[];
  readonly decision: AiPlanningProposalDecisionRecord | null;
  readonly importRecord: AiPlanningProposalImportRecord | null;
  readonly overlays: AiPlanningZoneOverlay[];
}

export interface ProposeAiPlanningResult {
  readonly proposalId: string;
  readonly status: AiPlanningProposalStatus;
  readonly isNew: boolean;
}

export interface DecideAiPlanningProposalResult {
  readonly proposalId: string;
  readonly status: AiPlanningProposalStatus;
  readonly isNew: boolean;
}

export interface ImportAiPlanningProposalResult {
  readonly proposalId: string;
  readonly status: AiPlanningProposalStatus;
  readonly isNew: boolean;
  readonly importedMeasurementVersionIds: string[];
  readonly importedCurveVersionIds: string[];
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertOptionalUuid(value: string | undefined, name: string): void {
  if (value !== undefined) {
    assertUuid(value, name);
  }
}

function assertActorContext(input: AiPlanningActorContext): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.clinicId, "clinicId");
}

function assertIdempotencyKey(value: string): void {
  assertUuid(value, "idempotencyKey");
}

function assertProposalKind(value: string): AiPlanningProposalKind {
  if (!proposalKindSet.has(value)) {
    throw new DatabaseBoundaryError("kind is invalid.");
  }
  return value as AiPlanningProposalKind;
}

function assertDecision(value: string): AiPlanningDecision {
  if (!decisionSet.has(value)) {
    throw new DatabaseBoundaryError("decision is invalid.");
  }
  return value as AiPlanningDecision;
}

function assertProposalStatus(value: string): AiPlanningProposalStatus {
  if (!proposalStatusSet.has(value)) {
    throw new DatabaseBoundaryError("The proposal result status is invalid.");
  }
  return value as AiPlanningProposalStatus;
}

function assertNonEmptyString(value: string, name: string): void {
  if (value.trim().length === 0) {
    throw new DatabaseBoundaryError(`${name} is required.`);
  }
}

function assertDecisionReason(value: string | undefined, name: string): string | null {
  if (value === undefined) {
    return null;
  }
  const trimmed = value.trim();
  if (trimmed.length === 0 || trimmed.length > 2000) {
    throw new DatabaseBoundaryError(`${name} must be between 1 and 2000 characters.`);
  }
  return trimmed;
}

function assertFiniteNonNegative(value: number | null | undefined, name: string): void {
  if (value === undefined || value === null) {
    return;
  }
  if (!Number.isFinite(value) || value < 0) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

function assertCurvePoints(value: CurveControlPoint[] | undefined, name: string): void {
  if (value === undefined) {
    return;
  }
  if (!Array.isArray(value) || value.length === 0) {
    throw new DatabaseBoundaryError(`${name} must be a non-empty array.`);
  }
  for (const [index, point] of value.entries()) {
    if (
      typeof point.id !== "string" ||
      !Number.isInteger(point.order_index) ||
      !Number.isFinite(point.x) ||
      !Number.isFinite(point.y) ||
      !Number.isFinite(point.z)
    ) {
      throw new DatabaseBoundaryError(`${name}[${index}] is invalid.`);
    }
  }
}

function assertProposalItem(item: AiPlanningProposalItemInput, index: number): void {
  const name = `items[${index}]`;
  assertNonEmptyString(item.itemKind, `${name}.itemKind`);
  assertNonEmptyString(item.label, `${name}.label`);
  assertNonEmptyString(item.displayNote, `${name}.displayNote`);
  assertFiniteNonNegative(item.valueMin, `${name}.valueMin`);
  assertFiniteNonNegative(item.valueMax, `${name}.valueMax`);
  if (
    item.valueMin !== undefined &&
    item.valueMin !== null &&
    item.valueMax !== undefined &&
    item.valueMax !== null &&
    item.valueMin > item.valueMax
  ) {
    throw new DatabaseBoundaryError(`${name}.valueMin must not exceed valueMax.`);
  }
  assertCurvePoints(item.curvePoints, `${name}.curvePoints`);
}

function assertZoneKind(value: string): AiPlanningZoneKind {
  if (!zoneKindSet.has(value)) {
    throw new DatabaseBoundaryError("zoneKind is invalid.");
  }
  return value as AiPlanningZoneKind;
}

function assertZoneOverlay(overlay: AiPlanningZoneOverlayInput, index: number): void {
  const name = `overlays[${index}]`;
  assertZoneKind(overlay.zoneKind);
  assertNonEmptyString(overlay.label, `${name}.label`);
  assertNonEmptyString(overlay.sourceNote, `${name}.sourceNote`);
  if (!Array.isArray(overlay.boundaryPoints) || overlay.boundaryPoints.length < 3) {
    throw new DatabaseBoundaryError(`${name}.boundaryPoints must contain at least 3 points.`);
  }
  assertCurvePoints(overlay.boundaryPoints, `${name}.boundaryPoints`);
}

function toPlainJson(value: unknown): string {
  return JSON.stringify(value ?? null);
}

/** Deterministic per-item idempotency keys derived from the import-level key. */
function deriveIdempotencyKey(baseKey: string, namespace: string, index: number): string {
  const hex = createHash("sha256").update(`${baseKey}:${namespace}:${index}`, "utf8").digest("hex");
  return (
    `${hex.slice(0, 8)}-${hex.slice(8, 12)}-5${hex.slice(13, 16)}` +
    `-a${hex.slice(17, 20)}-${hex.slice(20, 32)}`
  );
}

interface ProposalResultRow {
  readonly proposal_id: string;
  readonly proposal_status: string;
  readonly is_new: boolean;
}

function toProposeResult(row: ProposalResultRow | undefined): ProposeAiPlanningResult {
  if (!row || !uuidPattern.test(row.proposal_id)) {
    throw new DatabaseBoundaryError("Failed to propose the AI planning proposal.");
  }
  return {
    proposalId: row.proposal_id,
    status: assertProposalStatus(row.proposal_status),
    isNew: row.is_new,
  };
}

function toDecideResult(row: ProposalResultRow | undefined): DecideAiPlanningProposalResult {
  if (!row || !uuidPattern.test(row.proposal_id)) {
    throw new DatabaseBoundaryError("Failed to decide the AI planning proposal.");
  }
  return {
    proposalId: row.proposal_id,
    status: assertProposalStatus(row.proposal_status),
    isNew: row.is_new,
  };
}

export async function proposeAiPlanning(
  transaction: TenantTransaction,
  input: ProposeAiPlanningInput,
): Promise<ProposeAiPlanningResult> {
  assertActorContext(input);
  assertUuid(input.consultationId, "consultationId");
  assertOptionalUuid(input.patientId, "patientId");
  const kind = assertProposalKind(input.kind);
  if (typeof input.assumptions !== "object" || input.assumptions === null) {
    throw new DatabaseBoundaryError("assumptions must be an object.");
  }
  if (typeof input.inputRef !== "object" || input.inputRef === null) {
    throw new DatabaseBoundaryError("inputRef must be an object.");
  }
  if (!Array.isArray(input.items) || input.items.length === 0) {
    throw new DatabaseBoundaryError("items must be a non-empty array.");
  }
  input.items.forEach(assertProposalItem);
  if (input.overlays !== undefined) {
    if (!Array.isArray(input.overlays)) {
      throw new DatabaseBoundaryError("overlays must be an array.");
    }
    input.overlays.forEach(assertZoneOverlay);
  }
  assertIdempotencyKey(input.idempotencyKey);

  const itemsJson = input.items.map((item) => ({
    item_kind: item.itemKind,
    label: item.label,
    value_min: item.valueMin ?? null,
    value_max: item.valueMax ?? null,
    unit_code: item.unitCode ?? null,
    curve_points: item.curvePoints ?? null,
    display_note: item.displayNote,
  }));

  // Colors are derived server-side from zone kind — client color is never trusted.
  const overlaysJson = (input.overlays ?? []).map((overlay) => ({
    zone_kind: overlay.zoneKind,
    label: overlay.label,
    boundary_points: overlay.boundaryPoints,
    source_note: overlay.sourceNote,
  }));

  try {
    const result = await transaction.query<ProposalResultRow>(
      `select proposal_id, proposal_status, is_new from graftvision_private.propose_ai_planning(
        $1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, $6::text,
        $7::jsonb, $8::jsonb, $9::jsonb, $10::jsonb, $11::jsonb, $12::uuid
      )`,
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.consultationId,
        input.patientId ?? null,
        kind,
        toPlainJson(input.assumptions),
        toPlainJson(input.provenance),
        toPlainJson(input.inputRef),
        toPlainJson(itemsJson),
        toPlainJson(overlaysJson),
        input.idempotencyKey,
      ],
    );

    return toProposeResult(result.rows[0]);
  } catch {
    throw new DatabaseBoundaryError("Failed to propose the AI planning proposal.");
  }
}

export async function decideAiPlanningProposal(
  transaction: TenantTransaction,
  input: DecideAiPlanningProposalInput,
): Promise<DecideAiPlanningProposalResult> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.clinicId, "clinicId");
  assertUuid(input.proposalId, "proposalId");
  const decision = assertDecision(input.decision);
  const decisionReason = assertDecisionReason(input.decisionReason, "decisionReason");
  if ((decision === "rejected" || decision === "modified") && decisionReason === null) {
    throw new DatabaseBoundaryError(
      "decisionReason is required for rejected or modified decisions.",
    );
  }
  if (
    input.modifiedValues !== undefined &&
    (typeof input.modifiedValues !== "object" || input.modifiedValues === null)
  ) {
    throw new DatabaseBoundaryError("modifiedValues must be an object.");
  }
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<ProposalResultRow>(
      `select proposal_id, proposal_status, is_new from graftvision_private.decide_ai_planning_proposal(
        $1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::jsonb, $7::uuid
      )`,
      [
        input.applicationSessionId,
        input.clinicId,
        input.proposalId,
        decision,
        decisionReason,
        input.modifiedValues === undefined ? null : toPlainJson(input.modifiedValues),
        input.idempotencyKey,
      ],
    );

    return toDecideResult(result.rows[0]);
  } catch {
    throw new DatabaseBoundaryError("Failed to decide the AI planning proposal.");
  }
}

function assertRecord(value: unknown, name: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  return value as Record<string, unknown>;
}

function assertStringField(record: Record<string, unknown>, field: string, name: string): string {
  const value = record[field];
  if (typeof value !== "string") {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  return value;
}

function assertNullableStringField(
  record: Record<string, unknown>,
  field: string,
  name: string,
): string | null {
  const value = record[field];
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value !== "string") {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  return value;
}

function assertUuidField(record: Record<string, unknown>, field: string, name: string): string {
  const value = assertStringField(record, field, name);
  assertUuid(value, name);
  return value;
}

function assertNullableUuidField(
  record: Record<string, unknown>,
  field: string,
  name: string,
): string | null {
  const value = assertNullableStringField(record, field, name);
  if (value !== null) {
    assertUuid(value, name);
  }
  return value;
}

function assertNullableNumberField(
  record: Record<string, unknown>,
  field: string,
  name: string,
): number | null {
  const value = record[field];
  if (value === null || value === undefined) {
    return null;
  }
  const numeric = typeof value === "string" ? Number(value) : value;
  if (typeof numeric !== "number" || !Number.isFinite(numeric)) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  return numeric;
}

function assertCurvePoint(value: unknown, name: string): CurveControlPoint {
  const record = assertRecord(value, name);
  const id = assertStringField(record, "id", `${name}.id`);
  const orderIndex = record["order_index"];
  const x = record["x"];
  const y = record["y"];
  const z = record["z"];
  if (
    typeof orderIndex !== "number" ||
    !Number.isInteger(orderIndex) ||
    typeof x !== "number" ||
    typeof y !== "number" ||
    typeof z !== "number" ||
    !Number.isFinite(x) ||
    !Number.isFinite(y) ||
    !Number.isFinite(z)
  ) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  return { id, order_index: orderIndex, x, y, z };
}

function assertUuidArray(value: unknown, name: string): string[] {
  if (!Array.isArray(value)) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  for (const [index, entry] of value.entries()) {
    if (typeof entry !== "string" || !uuidPattern.test(entry)) {
      throw new DatabaseBoundaryError(`${name}[${index}] is invalid.`);
    }
  }
  return value as string[];
}

function toProposalOverlay(value: unknown): AiPlanningZoneOverlay {
  const record = assertRecord(value, "overlay");
  const rawPoints = record["boundary_points"];
  if (!Array.isArray(rawPoints) || rawPoints.length < 3) {
    throw new DatabaseBoundaryError("overlay.boundaryPoints is invalid.");
  }
  const zoneKind = assertZoneKind(assertStringField(record, "zone_kind", "overlay.zoneKind"));
  const color = assertStringField(record, "color", "overlay.color");
  if (AI_PLANNING_ZONE_COLORS[zoneKind] !== color) {
    throw new DatabaseBoundaryError("overlay.color does not match the canonical zone color.");
  }
  const opacity = record["opacity"];
  const opacityNumeric = typeof opacity === "string" ? Number(opacity) : opacity;
  if (
    typeof opacityNumeric !== "number" ||
    !Number.isFinite(opacityNumeric) ||
    opacityNumeric <= 0 ||
    opacityNumeric > 1
  ) {
    throw new DatabaseBoundaryError("overlay.opacity is invalid.");
  }
  return {
    overlayId: assertUuidField(record, "id", "overlay.id"),
    zoneKind,
    label: assertStringField(record, "label", "overlay.label"),
    color,
    opacity: opacityNumeric,
    boundaryPoints: rawPoints.map((point, index) =>
      assertCurvePoint(point, `overlay.boundaryPoints[${index}]`),
    ),
    sourceNote: assertStringField(record, "source_note", "overlay.sourceNote"),
  };
}

function toProposalItem(value: unknown): AiPlanningProposalItem {
  const record = assertRecord(value, "item");
  const rawCurvePoints = record["curve_points"];
  return {
    itemId: assertUuidField(record, "id", "item.id"),
    itemKind: assertStringField(record, "item_kind", "item.itemKind"),
    label: assertStringField(record, "label", "item.label"),
    valueMin: assertNullableNumberField(record, "value_min", "item.valueMin"),
    valueMax: assertNullableNumberField(record, "value_max", "item.valueMax"),
    unitCode: assertNullableStringField(record, "unit_code", "item.unitCode"),
    curvePoints:
      rawCurvePoints === null || rawCurvePoints === undefined
        ? null
        : (rawCurvePoints as unknown[]).map((point, index) =>
            assertCurvePoint(point, `item.curvePoints[${index}]`),
          ),
    displayNote: assertStringField(record, "display_note", "item.displayNote"),
  };
}

function toProposalDecision(value: unknown): AiPlanningProposalDecisionRecord | null {
  if (value === null || value === undefined) {
    return null;
  }
  const record = assertRecord(value, "decision");
  const modifiedValues = record["modified_values"];
  return {
    decisionId: assertUuidField(record, "id", "decision.id"),
    decision: assertDecision(assertStringField(record, "decision", "decision.decision")),
    decidedByProvider: assertUuidField(record, "decided_by_provider", "decision.decidedByProvider"),
    decisionReason: assertNullableStringField(record, "decision_reason", "decision.decisionReason"),
    modifiedValues:
      modifiedValues === null || modifiedValues === undefined
        ? null
        : assertRecord(modifiedValues, "decision.modifiedValues"),
    decidedAt: assertStringField(record, "decided_at", "decision.decidedAt"),
  };
}

function toProposalImport(value: unknown): AiPlanningProposalImportRecord | null {
  if (value === null || value === undefined) {
    return null;
  }
  const record = assertRecord(value, "import");
  return {
    importId: assertUuidField(record, "id", "import.id"),
    importedMeasurementVersionIds: assertUuidArray(
      record["imported_measurement_version_ids"],
      "import.importedMeasurementVersionIds",
    ),
    importedCurveVersionIds: assertUuidArray(
      record["imported_curve_version_ids"],
      "import.importedCurveVersionIds",
    ),
    importedAt: assertStringField(record, "imported_at", "import.importedAt"),
  };
}

function toProposal(value: unknown): AiPlanningProposal {
  const envelope = assertRecord(value, "proposal envelope");
  const proposal = assertRecord(envelope["proposal"], "proposal");
  const rawItems = envelope["items"];
  if (!Array.isArray(rawItems)) {
    throw new DatabaseBoundaryError("proposal items are invalid.");
  }
  const provenance = assertRecord(
    proposal["provenance"],
    "proposal.provenance",
  ) as unknown as AiPlanningProvenance;
  const rawOverlays = envelope["overlays"];
  if (!Array.isArray(rawOverlays)) {
    throw new DatabaseBoundaryError("proposal overlays are invalid.");
  }
  return {
    proposalId: assertUuidField(proposal, "id", "proposal.id"),
    clinicId: assertUuidField(proposal, "clinic_id", "proposal.clinicId"),
    consultationId: assertUuidField(proposal, "consultation_id", "proposal.consultationId"),
    patientId: assertNullableUuidField(proposal, "patient_id", "proposal.patientId"),
    kind: assertProposalKind(assertStringField(proposal, "kind", "proposal.kind")),
    status: assertProposalStatus(assertStringField(proposal, "status", "proposal.status")),
    assumptions: assertRecord(proposal["assumptions"], "proposal.assumptions"),
    provenance,
    inputRef: assertRecord(proposal["input_ref"], "proposal.inputRef"),
    createdAt: assertStringField(proposal, "created_at", "proposal.createdAt"),
    items: rawItems.map(toProposalItem),
    decision: toProposalDecision(envelope["decision"]),
    importRecord: toProposalImport(envelope["import"]),
    overlays: rawOverlays.map(toProposalOverlay),
  };
}

export async function readAiPlanningProposal(
  transaction: TenantTransaction,
  input: ReadAiPlanningProposalInput,
): Promise<AiPlanningProposal> {
  assertActorContext(input);
  assertUuid(input.proposalId, "proposalId");

  try {
    const result = await transaction.query<{ envelope: unknown }>(
      `select graftvision_private.read_ai_planning_proposal(
        $1::uuid, $2::uuid, $3::uuid, $4::uuid
      ) as envelope`,
      [input.applicationSessionId, input.providerIdentityId, input.clinicId, input.proposalId],
    );

    const envelope = result.rows[0]?.envelope;
    if (envelope === undefined || envelope === null) {
      throw new DatabaseBoundaryError("Failed to read the AI planning proposal.");
    }
    return toProposal(envelope);
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) {
      throw error;
    }
    throw new DatabaseBoundaryError("Failed to read the AI planning proposal.");
  }
}

const MEASUREMENT_METHOD_BY_KIND: Record<AiPlanningProposalKind, string> = {
  graft_estimate: "ai-plan-graft-estimator",
  donor_assessment: "ai-plan-donor-assessment",
  hairline_suggestion: "ai-plan-hairline-suggestion",
};

const MEASUREMENT_KIND_BY_KIND: Record<AiPlanningProposalKind, string> = {
  graft_estimate: "preliminary_graft_range",
  donor_assessment: "preliminary_donor_capacity",
  hairline_suggestion: "preliminary_hairline_variant",
};

function assertImportRevision(value: number | undefined, name: string): void {
  if (value === undefined || !Number.isInteger(value) || value < 1) {
    throw new DatabaseBoundaryError(`${name} must be a positive integer revision.`);
  }
}

/**
 * Imports an accepted/modified proposal into preliminary clinical records.
 *
 * Runs in one tenant transaction: (1) verifies a prior accepted/modified
 * doctor decision exists; (2) writes range items as preliminary calculated
 * measurements; (3) writes accepted hairline variants as draft curves;
 * (4) marks the proposal imported, linking the created version ids.
 */
export async function importAiPlanningProposal(
  transaction: TenantTransaction,
  input: ImportAiPlanningProposalInput,
): Promise<ImportAiPlanningProposalResult> {
  assertActorContext(input);
  assertUuid(input.proposalId, "proposalId");
  assertUuid(input.consultationId, "consultationId");
  if (input.regionVersionIds !== undefined) {
    for (const [index, regionVersionId] of input.regionVersionIds.entries()) {
      assertUuid(regionVersionId, `regionVersionIds[${index}]`);
    }
  }
  assertOptionalUuid(input.annotationPackageId, "annotationPackageId");
  if (input.expectedPackageRevision !== undefined) {
    assertImportRevision(input.expectedPackageRevision, "expectedPackageRevision");
  }
  if (input.expectedPointerRevision !== undefined) {
    assertImportRevision(input.expectedPointerRevision, "expectedPointerRevision");
  }
  assertIdempotencyKey(input.idempotencyKey);

  const proposal = await readAiPlanningProposal(transaction, {
    applicationSessionId: input.applicationSessionId,
    providerIdentityId: input.providerIdentityId,
    clinicId: input.clinicId,
    proposalId: input.proposalId,
  });

  if (
    proposal.decision === null ||
    (proposal.decision.decision !== "accepted" && proposal.decision.decision !== "modified")
  ) {
    throw new DatabaseBoundaryError(
      "The proposal cannot be imported without an accepted or modified doctor decision.",
    );
  }

  const acceptedItemLabels =
    proposal.decision.decision === "modified" &&
    proposal.decision.modifiedValues !== null &&
    Array.isArray(proposal.decision.modifiedValues["acceptedItemLabels"])
      ? (proposal.decision.modifiedValues["acceptedItemLabels"] as string[])
      : null;

  const importedMeasurementVersionIds: string[] = [];
  const importedCurveVersionIds: string[] = [];

  for (const [index, item] of proposal.items.entries()) {
    if (acceptedItemLabels !== null && !acceptedItemLabels.includes(item.label)) {
      continue;
    }

    if (item.curvePoints !== null && item.curvePoints.length > 0) {
      if (
        input.annotationPackageId === undefined ||
        input.expectedPackageRevision === undefined ||
        input.expectedPointerRevision === undefined
      ) {
        throw new DatabaseBoundaryError(
          "annotationPackageId, expectedPackageRevision, and expectedPointerRevision are required to import hairline variants.",
        );
      }
      const saved = await saveModelCurve(transaction, {
        applicationSessionId: input.applicationSessionId,
        providerIdentityId: input.providerIdentityId,
        annotationPackageId: input.annotationPackageId,
        curveCode: "proposed_hairline",
        points: item.curvePoints,
        closed: false,
        smoothingMode: "catmull_rom",
        expectedPackageRevision: input.expectedPackageRevision,
        expectedPointerRevision: input.expectedPointerRevision,
        idempotencyKey: deriveIdempotencyKey(input.idempotencyKey, "curve", index),
      });
      importedCurveVersionIds.push(saved.curve_version_id);
      continue;
    }

    if (item.valueMin !== null || item.valueMax !== null) {
      const regionVersionId = input.regionVersionIds?.[index];
      if (regionVersionId === undefined) {
        throw new DatabaseBoundaryError(
          `regionVersionIds[${index}] is required to import the range item.`,
        );
      }
      const saved = await saveMeasurement(transaction, {
        applicationSessionId: input.applicationSessionId,
        providerIdentityId: input.providerIdentityId,
        consultationId: input.consultationId,
        kind: MEASUREMENT_KIND_BY_KIND[proposal.kind],
        valueMin: item.valueMin,
        valueMax: item.valueMax,
        unitCode: "graft_count",
        methodCode: MEASUREMENT_METHOD_BY_KIND[proposal.kind],
        methodVersion: "v1-prototype",
        sourceKind: "calculated",
        sourceRegionVersionId: regionVersionId,
        calibrationState: "not_applicable",
        precisionLabel: "preliminary-range",
        measurementStatus: "preliminary",
        expectedRevision: 0,
        idempotencyKey: deriveIdempotencyKey(input.idempotencyKey, "measurement", index),
      });
      importedMeasurementVersionIds.push(saved.measurementVersionId);
      continue;
    }

    throw new DatabaseBoundaryError(`items[${index}] carries neither a range nor curve points.`);
  }

  try {
    const result = await transaction.query<ProposalResultRow>(
      `select proposal_id, proposal_status, is_new from graftvision_private.mark_ai_planning_proposal_imported(
        $1::uuid, $2::uuid, $3::uuid, $4::uuid[], $5::uuid[], $6::uuid
      )`,
      [
        input.applicationSessionId,
        input.clinicId,
        input.proposalId,
        importedMeasurementVersionIds,
        importedCurveVersionIds,
        input.idempotencyKey,
      ],
    );

    const row = result.rows[0];
    if (!row || !uuidPattern.test(row.proposal_id)) {
      throw new DatabaseBoundaryError("Failed to mark the AI planning proposal imported.");
    }
    return {
      proposalId: row.proposal_id,
      status: assertProposalStatus(row.proposal_status),
      isNew: row.is_new,
      importedMeasurementVersionIds,
      importedCurveVersionIds,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) {
      throw error;
    }
    throw new DatabaseBoundaryError("Failed to import the AI planning proposal.");
  }
}

interface FeedbackResultRow {
  readonly feedback_id: string;
  readonly is_new: boolean;
}

function toFeedbackResult(row: FeedbackResultRow | undefined): RecordAiPlanningFeedbackResult {
  if (row === undefined) {
    throw new DatabaseBoundaryError("Failed to record the AI planning feedback.");
  }
  assertUuid(row.feedback_id, "feedback_id");
  return { feedbackId: row.feedback_id, isNew: row.is_new };
}

/**
 * Records a doctor correction as append-only training-data-only feedback
 * (AI-PLAN-007). The correction never changes the AI or any formula;
 * no auto-retraining path exists.
 */
export async function recordAiPlanningFeedback(
  transaction: TenantTransaction,
  input: RecordAiPlanningFeedbackInput,
): Promise<RecordAiPlanningFeedbackResult> {
  assertActorContext(input);
  assertUuid(input.consultationId, "consultationId");
  assertUuid(input.proposalId, "proposalId");
  assertOptionalUuid(input.itemId, "itemId");
  assertNonEmptyString(input.fieldName, "fieldName");
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<FeedbackResultRow>(
      `select feedback_id, is_new from graftvision_private.record_ai_planning_feedback(
        $1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, $6::uuid,
        $7::text, $8::jsonb, $9::jsonb, $10::uuid
      )`,
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.consultationId,
        input.proposalId,
        input.itemId ?? null,
        input.fieldName,
        toPlainJson(input.aiValue),
        toPlainJson(input.doctorValue),
        input.idempotencyKey,
      ],
    );

    return toFeedbackResult(result.rows[0]);
  } catch {
    throw new DatabaseBoundaryError("Failed to record the AI planning feedback.");
  }
}

function toSupersedeResult(row: ProposalResultRow | undefined): SupersedeAiPlanningProposalResult {
  if (row === undefined) {
    throw new DatabaseBoundaryError("Failed to supersede the AI planning proposal.");
  }
  assertUuid(row.proposal_id, "proposal_id");
  return {
    proposalId: row.proposal_id,
    status: assertProposalStatus(row.proposal_status),
    isNew: row.is_new,
  };
}

/**
 * Moves a proposed proposal to superseded when a manual edit mints a
 * replacement proposal (AI-PLAN-005). Only proposed proposals can be
 * superseded; full history is preserved.
 */
export async function supersedeAiPlanningProposal(
  transaction: TenantTransaction,
  input: SupersedeAiPlanningProposalInput,
): Promise<SupersedeAiPlanningProposalResult> {
  assertActorContext(input);
  assertUuid(input.proposalId, "proposalId");
  assertUuid(input.supersedingProposalId, "supersedingProposalId");
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<ProposalResultRow>(
      `select proposal_id, proposal_status, is_new from graftvision_private.supersede_ai_planning_proposal(
        $1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid, $6::uuid
      )`,
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.proposalId,
        input.supersedingProposalId,
        input.idempotencyKey,
      ],
    );

    return toSupersedeResult(result.rows[0]);
  } catch {
    throw new DatabaseBoundaryError("Failed to supersede the AI planning proposal.");
  }
}
