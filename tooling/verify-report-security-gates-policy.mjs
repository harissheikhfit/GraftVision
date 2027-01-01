// REPORT-006 security gate verifier.
//
// REPORT-006 adds no migration: every gate it asserts already exists in the
// REPORT-001..005 schema. The task's deliverable is the security gate suite:
//   - supabase/tests/database/report_security_gates.test.sql (pgTAP, plan N)
//   - packages/database/src/report-gates/* (server-only TS gates + Vitest)
// This verifier keeps the suite honest: plan count matches real assertions,
// every scope area is present, and the TS redeem contract mirrors the
// database function's RETURNS TABLE list.

import { readFileSync, existsSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const failures = [];

function fail(message) {
  failures.push(message);
  console.error(`FAIL: ${message}`);
}

const gateTest = join(root, "supabase/tests/database/report_security_gates.test.sql");
if (!existsSync(gateTest)) {
  fail("pgTAP security gate suite is missing");
} else {
  const sql = readFileSync(gateTest, "utf8");
  const plan = sql.match(/select plan\((\d+)\);/);
  const assertionPattern =
    /^select\s+(?:has_function|has_table|col_not_null|policies_are|ok|is|throws_like|matches|throws_ok|lives_ok|results_eq|set_eq|bag_eq|cmp_ok)\s*\(/gm;
  const count = (sql.match(assertionPattern) ?? []).length;
  if (!plan) {
    fail("gate suite has no plan() line");
  } else if (Number(plan[1]) !== count) {
    fail(`gate suite plan(${plan[1]}) does not match ${count} counted assertions`);
  }
  const scopes = [
    ["internal leakage", /approved INTERNAL reports can never be shared/],
    ["rogue share row", /rogue share pointing at an internal report cannot resolve/],
    ["redeem column contract", /redeem exposes identifiers and counters only/],
    ["approval bypass", /assistants cannot approve reports/],
    ["cross-clinic isolation", /cross-clinic share creation is refused/],
    ["share lifecycle", /revoked links never resolve again/],
    ["expiry", /expired links never resolve again/],
    ["rate limiting", /unknown token attempt 6 is rate-limited/],
    ["supersession kills links", /supersession kills live share links/],
    ["doctor-only history", /report history is doctor-only/],
    ["PDF gate", /draft reports can never render a PDF/],
    ["internal watermark", /internal PDF renders carry the INTERNAL watermark/],
  ];
  for (const [name, pattern] of scopes) {
    if (!pattern.test(sql)) fail(`gate suite is missing the ${name} gate`);
  }
  if (!/rollback;\s*$/.test(sql.trim())) fail("gate suite must roll back its fixtures");
}

const gatesTs = join(root, "packages/database/src/report-gates/report-gates.ts");
if (!existsSync(gatesTs)) {
  fail("TS gates module is missing");
} else {
  const src = readFileSync(gatesTs, "utf8");
  if (!src.includes('import "server-only"')) fail("TS gates module must be server-only");
  const expectedColumns = [
    "share_id",
    "report_id",
    "report_version_id",
    "report_number",
    "version_number",
    "downloads_remaining",
  ];
  for (const column of expectedColumns) {
    if (!src.includes(`"${column}"`)) fail(`TS redeem contract omits column ${column}`);
  }
  const columnAssignments = src.match(
    /"share_id",\s*"report_id",\s*"report_version_id",\s*"report_number",\s*"version_number",\s*"downloads_remaining"/,
  );
  if (!columnAssignments) fail("TS redeem contract order must mirror redeem_report_share exactly");
  if (!src.includes("isShareEligibleReport")) fail("TS gates must export isShareEligibleReport");
  if (!src.includes("isPdfRenderEligibleReport"))
    fail("TS gates must export isPdfRenderEligibleReport");
  if (!src.includes("canReadClinicalReport")) fail("TS gates must export canReadClinicalReport");
}

const gatesTest = join(root, "packages/database/src/report-gates/report-gates.test.ts");
if (!existsSync(gatesTest)) fail("TS gates Vitest is missing");

const indexTs = join(root, "packages/database/src/index.ts");
if (!readFileSync(indexTs, "utf8").includes('"./report-gates"')) {
  fail("packages/database/src/index.ts must export ./report-gates");
}

// REPORT-006 is a gate suite, not a schema change: it must add no migration.
// (The old check pinned the global migration count to 110, which breaks every
// time an unrelated task legitimately adds a migration. The true invariant is
// that no migration file carries REPORT-006's gate artifacts.)
const migrationFiles = readdirSync(join(root, "supabase/migrations")).filter((f) =>
  f.endsWith(".sql"),
);
const gateMigrations = migrationFiles.filter((f) => {
  const source = readFileSync(join(root, "supabase/migrations", f), "utf8");
  return /report_security_gates|report-gates/i.test(source);
});
if (gateMigrations.length > 0) {
  fail(
    `REPORT-006 must not add a migration; gate artifacts found in: ${gateMigrations.join(", ")}`,
  );
}

if (failures.length > 0) {
  console.error(`\nreport-006 security gates: ${failures.length} failure(s)`);
  process.exit(1);
}
console.log("report-006 security gates: OK (gate suite only; no migration added)");
