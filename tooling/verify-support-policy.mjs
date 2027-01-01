import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const accessMigrations = migrationNames.filter((name) => name.includes("_support_access.sql"));
const activationMigrations = migrationNames.filter((name) =>
  name.includes("_support_activation.sql"),
);
const governanceMigrations = migrationNames.filter((name) =>
  name.includes("_support_governance.sql"),
);
assert(accessMigrations.length === 1, "Exactly one SUPPORT-001 migration must exist.");
assert(activationMigrations.length === 1, "Exactly one SUPPORT-002 migration must exist.");
assert(governanceMigrations.length === 1, "Exactly one SUPPORT-003 migration must exist.");

const [
  accessMigration,
  activationMigration,
  governanceMigration,
  boundary,
  accessIndex,
  accessTests,
  activationTests,
  governanceTests,
  vitest,
  component,
  componentTest,
] = await Promise.all([
  read(`supabase/migrations/${accessMigrations[0]}`),
  read(`supabase/migrations/${activationMigrations[0]}`),
  read(`supabase/migrations/${governanceMigrations[0]}`),
  read("packages/database/src/support-access/support-access.ts"),
  read("packages/database/src/support-access/index.ts"),
  read("supabase/tests/database/support_access.test.sql"),
  read("supabase/tests/database/support_activation.test.sql"),
  read("supabase/tests/database/support_governance.test.sql"),
  read("packages/database/src/support-access/support-access.test.ts"),
  read("apps/web/src/components/support/support-banner.tsx"),
  read("apps/web/src/components/support/support-banner.test.tsx"),
]);

assert(accessMigration.toLowerCase().includes("task: support-001"));
assert(activationMigration.toLowerCase().includes("task: support-002"));
assert(governanceMigration.toLowerCase().includes("task: support-003"));

// No placeholder catalog fragments may survive.
for (const [label, migration] of [
  ["access", accessMigration],
  ["activation", activationMigration],
  ["governance", governanceMigration],
]) {
  assert(
    !migration.includes("__AUDIT_ACTIONS__"),
    `${label} migration still has an audit action placeholder.`,
  );
  assert(
    !migration.includes("__AUDIT_RESOURCE_TYPES__"),
    `${label} migration still has a resource type placeholder.`,
  );
}

// SUPPORT-001: grant lifecycle tables, immutability, fail-closed rule.
for (const fragment of [
  "create table public.support_grant (",
  "create table public.support_grant_event (",
  "unique (clinic_id, id)",
  "permitted_actions text[] not null",
  "payload_hash text not null",
  "support-access-v1",
  "SUPPORT_RULE_UNAVAILABLE",
  "SUPPORT_ENGINEER_INVALID",
  "SUPPORT_ACTIONS_INVALID",
  "SUPPORT_REASON_REQUIRED",
  "SUPPORT_DURATION_INVALID",
  "SUPPORT_SCOPE_INVALID",
  "SUPPORT_PATIENT_CLINIC_MISMATCH",
  "SUPPORT_IDEMPOTENCY_MISMATCH",
  "SUPPORT_GRANT_LIMIT_REACHED",
  "SUPPORT_SELF_APPROVAL_DENIED",
  "SUPPORT_NOT_CLINIC_AUTHORIZED",
  "SUPPORT_GRANT_NOT_APPROVABLE",
  "SUPPORT_GRANT_NOT_DENIABLE",
  "SUPPORT_GRANT_IMMUTABLE",
  "SUPPORT_GRANT_EVENT_IMMUTABLE",
  "graftvision.support_controlled",
  "support.grant_requested",
  "support.grant_approved",
  "support.grant_denied",
  "'support_grant'",
  "'support_grant_event'",
]) {
  assert(accessMigration.includes(fragment), `Access migration is missing ${fragment}.`);
}

// Sibling catalog entries must survive the re-declaration.
for (const fragment of [
  "'report.share_created'",
  "'clinic.create'",
  "'report_share'",
  "'support.grant_expired'",
  "'support_action_log'",
]) {
  assert(
    accessMigration.includes(fragment),
    `Access migration dropped sibling catalog entry ${fragment}.`,
  );
}

// SUPPORT-002: session activation, revocation, banner projection.
for (const fragment of [
  "create table public.support_activation (",
  "SUPPORT_GRANT_EXPIRED",
  "SUPPORT_GRANT_NOT_ACTIVE",
  "SUPPORT_GRANT_NOT_FOUND",
  "SUPPORT_GRANT_NOT_REVOKABLE",
  "SUPPORT_ENGINEER_MISMATCH",
  "SUPPORT_IDENTITY_MISMATCH",
  "SUPPORT_ACTIVATION_IMMUTABLE",
  "ended_reason = 'grant_revoked'",
  "Support engineer ",
  "support.session_started",
  "support.session_ended",
  "support.grant_revoked",
  "'support_activation'",
]) {
  assert(activationMigration.includes(fragment), `Activation migration is missing ${fragment}.`);
}

// SUPPORT-003: choke point, the five forbidden actions, immutable log.
for (const fragment of [
  "create table public.support_action_log (",
  "SUPPORT_ACTION_FORBIDDEN",
  "SUPPORT_ACTION_NOT_PERMITTED",
  "SUPPORT_SUMMARY_REQUIRED",
  "SUPPORT_ACTION_LOG_IMMUTABLE",
  "'clinical_approve'",
  "'role_change'",
  "'share'",
  "'export'",
  "'delete'",
  "support.action_logged",
  "'support_action_log'",
]) {
  assert(governanceMigration.includes(fragment), `Governance migration is missing ${fragment}.`);
}

