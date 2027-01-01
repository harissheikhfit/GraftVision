import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const reportMigrationName = migrationNames.find((name) => name.includes("report_domains"));
assert(reportMigrationName, "The REPORT-001 report domain migration must exist.");

const [migration, boundary, reportIndex, tests, vitest, manifest] = await Promise.all([
  read(`supabase/migrations/${reportMigrationName}`),
  read("packages/database/src/report/report.ts"),
  read("packages/database/src/report/index.ts"),
  read("supabase/tests/database/report_domains.test.sql"),
  read("packages/database/src/report/report.test.ts"),
  read("package.json").then(JSON.parse),
]);

assert(migration.toLowerCase().includes("task: report-001"));

// Report tables: one patient/consultation per report root, tenant-scoped
// human-readable report numbers, immutable versions with pinned approved
// sources, registry-driven status lifecycle, and per-family idempotency.
for (const fragment of [
  "create table public.report (",
  "create table public.report_version (",
  "create table public.report_idempotency (",
  "create table public.clinic_report_counter (",
  "unique (clinic_id, report_number)",
  "unique (report_id, version_number)",
  "report_number ~ '^GV-RPT-[0-9]{6}$'",
  "disclosure_class in ('internal', 'patient_safe')",
  "status in ('draft', 'approved', 'superseded')",
  "sources_snapshot",
  "supersedes_version_id",
  "request_family in ('create', 'version', 'approve', 'supersede')",
  "report.created",
  "report.version_created",
  "report.approved",
  "report.superseded",
  "report-disclosure-v1",
]) {
  assert(migration.includes(fragment), `Report migration is missing ${fragment}.`);
}

// Disclosure/status policy is rule-driven and fail-closed; the disclosure
// class can never change; versions are immutable; sources must be approved.
for (const fragment of [
  "REPORT_RULE_UNAVAILABLE",
  "REPORT_NOT_DOCTOR_AUTHORIZED",
  "REPORT_DISCLOSURE_CLASS_INVALID",
  "REPORT_DISCLOSURE_CLASS_IMMUTABLE",
  "REPORT_VERSION_IMMUTABLE",
  "REPORT_STATUS_TRANSITION_INVALID",
  "REPORT_REASON_REQUIRED",
  "REPORT_NOT_DRAFT",
  "REPORT_SOURCE_UNKNOWN",
  "REPORT_SOURCE_UNAPPROVED",
  "REPORT_SOURCE_FOREIGN",
  "REPORT_SOURCES_INVALID",
  "REPORT_TITLE_INVALID",
  "REPORT_REVISION_CONFLICT",
  "REPORT_IDEMPOTENCY_MISMATCH",
  "REPORT_NUMBER_EXHAUSTED",
  "disclosure_classes",
  "status_transitions",
  "approval_status <> 'approved'",
  "role_code = 'DOCTOR'",
  "for update",
  "graftvision.consultation_controlled",
]) {
  assert(migration.includes(fragment), `Report migration is missing ${fragment}.`);
}

// Sibling catalog entries must survive the re-declaration.
for (const fragment of [
  "'presentation.manifest_created'",
  "'presentation.manifest_version_created'",
  "'graft.plan_version_created'",
  "'graft.plan_invalidated'",
  "'presentation_manifest'",
  "'presentation_manifest_version'",
  "'graft_plan'",
  "'graft_plan_version'",
]) {
  assert(migration.includes(fragment), `Report migration dropped sibling entry ${fragment}.`);
}

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of ["report", "report_version", "report_idempotency", "clinic_report_counter"]) {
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
    "revoke all on public.report, public.report_version, public.report_idempotency, public.clinic_report_counter",
  ),
  "report tables must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?public\.report/giu.test(migration),
  "Report tables must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of [
  "create_report",
  "save_report_version",
  "approve_report",
  "supersede_report",
  "assert_report_doctor_authority",
  "report_disclosure_rule",
  "validate_report_sources",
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

// Doctor-authored only: no unapproved or system-generated content may enter
// the report domain. The report table and controlled function definitions
// reference only approved clinical approvals; no model/suggestion
// identifiers appear in them (the shared audit catalog copy is out of
// scope for this check).
const reportDefinition = [
  ...migration.matchAll(
    /create (?:table public\.report\w*|function graftvision_private\.(?:create_report|save_report_version|approve_report|supersede_report|validate_report_sources))[\s\S]*?(?=;\n(?:create|alter|revoke|select|$))/giu,
  ),
]
  .map((match) => match[0])
  .join("\n");
