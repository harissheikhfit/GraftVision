import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

export const APPROVAL_RESOURCE_TYPES = [
  "graft_plan_version",
  "measurement_version",
  "hairline_design_version",
  "report_version",
  "surgery_final_assessment",
] as const;

export type ApprovalResourceType = (typeof APPROVAL_RESOURCE_TYPES)[number];

export const APPROVAL_STATUSES = [
  "submitted",
  "approved",
  "rejected",
  "amended",
  "superseded",
] as const;

export type ApprovalStatus = (typeof APPROVAL_STATUSES)[number];

export interface ApprovalActorContext {
  readonly applicationSessionId: string;
  readonly clinicId: string;
}

export interface SubmitApprovalInput extends ApprovalActorContext {
  readonly patientId?: string;
  readonly resourceType: ApprovalResourceType;
  readonly resourceRootId: string;
  readonly resourceId: string;
  readonly sourceRevision: number;
  readonly dependencyRevisions?: Record<string, number>;
  readonly supersedesApprovalId?: string;
  readonly idempotencyKey: string;
}

export interface ApproveApprovalInput extends ApprovalActorContext {
  readonly approvalId: string;
  readonly expectedSourceRevision: number;
  readonly decisionReason?: string;
  readonly idempotencyKey: string;
}

export interface RejectApprovalInput extends ApprovalActorContext {
  readonly approvalId: string;
  readonly decisionReason: string;
  readonly idempotencyKey: string;
}

export interface AmendApprovalInput extends ApprovalActorContext {
  readonly approvalId: string;
  readonly decisionReason: string;
  readonly idempotencyKey: string;
}

export interface SupersedeApprovalInput extends ApprovalActorContext {
  readonly approvalId: string;
  readonly supersedingApprovalId: string;
  readonly idempotencyKey: string;
}

export interface ApprovalResult {
  readonly approvalId: string;
  readonly isNew: boolean;
  readonly status: ApprovalStatus;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const dependencyKeyPattern = /^[A-Za-z][A-Za-z0-9_.-]{0,63}$/u;
const approvalResourceTypeSet = new Set<string>(APPROVAL_RESOURCE_TYPES);
const approvalStatusSet = new Set<string>(APPROVAL_STATUSES);

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertActorContext(input: ApprovalActorContext): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.clinicId, "clinicId");
}

function assertIdempotencyKey(value: string): void {
  assertUuid(value, "idempotencyKey");
}

function assertApprovalResourceType(value: string): ApprovalResourceType {
  if (!approvalResourceTypeSet.has(value)) {
    throw new DatabaseBoundaryError("resourceType is invalid.");
  }

  return value as ApprovalResourceType;
}

function assertPositiveRevision(value: number, name: string): void {
  if (!Number.isInteger(value) || value < 1 || value > 2147483647) {
    throw new DatabaseBoundaryError(`${name} must be a positive integer revision.`);
  }
}

