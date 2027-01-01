import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const measurementMigrationName = migrationNames.find((name) =>
  name.includes("measurement_foundation"),
);
assert(measurementMigrationName, "The MEASURE-001 measurement foundation migration must exist.");

const [migration, boundary, measurementIndex, databaseIndex, tests, vitest, auditTypes, manifest] =
  await Promise.all([
    read(`supabase/migrations/${measurementMigrationName}`),
    read("packages/database/src/measurement/measurement.ts"),
    read("packages/database/src/measurement/index.ts"),
    read("packages/database/src/index.ts"),
    read("supabase/tests/database/measurement_foundation.test.sql"),
    read("packages/database/src/measurement/measurement.test.ts"),
    read("packages/database/src/audit/audit-types.ts"),
    read("package.json").then(JSON.parse),
  ]);

assert(migration.toLowerCase().includes("task: measure-001"));

// Measurement domain tables: root, immutable versions, idempotency, unit catalogue.
for (const fragment of [
  "create table public.measurement (",
  "create table public.measurement_version (",
  "create table public.measurement_idempotency (",
  "create table public.measurement_unit (",
]) {
  assert(migration.includes(fragment), `Measurement migration is missing ${fragment}.`);
}

// Data-driven unit catalogue: physical units require verified calibration.
for (const unit of ["'cm2'", "'mm2'", "'relative_unit'", "'graft_count'"]) {
  assert(migration.includes(unit), `Measurement migration is missing unit ${unit}.`);
}
assert(
  migration.includes("requires_verified_calibration"),
  "Measurement migration must flag calibration-gated units.",
);
assert(
  migration.includes("MEASUREMENT_CALIBRATION_REQUIRED"),
  "Measurement migration must enforce the no-scale-no-cm² rule.",
);

// The region taxonomy is never copied or constrained here (isolation boundary).
assert(
  !migration.includes("frontal_recipient_region"),
  "Measurement migration must not copy the provisional region taxonomy.",
);
assert(
  !migration.includes("region_code"),
  "Measurement migration must not constrain on region_code.",
);

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of [
  "measurement",
  "measurement_version",
  "measurement_idempotency",
  "measurement_unit",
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
    "revoke all on public.measurement, public.measurement_version, public.measurement_idempotency, public.measurement_unit from public, anon, authenticated",
  ),
  "measurement tables must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?measurement_(version|idempotency|unit)/giu.test(migration),
  "Measurement tables must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER save function with pinned search path.
assert(
  /create or replace function graftvision_private\.save_measurement[\s\S]*?security definer[\s\S]*?set search_path = ''/iu.test(
    migration,
  ),
  "save_measurement must be security definer with a pinned empty search path.",
);
assert(
  migration.includes("revoke all on function graftvision_private.save_measurement("),
  "save_measurement must revoke execute from ordinary roles.",
);

// Transaction, concurrency, idempotency, authority, tenant, calibration markers.
for (const fragment of [
  "for update",
  "MEASUREMENT_IDEMPOTENCY_MISMATCH",
  "payload_hash",
  "MEASUREMENT_REVISION_CONFLICT",
  "MEASUREMENT_ACCESS_DENIED",
  "MEASUREMENT_SOURCE_REQUIRED",
  "MEASUREMENT_SOURCE_INVALID",
  "MEASUREMENT_VALUE_REQUIRED",
  "MEASUREMENT_UNIT_UNKNOWN",
  "MEASURE-PERM-001",
  "is_assigned_verified_doctor",
  "measurement.version_created",
]) {
  assert(migration.includes(fragment), `Measurement migration is missing ${fragment}.`);
}

// Stages stop at draft/preliminary; final/approved belong to MEASURE-002.
assert(
  migration.includes("check (measurement_status in ('draft', 'preliminary'))"),
  "MEASURE-001 must not implement final/approved measurement transitions.",
);
assert(
  !migration.toLowerCase().includes("measurement_approval"),
  "MEASURE-001 must not implement the measurement approval projection.",
);

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(measurementIndex.includes('export * from "./measurement"'));
assert(boundary.includes("saveMeasurement"), "Measurement boundary is missing saveMeasurement.");
for (const fragment of [
  "DatabaseBoundaryError",
  "save_measurement",
  "unavailableReason",
  "sourceRegionVersionId",
  "calibrationState",
  "expectedRevision",
  "idempotencyKey",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `Measurement boundary is missing ${fragment}.`);
}
assert(
  !boundary.includes('from "pg"'),
  "Measurement boundary must not use a direct database client.",
);
assert(databaseIndex.includes('export * from "./measurement"'));

// pgTAP coverage: units, calibration gate, unavailable state, sources, tenant, idempotency.
for (const requiredTest of [
  "unit catalogue is seeded with cm2, mm2, relative_unit, graft_count",
  "Doctor can create the first measurement revision",
  "measurement save is audited",
  "replaying the same idempotency key returns the existing measurement",
  "Changed replay payload is rejected",
  "Doctor can append a new measurement revision",
  "new version preserves immutable lineage",
  "Physical unit without verified calibration is rejected",
  "Physical unit with verified calibration is accepted",
  "Null value without a reason is rejected",
  "unavailable measurement stores no fabricated value",
  "Calculated measurement without a source is rejected",
  "Unknown unit code is rejected",
  "Stale revision is rejected",
  "Assistant cannot save a measurement",
  "Foreign clinic source version is rejected",
  "Same-clinic region version is accepted as an opaque source",
]) {
  assert(tests.includes(requiredTest), `Measurement pgTAP coverage is missing: ${requiredTest}.`);
}

// Vitest coverage: validation, dispatch, unavailable state, calculated sources, safe errors.
for (const requiredTest of [
  "saves a manual measurement with a relative unit",
  "rejects invalid save inputs before the database call",
  "requires an unavailable reason when no value is recorded",
  "requires a source version for calculated measurements before the database call",
  "saves a measurement linked opaquely to a region and a source version",
  "maps database failures to explicit safe errors",
  "rejects missing or malformed save results",
]) {
  assert(vitest.includes(requiredTest), `Measurement Vitest coverage is missing: ${requiredTest}.`);
}

// Audit catalogue structural consistency.
assert(auditTypes.includes('"measurement.version_created"'));
assert(auditTypes.includes('"measurement"'));
assert(auditTypes.includes('"measurement_version"'));

assert.equal(
  manifest.scripts["verify:measurement-policy"],
  "node tooling/verify-measurement-policy.mjs",
);

console.log("Measurement policy verification passed.");
