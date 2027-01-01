import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const episodeMigrationName = migrationNames.find((name) => name.includes("surgery_episode"));
assert(episodeMigrationName, "The SURGERY-001 surgery episode migration must exist.");

const [
  migration,
  boundary,
  boundaryIndex,
  boundaryTest,
  databaseIndex,
  tests,
  panel,
  panelTest,
  auditTypes,
  manifest,
] = await Promise.all([
  read(`supabase/migrations/${episodeMigrationName}`),
  read("packages/database/src/surgery-episode/surgery-episode.ts"),
  read("packages/database/src/surgery-episode/index.ts"),
  read("packages/database/src/surgery-episode/surgery-episode.test.ts"),
  read("packages/database/src/index.ts"),
  read("supabase/tests/database/surgery_episode.test.sql"),
  read("apps/web/src/components/surgery-episode/SurgeryEpisodePanel.tsx"),
  read("apps/web/src/components/surgery-episode/SurgeryEpisodePanel.test.tsx"),
  read("packages/database/src/audit/audit-types.ts"),
  read("package.json").then(JSON.parse),
]);

assert(migration.includes("Task: SURGERY-001"));

// The episode migration must run after the report repairs and the review migration.
const reviewMigrationName = migrationNames.find((name) => name.includes("measurement_review"));
assert(
  reviewMigrationName < episodeMigrationName,
  "The surgery episode migration must sort after the measurement review migration.",
);

// Episode domain tables and lifecycle.
for (const fragment of [
  "create table public.surgery_episode (",
  "create table public.surgery_episode_idempotency (",
  "create or replace function graftvision_private.create_surgery_episode(",
  "create or replace function graftvision_private.transition_surgery_episode(",
  "create or replace function graftvision_private.get_surgery_episode(",
  "create function graftvision_private.surgery_transition_rule(",
  "surgery_episode_one_per_consultation",
  "preliminary_plan_link",
  "'SURGERY-PERM-001'",
  "'SURGERY-PERM-002'",
]) {
  assert(migration.includes(fragment), `Episode migration is missing ${fragment}.`);
}

// Permission inserts follow the repo convention: permission_definition and
// role_permission use `permission_id`, not `permission_code`.
assert(
  migration.includes("insert into public.permission_definition (permission_id)"),
  "Episode permission seed must use permission_id.",
);
assert(
  migration.includes("insert into public.role_permission (role_code, permission_id)"),
  "Episode role grant must use permission_id.",
);
assert(
  !migration.includes("permission_code"),
  "Episode migration must not reference the nonexistent permission_code column.",
);

// Fail-closed vocabulary and audit actions.
for (const fragment of [
  "SURGERY_PATIENT_NOT_ACTIVE",
  "SURGERY_PLAN_LINK_INVALID",
  "SURGERY_PLAN_LINEAGE_INVALID",
  "SURGERY_TRANSITION_INVALID",
  "SURGERY_TRANSITION_RULE_UNAVAILABLE",
  "SURGERY_REASON_REQUIRED",
  "SURGERY_IDEMPOTENCY_MISMATCH",
  "surgery.episode_created",
  "surgery.episode_transitioned",
  "request_family in ('create', 'transition')",
]) {
  assert(migration.includes(fragment), `Episode migration is missing ${fragment}.`);
}

// Idempotent replay must be checked before revision/state rejection inside
// the transition function: a retry of a successful transition carries the
// pre-advance revision.
const transitionBody = migration.slice(
  migration.indexOf("create or replace function graftvision_private.transition_surgery_episode("),
);
assert(
  transitionBody.indexOf("SURGERY_IDEMPOTENCY_MISMATCH") <
    transitionBody.indexOf("SURGERY_REVISION_CONFLICT"),
  "Transition replay check must precede revision rejection.",
);
assert(
  transitionBody.indexOf("SURGERY_IDEMPOTENCY_MISMATCH") <
    transitionBody.indexOf("SURGERY_TRANSITION_INVALID"),
  "Transition replay check must precede state rejection.",
);
assert(
  migration.includes("graftvision:dangerous-sql-approved task=SURGERY-001"),
  "Episode migration must carry the reviewed dangerous-SQL annotation.",
);

// The idempotency hash covers the logical request identity only.
assert(
  !migration.includes("p_idempotency_key::text"),
  "Episode idempotency hashes must not include the per-attempt key.",
);

// Only an approved graft-plan approval may anchor an episode.
assert(
  migration.includes("resource_type <> 'graft_plan_version'") &&
    migration.includes("approval_status <> 'approved'"),
  "Episode creation must require an approved graft-plan approval.",
);

