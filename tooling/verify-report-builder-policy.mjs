import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const builderMigrationName = migrationNames.find((name) => name.includes("report_builder"));
assert(builderMigrationName, "The REPORT-002 report builder migration must exist.");

const [migration, boundary, builderIndex, tests, vitest, component, componentTest] =
  await Promise.all([
    read(`supabase/migrations/${builderMigrationName}`),
    read("packages/database/src/report-builder/report-builder.ts"),
    read("packages/database/src/report-builder/index.ts"),
    read("supabase/tests/database/report_builder.test.sql"),
    read("packages/database/src/report-builder/report-builder.test.ts"),
    read("apps/web/src/components/report/report-builder.tsx"),
    read("apps/web/src/components/report/report-builder.test.tsx"),
  ]);
const manifest = await read("package.json").then(JSON.parse);

assert(migration.toLowerCase().includes("task: report-002"));

// Builder tables: immutable plain-text content blocks per version,
// per-version branding/doctor snapshots, and a content idempotency family.
for (const fragment of [
  "create table public.report_content_block (",
  "provenance in ('doctor_authored', 'ai_proposal_reference')",
  "unique (report_version_id, display_order)",
  "clinic_branding_snapshot",
  "doctor_snapshot",
  "request_family in ('create', 'version', 'approve', 'supersede', 'content')",
  "report.content_built",
  "report.checklist_completed",
  "report_content_block",
  "report-content-checklist-v1",
]) {
  assert(migration.includes(fragment), `Builder migration is missing ${fragment}.`);
}

// Fail-closed vocabulary, unsafe-content rejection, structural AI
// separation, checklist and snapshot approval gates, immutability.
for (const fragment of [
  "REPORT_CHECKLIST_RULE_UNAVAILABLE",
  "REPORT_CHECKLIST_INCOMPLETE",
  "REPORT_SNAPSHOT_MISSING",
  "REPORT_CONTENT_UNSAFE",
  "REPORT_PROVENANCE_KIND_MISMATCH",
  "REPORT_SECTION_KIND_INVALID",
  "REPORT_CONTENT_BLOCK_IMMUTABLE",
  "REPORT_VERSION_NOT_CURRENT",
  "REPORT_NOT_DRAFT",
  "REPORT_NOT_DOCTOR_AUTHORIZED",
  "REPORT_BRANDING_SNAPSHOT_MISSING",
  "REPORT_DOCTOR_SNAPSHOT_MISSING",
  "builder_checklist_enforced",
  "ai_proposal_section_kind",
  "required_sections",
  "'role_code', 'DOCTOR'",
  "graftvision.consultation_controlled",
  "into v_has_blocks",
  "where b.report_version_id = v_report.current_version_id",
]) {
  assert(migration.includes(fragment), `Builder migration is missing ${fragment}.`);
}

// Sibling catalog entries must survive the re-declaration.
for (const fragment of [
  "'report.created'",
  "'report.version_created'",
  "'report.approved'",
  "'report.superseded'",
  "'presentation.manifest_created'",
  "'graft.plan_version_created'",
  "'report'",
  "'report_version'",
]) {
  assert(migration.includes(fragment), `Builder migration dropped sibling entry ${fragment}.`);
}

