import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const rootDirectory = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

async function read(relativePath) {
  return readFile(path.join(rootDirectory, relativePath), "utf8");
}

const migrationNames = (await readdir(path.join(rootDirectory, "supabase/migrations"))).filter(
  (name) => name.endsWith(".sql"),
);

const clinicAdminMigration = migrationNames.find(
  (name) => name === "20260929240301_platform_clinic_admin.sql",
);
const overviewMigration = migrationNames.find(
  (name) => name === "20260929240302_platform_overview.sql",
);

assert(
  clinicAdminMigration,
  "PLATFORM-001 migration 20260929240301_platform_clinic_admin.sql must exist.",
);
assert(
  overviewMigration,
  "PLATFORM-002 migration 20260929240302_platform_overview.sql must exist.",
);

const [
  clinicAdmin,
  overview,
  boundary,
  boundaryIndex,
  boundaryTests,
  dashboard,
  dashboardTests,
  isolationTests,
  databaseIndex,
  rootManifest,
] = await Promise.all([
  read(`supabase/migrations/${clinicAdminMigration}`),
  read(`supabase/migrations/${overviewMigration}`),
  read("packages/database/src/platform/platform.ts"),
  read("packages/database/src/platform/index.ts"),
  read("packages/database/src/platform/platform.test.ts"),
  read("apps/web/src/components/platform/owner-dashboard.tsx"),
  read("apps/web/src/components/platform/owner-dashboard.test.tsx"),
  read("supabase/tests/database/platform_isolation.test.sql"),
  read("packages/database/src/index.ts"),
  read("package.json").then(JSON.parse),
]);

// ---------------------------------------------------------------------------
// PLATFORM-001: owner clinic list/detail, lifecycle controls, plan assignment.
// ---------------------------------------------------------------------------

for (const fn of [
  "list_clinics_for_platform",
  "get_clinic_detail_for_platform",
  "platform_grant_clinic_access",
  "platform_suspend_clinic",
  "platform_block_clinic",
  "platform_reactivate_clinic",
  "platform_assign_plan",
]) {
  assert(
    new RegExp(`create function graftvision_private\\.${fn}\\b`, "iu").test(clinicAdmin),
    `PLATFORM-001 migration must define graftvision_private.${fn}.`,
  );
}

assert(
  /'active', 'suspended', 'inactive', 'blocked'/.test(clinicAdmin),
  "PLATFORM-001 must extend the clinic lifecycle with 'blocked'.",
);

for (const source of [clinicAdmin, overview]) {
  assert(
    /revoke all on function graftvision_private\./iu.test(source),
    "Platform functions must revoke access from ordinary roles.",
  );
  assert(
    /set search_path = ''/iu.test(source),
    "Platform functions must run with an empty search path.",
  );
  assert(
    /security definer/iu.test(source),
    "Platform functions must be SECURITY DEFINER with explicit authority checks.",
  );
}

assert(
  /CLINIC_ACCESS_REASON_REQUIRED/.test(clinicAdmin) &&
    /CLINIC_PLAN_REASON_REQUIRED/.test(clinicAdmin),
  "PLATFORM-001 must blank-check operator reasons on lifecycle and plan operations.",
);

assert(
  /for update/iu.test(clinicAdmin),
  "PLATFORM-001 state transitions must lock the clinic row with FOR UPDATE.",
);

// Metadata-only: the list/detail/overview projections must never touch the
// clinical tables (scan root is scan_session).
for (const [label, source] of [
  ["PLATFORM-001", clinicAdmin],
  ["PLATFORM-002", overview],
]) {
  for (const table of ["patient", "consultation", "report", "scan_session"]) {
    assert(
      !new RegExp(`public\\.${table}\\b`, "iu").test(source),
      `${label} migrations must never reference public.${table}.`,
    );
  }
}

// ---------------------------------------------------------------------------
// PLATFORM-002: overview, platform user/role management.
// ---------------------------------------------------------------------------

for (const fn of [
  "platform_clinic_overview",
  "list_platform_users",
  "assign_platform_role",
  "remove_platform_role",
]) {
  assert(
    new RegExp(`create function graftvision_private\\.${fn}\\b`, "iu").test(overview),
    `PLATFORM-002 migration must define graftvision_private.${fn}.`,
  );
}

