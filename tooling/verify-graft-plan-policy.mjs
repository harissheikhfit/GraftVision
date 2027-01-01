import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const graftPlanMigrationName = migrationNames.find((name) => name.includes("graft_plan_domain"));
assert(graftPlanMigrationName, "The GRAFT-001 graft plan domain migration must exist.");

const [migration, boundary, graftPlanIndex, databaseIndex, tests, vitest, auditTypes, manifest] =
  await Promise.all([
    read(`supabase/migrations/${graftPlanMigrationName}`),
    read("packages/database/src/graft-plan/graft-plan.ts"),
    read("packages/database/src/graft-plan/index.ts"),
    read("packages/database/src/index.ts"),
    read("supabase/tests/database/graft_plan_foundation.test.sql"),
    read("packages/database/src/graft-plan/graft-plan.test.ts"),
    read("packages/database/src/audit/audit-types.ts"),
    read("package.json").then(JSON.parse),
  ]);

assert(migration.toLowerCase().includes("task: graft-001"));

// Graft plan tables, versioned content, and the preliminary label.
for (const fragment of [
  "create table public.graft_plan (",
  "create table public.graft_plan_version (",
  "create table public.graft_plan_idempotency (",
  "zones",
  "donor",
  "total_estimate_grafts",
  "plan_state",
  "stale_trigger",
  "preliminary_label",
  "source_hairline_design_version_id",
  "graft.plan_version_created",
  "graft.plan_invalidated",
]) {
  assert(migration.includes(fragment), `Graft plan migration is missing ${fragment}.`);
}

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of ["graft_plan", "graft_plan_version", "graft_plan_idempotency"]) {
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
    "revoke all on public.graft_plan, public.graft_plan_version, public.graft_plan_idempotency",
  ),
  "graft plan tables must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?graft_plan/giu.test(migration),
  "Graft plan tables must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of [
  "save_graft_plan",
  "invalidate_graft_plan",
  "assert_graft_plan_doctor_authority",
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

// Manual/authored only: no AI estimate may enter the graft-plan domain.
// (The shared audit catalog copy is out of scope for this check.)
const graftPlanDefinition = [
  ...migration.matchAll(
    /create (?:table public\.graft_plan\w*|function graftvision_private\.(?:save|invalidate)_graft_plan)[\s\S]*?(?=;\n(?:create|alter|revoke|select|$))/giu,
  ),
]
  .map((match) => match[0])
  .join("\n");
assert(graftPlanDefinition.length > 0, "Graft plan table/function definitions must be found.");
for (const identifier of ["_ai_", "_model_", "suggestion_", "inference_"]) {
  assert(
    !graftPlanDefinition.includes(identifier),
    `GRAFT-001 must not introduce AI graft concepts (found ${identifier}).`,
  );
}

