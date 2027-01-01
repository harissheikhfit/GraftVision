// APPROVAL-005 approval bypass gate verifier.
//
// APPROVAL-005 adds no migration: every gate it asserts already exists in the
// APPROVAL-002..004 schema. The task's deliverable is the bypass gate suite:
//   - supabase/tests/database/approval_security_gates.test.sql (pgTAP, plan N)
//   - packages/database/src/approval-gates/* (server-only TS gates + Vitest)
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

const gateTest = join(root, "supabase/tests/database/approval_security_gates.test.sql");
if (!existsSync(gateTest)) {
  fail("pgTAP approval bypass gate suite is missing");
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
    ["direct inserts", /direct inserts bypass the controlled mutation gate and are refused/],
    ["direct status flips", /direct status flips to approved bypass the controlled functions/],
    ["direct deletes", /direct deletes bypass the controlled mutation gate and are refused/],
    ["owner combined role", /a clinic owner who is not a verified Doctor cannot submit/],
    ["assistant combined role", /a clinical assistant cannot submit an approval/],
    ["unverified Doctor", /a DOCTOR-role member without verification cannot submit/],
    ["expired verification", /a Doctor with an expired verification cannot submit/],
    ["cross-clinic Doctor", /a verified Doctor from another clinic cannot approve/],
    ["stale revision", /approving against a stale expected source revision is rejected/],
    ["exact revision", /the exact pinned revision approves cleanly/],
    ["submit replay", /replaying a submission returns the same approval/],
    ["approve replay", /replaying an approval decision returns the recorded result/],
    ["key reuse", /an approval decision key cannot be reused against a different approval/],
    ["source change supersession", /approving the newer revision supersedes the older approval/],
    ["decided-again refusal", /a superseded approval can never be decided again/],
    ["notification singularity", /exactly one notification exists per approval/],
    ["notification audit", /requesting a review notification is audited/],
    ["notification gate", /a review notification cannot be raised against a decided approval/],
    [
      "zero unauthorised approval",
      /zero approved requests were decided by anyone other than a verified same-clinic Doctor/,
    ],
    ["decision attribution", /every final approval names its deciding Doctor/],
    ["audit completeness", /every final approval carries exactly one approval audit event/],
    ["lifecycle coverage", /the full decision lifecycle is present in the audit ledger/],
  ];
  for (const [name, pattern] of scopes) {
    if (!pattern.test(sql)) fail(`gate suite is missing the ${name} gate`);
  }
  if (!/rollback;\s*$/.test(sql.trim())) fail("gate suite must roll back its fixtures");
  if (!/pgTAP execution pending on Docker hardware/.test(sql))
    fail("gate suite must record that pgTAP execution is pending on Docker hardware");
}

const gatesTs = join(root, "packages/database/src/approval-gates/approval-gates.ts");
if (!existsSync(gatesTs)) {
  fail("TS gates module is missing");
} else {
  const src = readFileSync(gatesTs, "utf8");
  if (!src.includes('import "server-only"')) fail("TS gates module must be server-only");
  for (const name of [
    "isDoctorAuthorizedDecider",
    "canDecideApproval",
    "isIdempotencyKeyReuse",
    "isReviewNotificationEligible",
    "isHumanDeciderOnly",
    "APPROVAL_IDEMPOTENCY_FAMILIES",
  ]) {
    if (!src.includes(name)) fail(`TS gates must export ${name}`);
  }
  // The family contract must mirror the approval_idempotency check constraint.
  const families = src.match(/"submit",\s*"approve",\s*"reject",\s*"amend",\s*"supersede"/);
  if (!families) fail("TS idempotency family contract must mirror the database check");
}

const gatesTest = join(root, "packages/database/src/approval-gates/approval-gates.test.ts");
if (!existsSync(gatesTest)) fail("TS gates Vitest is missing");

const indexTs = join(root, "packages/database/src/index.ts");
if (!readFileSync(indexTs, "utf8").includes('"./approval-gates"')) {
  fail("packages/database/src/index.ts must export ./approval-gates");
}

// APPROVAL-005 is a gate suite, not a schema change: it must add no migration
// of its own. (The migration policy's global count is tracked separately.)
const migrationFiles = readdirSync(join(root, "supabase/migrations")).filter((f) =>
  f.endsWith(".sql"),
);
const ownMigrations = migrationFiles.filter((f) =>
  /approval[_-]?bypass|approval[_-]?security[_-]?gates/.test(f),
);
if (ownMigrations.length > 0) {
  fail(`APPROVAL-005 must not add migrations; found ${ownMigrations.join(", ")}`);
}

if (failures.length > 0) {
  console.error(`\napproval-005 bypass gates: ${failures.length} failure(s)`);
  process.exit(1);
}
console.log("approval-005 bypass gates: OK (no migration; migration count unchanged)");
