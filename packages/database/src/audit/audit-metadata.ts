import "server-only";

import { AuditWriteError } from "./audit-error";
import {
  AUDIT_METADATA_KEYS,
  AUDIT_METADATA_MAX_BYTES,
  type AuditMetadata,
  type AuditMetadataKey,
} from "./audit-types";

const metadataKeySet = new Set<string>(AUDIT_METADATA_KEYS);
const safeCodePattern = /^[A-Za-z][A-Za-z0-9_.:-]{0,63}$/u;
const changedFieldPattern = /^[a-z][a-z0-9_]{0,62}$/u;
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const supportModuleScopes = new Set([
  "patients",
  "consultations",
  "scans",
  "measurements",
  "graft_plans",
  "reports",
  "clinic_settings",
  "user_management",
  "subscription_billing",
  "report_metadata",
]);

const supportActionValues = new Set(["view", "diagnose", "configure"]);
const isoTimestamptzPattern =
  /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$/;

// Mirrors the SQL validator's bounded-integer group
// (affected_count, current_revision, expected_revision, new_version,
// result_revision, revision, geometry_revision, ended_activation_count):
// safe integers 0..1_000_000.
const boundedIntegerKeys = new Set<AuditMetadataKey>([
  "affected_count",
  "current_revision",
  "ended_activation_count",
  "expected_revision",
  "geometry_revision",
  "new_version",
  "result_revision",
  "revision",
]);

// Mirrors the SQL validator's UUID group.
const uuidKeys = new Set<AuditMetadataKey>([
  "annotation_package_id",
  "asset_id",
  "engineer_platform_user_id",
  "grant_id",
  "model_package_id",
  "scan_session_id",
]);

function isPlainObject(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }

  const prototype: unknown = Object.getPrototypeOf(value);
  return prototype === Object.prototype || prototype === null;
}

function assertSafeCode(value: unknown): asserts value is string {
  if (typeof value !== "string" || !safeCodePattern.test(value)) {
    throw new AuditWriteError("INVALID_AUDIT_METADATA");
  }
}

function assertChangedFields(value: unknown): asserts value is readonly string[] {
  if (
    !Array.isArray(value) ||
    value.length > 32 ||
    value.some((field) => typeof field !== "string" || !changedFieldPattern.test(field))
  ) {
    throw new AuditWriteError("INVALID_AUDIT_METADATA");
  }
}

function validateMetadataValue(key: AuditMetadataKey, value: unknown): void {
  if (boundedIntegerKeys.has(key)) {
    if (!Number.isSafeInteger(value) || (value as number) < 0 || (value as number) > 1_000_000) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  if (key === "changed_fields") {
    assertChangedFields(value);
    return;
  }

  if (key === "duration_hours") {
    if (!Number.isSafeInteger(value) || (value as number) < 1 || (value as number) > 1_000_000) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  if (uuidKeys.has(key)) {
    if (typeof value !== "string" || !uuidPattern.test(value)) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  if (key === "patient_id") {
    // Operational (non-patient) support scopes record an explicit null.
    if (value !== null && (typeof value !== "string" || !uuidPattern.test(value))) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  if (key === "module_scope") {
    if (typeof value !== "string" || !supportModuleScopes.has(value)) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  if (key === "action") {
    // Exactly the actions assert_support_action_allowed permits; the
    // forbidden actions stay rejected.
    if (typeof value !== "string" || !supportActionValues.has(value)) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  if (key === "expires_at") {
    // ISO-8601 timestamptz string as emitted by jsonb_build_object on a
    // timestamptz value: strict shape plus a real calendar date.
    if (
      typeof value !== "string" ||
      !isoTimestamptzPattern.test(value) ||
      Number.isNaN(Date.parse(value))
    ) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  if (key === "reason") {
    // Mirrors the SQL rule: non-blank text, at most 1000 characters.
    if (typeof value !== "string" || value.trim().length === 0 || value.length > 1000) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }
    return;
  }

  assertSafeCode(value);
}

export function validateAuditMetadata(value: unknown): AuditMetadata {
  if (!isPlainObject(value)) {
    throw new AuditWriteError("INVALID_AUDIT_METADATA");
  }

  for (const [key, metadataValue] of Object.entries(value)) {
    if (!metadataKeySet.has(key)) {
      throw new AuditWriteError("INVALID_AUDIT_METADATA");
    }

    validateMetadataValue(key as AuditMetadataKey, metadataValue);
  }

  let serialised: string;

  try {
    serialised = JSON.stringify(value);
  } catch {
    throw new AuditWriteError("INVALID_AUDIT_METADATA");
  }

  if (Buffer.byteLength(serialised, "utf8") > AUDIT_METADATA_MAX_BYTES) {
    throw new AuditWriteError("AUDIT_METADATA_TOO_LARGE");
  }

  return value;
}