assert(
  /PLATFORM_OWNER_GRANT_FORBIDDEN/.test(overview),
  "PLATFORM-002 must forbid PLATFORM_OWNER grants outside bootstrap.",
);
assert(
  /PLATFORM_ROLE_REASON_REQUIRED/.test(overview),
  "PLATFORM-002 must blank-check role change reasons.",
);

// ---------------------------------------------------------------------------
// Server boundary: exports, validation, tests.
// ---------------------------------------------------------------------------

for (const operation of [
  "listClinics",
  "getClinicDetail",
  "getClinicOverview",
  "grantClinicAccess",
  "suspendClinic",
  "blockClinic",
  "reactivateClinic",
  "assignPlan",
  "listPlatformUsers",
  "assignPlatformConsoleRole",
  "removePlatformConsoleRole",
]) {
  assert(
    new RegExp(`export (?:async )?function ${operation}\\b`, "u").test(boundary),
    `Boundary must export ${operation}.`,
  );
}

assert(
  /import ["']\.\.\/server["']/u.test(boundary) || /from ["']\.\.\/server["']/u.test(boundary),
  "Platform boundary must build on the shared server-only boundary.",
);
assert(
  /PLATFORM_OWNER/.test(boundary) && /PLATFORM_GRANTABLE_ROLES/.test(boundary),
  "Boundary must pin the grantable platform role vocabulary.",
);
assert(
  /PLATFORM_ACCESS_REASON_MAX_LENGTH/.test(boundary),
  "Boundary must pin the operator reason length bound.",
);

assert(
  boundaryIndex.trim() === 'export * from "./platform";',
  "packages/database/src/platform/index.ts must re-export the boundary.",
);
assert(
  databaseIndex.includes('export * from "./platform";'),
  "packages/database/src/index.ts must wire the platform boundary.",
);

for (const marker of [
  "PLATFORM_CLINIC_STATUSES",
  "PLATFORM_GRANTABLE_ROLES",
  "DatabaseBoundaryError",
  "isNew",
  "backupCoveragePct",
]) {
  assert(boundaryTests.includes(marker), `Boundary tests must cover ${marker}.`);
}

// ---------------------------------------------------------------------------
// Owner dashboard UI: client component, design primitives, metadata only.
// ---------------------------------------------------------------------------

assert(dashboard.startsWith('"use client";'), "Owner dashboard must be a client component.");
assert(
  /from ["']@graftvision\/ui["']/u.test(dashboard),
  "Owner dashboard must use @graftvision/ui primitives.",
);
assert(
  !/#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})\b/u.test(dashboard),
  "Owner dashboard must not use raw color values.",
);
assert(
  /Operational metadata only/iu.test(dashboard),
  "Owner dashboard must state its metadata-only scope.",
);
for (const marker of ["Suspend access", "Block access", "Reactivate access", "backupCoveragePct"]) {
  assert(dashboardTests.includes(marker), `Dashboard tests must cover ${marker}.`);
}

// ---------------------------------------------------------------------------
// PLATFORM-003: isolation proof in pgTAP.
// ---------------------------------------------------------------------------

assert(/select plan\(62\);/.test(isolationTests), "Isolation pgTAP suite must declare plan(62).");
for (const marker of [
  "CLINIC_ACCESS_SUSPENDED",
  "ACTIVE_CLINIC_ROLE_REQUIRED",
  "AUTH_PERMISSION_DENIED",
  "PLATFORM_OWNER_GRANT_FORBIDDEN",
  "relforcerowsecurity",
  "platform_clinic_overview",
  "assert_support_action_allowed",
]) {
  assert(isolationTests.includes(marker), `Isolation tests must cover ${marker}.`);
}

// ---------------------------------------------------------------------------
// Manifest wiring (added by the parent alongside the restricted files).
// ---------------------------------------------------------------------------

assert.equal(
  rootManifest.scripts?.["verify:platform-policy"],
  "node tooling/verify-platform-policy.mjs",
  'package.json must wire "verify:platform-policy": "node tooling/verify-platform-policy.mjs".',
);
assert(
  rootManifest.scripts?.check?.includes("node tooling/verify-platform-policy.mjs"),
  "package.json check script must include the platform policy verifier.",
);

console.log(
  "Platform policy passed: PLATFORM-001/002 owner console, lifecycle, plan and role controls are metadata-only; PLATFORM-003 isolation proof covers forced RLS, zero-row visibility, suspended-access gating, and bounded support.",
);
