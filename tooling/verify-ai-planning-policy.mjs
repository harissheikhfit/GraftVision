import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const proposalMigrationName = migrationNames.find((name) => name.includes("ai_planning_proposals"));
assert(proposalMigrationName, "The AI-PLAN-001 planning proposal migration must exist.");

const [migration, boundary, planningIndex, databaseIndex, tests, labels, manifest] =
  await Promise.all([
    read(`supabase/migrations/${proposalMigrationName}`),
    read("packages/database/src/ai-planning/proposal.ts"),
    read("packages/database/src/ai-planning/index.ts"),
    read("packages/database/src/index.ts"),
    read("supabase/tests/database/ai_planning_proposals.test.sql"),
    read("packages/database/src/ai-planning/labels.ts"),
    read("package.json").then(JSON.parse),
  ]);

assert(migration.toLowerCase().includes("task: ai-plan-001"));

// Proposal ledger tables: envelope, items, decision, import, idempotency,
// zone overlays, feedback.
for (const fragment of [
  "create table public.ai_planning_proposal (",
  "create table public.ai_planning_proposal_item (",
  "create table public.ai_planning_proposal_decision (",
  "create table public.ai_planning_proposal_import (",
  "create table public.ai_planning_idempotency (",
  "create table public.ai_planning_zone_overlay (",
  "create table public.ai_planning_feedback (",
]) {
  assert(migration.includes(fragment), `AI planning migration is missing ${fragment}.`);
}

// Zone overlay table: kind check, hex color check, canonical colors pinned,
// opacity bounds, forced RLS.
for (const fragment of [
  "ai_planning_zone_overlay_canonical_color",
  "'donor_area'",
  "'implantation_area'",
  "'front_hairline'",
  "'#2F9E44'",
  "'#1C7ED6'",
  "'#F08C00'",
  "opacity > 0 and opacity <= 1",
  "^#[0-9A-Fa-f]{6}$",
]) {
  assert(
    migration.includes(fragment),
    `AI planning migration is missing overlay fragment ${fragment}.`,
  );
}

// Feedback table: append-only guard and training-data framing.
assert(
  migration.includes("create trigger ai_planning_feedback_append_only"),
  "AI planning feedback must have the append-only trigger.",
);
assert(
  migration.includes("AI_PLAN_FEEDBACK_IMMUTABLE"),
  "AI planning feedback updates and deletes must be denied.",
);
for (const fragment of [
  "ai_planning.feedback",
  "ai_planning.supersede",
  "record_ai_planning_feedback",
  "supersede_ai_planning_proposal",
]) {
  assert(migration.includes(fragment), `AI planning migration is missing ${fragment}.`);
}
assert(
  /training-data/i.test(migration),
  "AI planning migration must frame feedback as training-data capture.",
);

// Accepted is not approved: the status check must exclude the clinical-approval word.
const statusCheck = migration.match(/check \(status in \([^)]*\)\)/iu)?.[0] ?? "";
assert(
  statusCheck.length > 0 && !statusCheck.includes("'approved'"),
  "AI planning statuses must not include 'approved' (accepted is not a clinical approval).",
);