// Forced RLS with no ordinary policies and no ordinary grants.
assert(
  /alter table public\.report_content_block[\s\S]*?enable row level security/iu.test(migration),
  "report_content_block must enable row level security.",
);
assert(
  /alter table public\.report_content_block[\s\S]*?force row level security/iu.test(migration),
  "report_content_block must force row level security.",
);
assert(
  migration.includes("revoke all on public.report_content_block"),
  "report_content_block must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?public\.report_content_block/giu.test(migration),
  "report_content_block must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of [
  "add_report_content_block",
  "report_version_checklist",
  "read_report_builder_preview",
  "report_checklist_rule",
  "create_report",
  "save_report_version",
  "approve_report",
]) {
  assert(
    new RegExp(
      `create (?:or replace )?function graftvision_private\\.${functionName}[\\s\\S]*?security definer[\\s\\S]*?set search_path = ''`,
      "iu",
    ).test(migration),
    `${functionName} must be security definer with a pinned empty search path.`,
  );
  assert(
    migration.includes(`revoke all on function graftvision_private.${functionName}`),
    `${functionName} must revoke execute from ordinary roles.`,
  );
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(builderIndex.includes('export * from "./report-builder"'));
for (const functionName of [
  "addReportContentBlock",
  "readReportBuilderPreview",
  "approveBuiltReport",
  "escapeHtml",
]) {
  assert(boundary.includes(functionName), `Builder boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "REPORT_CONTENT_PROVENANCES",
  "REPORT_CHECKLIST_RULE_KEY",
  "add_report_content_block",
  "read_report_builder_preview",
  "approve_report",
  "expectedVersionNumber",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `Builder boundary is missing ${fragment}.`);
}
assert(!boundary.includes('from "pg"'), "Builder boundary must not use a direct database client.");
assert(
  boundary.includes("report-content-checklist-v1"),
  "Builder boundary must name the versioned checklist rule key.",
);

// pgTAP coverage: blocks, checklist, separation, snapshots, preview,
// exact approval, stale versions, tenant isolation, audit registration.
for (const requiredTest of [
  "report content block table exists",
  "controlled content block add function exists",
  "checklist evaluator function exists",
  "builder preview function exists",
  "checklist rule loader function exists",
  "content blocks are tenant bound",
  "ordinary content block access is denied",
  "block add asserts Doctor authority",
  "block add rejects unsafe content",
  "block add enforces AI/doctor structural separation",
  "block add fails closed without the checklist rule",
  "approval enforces the content checklist",
  "approval requires pinned snapshots",
  "block add writes the content audit action",
  "block add writes the checklist audit action",
  "report.content_built is a registered audit action",
  "report.checklist_completed is a registered audit action",
  "report_content_block is a registered audit resource type",
  "create pins the branding snapshot",
  "create pins the doctor snapshot",
  "content blocks are immutable",
  "content block writes fail closed without the registered checklist rule",
  "platform owner registers report-content-checklist-v1",
  "exactly one effective checklist rule version exists",
  "doctor can create a report for the builder",
  "the version pins the clinic branding snapshot",
  "the version pins the doctor snapshot",
  "doctor can add a summary block",
  "the checklist is incomplete with one block",
  "the checklist completes when all required sections exist",
  "checklist completion is audited",
  "every content build is audited",
  "AI proposal content lives in explicitly labeled blocks",
  "the AI block keeps its ai_proposal_reference provenance",
  "the AI section kind rejects doctor provenance",
  "doctor sections reject AI provenance",
  "unknown section kinds are rejected",
  "markup in the title is rejected",
  "script content in the body is rejected",
  "duplicate display order is rejected",
  "replaying a block add returns the existing block",
  "idempotency replay preserves the block identity",
  "approval rejects an incomplete checklist",
  "stale-version approval is rejected",
  "content blocks attach only to the current version",
  "a doctor can approve a checklist-complete version",
  "approval records the exact version number",
  "the approval audit pins the exact version number",
  "content blocks cannot be added to a frozen report",
  "the preview projects the current version",
  "the preview projects blocks in display order",
  "the preview reports the checklist status",
  "the preview carries the pinned branding snapshot",
  "the preview carries the pinned doctor snapshot",
  "no stored block text contains markup",
  "the preview returns null for an unknown report",
  "later branding changes never rewrite history",
  "a cross-clinic block add is rejected",
  "a cross-clinic approval is rejected",
  "an assistant cannot add a content block",
]) {
  assert(tests.includes(requiredTest), `Builder pgTAP coverage is missing: ${requiredTest}.`);
}
assert(/select plan\(69\);/.test(tests), "Builder pgTAP must declare plan(69).");

// Vitest coverage: validation, dispatch shape, preview, exact approval, safe errors.
for (const requiredTest of [
  "adds a content block through the controlled function",
  "rejects unsafe markup before the database call",
  "rejects an unknown provenance before the database call",
  "reads the builder preview with blocks and checklist",
  "returns null when the preview is missing",
  "rejects a malformed report id before the database call",
  "approves the exact reviewed version",
  "rejects a stale expected version before the database call",
  "rejects an empty approval reason before the database call",
  "wraps database failures in a boundary error",
  "exposes the exact content provenance vocabulary",
  "names the versioned checklist rule key",
  "escapes HTML special characters",
]) {
  assert(vitest.includes(requiredTest), `Builder Vitest coverage is missing: ${requiredTest}.`);
}

// Component: presentational, design tokens only, a11y-first tests.
assert(
  component.includes('from "@graftvision/ui"'),
  "ReportBuilder must use the shared design tokens.",
);
for (const fragment of ["Section", "Stack", "StatusBadge", "AIAssistedBadge"]) {
  assert(component.includes(fragment), `ReportBuilder is missing ${fragment}.`);
}
assert(!component.includes("dangerouslySetInnerHTML"), "ReportBuilder must never inject raw HTML.");
assert(
  !/#[0-9a-f]{3,8}\b/i.test(component.replace(/GV-RPT-000001/g, "")),
  "ReportBuilder must not use raw hex colors.",
);
assert(!/style=\{\{/.test(component), "ReportBuilder must not use inline styles.");
for (const requiredTest of [
  "renders the checklist with per-section complete and missing states",
  "keeps AI proposal content structurally separated and explicitly labeled",
  "shows the pinned clinic and doctor snapshots in the preview",
  "blocks approval until the checklist is complete and shows the approval reason once approved",
  "renders no AI proposal section content when no AI blocks exist",
]) {
  assert(componentTest.includes(requiredTest), `ReportBuilder test is missing: ${requiredTest}.`);
}
for (const query of ["getByRole", "getAllByRole", "queryByRole"]) {
  assert(componentTest.includes(query), "ReportBuilder tests must use role-based queries.");
}

// Parent-integrated wiring: package script, public barrel export, and
// audit type entries are wired by the parent after this task lands.
if (manifest.scripts["verify:report-builder-policy"]) {
  assert.equal(
    manifest.scripts["verify:report-builder-policy"],
    "node tooling/verify-report-builder-policy.mjs",
    "verify:report-builder-policy must run this verifier.",
  );
} else {
  console.warn(
    "note: verify:report-builder-policy is not yet wired in package.json (parent task).",
  );
}
const databaseIndex = await read("packages/database/src/index.ts");
if (databaseIndex.includes('export * from "./report-builder"')) {
  assert(databaseIndex.includes('export * from "./report-builder"'));
} else {
  console.warn(
    'note: packages/database/src/index.ts does not yet export "./report-builder" (parent task).',
  );
}
const auditTypes = await read("packages/database/src/audit/audit-types.ts");
for (const entry of [
  '"report.content_built"',
  '"report.checklist_completed"',
  '"report_content_block"',
]) {
  if (!auditTypes.includes(entry)) {
    console.warn(`note: audit-types.ts does not yet include ${entry} (parent task).`);
  }
}

console.log("Report builder policy verification passed.");