// Boundary: server-only, validated inputs, safe errors.
for (const fragment of [
  'import "server-only"',
  "SUPPORT-001",
  "SUPPORT-002",
  "SUPPORT-003",
  "support-access-v1",
  "requestSupportGrant",
  "approveSupportGrant",
  "denySupportGrant",
  "activateSupportSession",
  "revokeSupportGrant",
  "getActiveSupportGrants",
  "logSupportAction",
  "getSupportGrantReview",
  "request_support_grant",
  "approve_support_grant",
  "deny_support_grant",
  "activate_support_session",
  "revoke_support_grant",
  "get_active_support_grants",
  "log_support_action",
  "get_support_grant_review",
  "DatabaseBoundaryError",
  "permittedActions must be a non-empty subset of view, diagnose, configure",
]) {
  assert(boundary.includes(fragment), `Support boundary is missing ${fragment}.`);
}
assert(!boundary.includes("new Client("), "Support boundary must not open a direct PG client.");
assert(!boundary.includes("new Pool("), "Support boundary must not open a direct PG pool.");
assert(
  accessIndex.includes('export * from "./support-access"'),
  "Support index must re-export the boundary.",
);

// pgTAP suites: fail-closed rule, replay, self-approve, cross-tenant,
// forbidden actions, bypass attempts, review.
for (const fragment of [
  "select plan(",
  "SUPPORT_RULE_UNAVAILABLE",
  "SUPPORT_SELF_APPROVAL_DENIED",
  "SUPPORT_NOT_CLINIC_AUTHORIZED",
  "SUPPORT_IDEMPOTENCY_MISMATCH",
  "SUPPORT_GRANT_LIMIT_REACHED",
  "SUPPORT_GRANT_IMMUTABLE",
]) {
  assert(accessTests.includes(fragment), `Access pgTAP suite is missing ${fragment}.`);
}
for (const fragment of [
  "select plan(",
  "SUPPORT_GRANT_EXPIRED",
  "SUPPORT_GRANT_NOT_ACTIVE",
  "SUPPORT_ENGINEER_MISMATCH",
  "grant_revoked",
  "ended_reason = 'grant_revoked'",
]) {
  assert(activationTests.includes(fragment), `Activation pgTAP suite is missing ${fragment}.`);
}
for (const fragment of [
  "select plan(",
  "SUPPORT_ACTION_FORBIDDEN",
  "SUPPORT_ACTION_NOT_PERMITTED",
  "SUPPORT_ACTION_LOG_IMMUTABLE",
  "clinical_approve",
  "role_change",
  "'share'",
  "'export'",
  "'delete'",
]) {
  assert(governanceTests.includes(fragment), `Governance pgTAP suite is missing ${fragment}.`);
}

// Vitest boundary tests.
for (const fragment of [
  "support-access-v1",
  "rejects a blank reason before the database",
  "rejects forbidden actions before the database",
  "rejects a blank summary before the database",
  "allow-lists exactly view, diagnose, configure",
]) {
  assert(vitest.includes(fragment), `Support Vitest suite is missing ${fragment}.`);
}

// UI banner: metadata only, client component, no raw colors.
for (const fragment of [
  '"use client"',
  'from "@graftvision/ui"',
  "support-access-active",
  "SupportBanner",
  "engineerLabel",
  "expiresAtLabel",
]) {
  assert(component.includes(fragment), `Support banner is missing ${fragment}.`);
}
assert(!component.match(/#[0-9a-fA-F]{3,8}\b/), "Support banner must not use raw color values.");
for (const requiredTest of [
  "renders nothing when no grant is active",
  "renders one banner per active grant with metadata only",
  "announces the banner to assistive technology",
  "carries no patient data",
]) {
  assert(componentTest.includes(requiredTest), `Banner test is missing: ${requiredTest}.`);
}

// Wiring snippets (applied by the maintainer; reported, not asserted,
// because this verifier runs before they are applied):
const manifest = await read("package.json").then(JSON.parse);
const wiringSnippets = [
  '  "verify:support-policy": "node tooling/verify-support-policy.mjs",',
  '  "check": "<existing> && node tooling/verify-support-policy.mjs",',
  '  export * from "./support-access";  // packages/database/src/index.ts',
  '  "support.grant_requested", "support.grant_approved", "support.grant_denied",',
  '  "support.grant_expired", "support.grant_revoked", "support.session_started",',
  '  "support.session_ended", "support.action_logged"  // audit-types.ts actions',
  '  "support_grant", "support_grant_event", "support_activation",',
  '  "support_action_log"  // audit-types.ts resource types',
];
const wiring = {
  verifyScript:
    manifest.scripts?.["verify:support-policy"] === "node tooling/verify-support-policy.mjs",
  checkChain:
    typeof manifest.scripts?.["check"] === "string" &&
    manifest.scripts["check"].includes("node tooling/verify-support-policy.mjs"),
};
if (!wiring.verifyScript || !wiring.checkChain) {
  console.log("Wiring snippets for the maintainer (package.json is not edited by this task):");
  for (const snippet of wiringSnippets) console.log(`  ${snippet}`);
} else {
  console.log("package.json wiring present.");
}

console.log("Support access policy verification passed.");
