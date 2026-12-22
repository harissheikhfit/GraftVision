import "server-only";

import { APPROVAL_RESOURCE_TYPES } from "../approval";

/**
 * APPROVAL-005 approval bypass gates.
 *
 * Defense-in-depth predicates mirroring the database gates so the app layer
 * never presents an approval affordance the database would refuse. The
 * database remains the authoritative enforcer; these predicates exist to keep
 * the UI honest, not to authorize anything.
 *
 * Clinical safety: approvals are doctor-only, attributable, and
 * version-specific. AI or system actors can never record a clinical decision,
 * and a decision never applies to a revision the Doctor did not review.
 */

export const APPROVAL_DECISION_ROLES = ["DOCTOR"] as const;

/** Roles that may record a clinical approval decision. */
export function isDoctorAuthorizedDecider(roleCodes: readonly string[]): boolean {
  return roleCodes.includes("DOCTOR");
}

export function isApprovableResourceType(resourceType: string): boolean {
  return (APPROVAL_RESOURCE_TYPES as readonly string[]).includes(resourceType);
}

/**
 * The five approval operation families. Submit and decision idempotency keys
 * are scoped per family: a submit key can never replay as a decision.
 * Must stay in sync with the approval_idempotency request_family check.
 */
export const APPROVAL_IDEMPOTENCY_FAMILIES = [
  "submit",
  "approve",
  "reject",
  "amend",
  "supersede",
] as const;

export type ApprovalIdempotencyFamily = (typeof APPROVAL_IDEMPOTENCY_FAMILIES)[number];

export function isApprovalIdempotencyFamily(family: string): boolean {
  return (APPROVAL_IDEMPOTENCY_FAMILIES as readonly string[]).includes(family);
}

export type DoctorVerificationState = "verified" | "expired" | "missing";

export interface ApprovalDecisionGateInput {
  readonly approvalStatus: string;
  /** The exact revision the Doctor reviewed and pinned. */
  readonly expectedSourceRevision: number;
  /** The revision pinned on the request at submit time. */
  readonly pinnedSourceRevision: number;
  readonly deciderRoles: readonly string[];
  readonly doctorVerification: DoctorVerificationState;
  readonly deciderClinicId: string;
  readonly requestClinicId: string;
}

/**
 * Mirrors the database decision gate: only a verified same-clinic Doctor may
 * decide a submitted request, and only for the exact pinned revision.
 */
export function canDecideApproval(input: ApprovalDecisionGateInput): boolean {
  return (
    input.approvalStatus === "submitted" &&
    Number.isInteger(input.expectedSourceRevision) &&
    input.expectedSourceRevision === input.pinnedSourceRevision &&
    isDoctorAuthorizedDecider(input.deciderRoles) &&
    input.doctorVerification === "verified" &&
    input.deciderClinicId !== "" &&
    input.deciderClinicId === input.requestClinicId
  );
}

export interface ApprovalReplayGateInput {
  readonly storedResultResourceId: string;
  readonly attemptedResourceId: string;
}

/** Mirrors the IDEMPOTENCY_KEY_REUSED guard: a key never migrates between approvals. */
export function isIdempotencyKeyReuse(input: ApprovalReplayGateInput): boolean {
  return input.storedResultResourceId !== input.attemptedResourceId;
}

/** Review notifications are the durable ledger for "a Doctor should look"; they never decide. */
export function isReviewNotificationEligible(approvalStatus: string): boolean {
  return approvalStatus === "submitted";
}

/**
 * Clinical safety: only a human user actor may decide. Automated actors
 * (AI proposals, system jobs) stay in proposal state by construction.
 */
export function isHumanDeciderOnly(actorType: string): boolean {
  return actorType === "user";
}