assert(reportDefinition.length > 0, "Report table/function definitions must be found.");
for (const identifier of ["_ai_", "_model_", "suggestion_", "inference_"]) {
  assert(
    !reportDefinition.includes(identifier),
    `REPORT-001 must not introduce generated-content concepts (found ${identifier}).`,
  );
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(reportIndex.includes('export * from "./report"'));
for (const functionName of [
  "createReport",
  "saveReportVersion",
  "approveReport",
  "supersedeReport",
  "readReport",
]) {
  assert(boundary.includes(functionName), `Report boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "REPORT_DISCLOSURE_CLASSES",
  "create_report",
  "save_report_version",
  "approve_report",
  "supersede_report",
  "report_version",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `Report boundary is missing ${fragment}.`);
}
assert(!boundary.includes('from "pg"'), "Report boundary must not use a direct database client.");

// pgTAP coverage: rule registry, versions, sources, disclosure immutability,
// lifecycle, authority, tenant and patient scoping, audit registration.
for (const requiredTest of [
  "report table exists",
  "report version table exists",
  "report idempotency table exists",
  "clinic report counter table exists",
  "controlled report create function exists",
  "controlled report version save function exists",
  "controlled report approve function exists",
  "controlled report supersede function exists",
  "report Doctor authority assertion function exists",
  "report disclosure rule loader function exists",
  "report is tenant bound",
  "ordinary report access is denied",
  "create asserts Doctor authority",
  "create writes the report audit action",
  "create writes the report version audit action",
  "approve writes the report approval audit action",
  "supersede writes the report supersession audit action",
  "create validates the disclosure class against the clinical rule",
  "rule loader fails closed without an effective rule",
  "report.created is a registered audit action",
  "report.version_created is a registered audit action",
  "report.approved is a registered audit action",
  "report.superseded is a registered audit action",
  "report is a registered audit resource type",
  "report_version is a registered audit resource type",
  "sibling PRESENT-001 audit action is preserved in the catalog",
  "sibling GRAFT-001 audit action is preserved in the catalog",
  "sibling PRESENT-001 audit resource type is preserved in the catalog",
  "sibling GRAFT-001 audit resource type is preserved in the catalog",
  "version saves never touch the disclosure class",
  "report writes fail closed without the registered disclosure rule",
  "platform owner registers report-disclosure-v1",
  "exactly one effective report disclosure rule version exists",
  "doctor can create an internal report",
  "the first report version is numbered 1",
  "report numbers are tenant-scoped human-readable identifiers",
  "report creation is audited",
  "report version creation is audited",
  "the sources snapshot pins the exact approved records",
  "the disclosure class is stored on the report",
  "report numbers increment within the clinic",
  "replaying the same idempotency key returns the existing report",
  "idempotency replay preserves the report identity",
  "changed replay payload is rejected",
  "doctor can append a new report version",
  "the new version supersedes the previous version",
  "a stale expected version is rejected",
  "an unknown disclosure class is rejected",
  "an unapproved source is rejected for internal reports",
  "a patient_safe report may only reference doctor-approved records",
  "an unknown approval is rejected",
  "a foreign-clinic source is rejected",
  "a foreign-patient source is rejected",
  "an empty sources snapshot is rejected",
  "a malformed approval id is rejected",
  "an assistant cannot create a report",
  "a cross-clinic consultation create is rejected",
  "approval requires a mandatory reason",
  "an assistant cannot approve a report",
  "a doctor can approve a report with a reason",
  "report approval is audited",
  "an approved report is frozen against new versions",
  "re-approval is rejected",
  "a doctor can supersede an approved report",
  "report supersession is audited",
  "re-supersession is rejected",
  "a superseded report cannot be approved",
  "a doctor can supersede a draft report directly",
  "an internal report can never become patient_safe",
  "report versions are immutable",
  "the internal report is still internal after every lifecycle step",
]) {
  assert(tests.includes(requiredTest), `Report pgTAP coverage is missing: ${requiredTest}.`);
}

// Vitest coverage: validation, dispatch shape, transitions, reads, safe errors.
for (const requiredTest of [
  "creates a report through the controlled function",
  "dispatches the sources as snake_case jsonb",
  "saves a report version through the controlled function",
  "approves a report with the doctor reason",
  "supersedes a report with the doctor reason",
  "rejects an unknown disclosure class before the database call",
  "rejects empty sources before the database call",
  "rejects a malformed approval id before the database call",
  "rejects an empty title before the database call",
  "rejects an invalid expected version before the database call",
  "rejects an empty approval reason before the database call",
  "rejects a malformed report id before the database call",
  "reads the current report with its pinned sources intact",
  "returns null for an unknown report",
  "rejects a malformed stored report",
  "wraps database failures in a boundary error",
  "exposes the exact report disclosure class vocabulary",
]) {
  assert(vitest.includes(requiredTest), `Report Vitest coverage is missing: ${requiredTest}.`);
}

// Parent-integrated wiring: package script, public barrel export, and
// audit type entries are wired by the parent after this task lands.
if (manifest.scripts["verify:report-policy"]) {
  assert.equal(
    manifest.scripts["verify:report-policy"],
    "node tooling/verify-report-policy.mjs",
    "verify:report-policy must run this verifier.",
  );
} else {
  console.warn("note: verify:report-policy is not yet wired in package.json (parent task).");
}
const databaseIndex = await read("packages/database/src/index.ts");
if (databaseIndex.includes('export * from "./report"')) {
  assert(databaseIndex.includes('export * from "./report"'));
} else {
  console.warn(
    'note: packages/database/src/index.ts does not yet export "./report" (parent task).',
  );
}
const auditTypes = await read("packages/database/src/audit/audit-types.ts");
for (const entry of [
  '"report.created"',
  '"report.version_created"',
  '"report.approved"',
  '"report.superseded"',
  '"report"',
  '"report_version"',
]) {
  if (!auditTypes.includes(entry)) {
    console.warn(`note: audit-types.ts does not yet include ${entry} (parent task).`);
  }
}

console.log("Report policy verification passed.");
