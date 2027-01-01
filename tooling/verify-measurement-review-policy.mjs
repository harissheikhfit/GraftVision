import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const reviewMigrationName = migrationNames.find((name) => name.includes("measurement_review"));
assert(reviewMigrationName, "The MEASURE-002 measurement review migration must exist.");

const [
  migration,
  boundary,
  boundaryIndex,
  boundaryTest,
  databaseIndex,
  tests,
  panel,
  panelTest,
  auditTypes,
  manifest,
] = await Promise.all([
  read(`supabase/migrations/${reviewMigrationName}`),
  read("packages/database/src/measurement-review/measurement-review.ts"),
  read("packages/database/src/measurement-review/index.ts"),
  read("packages/database/src/measurement-review/measurement-review.test.ts"),
  read("packages/database/src/index.ts"),
  read("supabase/tests/database/measurement_review.test.sql"),
  read("apps/web/src/components/measurement-review/MeasurementReviewPanel.tsx"),
  read("apps/web/src/components/measurement-review/MeasurementReviewPanel.test.tsx"),
  read("packages/database/src/audit/audit-types.ts"),
  read("package.json").then(JSON.parse),
]);

assert(migration.includes("Task: MEASURE-002"));

// Review domain tables and lifecycle.
for (const fragment of [
  "create table public.measurement_review_idempotency (",
  "create or replace function graftvision_private.submit_measurement_for_review(",
  "create or replace function graftvision_private.invalidate_measurement_candidates(",
  "create or replace function graftvision_private.get_measurement_review_list(",
  "add column stale_reason text",
  "'final_candidate'",
]) {
  assert(migration.includes(fragment), `Review migration is missing ${fragment}.`);
}

// Fail-closed vocabulary and idempotency discipline.
for (const fragment of [
  "MEASUREMENT_IDEMPOTENCY_MISMATCH",
  "MEASUREMENT_SOURCE_NOT_SUPERSEDED",
  "MEASUREMENT_STATUS_INVALID",
  "measurement.submitted",
  "measurement.candidates_invalidated",
  "request_family in ('submit', 'invalidate')",
]) {
  assert(migration.includes(fragment), `Review migration is missing ${fragment}.`);
}
assert(
  migration.includes("graftvision:dangerous-sql-approved task=MEASURE-002"),
  "Review migration must carry the reviewed dangerous-SQL annotation.",
);

// The idempotency hash covers the logical request identity only.
assert(
  !migration.includes("p_idempotency_key::text"),
  "Review idempotency hashes must not include the per-attempt key.",
);

// Controlled access: forced RLS, no ordinary policies, revoked functions.
assert(
  migration.includes("alter table public.measurement_review_idempotency enable row level security"),
  "Review idempotency table must enable RLS.",
);
assert(migration.includes("force row level security"), "Review idempotency table must force RLS.");
for (const fn of [
  "submit_measurement_for_review(uuid, uuid, uuid, integer, uuid)",
  "invalidate_measurement_candidates(uuid, uuid, uuid, text, uuid, text, uuid)",
  "get_measurement_review_list(uuid, uuid, uuid)",
]) {
  assert(
    migration.includes(`revoke all on function graftvision_private.${fn}`),
    `Review migration must revoke ${fn}.`,
  );
}

// Server-only boundary: validation, dispatch, safe errors, no direct client.
for (const fragment of [
  "submitMeasurementForReview",
  "invalidateMeasurementCandidates",
  "getMeasurementReviewList",
  "expectedRevision",
  "sourceKind",
]) {
  assert(boundary.includes(fragment), `Review boundary is missing ${fragment}.`);
}
assert(boundary.includes('import "server-only"'), "Review boundary must be server-only.");
assert(!boundary.includes('from "pg"'), "Review boundary must not use a direct database client.");
assert(boundaryIndex.includes('export * from "./measurement-review"'));
assert(databaseIndex.includes('export * from "./measurement-review"'));

// Boundary Vitest coverage: validation before dispatch, mapping, safe errors.
for (const requiredTest of [
  "submits a measurement for review through the controlled function",
  "rejects an invalid expected revision before touching the database",
  "invalidates candidates through the controlled function",
  "rejects a blank invalidation reason before touching the database",
  "returns the review list with source labels",
]) {
  assert(
    boundaryTest.includes(requiredTest),
    `Review Vitest coverage is missing: ${requiredTest}.`,
  );
}

// pgTAP coverage: submit lifecycle, staleness, fail-closed invalidation, labels.
for (const requiredTest of [
  "submit creates the final candidate",
  "current version is final_candidate",
  "submit writes the audit row",
  "submit replay returns is_new=false",
  "submit key reuse with a different measurement is rejected",
  "a draft measurement cannot be submitted",
  "assistant submit is denied",
  "one dependent candidate is marked stale",
  "stale reason is recorded on the candidate",
  "a stale candidate cannot be submitted",
  "invalidate replay returns is_new=false",
  "a current source version fails closed",
  "region source change marks the dependent candidate stale",
  "a foreign source version fails closed",
  "review list returns every version",
  "manual source label is present",
  "region source label names the region and version",
  "stale reason is visible in the review list",
]) {
  assert(tests.includes(requiredTest), `Review pgTAP coverage is missing: ${requiredTest}.`);
}
assert(
  tests.includes("set_test_tenant_context"),
  "Review pgTAP must set the test tenant context before Doctor calls.",
);

// Review UI: shared primitives only, preliminary label always shown, Doctor-gated submit.
assert(panel.includes('"use client"'), "Review panel must be a client component.");
assert(panel.includes('from "@graftvision/ui"'), "Review panel must use shared UI primitives.");
assert(!/#[0-9a-fA-F]{3,8}\b/.test(panel), "Review panel must not use raw color values.");
assert(panel.includes("preliminaryLabel"), "Review panel must always show the preliminary label.");
assert(
  panel.includes("must not be approved as current"),
  "Review panel must warn on stale candidates.",
);
assert(panel.includes("canSubmit"), "Review panel submit action must be role gated.");

for (const requiredTest of [
  "always shows the preliminary label",
  "renders source labels for every row",
  "offers submit only for a current preliminary row when the doctor may submit",
  "marks stale candidates with their reason and never offers submit",
]) {
  assert(panelTest.includes(requiredTest), `Review panel tests are missing: ${requiredTest}.`);
}

// Audit catalogue structural consistency.
assert(auditTypes.includes('"measurement.submitted"'));
assert(auditTypes.includes('"measurement.candidates_invalidated"'));

assert.equal(
  manifest.scripts["verify:measurement-review-policy"],
  "node tooling/verify-measurement-review-policy.mjs",
);

console.log("Measurement review policy verification passed.");
