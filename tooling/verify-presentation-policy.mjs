import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const presentationMigrationName = migrationNames.find((name) =>
  name.includes("presentation_manifest"),
);
assert(presentationMigrationName, "The PRESENT-001 presentation manifest migration must exist.");

const [migration, boundary, presentationIndex, tests, vitest, auditTypes, manifest] =
  await Promise.all([
    read(`supabase/migrations/${presentationMigrationName}`),
    read("packages/database/src/presentation/presentation.ts"),
    read("packages/database/src/presentation/index.ts"),
    read("supabase/tests/database/presentation_manifest.test.sql"),
    read("packages/database/src/presentation/presentation.test.ts"),
    read("packages/database/src/audit/audit-types.ts"),
    read("package.json").then(JSON.parse),
  ]);

assert(migration.toLowerCase().includes("task: present-001"));

// Presentation tables: one patient/consultation per manifest root, ordered
// immutable versions, and save-family idempotency.
for (const fragment of [
  "create table public.presentation_manifest (",
  "create table public.presentation_manifest_version (",
  "create table public.presentation_manifest_idempotency (",
  "unique (presentation_manifest_id, version_number)",
  "manifest_label",
  "supersedes_version_id",
  "request_family in ('save')",
  "presentation.manifest_created",
  "presentation.manifest_version_created",
]) {
  assert(migration.includes(fragment), `Presentation migration is missing ${fragment}.`);
}

// Sibling GRAFT-001 catalog entries must survive the re-declaration.
for (const fragment of [
  "'graft.plan_version_created'",
  "'graft.plan_invalidated'",
  "'graft_plan'",
  "'graft_plan_version'",
]) {
  assert(migration.includes(fragment), `Presentation migration dropped sibling entry ${fragment}.`);
}

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of [
  "presentation_manifest",
  "presentation_manifest_version",
  "presentation_manifest_idempotency",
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
    "revoke all on public.presentation_manifest, public.presentation_manifest_version, public.presentation_manifest_idempotency",
  ),
  "presentation tables must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?presentation_manifest/giu.test(migration),
  "Presentation tables must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of ["save_presentation_manifest", "assert_presentation_doctor_authority"]) {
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

// Doctor-authored only: no system-generated content may enter the manifest
// domain. The item vocabulary references already-approved clinical
// approvals; no model/suggestion identifiers appear in the presentation
// table or save-function definitions (the shared audit catalog copy is out
// of scope for this check).
const presentationDefinition = [
  ...migration.matchAll(
    /create (?:table public\.presentation_manifest\w*|function graftvision_private\.save_presentation_manifest)[\s\S]*?(?=;\n(?:create|alter|revoke|select|$))/giu,
  ),
]
  .map((match) => match[0])
  .join("\n");
assert(presentationDefinition.length > 0, "Presentation table/function definitions must be found.");
for (const identifier of ["_ai_", "_model_", "suggestion_", "inference_"]) {
  assert(
    !presentationDefinition.includes(identifier),
    `PRESENT-001 must not introduce generated-content concepts (found ${identifier}).`,
  );
}

// Revision, idempotency, authority, per-item approval markers.
for (const fragment of [
  "for update",
  "PRESENTATION_IDEMPOTENCY_MISMATCH",
  "PRESENTATION_REVISION_CONFLICT",
  "PRESENTATION_NOT_DOCTOR_AUTHORIZED",
  "PRESENTATION_ITEM_UNAPPROVED",
  "PRESENTATION_ITEM_FOREIGN",
  "PRESENTATION_APPROVAL_UNKNOWN",
  "PRESENTATION_ITEMS_INVALID",
  "role_code = 'DOCTOR'",
  "approval_status <> 'approved'",
  "graftvision.consultation_controlled",
]) {
  assert(migration.includes(fragment), `Presentation migration is missing ${fragment}.`);
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(presentationIndex.includes('export * from "./presentation"'));
for (const functionName of ["savePresentationManifest", "readPresentationManifest"]) {
  assert(boundary.includes(functionName), `Presentation boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "PRESENTATION_ITEM_KINDS",
  "save_presentation_manifest",
  "presentation_manifest_version",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `Presentation boundary is missing ${fragment}.`);
}
assert(
  !boundary.includes('from "pg"'),
  "Presentation boundary must not use a direct database client.",
);

// pgTAP coverage: allowlist validation, revisions, idempotency, authority,
// tenant and patient scoping, audit registration.
for (const requiredTest of [
  "presentation manifest table exists",
  "controlled presentation manifest save function exists",
  "presentation Doctor authority assertion function exists",
  "ordinary presentation manifest access is denied",
  "save asserts Doctor authority",
  "save writes the manifest audit action",
  "save writes the manifest version audit action",
  "presentation.manifest_created is a registered audit action",
  "presentation.manifest_version_created is a registered audit action",
  "presentation_manifest_version is a registered audit resource type",
  "sibling GRAFT-001 audit action is preserved in the catalog",
  "doctor can create the first manifest revision",
  "manifest save is audited",
  "manifest version save is audited",
  "item order is preserved in the version payload",
  "replaying the same idempotency key returns the existing manifest",
  "idempotency replay preserves the original version identity",
  "changed replay payload is rejected",
  "doctor can append a new manifest revision",
  "new version supersedes the previous version",
  "stale revision is rejected",
  "unapproved item is rejected",
  "foreign-clinic item is rejected",
  "foreign-patient item is rejected",
  "unknown approval is rejected",
  "empty items are rejected",
  "duplicate display_order is rejected",
  "item kind mismatching the approval resource type is rejected",
  "assistant cannot save a presentation manifest",
  "cross-clinic consultation save is rejected",
]) {
  assert(tests.includes(requiredTest), `Presentation pgTAP coverage is missing: ${requiredTest}.`);
}

// Vitest coverage: validation, dispatch shape, reads, safe errors.
for (const requiredTest of [
  "saves a manifest version through the controlled function",
  "dispatches the items as ordered snake_case jsonb",
  "rejects empty items before the database call",
  "rejects an unknown item kind before the database call",
  "rejects a duplicate display order before the database call",
  "rejects a malformed approval id before the database call",
  "rejects an empty label before the database call",
  "rejects a malformed manifest id before the database call",
  "reads the current manifest with its items intact",
  "returns null for an unknown manifest",
  "wraps database failures in a boundary error",
  "exposes the exact presentation item kind vocabulary",
]) {
  assert(
    vitest.includes(requiredTest),
    `Presentation Vitest coverage is missing: ${requiredTest}.`,
  );
}

// Audit catalogue structural consistency (parent-integrated).
assert(auditTypes.includes('"presentation.manifest_created"'));
assert(auditTypes.includes('"presentation.manifest_version_created"'));
assert(auditTypes.includes('"presentation_manifest"'));
assert(auditTypes.includes('"presentation_manifest_version"'));

// Parent-integrated wiring: package script and public barrel export.
assert.equal(
  manifest.scripts["verify:presentation-policy"],
  "node tooling/verify-presentation-policy.mjs",
);
const databaseIndex = await read("packages/database/src/index.ts");
assert(databaseIndex.includes('export * from "./presentation"'));

console.log("Presentation policy verification passed.");
