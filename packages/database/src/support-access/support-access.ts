import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * SUPPORT-001, SUPPORT-002, SUPPORT-003 — time-boxed support access
 * server boundary.
 *
 * A clinic owner or clinic admin requests a support grant naming a
 * platform support engineer, a module scope, and a subset of the
 * allowlisted actions (view/diagnose/configure). Approval requires a
 * second clinic authority (owner/admin, or a doctor for clinical
 * patient scopes); the named engineer can never self-approve. The
 * engineer activates one session per grant, every action funnels through
 * the choke point `log_support_action`, and clinic leadership can
 * review the full grant history afterwards.
 *
 * Grants are fail-closed on the versioned `support-access-v1` clinical
 * rule (deliberately unseeded; the platform owner registers it
 * post-deploy). Ordinary SQL policies are absent: every transition runs
 * through the controlled database functions, which raise safe
 * `SUPPORT_*` errors that surface here as `DatabaseBoundaryError`.
 */

export const SUPPORT_GRANT_RULE_KEY = "support-access-v1";

export const SUPPORT_GRANT_ACTIONS = ["view", "diagnose", "configure"] as const;

export type SupportGrantAction = (typeof SUPPORT_GRANT_ACTIONS)[number];

export const SUPPORT_GRANT_STATUSES = [
  "requested",
  "approved",
  "denied",
  "revoked",
  "expired",
] as const;

export type SupportGrantStatus = (typeof SUPPORT_GRANT_STATUSES)[number];

export const SUPPORT_GRANT_REASON_MAX_LENGTH = 1000;
export const SUPPORT_ACTION_SUMMARY_MAX_LENGTH = 2000;
export const SUPPORT_MODULE_SCOPE_MAX_LENGTH = 120;

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const actionSet = new Set<string>(SUPPORT_GRANT_ACTIONS);
const statusSet = new Set<string>(SUPPORT_GRANT_STATUSES);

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
    value.length > SUPPORT_GRANT_REASON_MAX_LENGTH ||
    hasControlChars(value)
  ) {
    throw new DatabaseBoundaryError("reason is invalid.");
  }
}

function assertActions(value: readonly string[]): void {
  if (
    value.length === 0 ||
    value.some((action) => typeof action !== "string" || !actionSet.has(action))
  ) {
    throw new DatabaseBoundaryError(
      "permittedActions must be a non-empty subset of view, diagnose, configure.",
    );
  }
}

function assertPositiveInt(value: number, name: string): void {
  if (!Number.isInteger(value) || value < 1) {
    throw new DatabaseBoundaryError(`${name} must be a positive integer.`);
  }
}

function assertModuleScope(value: string): void {
  if (
    !value ||
    !value.trim() ||
    value.length > SUPPORT_MODULE_SCOPE_MAX_LENGTH ||
    hasControlChars(value)
  ) {
    throw new DatabaseBoundaryError("moduleScope is invalid.");
  }
}

function assertAction(value: string): void {
  if (!value || !value.trim() || value.length > 64 || hasControlChars(value)) {
    throw new DatabaseBoundaryError("action is invalid.");
  }
}

function assertSummary(value: string): void {
  if (
    !value ||
    !value.trim() ||
    value.length > SUPPORT_ACTION_SUMMARY_MAX_LENGTH ||
    hasControlChars(value)
  ) {
    throw new DatabaseBoundaryError("summary is invalid.");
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

export interface RequestSupportGrantInput extends AuthorityInput {
  readonly clinicId: string;
  readonly engineerPlatformUserId: string;
  readonly moduleScope: string;
  readonly patientId: string | null;
  readonly permittedActions: readonly string[];
  readonly reason: string;
  readonly durationHours: number;
  readonly idempotencyKey: string;
}

export interface SupportGrantResult {
  readonly grantId: string;
  readonly isNew: boolean;
  readonly status: SupportGrantStatus;
}

function toSupportGrantResult(row: unknown): SupportGrantResult {
  const candidate = row as {
    grant_id?: unknown;
    is_new?: unknown;
    status?: unknown;
  };
  if (
    !candidate ||
    typeof candidate.grant_id !== "string" ||
    !uuidPattern.test(candidate.grant_id) ||
    typeof candidate.is_new !== "boolean" ||
    typeof candidate.status !== "string" ||
    !statusSet.has(candidate.status)
  ) {
    throw new DatabaseBoundaryError("Failed to process the support grant.");
  }
  return {
    grantId: candidate.grant_id,
    isNew: candidate.is_new,
    status: candidate.status as SupportGrantStatus,
  };
}

/**
 * Requests a support grant. The database enforces idempotent replay by
 * idempotency key, the allowlisted actions, the rule's duration cap and
 * concurrent-grant cap, and patient scoping. Fails closed without the
 * `support-access-v1` rule.
 */
export async function requestSupportGrant(
  tx: TenantTransaction,
  input: RequestSupportGrantInput,
): Promise<SupportGrantResult> {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");
  assertUuid(input.engineerPlatformUserId, "engineerPlatformUserId");
  assertModuleScope(input.moduleScope);
  if (input.patientId !== null) {
    assertUuid(input.patientId, "patientId");
  }
  assertActions(input.permittedActions);
  assertReason(input.reason);
  assertPositiveInt(input.durationHours, "durationHours");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.request_support_grant($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::text, $6::uuid, $7::text[], $8::text, $9::integer, $10::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.engineerPlatformUserId,
        input.moduleScope,
        input.patientId,
        [...input.permittedActions],
        input.reason,
        input.durationHours,
        input.idempotencyKey,
      ],
    );
    return toSupportGrantResult(rows[0]);
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to request the support grant.");
  }
}