// Revision, idempotency, authority, tenant markers, transparency markers.
for (const fragment of [
  "for update",
  "GRAFT_PLAN_IDEMPOTENCY_MISMATCH",
  "GRAFT_PLAN_REVISION_CONFLICT",
  "GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED",
  "GRAFT_PLAN_REGION_INVALID",
  "GRAFT_PLAN_MEASUREMENT_INVALID",
  "GRAFT_PLAN_HAIRLINE_INVALID",
  "GRAFT_PLAN_ZONES_INVALID",
  "GRAFT_PLAN_DONOR_INVALID",
  "GRAFT_PLAN_STALE",
  "GRAFT_PLAN_NOT_INVALIDATABLE",
  "GRAFT_PLAN_TRIGGER_INVALID",
  "GRAFT_PLAN_ACCESS_DENIED",
  "role_code = 'DOCTOR'",
  "'area_times_density_v1'",
  "Preliminary graft plan — requires formal doctor approval.",
]) {
  assert(migration.includes(fragment), `Graft plan migration is missing ${fragment}.`);
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(graftPlanIndex.includes('export * from "./graft-plan"'));
for (const functionName of [
  "saveGraftPlan",
  "readGraftPlan",
  "invalidateGraftPlan",
  "submitGraftPlanForApproval",
]) {
  assert(boundary.includes(functionName), `Graft plan boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "save_graft_plan",
  "invalidate_graft_plan",
  "submitApproval",
  "graft_plan_version",
  "GRAFT_PLAN_PRELIMINARY_LABEL",
  "GRAFT_PLAN_FORMULAS",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `Graft plan boundary is missing ${fragment}.`);
}
assert(
  !boundary.includes('from "pg"'),
  "Graft plan boundary must not use a direct database client.",
);
assert(databaseIndex.includes('export * from "./graft-plan"'));

// pgTAP coverage: versions, transparency, invalidation, idempotency, authority, tenant.
for (const requiredTest of [
  "graft plan table exists",
  "graft plan version table exists",
  "graft plan idempotency table exists",
  "controlled graft plan save function exists",
  "controlled graft plan invalidate function exists",
  "graft plan Doctor authority assertion function exists",
  "every plan version carries the preliminary label",
  "server recomputes the zone estimate from area and density",
  "plan totals equal the zone sums",
  "doctor adjustment overrides the computed estimate with a reason",
  "graft plan save is audited",
  "replaying the same idempotency key returns the existing plan",
  "changed replay payload is rejected",
  "new version preserves immutable lineage",
  "stale revision is rejected",
  "missing density is rejected",
  "missing area is rejected",
  "unknown formula is rejected",
  "inverted range is rejected",
  "adjustment without a reason is rejected",
  "foreign-clinic region version is rejected",
  "foreign-clinic hairline version is rejected",
  "invalidation appends a stale version recording the trigger",
  "invalidation is audited",
  "invalidating an already-stale plan is rejected",
  "saving on a stale plan is rejected",
  "assistant cannot save a graft plan",
  "assistant cannot invalidate a graft plan",
  "mismatched consultation save is rejected",
]) {
  assert(tests.includes(requiredTest), `Graft plan pgTAP coverage is missing: ${requiredTest}.`);
}

// Vitest coverage: validation, dispatch, preliminary label, approval wiring, safe errors.
for (const requiredTest of [
  "saves a plan version through the controlled function",
  "rejects an empty zone list before the database call",
  "rejects a zone with no density before the database call",
  "rejects an unknown formula before the database call",
  "rejects an inverted range before the database call",
  "rejects a doctor adjustment without a reason before the database call",
  "rejects an empty donor note before the database call",
  "reads the current plan with its preliminary label intact",
  "refuses a plan whose preliminary label is missing",
  "invalidates a plan through the controlled function",
  "rejects an invalidation without a trigger note before the database call",
  "submits the plan version as a graft_plan_version approval resource",
  "wraps database failures in a boundary error",
]) {
  assert(vitest.includes(requiredTest), `Graft plan Vitest coverage is missing: ${requiredTest}.`);
}

// Audit catalogue structural consistency.
assert(auditTypes.includes('"graft.plan_version_created"'));
assert(auditTypes.includes('"graft.plan_invalidated"'));
assert(auditTypes.includes('"graft_plan"'));
assert(auditTypes.includes('"graft_plan_version"'));

// GRAFT-002: doctor planning UI policy checks.
const [graftPlanPanel, graftPlanPanelTest] = await Promise.all([
  read("apps/web/src/components/graft-plan/GraftPlanPanel.tsx"),
  read("apps/web/src/components/graft-plan/GraftPlanPanel.test.tsx"),
]);

assert(graftPlanPanel.includes('"use client"'), "Graft plan panel must be a client component.");
assert(
  graftPlanPanel.includes("export function GraftPlanPanel"),
  "Graft plan panel component must be exported.",
);

// Preliminary labels and transparency: never presented without the preliminary label,
// zone table with disclosed formulas, doctor adjustments with reasons, donor note.
for (const fragment of [
  "preliminaryLabel",
  "GRAFT_PLAN_FORMULA_DISCLOSURE",
  "PatientSafeBadge",
  "Zone allocations with disclosed formulas",
  "Planned grafts (not actual)",
  "doctor-adjusted",
  "canEdit",
  "conflict",
  "planState",
]) {
  assert(graftPlanPanel.includes(fragment), `Graft plan panel is missing ${fragment}.`);
}

// Manual-only UI: no AI estimator integration, no AI identifiers.
for (const identifier of ["ai-planning", "inference_", "suggestion_", "AiAssistedBadge"]) {
  assert(
    !graftPlanPanel.toLowerCase().includes(identifier.toLowerCase()),
    `Graft plan panel must not integrate AI concepts (found ${identifier}).`,
  );
}

// Shared-token UI compliance: no raw hex colors, no inline styles.
assert(!/#[0-9a-f]{3,8}\b/i.test(graftPlanPanel), "Graft plan panel must not use raw hex colors.");
assert(!graftPlanPanel.includes("style={"), "Graft plan panel must not use inline styles.");

// GRAFT-002 Vitest coverage: labels, zones, adjustments, staleness, conflicts,
// warnings, gating, revisioned saves, patient-safe summary, a11y.
for (const requiredTest of [
  "always displays the preliminary label",
  "renders the zone table with the disclosed formula",
  "shows the doctor adjustment and its reason in the zone table",
  "shows the donor note and estimated capacity",
  "keeps the patient-safe summary distinct from actuals",
  "displays the stale warning and trigger note when the plan is stale",
  "displays the conflict message",
  "displays planning warnings",
  "disables editing when the user cannot edit",
  "saves the adjustment draft with the expected revision",
  "announces banners to assistive technology",
]) {
  assert(
    graftPlanPanelTest.includes(requiredTest),
    `Graft plan UI test coverage is missing: ${requiredTest}.`,
  );
}

assert.equal(
  manifest.scripts["verify:graft-plan-policy"],
  "node tooling/verify-graft-plan-policy.mjs",
);

console.log("Graft plan policy verification passed.");
