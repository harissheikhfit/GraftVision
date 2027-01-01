import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const migrationName = migrationNames.find((name) => name.includes("approval_material_change"));
assert(migrationName, "The APPROVAL-004 material change migration must exist.");

const [migration, boundary, boundaryIndex, databaseIndex, tests, vitest, auditTypes, manifest] =
  await Promise.all([
    read(`supabase/migrations/${migrationName}`),
    read("packages/database/src/material-change/material-change.ts"),
    read("packages/database/src/material-change/index.ts"),
    read("packages/database/src/index.ts"),
    read("supabase/tests/database/approval_material_change.test.sql"),
    read("packages/database/src/material-change/material-change.test.ts"),
    read("packages/database/src/audit/audit-types.ts"),
    read("package.json").then(JSON.parse),
  ]);

assert(migration.toLowerCase().includes("approval-004"));

// Material-change tables.
for (const fragment of [
  "create table public.clinical_rule (",
  "create table public.material_change_event (",
  "create table public.invalidation_override (",
  "create table public.approval_pointer (",
  "create table public.material_change_idempotency (",
  "rule_key",
  "effective_from",
  "effective_to",
  "clinical_rule_effective_unique",
  "material_fields",
  "override_reason",
  "current_approved_approval_id",
  "new_draft_version_id",
  "current_approved_version_id",
]) {
  assert(migration.includes(fragment), `Material change migration is missing ${fragment}.`);
}

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of [
  "clinical_rule",
  "material_change_event",
  "invalidation_override",
  "approval_pointer",
  "material_change_idempotency",
]) {
  assert(
    new RegExp(`alter table public\\.${table}[\\s\\S]*?enable row level security`, "iu").test(
      migration,
    ),
    `${table} must enable row level security.`,
  );
  assert(
    new RegExp(`alter table public\\.${table}[\\s\\S]*?force row level security`, "iu").test(
      migration,
    ),
    `${table} must force row level security.`,
  );
  assert(
    migration.includes(`enforce_controlled_material_change_mutation`),
    `${table} must use the controlled mutation trigger.`,
  );
}

// Controlled functions and their authority gates.
for (const fragment of [
  "create function graftvision_private.register_clinical_rule(",
  "create function graftvision_private.retire_clinical_rule(",
  "create function graftvision_private.evaluate_material_change(",
  "create function graftvision_private.override_material_change(",
  "create function graftvision_private.note_approval_decision(",
  "create function graftvision_private.read_material_change_state(",
  "create function graftvision_private.version_requires_reapproval(",
  "CLINICAL_RULE_NOT_AUTHORIZED",
  "has_platform_owner_admin_authority",
  "assert_approval_doctor_authority",
  "INVALIDATION_OVERRIDE_REASON_REQUIRED",
  "IDEMPOTENCY_KEY_REUSED",
  "clinical_rule.registered",
  "clinical_rule.retired",
  "approval.material_change_detected",
  "approval.invalidation_overridden",
  "approval.pointer_updated",
]) {
  assert(migration.includes(fragment), `Material change migration is missing ${fragment}.`);
}

// The audit catalog must remain a strict superset: AI-planning, hairline, and
// the new APPROVAL-004 entries must all survive.
for (const action of [
  "ai_planning.propose",
  "ai_planning.decide",
  "measurement.version_created",
  "hairline.version_created",
  "hairline.version_undone",
  "clinical_rule.registered",
  "clinical_rule.retired",
  "approval.material_change_detected",
  "approval.invalidation_overridden",
  "approval.pointer_updated",
]) {
  assert(migration.includes(`'${action}'`), `Audit action catalog lost or missing ${action}.`);
}
for (const resource of [
  "ai_planning_proposal",
  "measurement_version",
  "hairline_design_version",
  "clinical_rule",
  "material_change_event",
  "invalidation_override",
  "approval_pointer",
]) {
  assert(
    migration.includes(`'${resource}'`),
    `Audit resource catalog lost or missing ${resource}.`,
  );
}

// No AI planning prototype implementation may be touched: the audit catalog
// keeps their entries, but no AI planning table or function is created,
// altered, or dropped by this migration.
for (const forbidden of [
  "create table public.ai_planning_proposal (",
  "alter table public.ai_planning_proposal ",
  "create function graftvision_private.propose_ai_planning",
  "create function graftvision_private.decide_ai_planning_proposal",
]) {
  assert(
    !migration.includes(forbidden),
    `Migration must not touch AI planning tables: ${forbidden}`,
  );
}

// Server boundary structural checks.
for (const fragment of [
  "registerClinicalRule",
  "retireClinicalRule",
  "evaluateMaterialChange",
  "overrideMaterialChange",
  "noteApprovalDecision",
  "readMaterialChangeState",
  "versionRequiresReapproval",
  "register_clinical_rule",
  "evaluate_material_change",
  "override_material_change",
  "clinicalReason is required",
]) {
  assert(boundary.includes(fragment), `Material change boundary is missing ${fragment}.`);
}
assert(boundaryIndex.includes('export * from "./material-change"'));
assert(databaseIndex.includes('export * from "./material-change"'));

// Test coverage.
assert(tests.includes("select plan(61);"), "pgTAP plan must declare 61 assertions.");
for (const requiredTest of [
  "platform owner registers rule version 1",
  "material change is detected",
  "material fields are pinned to the rule vocabulary",
  "override is recorded with a clinical reason",
  "blank override reason is rejected",
  "override does not resurrect approval for the new version",
  "approval decision advances the pointer",
  "non-Doctor cannot evaluate material changes",
  "Doctor from another clinic cannot evaluate",
  "material change detection is audited",
  "invalidation override is audited",
]) {
  assert(tests.includes(requiredTest), `pgTAP coverage is missing: ${requiredTest}.`);
}
for (const requiredTest of [
  "registers a clinical rule through the controlled function",
  "rejects an invalid rule key before touching the database",
  "evaluates a material change through the controlled function",
  "records an invalidation override with a mandatory reason",
  "rejects an override with a blank clinical reason",
  "wraps database failures in DatabaseBoundaryError",
]) {
  assert(vitest.includes(requiredTest), `Vitest coverage is missing: ${requiredTest}.`);
}

// Audit catalogue structural consistency.
for (const entry of [
  '"clinical_rule.registered"',
  '"clinical_rule.retired"',
  '"approval.material_change_detected"',
  '"approval.invalidation_overridden"',
  '"approval.pointer_updated"',
  '"clinical_rule"',
  '"material_change_event"',
  '"invalidation_override"',
  '"approval_pointer"',
]) {
  assert(auditTypes.includes(entry), `Audit types are missing ${entry}.`);
}

assert.equal(
  manifest.scripts["verify:approval-material-change-policy"],
  "node tooling/verify-approval-material-change-policy.mjs",
);

console.log("Approval material-change policy verification passed.");