export interface DecideSupportGrantInput extends AuthorityInput {
  readonly grantId: string;
}

export interface ApproveSupportGrantResult {
  readonly grantId: string;
  readonly isNew: boolean;
  readonly status: SupportGrantStatus;
  readonly expiresAt: string;
}

/**
 * Approves a requested grant. The database forbids self-approval, rejects
 * cross-tenant approvals, and restricts non-patient scopes to
 * owner/admin authority. Returns the computed expiry.
 */
export async function approveSupportGrant(
  tx: TenantTransaction,
  input: DecideSupportGrantInput,
): Promise<ApproveSupportGrantResult> {
  validateAuthority(input);
  assertUuid(input.grantId, "grantId");

  try {
    const { rows } = await tx.query<{
      grant_id: string;
      is_new: boolean;
      status: string;
      expires_at: string;
    }>("select * from graftvision_private.approve_support_grant($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.grantId,
    ]);
    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.grant_id) ||
      typeof row.is_new !== "boolean" ||
      !statusSet.has(row.status) ||
      typeof row.expires_at !== "string"
    ) {
      throw new DatabaseBoundaryError("Failed to approve the support grant.");
    }
    return {
      grantId: row.grant_id,
      isNew: row.is_new,
      status: row.status as SupportGrantStatus,
      expiresAt: row.expires_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to approve the support grant.");
  }
}

export interface DenySupportGrantInput extends AuthorityInput {
  readonly grantId: string;
  readonly reason: string;
}

/**
 * Denies a requested grant with a mandatory reason. Approved grants can
 * no longer be denied; revoke them instead.
 */
export async function denySupportGrant(
  tx: TenantTransaction,
  input: DenySupportGrantInput,
): Promise<SupportGrantResult> {
  validateAuthority(input);
  assertUuid(input.grantId, "grantId");
  assertReason(input.reason);

  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.deny_support_grant($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.grantId, input.reason],
    );
    return toSupportGrantResult(rows[0]);
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to deny the support grant.");
  }
}

export interface ActivateSupportSessionInput extends AuthorityInput {
  readonly grantId: string;
  readonly idempotencyKey: string;
}

export interface ActivateSupportSessionResult {
  readonly activationId: string;
  readonly isNew: boolean;
  readonly grantId: string;
  readonly expiresAt: string;
}

/**
 * Activates the named engineer's session for an approved grant. An
 * already-open activation replays as-is. Expired grants can never
 * activate.
 */
export async function activateSupportSession(
  tx: TenantTransaction,
  input: ActivateSupportSessionInput,
): Promise<ActivateSupportSessionResult> {
  validateAuthority(input);
  assertUuid(input.grantId, "grantId");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      activation_id: string;
      is_new: boolean;
      grant_id: string;
      expires_at: string;
    }>(
      "select * from graftvision_private.activate_support_session($1::uuid, $2::uuid, $3::uuid, $4::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.grantId, input.idempotencyKey],
    );
    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.activation_id) ||
      typeof row.is_new !== "boolean" ||
      !uuidPattern.test(row.grant_id) ||
      typeof row.expires_at !== "string"
    ) {
      throw new DatabaseBoundaryError("Failed to activate the support session.");
    }
    return {
      activationId: row.activation_id,
      isNew: row.is_new,
      grantId: row.grant_id,
      expiresAt: row.expires_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to activate the support session.");
  }
}

export interface RevokeSupportGrantInput extends AuthorityInput {
  readonly grantId: string;
  readonly reason: string;
}

/**
 * Revokes an approved grant immediately, ending any open activation.
 * The platform owner can revoke any grant; clinic owners/admins can
 * revoke their own clinic's grants.
 */
