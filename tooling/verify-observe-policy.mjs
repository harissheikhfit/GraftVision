import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const backupMigrations = migrationNames.filter((name) => name.includes("_platform_backup.sql"));
assert(backupMigrations.length === 1, "Exactly one OBSERVE-004 backup migration must exist.");
const backupMigration = backupMigrations[0];

const [
  migration,
  logging,
  loggingIndex,
  loggingTests,
  monitoring,
  monitoringTests,
  backupBoundary,
  backupTests,
  pgTap,
  liveRoute,
  readyRoute,
  alertCatalogue,
] = await Promise.all([
  read(`supabase/migrations/${backupMigration}`),
  read("packages/database/src/observability/logging.ts"),
  read("packages/database/src/observability/index.ts"),
  read("packages/database/src/observability/logging.test.ts"),
  read("packages/database/src/observability/monitoring.ts"),
  read("packages/database/src/observability/monitoring.test.ts"),
  read("packages/database/src/observability/backup.ts"),
  read("packages/database/src/observability/backup.test.ts"),
  read("supabase/tests/database/platform_backup.test.sql"),
  read("apps/web/src/app/api/health/live/route.ts"),
  read("apps/web/src/app/api/health/ready/route.ts"),
  read("docs/ALERT_CATALOGUE.md"),
]);
const manifest = await read("package.json").then(JSON.parse);
const databaseIndex = await read("packages/database/src/index.ts");

assert(migration.toLowerCase().includes("task: observe-004"));

// OBSERVE-001: structured logging with the redaction contract.
for (const fragment of [
  "redactLogData",
  "correlation_id",
  "/token|secret|password|ssn|clinical/i",
  "/diagnosis/i",
  "/note/i",
  "/image/i",
  "/report_content/i",
  "[REDACTED-ERROR]",
  "server-only",
]) {
  assert(logging.includes(fragment), `Logging module is missing ${fragment}.`);
}
for (const fragment of [
  "propagated correlation id",
  "clinical-field denylist",
  "never throws",
  "[REDACTED-ERROR]",
]) {
  assert(loggingTests.includes(fragment), `Logging tests are missing ${fragment}.`);
}
assert(
  loggingIndex.includes('export * from "./logging"'),
  "Observability index must re-export logging.",
);

// OBSERVE-002: monitoring with tenant-safe metadata and injectable probes.
for (const fragment of [
  "runHealthChecks",
  "checkDatabase",
  "checkStorage",
  "checkJobQueue",
  "TENANT_SAFE_DETAIL_KEYS",
  "sanitizeDetail",
  "alert_worthy",
  "mapReadiness",
  "server-only",
]) {
  assert(monitoring.includes(fragment), `Monitoring module is missing ${fragment}.`);
}
for (const fragment of [
  "injected failure",
  "alert-worthy flag",
  "no patient fields",
  "optional AI/3D outages",
]) {
  assert(monitoringTests.includes(fragment), `Monitoring tests are missing ${fragment}.`);
}
for (const alert of [
  "DatabaseDown",
  "StorageDown",
  "RenderQueueBacklog",
  "BackupConsecutiveFailures",
  "WebhookIngestionFailures",
  "SuspendedClinicLoginSpike",
]) {
  assert(alertCatalogue.includes(alert), `Alert catalogue is missing ${alert}.`);
}

// OBSERVE-003: liveness and readiness routes.
for (const fragment of ["status", "ok", "version"]) {
  assert(liveRoute.includes(fragment), `Liveness route is missing ${fragment}.`);
}
assert(liveRoute.includes("status: 200"), "Liveness must always return 200.");
for (const fragment of ["runHealthChecks", "mapReadiness", "503", "@graftvision/database"]) {
  assert(readyRoute.includes(fragment), `Readiness route is missing ${fragment}.`);
}

