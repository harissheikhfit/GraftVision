import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const approvalMigrationName = migrationNames.find((name) => name.includes("approval_domain"));
assert(approvalMigrationName, "The APPROVAL-002 approval domain migration must exist.");

const [migration, boundary, approvalIndex, databaseIndex, tests, vitest, auditTypes, manifest] =
  await Promise.all([
    read(`supabase/migrations/${approvalMigrationName}`),
    read("packages/database/src/approval/approval.ts"),
    read("packages/database/src/approval/index.ts"),
    read("packages/database/src/index.ts"),
    read("supabase/tests/database/approval_foundation.test.sql"),
    read("packages/database/src/approval/approval.test.ts"),
    read("packages/database/src/audit/audit-types.ts"),
    read("package.json").then(JSON.parse),
  ]);

assert(migration.toLowerCase().includes("task: approval-002"));

// Reusable approval/version domain tables.
for (const fragment of [
  "create table public.approval_request (",
  "create table public.approval_idempotency (",
  "approval_request_one_open_per_root",
  "approval_request_one_approved_per_root",
  "approval_request_clinic_idempotency_unique",
  "approval_request_decision_check",
  "'graft_plan_version'",
  "'measurement_version'",
  "'hairline_design_version'",
  "'report_version'",
  "approval_request_decision_check",
  "'submitted'",
  "'approved'",
  "'rejected'",
  "'amended'",
  "'superseded'",
  "source_revision",
  "dependency_revisions",
  "superseded_by_approval_id",
]) {
  assert(migration.includes(fragment), `Approval migration is missing ${fragment}.`);
}

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of ["approval_request", "approval_idempotency"]) {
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
    migration.includes(
      "revoke all on public.approval_request, public.approval_idempotency from public, anon, authenticated",
    ),
    "approval tables must revoke ordinary access.",
  );
}
assert(
  !/create policy[\s\S]*?approval_(request|idempotency)/giu.test(migration),
  "Approval tables must expose no ordinary policies.",
);

// Five controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of [
  "submit_approval",
  "approve_approval",
  "reject_approval",
  "amend_approval",
  "supersede_approval",
]) {
  assert(
    new RegExp(
      `create function graftvision_private\\.${functionName}[\\s\\S]*?security definer[\\s\\S]*?set search_path = ''`,
      "iu",
    ).test(migration),
    `${functionName} must be security definer with a pinned empty search path.`,
  );
  assert(
    migration.includes(`revoke all on function graftvision_private.${functionName}`),
    `${functionName} must revoke execute from ordinary roles.`,
  );
}

// Transaction, concurrency, idempotency, revision, authority, tenant markers.
for (const fragment of [
  "for update",
  "IDEMPOTENCY_KEY_REUSED",
  "payload_hash",
  "APPROVAL_SOURCE_REVISION_CONFLICT",
  "APPROVAL_NOT_SUBMITTED",
  "APPROVAL_REASON_REQUIRED",
  "APPROVAL_SUPERSEDE_MISMATCH",
  "APPROVAL_NOT_DOCTOR_AUTHORIZED",
  "role_code = 'DOCTOR'",
  "APPROVAL_ACCESS_DENIED",
  "approval.submitted",
  "approval.approved",
  "approval.rejected",
  "approval.amended",
  "approval.superseded",
  "approval_request",
]) {
  assert(migration.includes(fragment), `Approval migration is missing ${fragment}.`);
}

// Reusable approval attributes: approver identity, clinic/patient scope, resource
// type/root/exact version, type/decision/reason/time, source revision, dependencies,
// and supersession/replacement links.
for (const column of [
  "requested_by_platform_user_id",
  "decided_by_platform_user_id",
  "decision_reason",
  "resource_type",
  "resource_root_id",
  "resource_id",
  "approval_type",
  "source_revision",
  "dependency_revisions",
  "supersedes_approval_id",
  "superseded_by_approval_id",
  "idempotency_key",
]) {
  assert(migration.includes(column), `Approval migration is missing ${column}.`);
}

assert(
  !migration.toLowerCase().includes("report_generation"),
  "APPROVAL-002 must not implement report generation.",
);

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(approvalIndex.includes('export * from "./approval"'));
for (const functionName of [
  "submitApproval",
  "approveApproval",
  "rejectApproval",
  "amendApproval",
  "supersedeApproval",
]) {
  assert(boundary.includes(functionName), `Approval boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "submit_approval",
  "approve_approval",
  "reject_approval",
  "amend_approval",
  "supersede_approval",
  "dependencyRevisions",
  "sourceRevision",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `Approval boundary is missing ${fragment}.`);
}
assert(!boundary.includes('from "pg"'), "Approval boundary must not use a direct database client.");
assert(databaseIndex.includes('export * from "./approval"'));

// pgTAP coverage: transactions, concurrency, idempotency, authority, revisions, tenant.
for (const requiredTest of [
  "replaying the same idempotency key and payload returns the same approval",
  "reusing an idempotency key with a different payload is rejected",
  "a concurrent second open request for the same resource root is rejected",
  "approve transitions a submitted request to approved",
  "approve writes exactly one approval audit event",
  "replaying an approval decision returns the recorded result",
  "a second approver cannot re-approve a decided request",
  "approve rejects a stale expected source revision",
  "reject transitions a submitted request to rejected",
  "amend transitions a submitted request to amended",
  "approving a newer revision automatically supersedes the prior approval",
  "a Doctor from another clinic cannot decide a foreign approval",
  "a non-Doctor cannot submit an approval request",
  "direct approval request mutation is denied",
  "a failed transaction rolls back the approval, idempotency, and audit rows",
]) {
  assert(tests.includes(requiredTest), `Approval pgTAP coverage is missing: ${requiredTest}.`);
}

// Vitest coverage: validation, dispatch, idempotency input, safe errors.
for (const requiredTest of [
  "submits an approval with pinned source and dependency revisions",
  "rejects invalid submit inputs before the database call",
  "approves with the exact expected source revision",
  "rejects invalid approve inputs before the database call",
  "rejects an approval with a mandatory decision reason",
  "amends an approval with a mandatory decision reason",
  "supersedes an approval with a validated replacement",
  "maps database failures to explicit safe errors",
  "rejects missing or malformed approval results",
]) {
  assert(vitest.includes(requiredTest), `Approval Vitest coverage is missing: ${requiredTest}.`);
}

// Audit catalogue structural consistency.
assert(auditTypes.includes('"approval.submitted"'));
assert(auditTypes.includes('"approval.approved"'));
assert(auditTypes.includes('"approval_request"'));

assert.equal(manifest.scripts["verify:approval-policy"], "node tooling/verify-approval-policy.mjs");

console.log("Approval policy verification passed.");