// The region taxonomy is never copied or constrained here (isolation boundary).
assert(
  !migration.includes("frontal_recipient_region"),
  "AI planning migration must not copy the provisional region taxonomy.",
);
assert(
  !migration.includes("region_code"),
  "AI planning migration must not constrain on region_code.",
);

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of [
  "ai_planning_proposal",
  "ai_planning_proposal_item",
  "ai_planning_proposal_decision",
  "ai_planning_proposal_import",
  "ai_planning_idempotency",
  "ai_planning_zone_overlay",
  "ai_planning_feedback",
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
}
assert(
  migration.includes(
    "revoke all on public.ai_planning_proposal, public.ai_planning_proposal_item,",
  ),
  "AI planning tables must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?ai_planning_(proposal|idempotency)/giu.test(migration),
  "AI planning tables must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER functions with pinned search path.
for (const fn of [
  "propose_ai_planning",
  "decide_ai_planning_proposal",
  "mark_ai_planning_proposal_imported",
  "read_ai_planning_proposal",
  "record_ai_planning_feedback",
  "supersede_ai_planning_proposal",
]) {
  assert(
    new RegExp(
      `create function graftvision_private\\.${fn}[\\s\\S]*?security definer[\\s\\S]*?set search_path = ''`,
      "iu",
    ).test(migration),
    `${fn} must be security definer with a pinned empty search path.`,
  );
  assert(
    migration.includes(`revoke all on function graftvision_private.${fn}(`),
    `${fn} must revoke execute from ordinary roles.`,
  );
}

// Doctor gating, lifecycle, idempotency, and audit markers.
assert(
  /create function graftvision_private\.assert_ai_planning_doctor_authority[\s\S]*?role_code = 'DOCTOR'[\s\S]*?doctor_verification/iu.test(
    migration,
  ),
  "AI planning must assert verified Doctor authority like the approval domain.",
);
for (const fragment of [
  "for update",
  "AI_PLAN_NOT_DOCTOR_AUTHORIZED",
  "AI_PLAN_NOT_PROPOSED",
  "AI_PLAN_NOT_IMPORTABLE",
  "AI_PLAN_REASON_REQUIRED",
  "AI_PLAN_ACCESS_DENIED",
  "IDEMPOTENCY_KEY_REUSED",
  "payload_hash",
  "ai_planning.propose",
  "ai_planning.decide",
  "ai_planning.import",
  "ai_planning.feedback",
  "ai_planning.supersede",
  "AI_PLAN_OVERLAY_COLOR_MISMATCH",
  "AI_PLAN_NOT_SUPERSEDABLE",
  "AI_PLAN_FEEDBACK_IMMUTABLE",
  "superseded_by_proposal_id",
]) {
  assert(migration.includes(fragment), `AI planning migration is missing ${fragment}.`);
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(planningIndex.includes('export * from "./proposal"'));
for (const fragment of [
  "DatabaseBoundaryError",
  "proposeAiPlanning",
  "decideAiPlanningProposal",
  "importAiPlanningProposal",
  "readAiPlanningProposal",
  "recordAiPlanningFeedback",
  "supersedeAiPlanningProposal",
  "propose_ai_planning",
  "decide_ai_planning_proposal",
  "mark_ai_planning_proposal_imported",
  "read_ai_planning_proposal",
  "record_ai_planning_feedback",
  "supersede_ai_planning_proposal",
  "AI_PLANNING_ZONE_KINDS",
  "AI_PLANNING_ZONE_COLORS",
  "overlays",
  "saveMeasurement",
  "saveModelCurve",
  "proposed_hairline",
  "catmull_rom",
  "preliminary-range",
  "v1-prototype",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `AI planning boundary is missing ${fragment}.`);
}
assert(
  !boundary.includes('from "pg"'),
  "AI planning boundary must not use a direct database client.",
);
assert(
  !boundary.includes('from "./graft-estimator"') &&
    !boundary.includes('from "./donor-assessment"') &&
    !boundary.includes('from "./hairline-suggestions"'),
  "AI planning boundary must not import the pure estimator modules.",
);
assert(databaseIndex.includes('export * from "./ai-planning"'));

// Every AI output carries provisional labeling.
assert(labels.toLowerCase().includes("provisional"), "AI planning labels must say provisional.");

// pgTAP coverage: happy path, doctor gating, terminal rejection, double
// decision, foreign tenant, idempotency.
for (const requiredTest of [
  "proposal is created with proposed status",
  "idempotent replay returns the same proposal",
  "changed replay payload is rejected",
  "non-Doctor decision is denied",
  "rejection without a reason is denied",
  "decision moves the proposal to accepted",
  "the deciding doctor is recorded",
  "a second decision on the same proposal is denied",
  "foreign-clinic decision is denied",
  "import moves the proposal to imported",
  "import records the created measurement version ids",
  "a rejected proposal cannot import",
  "proposal creation is audited",
  "proposal decision is audited",
  "proposal import is audited",
  "overlay proposal is created as proposed",
  "donor overlay carries the canonical green",
  "implantation overlay carries the canonical blue",
  "hairline overlay carries the canonical amber",
  "proposal read returns the zone overlays",
  "overlay color mismatch is rejected",
  "feedback is recorded",
  "feedback row exists",
  "feedback replay returns the same row",
  "feedback replay reports is_new false",
  "feedback is tenant isolated",
  "feedback updates are denied",
  "feedback deletes are denied",
  "supersede moves the proposal to superseded",
  "supersede reports is_new true",
  "old proposal row is superseded",
  "superseding proposal is recorded",
  "supersede is audited",
  "double supersede is denied",
  "supersede of a non-proposed proposal is denied",
  "supersede replay returns the same proposal",
  "supersede replay reports is_new false",
]) {
  assert(tests.includes(requiredTest), `AI planning pgTAP coverage is missing: ${requiredTest}.`);
}

assert.equal(
  manifest.scripts["verify:ai-planning-policy"],
  "node tooling/verify-ai-planning-policy.mjs",
);

console.log("AI planning policy verification passed.");
