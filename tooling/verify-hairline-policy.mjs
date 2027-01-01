import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const hairlineMigrationName = migrationNames.find((name) => name.includes("hairline_domain"));
assert(hairlineMigrationName, "The HAIRLINE-001 hairline domain migration must exist.");

const [migration, boundary, hairlineIndex, databaseIndex, tests, vitest, auditTypes, manifest] =
  await Promise.all([
    read(`supabase/migrations/${hairlineMigrationName}`),
    read("packages/database/src/hairline/hairline.ts"),
    read("packages/database/src/hairline/index.ts"),
    read("packages/database/src/index.ts"),
    read("supabase/tests/database/hairline_foundation.test.sql"),
    read("packages/database/src/hairline/hairline.test.ts"),
    read("packages/database/src/audit/audit-types.ts"),
    read("package.json").then(JSON.parse),
  ]);

assert(migration.toLowerCase().includes("task: hairline-001"));

// Hairline tables and controlled undo.
for (const fragment of [
  "create table public.hairline_design (",
  "create table public.hairline_design_version (",
  "create table public.hairline_design_idempotency (",
  "existing_line_points",
  "proposed_line_points",
  "landmarks",
  "design_options",
  "illustrative_label",
  "is_undo",
  "source_region_version_id",
  "source_measurement_version_id",
  "hairline.version_created",
  "hairline.version_undone",
]) {
  assert(migration.includes(fragment), `Hairline migration is missing ${fragment}.`);
}

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of ["hairline_design", "hairline_design_version", "hairline_design_idempotency"]) {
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
    "revoke all on public.hairline_design, public.hairline_design_version, public.hairline_design_idempotency",
  ),
  "hairline tables must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?hairline_design/giu.test(migration),
  "Hairline tables must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of [
  "save_hairline_design",
  "undo_hairline_design",
  "assert_hairline_doctor_authority",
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

// Manual-only: no AI geometry may enter the hairline domain. The
// design_method column is locked to 'manual_draw' and no model/suggestion
// identifiers appear in the hairline table or function definitions (the
// shared audit catalog copy is out of scope for this check).
const hairlineDefinition = [
  ...migration.matchAll(
    /create (?:table public\.hairline_design\w*|function graftvision_private\.(?:save|undo)_hairline_design)[\s\S]*?(?=;\n(?:create|alter|revoke|select|$))/giu,
  ),
]
  .map((match) => match[0])
  .join("\n");
assert(hairlineDefinition.length > 0, "Hairline table/function definitions must be found.");
for (const identifier of ["_ai_", "_model_", "suggestion_", "inference_"]) {
  assert(
    !hairlineDefinition.includes(identifier),
    `HAIRLINE-001 must not introduce AI hairline concepts (found ${identifier}).`,
  );
}

// Revision, idempotency, authority, tenant markers.
for (const fragment of [
  "for update",
  "HAIRLINE_IDEMPOTENCY_MISMATCH",
  "HAIRLINE_REVISION_CONFLICT",
  "HAIRLINE_NOT_DOCTOR_AUTHORIZED",
  "HAIRLINE_NOTHING_TO_UNDO",
  "HAIRLINE_SOURCE_INVALID",
  "HAIRLINE_PROPOSED_LINE_INVALID",
  "HAIRLINE_LANDMARKS_INVALID",
  "HAIRLINE_OPTIONS_INVALID",
  "role_code = 'DOCTOR'",
  "HAIRLINE_ACCESS_DENIED",
  "'manual_draw'",
  "Illustrative design aid — not a prediction of outcome.",
]) {
  assert(migration.includes(fragment), `Hairline migration is missing ${fragment}.`);
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(hairlineIndex.includes('export * from "./hairline"'));
for (const functionName of [
  "saveHairlineDesign",
  "undoHairlineDesign",
  "readHairlineDesign",
  "submitHairlineDesignForApproval",
]) {
  assert(boundary.includes(functionName), `Hairline boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "save_hairline_design",
  "undo_hairline_design",
  "submitApproval",
  "hairline_design_version",
  "HAIRLINE_ILLUSTRATIVE_LABEL",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `Hairline boundary is missing ${fragment}.`);
}
assert(!boundary.includes('from "pg"'), "Hairline boundary must not use a direct database client.");
assert(databaseIndex.includes('export * from "./hairline"'));

// pgTAP coverage: versions, undo, idempotency, authority, revisions, tenant, sources.
for (const requiredTest of [
  "hairline design table exists",
  "controlled hairline save function exists",
  "controlled hairline undo function exists",
  "every design version carries the illustrative label",
  "design method is manual only; no AI hairline",
  "hairline save is audited",
  "replaying the same idempotency key returns the existing design",
  "changed replay payload is rejected",
  "new version preserves immutable lineage",
  "undo creates a new revision",
  "undo version is flagged as an undo",
  "undo restores the previous version geometry",
  "undo is audited",
  "undo replay returns the existing undo version",
  "empty proposed line is rejected",
  "unknown landmark is rejected",
  "unknown design option is rejected",
  "stale revision is rejected",
  "foreign-clinic source version is rejected",
  "cross-clinic consultation save is rejected",
  "assistant cannot save a hairline design",
  "assistant cannot undo a hairline design",
  "undo with a single version is rejected",
]) {
  assert(tests.includes(requiredTest), `Hairline pgTAP coverage is missing: ${requiredTest}.`);
}

// Vitest coverage: validation, dispatch, illustrative label, approval wiring, safe errors.
for (const requiredTest of [
  "saves a design version through the controlled function",
  "rejects an empty proposed line before the database call",
  "rejects an out-of-range control point before the database call",
  "rejects an unknown landmark before the database call",
  "rejects an unknown design option before the database call",
  "undoes a design through the controlled function",
  "reads the current design with its illustrative label intact",
  "refuses a design whose illustrative label is missing",
  "submits the design version as a hairline_design_version approval resource",
  "wraps database failures in a boundary error",
]) {
  assert(vitest.includes(requiredTest), `Hairline Vitest coverage is missing: ${requiredTest}.`);
}

// Audit catalogue structural consistency.
assert(auditTypes.includes('"hairline.version_created"'));
assert(auditTypes.includes('"hairline.version_undone"'));
assert(auditTypes.includes('"hairline_design_version"'));

assert.equal(manifest.scripts["verify:hairline-policy"], "node tooling/verify-hairline-policy.mjs");

console.log("Hairline policy verification passed.");
