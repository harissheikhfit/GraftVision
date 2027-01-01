import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const correctionMigrations = migrationNames.filter((name) =>
  name.includes("_report_correction.sql"),
);
assert(
  correctionMigrations.length === 1,
  "Exactly one REPORT-005 correction migration must exist.",
);
const correctionMigration = correctionMigrations[0];

const [migration, boundary, correctionIndex, tests, vitest, component, componentTest] =
  await Promise.all([
    read(`supabase/migrations/${correctionMigration}`),
    read("packages/database/src/report-correction/report-correction.ts"),
    read("packages/database/src/report-correction/index.ts"),
    read("supabase/tests/database/report_correction.test.sql"),
    read("packages/database/src/report-correction/report-correction.test.ts"),
    read("apps/web/src/components/report/report-history.tsx"),
    read("apps/web/src/components/report/report-history.test.tsx"),
  ]);
const manifest = await read("package.json").then(JSON.parse);

assert(migration.toLowerCase().includes("task: report-005"));

// Correction ledger: append-only link from a superseded approved report
// to its new draft, with a mandatory reason.
for (const fragment of [
  "create table public.report_correction (",
  "prior_report_id uuid not null",
  "new_report_id uuid not null unique",
  "length(btrim(reason)) between 1 and 1000",
  "check (prior_report_id <> new_report_id)",
  "request_family in (",
  "'share', 'correct'",
  "result_prior_report_id",
  "REPORT_CORRECTION_IMMUTABLE",
  "report-disclosure-v1",
  "validate_report_sources",
]) {
  assert(migration.includes(fragment), `Correction migration is missing ${fragment}.`);
}

// Fail-closed correction: doctor-only, approved-only, reason-gated,
// idempotent, re-pinning sources.
for (const fragment of [
  "REPORT_RULE_UNAVAILABLE",
  "REPORT_NOT_DOCTOR_AUTHORIZED",
  "REPORT_STATUS_TRANSITION_INVALID",
  "REPORT_CORRECTION_REASON_REQUIRED",
  "REPORT_IDEMPOTENCY_MISMATCH",
  "report.superseded",
  "report.created",
  "report.corrected",
  "Re-pin sources",
]) {
  assert(migration.includes(fragment), `Correction migration is missing ${fragment}.`);
}

// Idempotency must be checked before the status gate so replays of a
// completed correction still return it.
assert(
  migration.indexOf("REPORT_IDEMPOTENCY_MISMATCH") <
    migration.indexOf("if v_report.status <> 'approved'"),
  "correct_report must check idempotency before the approved-status gate.",
);

// History timeline: walks the correction chain both ways and lists
// creates, approvals, supersessions, corrections and share events.
for (const fragment of [
  "create function graftvision_private.report_history(",
  "with recursive chain(id) as (",
  "'report.superseded'",
  "'report.corrected'",
  "'report.approved'",
  "report_share_event",
  "Old versions appear with",
]) {
  assert(migration.includes(fragment), `Correction migration is missing ${fragment}.`);
}

// Sibling catalog entries must survive the re-declaration.
for (const fragment of [
  "'report.share_created'",
  "'report.share_expired'",
  "'report.created'",
  "'report.approved'",
  "'report_share'",
  "'report_share_event'",
  "'report_version'",
]) {
  assert(
    migration.includes(fragment),
    `Correction migration dropped sibling catalog entry ${fragment}.`,
  );
}

// Boundary: correctReport and readReportHistory with validation.
for (const fragment of [
  "REPORT-005",
  "report-disclosure-v1",
  "REPORT_CORRECTION_REASON_MAX_LENGTH",
  "correctReport",
  "readReportHistory",
  "correct_report",
  "report_history",
  "REPORT_HISTORY_EVENT_TYPES",
  "re-validated",
]) {
  assert(boundary.includes(fragment), `Correction boundary is missing ${fragment}.`);
}
assert(
  correctionIndex.includes('export * from "./report-correction"'),
  "Correction index must re-export the boundary.",
);

// pgTAP suite: happy path, replay, mismatch, gates, revoked source,
// cross-clinic, immutability, history ordering, link policy.
for (const fragment of [
  "select plan(",
  "Dosage note was wrong",
  "REPORT_STATUS_TRANSITION_INVALID",
  "REPORT_NOT_DOCTOR_AUTHORIZED",
  "REPORT_CORRECTION_REASON_REQUIRED",
  "REPORT_SOURCE_UNAPPROVED",
  "REPORT_IDEMPOTENCY_MISMATCH",
  "REPORT_CORRECTION_IMMUTABLE",
  "REPORT_SHARE_SUPERSEDED",
  "stays approved after the failed correction",
  "cross-clinic correction is refused",
  "history covers create/approve/share/supersede/create/correct",
  "history events are ordered and typed",
]) {
  assert(tests.includes(fragment), `Correction pgTAP suite is missing ${fragment}.`);
}

// Vitest boundary tests.
for (const fragment of [
  "report-disclosure-v1",
  "maps the database correction row",
  "rejects blank reasons",
  "returns the mapped timeline events",
  "rejects malformed report ids",
]) {
  assert(vitest.includes(fragment), `Correction Vitest suite is missing ${fragment}.`);
}

// UI component: shared tokens only, superseded badge, no raw colors.
for (const fragment of [
  'from "@graftvision/ui"',
  "ReportHistoryTimeline",
  "Superseded",
  "Corrected",
  "Report history",
]) {
  assert(component.includes(fragment), `History component is missing ${fragment}.`);
}
assert(!component.match(/#[0-9a-fA-F]{3,8}\b/), "History component must not use raw colors.");

for (const requiredTest of [
  "renders the timeline heading and every event",
  "badges superseded versions so they cannot be mistaken for current",
  "marks ended share links distinctly",
  "renders an empty state when there is no history",
]) {
  assert(
    componentTest.includes(requiredTest),
    `History component test is missing: ${requiredTest}.`,
  );
}

// Wiring: package script, public barrel export, and audit type entries.
assert.equal(
  manifest.scripts["verify:report-correction-policy"],
  "node tooling/verify-report-correction-policy.mjs",
  "verify:report-correction-policy must run this verifier.",
);
assert(
  manifest.scripts["check"].includes("node tooling/verify-report-correction-policy.mjs"),
  "the check chain must run the correction policy verifier.",
);
const databaseIndex = await read("packages/database/src/index.ts");
assert(
  databaseIndex.includes('export * from "./report-correction"'),
  'packages/database/src/index.ts must export "./report-correction".',
);
const auditTypes = await read("packages/database/src/audit/audit-types.ts");
for (const entry of ['"report.corrected"', '"report_correction"']) {
  assert(auditTypes.includes(entry), `audit-types.ts is missing ${entry}.`);
}

console.log("Report correction policy verification passed.");
