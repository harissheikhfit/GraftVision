import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * APPROVAL-004 — material-change detection, reapproval pointers, and the
 * central versioned clinical-rule registry (Dr Sheraz approval condition C2).
 *
 * Server-only boundary over the controlled SQL functions in
 * `20260929140000_approval_material_change.sql`. This module validates every
 * input before it reaches the database; authority (platform-owner for the
 * registry, verified Doctor in the clinic for evaluations/overrides/pointer
 * notes) is enforced again inside the SQL functions.
 *
 * An invalidation override records the treating doctor's clinical judgment
 * with a mandatory reason (condition C4). It is evidence, never a bypass: an
 * old approval still cannot apply to materially changed content.
 */

export const MATERIAL_CHANGE_RESOURCE_TYPES = [
  "graft_plan_version",
  "measurement_version",
  "hairline_design_version",
] as const;

export type MaterialChangeResourceType = (typeof MATERIAL_CHANGE_RESOURCE_TYPES)[number];

const resourceTypeSet = new Set<string>(MATERIAL_CHANGE_RESOURCE_TYPES);

export const CLINICAL_RULE_KEY_PATTERN = /^[a-z0-9_.]{3,80}$/;

export const CLINICAL_RULE_DESCRIPTION_MAX_LENGTH = 2000;
export const CLINICAL_RULE_FIELD_MAX_LENGTH = 120;
export const MATERIAL_CHANGE_FIELDS_MAX_COUNT = 50;
export const OVERRIDE_REASON_MAX_LENGTH = 1000;

export interface ClinicalRulePayload {
  readonly description: string;
  readonly resourceTypes: readonly MaterialChangeResourceType[];
  readonly materialFields: readonly string[];
}

export interface RegisterClinicalRuleInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly ruleKey: string;
  readonly payload: ClinicalRulePayload;
  readonly idempotencyKey: string;
}

export interface ClinicalRuleSummary {
  readonly ruleId: string;
  readonly ruleKey: string;
  readonly version: number;
  readonly effective: boolean;
}

export interface RetireClinicalRuleInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly ruleKey: string;
  readonly idempotencyKey: string;
}

export interface EvaluateMaterialChangeInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly clinicId: string;
  readonly resourceType: MaterialChangeResourceType;
  readonly resourceRootId: string;
  readonly fromVersionId: string;
  readonly toVersionId: string;
  readonly fromRevision: number;
  readonly toRevision: number;
  readonly changedFields: readonly string[];
  readonly idempotencyKey: string;
}

export interface MaterialChangeEvaluation {
  readonly eventId: string | null;
  readonly material: boolean;
  readonly materialFields: readonly string[];
  readonly ruleKey: string | null;
  readonly ruleVersion: number | null;
}

export interface OverrideMaterialChangeInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly materialChangeEventId: string;
  readonly clinicalReason: string;
  readonly idempotencyKey: string;
}

export interface NoteApprovalDecisionInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly clinicId: string;
  readonly resourceType: MaterialChangeResourceType;
  readonly resourceRootId: string;
  readonly approvalId: string;
  readonly decision: "approved" | "rejected";
  readonly idempotencyKey: string;
}

export interface MaterialChangeEventView {
  readonly id: string;
  readonly resourceType: string;
  readonly resourceRootId: string;
  readonly fromVersionId: string;
  readonly toVersionId: string;
  readonly ruleKey: string;
  readonly ruleVersion: number;
  readonly changedFields: readonly string[];
  readonly materialFields: readonly string[];
  readonly detectedByPlatformUserId: string;
  readonly detectedAt: string;
}

export interface InvalidationOverrideView {
  readonly id: string;
  readonly materialChangeEventId: string;
  readonly overrideReason: string;
  readonly overriddenByPlatformUserId: string;
  readonly recordedAt: string;
}

export interface ApprovalPointerView {
  readonly clinicId: string;
  readonly resourceType: string;
  readonly resourceRootId: string;
  readonly currentApprovedApprovalId: string | null;
  readonly currentApprovedVersionId: string | null;
  readonly newDraftVersionId: string | null;
  readonly newDraftRevision: number | null;
}