// OBSERVE-004: backup migration fragments.
for (const fragment of [
  "create table public.clinic_backup_status (",
  "clinic_id uuid primary key references public.clinic(id)",
  "coverage_pct numeric not null check (coverage_pct between 0 and 100)",
  "last_successful_backup_at timestamptz",
  "last_restore_drill_at timestamptz",
  "consecutive_failures int not null default 0",
  "updated_at timestamptz not null default clock_timestamp()",
  "create table public.backup_event (",
  "create table public.restore_drill (",
  "create table public.clinic_restore_request (",
  "BACKUP_STORAGE_UNREACHABLE",
  "BACKUP_CHECKSUM_MISMATCH",
  "BACKUP_TIMEOUT",
  "OBSERVE_RULE_UNAVAILABLE",
  "OBSERVE_BACKUP_FORBIDDEN",
  "OBSERVE_BACKUP_ERROR_CODE_INVALID",
  "OBSERVE_RESTORE_REASON_REQUIRED",
  "OBSERVE_RESTORE_ALREADY_REQUESTED",
  "OBSERVE_BACKUP_EVENT_IMMUTABLE",
  "OBSERVE_RESTORE_DRILL_IMMUTABLE",
  "OBSERVE_RESTORE_REQUEST_IMMUTABLE",
  "observe.backup_v1",
  "record_backup_result",
  "record_restore_drill",
  "trigger_clinic_restore",
  "platform.backup_recorded",
  "platform.restore_drill_recorded",
  "platform.restore_requested",
  "for update",
  "force row level security",
  "graftvision:dangerous-sql-approved task=OBSERVE-004",
]) {
  assert(migration.includes(fragment), `Backup migration is missing ${fragment}.`);
}
// Cross-phase contract: the protected-dataset coverage definition.
assert(
  migration.includes("coverage_pct = 100 * (number of protected datasets"),
  "Backup migration must define the coverage % semantics precisely.",
);

// Backup boundary: server-only wrappers with exact positional args.
for (const fragment of [
  "OBSERVE-004",
  "observe.backup_v1",
  "recordBackupResult",
  "recordRestoreDrill",
  "graftvision_private.record_backup_result",
  "graftvision_private.record_restore_drill",
  "BACKUP_STORAGE_UNREACHABLE",
  "server-only",
]) {
  assert(backupBoundary.includes(fragment), `Backup boundary is missing ${fragment}.`);
}
assert(
  loggingIndex.includes('export * from "./backup"'),
  "Observability index must re-export the backup boundary.",
);
for (const fragment of ["exact positional args", "observe.backup_v1"]) {
  assert(backupTests.includes(fragment), `Backup boundary tests are missing ${fragment}.`);
}

// pgTAP suite: contract, fail-closed, coverage, gating, isolation, drills, ledger.
for (const fragment of [
  "select plan(63)",
  "clinic_backup_status",
  "OBSERVE_RULE_UNAVAILABLE",
  "OBSERVE_BACKUP_FORBIDDEN",
  "OBSERVE_BACKUP_ERROR_CODE_INVALID",
  "OBSERVE_RESTORE_REASON_REQUIRED",
  "OBSERVE_RESTORE_ALREADY_REQUESTED",
  "OBSERVE_BACKUP_EVENT_IMMUTABLE",
  "set_test_tenant_context",
  "consecutive failures",
  "tenant isolation",
  "restore drill",
  "platform.backup_recorded",
]) {
  assert(pgTap.includes(fragment), `Backup pgTAP suite is missing ${fragment}.`);
}

// Wiring: package script, check chain, and the public barrel export.
assert.equal(
  manifest.scripts["verify:observe-policy"],
  "node tooling/verify-observe-policy.mjs",
  "verify:observe-policy must run this verifier.",
);
assert(
  manifest.scripts["check"].includes("node tooling/verify-observe-policy.mjs"),
  "the check chain must run the observe policy verifier.",
);
assert(
  databaseIndex.includes('export * from "./observability"'),
  'packages/database/src/index.ts must export "./observability".',
);
assert(
  loggingIndex.includes('export * from "./monitoring"'),
  "Observability index must re-export monitoring.",
);

console.log(
  "Observe policy verification passed: logging redaction, tenant-safe monitoring, health routes, backup ledgers, and wiring are present.",
);