export async function revokeSupportGrant(
  tx: TenantTransaction,
  input: RevokeSupportGrantInput,
): Promise<SupportGrantResult> {
  validateAuthority(input);
  assertUuid(input.grantId, "grantId");
  assertReason(input.reason);

  try {
    const { rows } = await tx.query(
      "select * from graftvision_private.revoke_support_grant($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.grantId, input.reason],
    );
    return toSupportGrantResult(rows[0]);
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to revoke the support grant.");
  }
}

export interface ReadSupportInput extends AuthorityInput {
  readonly clinicId: string;
}

export interface ActiveSupportGrant {
  readonly grantId: string;
  readonly engineerLabel: string;
  readonly moduleScope: string;
  readonly permittedActions: readonly string[];
  readonly expiresAt: string;
  readonly status: SupportGrantStatus;
}

/**
 * Banner projection for clinic leadership: grant metadata only, never
 * patient data. Only live approved grants for the caller's clinic.
 */
export async function getActiveSupportGrants(
  tx: TenantTransaction,
  input: ReadSupportInput,
): Promise<readonly ActiveSupportGrant[]> {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");

  try {
    const { rows } = await tx.query<{
      grant_id: string;
      engineer_label: string;
      module_scope: string;
      permitted_actions: unknown;
      expires_at: string;
      status: string;
    }>(
      "select * from graftvision_private.get_active_support_grants($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.clinicId],
    );
    return rows.map((row) => {
      if (
        !row ||
        !uuidPattern.test(row.grant_id) ||
        typeof row.engineer_label !== "string" ||
        typeof row.module_scope !== "string" ||
        !Array.isArray(row.permitted_actions) ||
        !row.permitted_actions.every(
          (action): action is string => typeof action === "string" && actionSet.has(action),
        ) ||
        typeof row.expires_at !== "string" ||
        !statusSet.has(row.status)
      ) {
        throw new DatabaseBoundaryError("Failed to read active support grants.");
      }
      return {
        grantId: row.grant_id,
        engineerLabel: row.engineer_label,
        moduleScope: row.module_scope,
        permittedActions: row.permitted_actions,
        expiresAt: row.expires_at,
        status: row.status as SupportGrantStatus,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read active support grants.");
  }
}

export interface LogSupportActionInput extends AuthorityInput {
  readonly grantId: string;
  readonly action: string;
  readonly moduleScope: string;
  readonly patientId: string | null;
  readonly summary: string;
}

/**
 * Logs one support action through the choke point. The database rejects
 * the five forbidden actions (export, clinical_approve, role_change,
 * share, delete), actions outside the grant's scope, and anything
 * without a live activation for the named engineer.
 */
export async function logSupportAction(
  tx: TenantTransaction,
  input: LogSupportActionInput,
): Promise<string> {
  validateAuthority(input);
  assertUuid(input.grantId, "grantId");
  assertAction(input.action);
  assertModuleScope(input.moduleScope);
  if (input.patientId !== null) {
    assertUuid(input.patientId, "patientId");
  }
  assertSummary(input.summary);

  try {
    const { rows } = await tx.query<{ log_id: string }>(
      "select * from graftvision_private.log_support_action($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::uuid, $7::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.grantId,
        input.action,
        input.moduleScope,
        input.patientId,
        input.summary,
      ],
    );
    const row = rows[0];
    if (!row || !uuidPattern.test(row.log_id)) {
      throw new DatabaseBoundaryError("Failed to log the support action.");
    }
    return row.log_id;
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to log the support action.");
  }
}

export interface SupportGrantReviewEntry {
  readonly entryKind: string;
  readonly entryAt: string;
  readonly actorLabel: string;
  readonly entryDetail: string;
}

/**
 * Post-access review for clinic leadership: the grant's request,
 * approval/denial, session activations, and every logged action in
 * chronological order. Patient-scoped grants are additionally visible
 * to the clinic's doctors.
 */
export async function getSupportGrantReview(
  tx: TenantTransaction,
  input: DecideSupportGrantInput,
): Promise<readonly SupportGrantReviewEntry[]> {
  validateAuthority(input);
  assertUuid(input.grantId, "grantId");

  try {
    const { rows } = await tx.query<{
      entry_kind: string;
      entry_at: string;
      actor_label: string;
      entry_detail: string;
    }>("select * from graftvision_private.get_support_grant_review($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.grantId,
    ]);
    return rows.map((row) => {
      if (
        !row ||
        typeof row.entry_kind !== "string" ||
        typeof row.entry_at !== "string" ||
        typeof row.actor_label !== "string" ||
        typeof row.entry_detail !== "string"
      ) {
        throw new DatabaseBoundaryError("Failed to read the support grant review.");
      }
      return {
        entryKind: row.entry_kind,
        entryAt: row.entry_at,
        actorLabel: row.actor_label,
        entryDetail: row.entry_detail,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the support grant review.");
  }
}