// Controlled access: forced RLS, no ordinary policies, revoked functions.
for (const table of ["surgery_episode", "surgery_episode_idempotency"]) {
  assert(
    migration.includes(`alter table public.${table} enable row level security`),
    `Episode table ${table} must enable RLS.`,
  );
}
assert(migration.includes("force row level security"), "Episode tables must force RLS.");
for (const fn of [
  "create_surgery_episode(uuid, uuid, uuid, date, uuid, uuid)",
  "transition_surgery_episode(uuid, uuid, uuid, integer, text, text, uuid)",
  "get_surgery_episode(uuid, uuid, uuid)",
  "surgery_transition_rule()",
]) {
  assert(
    migration.includes(`revoke all on function graftvision_private.${fn}`),
    `Episode migration must revoke ${fn}.`,
  );
}

// Server-only boundary: validation, dispatch, safe errors, no direct client.
for (const fragment of [
  "createSurgeryEpisode",
  "transitionSurgeryEpisode",
  "getSurgeryEpisode",
  "episodeDate",
  "preliminaryPlanLink",
  "toState",
  "reason",
]) {
  assert(boundary.includes(fragment), `Episode boundary is missing ${fragment}.`);
}
assert(boundary.includes('import "server-only"'), "Episode boundary must be server-only.");
assert(!boundary.includes('from "pg"'), "Episode boundary must not use a direct database client.");
assert(boundaryIndex.includes('export * from "./surgery-episode"'));
assert(databaseIndex.includes('export * from "./surgery-episode"'));

// Boundary Vitest coverage.
for (const requiredTest of [
  "creates an episode anchored to the approved plan",
  "rejects a malformed episode date before the database call",
  "maps database failures to explicit safe errors",
  "transitions the episode lifecycle",
  "rejects an invalid target state before the database call",
  "rejects a blank reason before the database call",
  "passes the transition reason through to the database call",
  "returns the episode with the pinned plan link",
  "rejects a malformed plan link from the database",
]) {
  assert(
    boundaryTest.includes(requiredTest),
    `Episode Vitest coverage is missing: ${requiredTest}.`,
  );
}

// pgTAP coverage: creation, plan link, patient validity, lifecycle, idempotency.
for (const requiredTest of [
  "Doctor can create the surgery episode",
  "episode pins the exact approved plan revision",
  "creation writes the audit row",
  "the original consultation is immutable under episode creation",
  "key reuse with a different date is rejected",
  "assistant cannot create an episode",
  "a non-approved plan cannot anchor an episode",
  "a plan designed for another consultation cannot anchor the episode",
  "a second episode for the same consultation is rejected",
  "an archived patient cannot anchor an episode",
  "transition fails closed without the versioned transition rule",
  "platform owner registers surgery-transition-v1",
  "scheduled -> in_progress bumps the revision",
  "transition writes the audit row",
  "transition replay returns is_new=false",
  "in_progress -> completed is allowed",
  "a completed episode is terminal",
  "a stale revision is rejected",
  "scheduled -> completed skips a lifecycle step and is rejected",
  "cancellation without a reason is rejected",
  "cancellation with a blank reason is rejected",
  "cancellation with a reason advances the revision",
  "the cancellation reason is audited",
  "read exposes the consultation reference",
]) {
  assert(tests.includes(requiredTest), `Episode pgTAP coverage is missing: ${requiredTest}.`);
}
assert(
  tests.includes("set_test_tenant_context"),
  "Episode pgTAP must set the test tenant context before Doctor calls.",
);

// Episode UI: shared primitives only, preserved consultation reference, Doctor-gated transitions.
assert(panel.includes('"use client"'), "Episode panel must be a client component.");
assert(panel.includes('from "@graftvision/ui"'), "Episode panel must use shared UI primitives.");
assert(!/#[0-9a-fA-F]{3,8}\b/.test(panel), "Episode panel must not use raw color values.");
assert(
  panel.includes("preserved, read-only"),
  "Episode panel must mark the consultation reference as preserved.",
);
assert(panel.includes("canTransition"), "Episode panel transitions must be role gated.");

for (const requiredTest of [
  "shows the preserved consultation reference and the exact plan revision",
  "offers the legal next transitions for a scheduled episode",
  "shows no actions for a terminal episode",
]) {
  assert(panelTest.includes(requiredTest), `Episode panel tests are missing: ${requiredTest}.`);
}

// Audit catalogue structural consistency.
assert(auditTypes.includes('"surgery.episode_created"'));
assert(auditTypes.includes('"surgery.episode_transitioned"'));

assert.equal(
  manifest.scripts["verify:surgery-episode-policy"],
  "node tooling/verify-surgery-episode-policy.mjs",
);

console.log("Surgery episode policy verification passed.");