export interface MaterialChangeState {
  readonly pointer: ApprovalPointerView | null;
  readonly materialChangeEvents: readonly MaterialChangeEventView[];
  readonly invalidationOverrides: readonly InvalidationOverrideView[];
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function assertUuid(value: string, name: string): void {
  if (!UUID_PATTERN.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a UUID.`);
  }
}

function assertRuleKey(ruleKey: string): void {
  if (!CLINICAL_RULE_KEY_PATTERN.test(ruleKey)) {
    throw new DatabaseBoundaryError("ruleKey is invalid.");
  }
}

function assertResourceType(
  resourceType: string,
): asserts resourceType is MaterialChangeResourceType {
  if (!resourceTypeSet.has(resourceType)) {
    throw new DatabaseBoundaryError("resourceType is invalid.");
  }
}

function assertFieldList(fields: readonly string[], name: string): void {
  if (fields.length === 0 || fields.length > MATERIAL_CHANGE_FIELDS_MAX_COUNT) {
    throw new DatabaseBoundaryError(
      `${name} must list 1 to ${MATERIAL_CHANGE_FIELDS_MAX_COUNT} fields.`,
    );
  }
  for (const field of fields) {
    if (field.trim().length === 0 || field.length > CLINICAL_RULE_FIELD_MAX_LENGTH) {
      throw new DatabaseBoundaryError(`${name} contains an invalid field path.`);
    }
  }
}

function validateClinicalRulePayload(payload: ClinicalRulePayload): void {
  if (
    payload.description.trim().length === 0 ||
    payload.description.length > CLINICAL_RULE_DESCRIPTION_MAX_LENGTH
  ) {
    throw new DatabaseBoundaryError("payload.description is invalid.");
  }
  if (payload.resourceTypes.length === 0) {
    throw new DatabaseBoundaryError("payload.resourceTypes must not be empty.");
  }
  for (const resourceType of payload.resourceTypes) {
    assertResourceType(resourceType);
  }
  assertFieldList(payload.materialFields, "payload.materialFields");
}

function toRulePayloadJsonb(payload: ClinicalRulePayload): string {
  return JSON.stringify({
    description: payload.description,
    resource_types: [...payload.resourceTypes],
    material_fields: [...payload.materialFields],
  });
}

function mapDatabaseError(error: unknown, operation: string): never {
  throw new DatabaseBoundaryError(
    `${operation} failed: ${error instanceof Error ? error.message : "unknown database error"}`,
  );
}

export async function registerClinicalRule(
  tx: TenantTransaction,
  input: RegisterClinicalRuleInput,
): Promise<ClinicalRuleSummary> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertRuleKey(input.ruleKey);
  validateClinicalRulePayload(input.payload);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      rule_id: string;
      rule_key: string;
      version: number;
      effective: boolean;
    }>(
      "select * from graftvision_private.register_clinical_rule($1::uuid, $2::uuid, $3::text, $4::jsonb, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.ruleKey,
        toRulePayloadJsonb(input.payload),
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (row === undefined) {
      throw new DatabaseBoundaryError("registerClinicalRule returned no row.");
    }
    return {
      ruleId: row.rule_id,
      ruleKey: row.rule_key,
      version: row.version,
      effective: row.effective,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "registerClinicalRule");
  }
}

export async function retireClinicalRule(
  tx: TenantTransaction,
  input: RetireClinicalRuleInput,
): Promise<ClinicalRuleSummary> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertRuleKey(input.ruleKey);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      rule_id: string;
      rule_key: string;
      version: number;
    }>(
      "select * from graftvision_private.retire_clinical_rule($1::uuid, $2::uuid, $3::text, $4::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.ruleKey, input.idempotencyKey],
    );
    const row = rows[0];
    if (row === undefined) {
      throw new DatabaseBoundaryError("retireClinicalRule returned no row.");
    }
    return { ruleId: row.rule_id, ruleKey: row.rule_key, version: row.version, effective: false };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "retireClinicalRule");
  }
}

export async function evaluateMaterialChange(
  tx: TenantTransaction,
  input: EvaluateMaterialChangeInput,
): Promise<MaterialChangeEvaluation> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.clinicId, "clinicId");
  assertResourceType(input.resourceType);
  assertUuid(input.resourceRootId, "resourceRootId");
  assertUuid(input.fromVersionId, "fromVersionId");
  assertUuid(input.toVersionId, "toVersionId");
  if (input.fromVersionId === input.toVersionId) {
    throw new DatabaseBoundaryError("fromVersionId and toVersionId must differ.");
  }
  if (!Number.isInteger(input.fromRevision) || input.fromRevision < 1) {
    throw new DatabaseBoundaryError("fromRevision is invalid.");
  }
  if (!Number.isInteger(input.toRevision) || input.toRevision < 1) {
    throw new DatabaseBoundaryError("toRevision is invalid.");
  }
  assertFieldList(input.changedFields, "changedFields");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      event_id: string | null;
      material: boolean;
      material_fields: string[];
      rule_key: string | null;
      rule_version: number | null;
    }>(
      "select * from graftvision_private.evaluate_material_change($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid, $6::uuid, $7::uuid, $8::integer, $9::integer, $10::text[], $11::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.resourceType,
        input.resourceRootId,
        input.fromVersionId,
        input.toVersionId,
        input.fromRevision,
        input.toRevision,
        [...input.changedFields],
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (row === undefined) {
      throw new DatabaseBoundaryError("evaluateMaterialChange returned no row.");
    }
    return {
      eventId: row.event_id,
      material: row.material,
      materialFields: row.material_fields,
      ruleKey: row.rule_key,
      ruleVersion: row.rule_version,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "evaluateMaterialChange");
  }
}

export async function overrideMaterialChange(
  tx: TenantTransaction,
  input: OverrideMaterialChangeInput,
): Promise<{ overrideId: string }> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.materialChangeEventId, "materialChangeEventId");
  const reason = input.clinicalReason.trim();
  if (reason.length === 0 || reason.length > OVERRIDE_REASON_MAX_LENGTH) {
    throw new DatabaseBoundaryError("clinicalReason is required (max 1000 characters).");
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ override_id: string }>(
      "select * from graftvision_private.override_material_change($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.materialChangeEventId,
        reason,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (row === undefined) {
      throw new DatabaseBoundaryError("overrideMaterialChange returned no row.");
    }
    return { overrideId: row.override_id };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "overrideMaterialChange");
  }
}

export async function noteApprovalDecision(
  tx: TenantTransaction,
  input: NoteApprovalDecisionInput,
): Promise<{ pointerUpdated: boolean }> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.clinicId, "clinicId");
  assertResourceType(input.resourceType);
  assertUuid(input.resourceRootId, "resourceRootId");
  assertUuid(input.approvalId, "approvalId");
  if (input.decision !== "approved" && input.decision !== "rejected") {
    throw new DatabaseBoundaryError("decision must be approved or rejected.");
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ pointer_updated: boolean }>(
      "select * from graftvision_private.note_approval_decision($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid, $6::uuid, $7::text, $8::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.resourceType,
        input.resourceRootId,
        input.approvalId,
        input.decision,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (row === undefined) {
      throw new DatabaseBoundaryError("noteApprovalDecision returned no row.");
    }
    return { pointerUpdated: row.pointer_updated };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "noteApprovalDecision");
  }
}

export async function readMaterialChangeState(
  tx: TenantTransaction,
  input: {
    readonly applicationSessionId: string;
    readonly providerIdentityId: string;
    readonly clinicId: string;
    readonly resourceType: MaterialChangeResourceType;
    readonly resourceRootId: string;
  },
): Promise<MaterialChangeState> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.clinicId, "clinicId");
  assertResourceType(input.resourceType);
  assertUuid(input.resourceRootId, "resourceRootId");

  try {
    const { rows } = await tx.query<{
      pointer: ApprovalPointerView | null;
      material_change_events: MaterialChangeEventView[];
      invalidation_overrides: InvalidationOverrideView[];
    }>(
      "select * from graftvision_private.read_material_change_state($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.resourceType,
        input.resourceRootId,
      ],
    );
    const row = rows[0];
    if (row === undefined) {
      throw new DatabaseBoundaryError("readMaterialChangeState returned no row.");
    }
    return {
      pointer: row.pointer,
      materialChangeEvents: row.material_change_events,
      invalidationOverrides: row.invalidation_overrides,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "readMaterialChangeState");
  }
}

export async function versionRequiresReapproval(
  tx: TenantTransaction,
  resourceRootId: string,
  versionId: string,
): Promise<boolean> {
  assertUuid(resourceRootId, "resourceRootId");
  assertUuid(versionId, "versionId");

  try {
    const { rows } = await tx.query<{ requires_reapproval: boolean }>(
      "select graftvision_private.version_requires_reapproval($1::uuid, $2::uuid) as requires_reapproval",
      [resourceRootId, versionId],
    );
    return rows[0]?.requires_reapproval ?? false;
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "versionRequiresReapproval");
  }
}