function assertDependencyRevisions(value: Record<string, number> | undefined): void {
  if (value === undefined) {
    return;
  }

  for (const [key, revision] of Object.entries(value)) {
    if (!dependencyKeyPattern.test(key)) {
      throw new DatabaseBoundaryError("dependencyRevisions keys are invalid.");
    }
    assertPositiveRevision(revision, `dependencyRevisions["${key}"]`);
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

function assertApprovalStatus(value: string): ApprovalStatus {
  if (!approvalStatusSet.has(value)) {
    throw new DatabaseBoundaryError("The approval result status is invalid.");
  }

  return value as ApprovalStatus;
}

interface ApprovalRow {
  readonly approval_id: string;
  readonly approval_status: string;
  readonly is_new: boolean;
}

function toApprovalResult(row: ApprovalRow | undefined, operation: string): ApprovalResult {
  if (!row || !uuidPattern.test(row.approval_id)) {
    throw new DatabaseBoundaryError(`Failed to ${operation} the approval request.`);
  }

  return {
    approvalId: row.approval_id,
    isNew: row.is_new,
    status: assertApprovalStatus(row.approval_status),
  };
}

export async function submitApproval(
  transaction: TenantTransaction,
  input: SubmitApprovalInput,
): Promise<ApprovalResult> {
  assertActorContext(input);
  if (input.patientId !== undefined) {
    assertUuid(input.patientId, "patientId");
  }
  const resourceType = assertApprovalResourceType(input.resourceType);
  assertUuid(input.resourceRootId, "resourceRootId");
  assertUuid(input.resourceId, "resourceId");
  assertPositiveRevision(input.sourceRevision, "sourceRevision");
  assertDependencyRevisions(input.dependencyRevisions);
  if (input.supersedesApprovalId !== undefined) {
    assertUuid(input.supersedesApprovalId, "supersedesApprovalId");
  }
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<ApprovalRow>(
      `select approval_id, approval_status, is_new from graftvision_private.submit_approval(
        $1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid, $6::uuid,
        $7::integer, $8::jsonb, $9::uuid, $10::uuid
      )`,
      [
        input.applicationSessionId,
        input.clinicId,
        input.patientId ?? null,
        resourceType,
        input.resourceRootId,
        input.resourceId,
        input.sourceRevision,
        JSON.stringify(input.dependencyRevisions ?? {}),
        input.supersedesApprovalId ?? null,
        input.idempotencyKey,
      ],
    );

    return toApprovalResult(result.rows[0], "submit");
  } catch {
    throw new DatabaseBoundaryError("Failed to submit the approval request.");
  }
}

export async function approveApproval(
  transaction: TenantTransaction,
  input: ApproveApprovalInput,
): Promise<ApprovalResult> {
  assertActorContext(input);
  assertUuid(input.approvalId, "approvalId");
  assertPositiveRevision(input.expectedSourceRevision, "expectedSourceRevision");
  const decisionReason = assertDecisionReason(input.decisionReason, "decisionReason");
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<ApprovalRow>(
      `select approval_id, approval_status, is_new from graftvision_private.approve_approval(
        $1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::uuid
      )`,
      [
        input.applicationSessionId,
        input.clinicId,
        input.approvalId,
        input.expectedSourceRevision,
        decisionReason,
        input.idempotencyKey,
      ],
    );

    return toApprovalResult(result.rows[0], "approve");
  } catch {
    throw new DatabaseBoundaryError("Failed to approve the approval request.");
  }
}

export async function rejectApproval(
  transaction: TenantTransaction,
  input: RejectApprovalInput,
): Promise<ApprovalResult> {
  assertActorContext(input);
  assertUuid(input.approvalId, "approvalId");
  const decisionReason = assertDecisionReason(input.decisionReason, "decisionReason");
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<ApprovalRow>(
      `select approval_id, approval_status, is_new from graftvision_private.reject_approval(
        $1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid
      )`,
      [
        input.applicationSessionId,
        input.clinicId,
        input.approvalId,
        decisionReason,
        input.idempotencyKey,
      ],
    );

    return toApprovalResult(result.rows[0], "reject");
  } catch {
    throw new DatabaseBoundaryError("Failed to reject the approval request.");
  }
}

export async function amendApproval(
  transaction: TenantTransaction,
  input: AmendApprovalInput,
): Promise<ApprovalResult> {
  assertActorContext(input);
  assertUuid(input.approvalId, "approvalId");
  const decisionReason = assertDecisionReason(input.decisionReason, "decisionReason");
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<ApprovalRow>(
      `select approval_id, approval_status, is_new from graftvision_private.amend_approval(
        $1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid
      )`,
      [
        input.applicationSessionId,
        input.clinicId,
        input.approvalId,
        decisionReason,
        input.idempotencyKey,
      ],
    );

    return toApprovalResult(result.rows[0], "amend");
  } catch {
    throw new DatabaseBoundaryError("Failed to amend the approval request.");
  }
}

export async function supersedeApproval(
  transaction: TenantTransaction,
  input: SupersedeApprovalInput,
): Promise<ApprovalResult> {
  assertActorContext(input);
  assertUuid(input.approvalId, "approvalId");
  assertUuid(input.supersedingApprovalId, "supersedingApprovalId");
  assertIdempotencyKey(input.idempotencyKey);

  try {
    const result = await transaction.query<ApprovalRow>(
      `select approval_id, approval_status, is_new from graftvision_private.supersede_approval(
        $1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid
      )`,
      [
        input.applicationSessionId,
        input.clinicId,
        input.approvalId,
        input.supersedingApprovalId,
        input.idempotencyKey,
      ],
    );

    return toApprovalResult(result.rows[0], "supersede");
  } catch {
    throw new DatabaseBoundaryError("Failed to supersede the approval request.");
  }
}
