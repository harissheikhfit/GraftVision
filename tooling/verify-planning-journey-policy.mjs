// PLANNING-001 manual-fallback planning journey verifier.
//
// PLANNING-001 adds no migration: every step of the journey already exists in
// the REGION/MEASURE/HAIRLINE/GRAFT/APPROVAL schema. The task's deliverable is
// the journey gate suite:
//   - supabase/tests/database/planning_manual_journey.test.sql (pgTAP, plan N)
//   - packages/database/src/planning-gates/* (server-only TS gates + Vitest)
// This verifier keeps the suite honest: plan count matches real assertions,
// every scope area is present, and the TS gates mirror the database contracts.

import { readFileSync, existsSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const failures = [];

function fail(message) {
  failures.push(message);
  console.error(`FAIL: ${message}`);
}

const gateTest = join(root, "supabase/tests/database/planning_manual_journey.test.sql");
if (!existsSync(gateTest)) {
  fail("pgTAP planning journey gate suite is missing");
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
    ["region step", /the Doctor draws the first manual region revision/],
    ["region review", /the manual region advances to review with immutable lineage/],
    ["measurement step", /the Doctor records the first manual measurement/],
    [
      "unavailable fallback",
      /the manual fallback records an unavailable measurement with a reason/,
    ],
    ["hairline step", /the Doctor draws the first manual hairline design/],
    ["manual-only hairline", /the hairline design method is manual; there is no AI hairline/],
    ["illustrative label", /every hairline version carries the illustrative label/],
    [
      "hairline lineage",
      /the hairline design pins its exact region and measurement source versions/,
    ],
    ["graft plan step", /the Doctor drafts the manual graft plan/],
    ["formula transparency", /the plan total is the disclosed formula result/],
    ["final candidate", /the plan advances to final_candidate for approval/],
    ["submitted plan", /the manual plan is submitted for Doctor review/],
    ["exact revision pin", /the submission pins the exact plan revision/],
    ["dependency pins", /the submission pins the exact upstream revisions/],
    ["review notification", /a review notification is raised for the submitted manual plan/],
    ["Doctor approval", /the verified Doctor approves the exact reviewed revision/],
    ["audit trail", /the whole manual journey is present in the audit ledger/],
    ["auto authoring refusal", /an automated authoring method cannot enter the manual journey/],
    ["model source refusal", /a model source cannot masquerade as a manual coordinate frame/],
    ["calibration discipline", /no scale means no cm2/],
    ["formula discipline", /an undisclosed zone formula cannot enter the manual journey/],
    ["assistant refusal", /an assistant cannot advance the manual planning journey/],
  ];
  for (const [name, pattern] of scopes) {
    if (!pattern.test(sql)) fail(`gate suite is missing the ${name} gate`);
  }
  if (!/rollback;\s*$/.test(sql.trim())) fail("gate suite must roll back its fixtures");
  if (!/pgTAP execution pending on Docker hardware/.test(sql))
    fail("gate suite must record that pgTAP execution is pending on Docker hardware");
  // The journey is manual: no AI proposal or reconstruction may appear.
  if (/\bai_proposal\b|\breconstruction\b/i.test(sql))
    fail("the manual journey suite must not depend on AI proposals or 3D reconstruction");
}

const gatesTs = join(root, "packages/database/src/planning-gates/planning-gates.ts");
if (!existsSync(gatesTs)) {
  fail("TS gates module is missing");
} else {
  const src = readFileSync(gatesTs, "utf8");
  if (!src.includes('import "server-only"')) fail("TS gates module must be server-only");
  for (const name of [
    "isManualRegionSource",
    "isManualMeasurementSource",
    "isManualHairlineDesign",
    "isValidUnavailableMeasurementFallback",
    "isDisclosedGraftFormula",
    "isSubmittablePlanState",
    "isManualJourneySubmittable",
    "HAIRLINE_ILLUSTRATIVE_LABEL",
  ]) {
    if (!src.includes(name)) fail(`TS gates must export ${name}`);
  }
  // The manual vocabularies must mirror the database check constraints.
  for (const [token, name] of [
    ['"graftvision-manual-relative-v1"', "manual coordinate frame"],
    ['"area_times_density_v1"', "disclosed zone formula"],
    ["Illustrative design aid", "illustrative label"],
  ]) {
    if (!src.includes(token)) fail(`TS gates omit the ${name} contract`);
  }
}

const gatesTest = join(root, "packages/database/src/planning-gates/planning-gates.test.ts");
if (!existsSync(gatesTest)) fail("TS gates Vitest is missing");

const indexTs = join(root, "packages/database/src/index.ts");
if (!readFileSync(indexTs, "utf8").includes('"./planning-gates"')) {
  fail("packages/database/src/index.ts must export ./planning-gates");
}

// PLANNING-001 is a gate suite, not a schema change: it must add no migration
// of its own. (The migration policy's global count is tracked separately.)
const migrationFiles = readdirSync(join(root, "supabase/migrations")).filter((f) =>
  f.endsWith(".sql"),
);
const ownMigrations = migrationFiles.filter((f) =>
  /planning[_-]?journey|planning[_-]?manual/.test(f),
);
if (ownMigrations.length > 0) {
  fail(`PLANNING-001 must not add migrations; found ${ownMigrations.join(", ")}`);
}

if (failures.length > 0) {
  console.error(`\nplanning-001 journey gates: ${failures.length} failure(s)`);
  process.exit(1);
}
console.log("planning-001 journey gates: OK (no migration; manual path end to end)");
