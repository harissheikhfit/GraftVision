import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const catalogueMigrations = migrationNames.filter((name) =>
  name.includes("_entitlement_catalogue.sql"),
);
const limitsMigrations = migrationNames.filter((name) => name.includes("_entitlement_limits.sql"));
const usageMigrations = migrationNames.filter((name) => name.includes("_usage_events.sql"));
assert(
  catalogueMigrations.length === 1,
  "Exactly one ENTITLEMENT-001 catalogue migration must exist.",
);
assert(limitsMigrations.length === 1, "Exactly one ENTITLEMENT-002 limits migration must exist.");
assert(usageMigrations.length === 1, "Exactly one ENTITLEMENT-003 usage migration must exist.");

const [
  catalogue,
  limits,
  usage,
  boundary,
  boundaryIndex,
  boundaryTests,
  catalogueTests,
  limitsTests,
  usageTests,
  component,
  componentTest,
] = await Promise.all([
  read(`supabase/migrations/${catalogueMigrations[0]}`),
  read(`supabase/migrations/${limitsMigrations[0]}`),
  read(`supabase/migrations/${usageMigrations[0]}`),
  read("packages/database/src/entitlement/entitlement.ts"),
  read("packages/database/src/entitlement/index.ts"),
  read("packages/database/src/entitlement/entitlement.test.ts"),
  read("supabase/tests/database/entitlement_catalogue.test.sql"),
  read("supabase/tests/database/entitlement_limits.test.sql"),
  read("supabase/tests/database/usage_events.test.sql"),
  read("apps/web/src/components/entitlement/subscription-panel.tsx"),
  read("apps/web/src/components/entitlement/subscription-panel.test.tsx"),
]);
const manifest = await read("package.json").then(JSON.parse);

assert(catalogue.toLowerCase().includes("task: entitlement-001"));
assert(limits.toLowerCase().includes("task: entitlement-002"));
assert(usage.toLowerCase().includes("task: entitlement-003"));

// ENTITLEMENT-001: catalogue, subscription state, webhooks, owner actions.
for (const fragment of [
  "create table public.platform_plan (",
  "create table public.clinic_subscription (",
  "create table public.subscription_event (",
  "create table public.payment_webhook_event (",
  "billing_period in ('monthly', 'quarterly', 'annual')",
  "status in ('trial', 'active', 'grace', 'suspended', 'blocked')",
  "unique (provider, provider_event_id)",
  "SUBSCRIPTION_EVENT_IMMUTABLE",
  "ADMIN-PERM-008",
  "entitlement-v1",
  "ENTITLEMENT_RULE_UNAVAILABLE",
  "CLINIC_ACCESS_SUSPENDED",
  "CLINIC_ACCESS_BLOCKED",
  "PAYMENT_WEBHOOK_INVALID",
  "PAYMENT_WEBHOOK_BLOCKED_CLINIC",
  "PLATFORM_ACCESS_REASON_REQUIRED",
  "require_active_clinic_access",
  "record_payment_webhook",
  "platform_set_clinic_access",
  "advance_subscription_states",
  "read_clinic_subscription_summary",
  "graftvision_private.create_application_session",
]) {
  assert(catalogue.includes(fragment), `Catalogue migration is missing ${fragment}.`);
}

// No delete path anywhere in the entitlement migrations: non-payment never
// deletes patient data.
for (const [name, sql] of [
  ["catalogue", catalogue],
  ["limits", limits],
  ["usage", usage],
]) {
  assert(
    !/\bdelete\s+from\s+public\.(clinic|patient|consultation)\b/iu.test(sql),
    `${name} migration must not delete clinic/patient/consultation rows.`,
  );
}

// ENTITLEMENT-002: central limit checks and raise-only overrides.
for (const fragment of [
  "create table public.entitlement_override (",
  "check_entitlement_limit",
  "grant_entitlement_override",
  "revoke_entitlement_override",
  "ENTITLEMENT_LIMIT_EXCEEDED",
  "ENTITLEMENT_UNKNOWN_LIMIT",
  "ENTITLEMENT_SUBSCRIPTION_INACTIVE",
  "ENTITLEMENT_OVERRIDE_INVALID",
  "entitlement.override_granted",
  "entitlement.override_revoked",
]) {
  assert(limits.includes(fragment), `Limits migration is missing ${fragment}.`);
}

// ENTITLEMENT-003: usage aggregates with the exact contracted shape.
for (const fragment of [
  "create table public.clinic_usage_daily (",
  "doctor_count integer not null",
  "patient_count integer not null",
  "reports_generated integer not null",
  "storage_bytes bigint not null",
  "primary key (clinic_id, usage_date)",
  "create view public.clinic_usage_current as",
  "record_usage_event",
  "USAGE_VALUE_NEGATIVE",
  "on conflict (clinic_id, usage_date)",
]) {
  assert(usage.includes(fragment), `Usage migration is missing ${fragment}.`);
}

// Boundary: server-only module with the central check, the owner read model,
// and the usage upsert.
assert(boundary.includes('import "server-only"'));
assert(boundaryIndex.includes('export * from "./entitlement"'));
for (const fragment of [
  "ENTITLEMENT_RULE_KEY",
  '"entitlement-v1"',
  "checkLimit",
  "readSubscriptionSummary",
  "recordUsage",
  "check_entitlement_limit($1::uuid, $2::text, $3::integer)",
  "read_clinic_subscription_summary($1::uuid, $2::uuid, $3::uuid)",
  "record_usage_event($1::uuid, $2::uuid, $3::uuid, $4::date",
]) {
  assert(boundary.includes(fragment), `Entitlement boundary is missing ${fragment}.`);
}
assert(boundaryTests.includes("ENTITLEMENT_RULE_KEY"));

// pgTAP suites cover the gates, webhooks, overrides, and usage isolation.
for (const fragment of [
  "CLINIC_ACCESS_SUSPENDED",
  "CLINIC_ACCESS_BLOCKED",
  "PAYMENT_WEBHOOK_INVALID",
  "SUBSCRIPTION_EVENT_IMMUTABLE",
  "ENTITLEMENT_RULE_UNAVAILABLE",
]) {
  assert(catalogueTests.includes(fragment), `Catalogue pgTAP is missing ${fragment}.`);
}
for (const fragment of ["ENTITLEMENT_LIMIT_EXCEEDED", "ENTITLEMENT_OVERRIDE_INVALID"]) {
  assert(limitsTests.includes(fragment), `Limits pgTAP is missing ${fragment}.`);
}
for (const fragment of ["USAGE_SCOPE_DENIED", "USAGE_VALUE_NEGATIVE", "clinic_usage_current"]) {
  assert(usageTests.includes(fragment), `Usage pgTAP is missing ${fragment}.`);
}

// Owner component: metadata only, @graftvision/ui primitives, client boundary.
assert(component.includes('"use client"'));
assert(component.includes('from "@graftvision/ui"'));
for (const fragment of [
  "SubscriptionPanel",
  "planCode",
  "billingPeriod",
  "Non-payment never deletes patient data",
]) {
  assert(component.includes(fragment), `Subscription panel is missing ${fragment}.`);
}
assert(componentTest.includes("SubscriptionPanel"));

// Wiring: package script, public barrel export, and audit type entries.
assert.equal(
  manifest.scripts["verify:entitlement-policy"],
  "node tooling/verify-entitlement-policy.mjs",
  "verify:entitlement-policy must run this verifier.",
);
assert(
  manifest.scripts["check"].includes("node tooling/verify-entitlement-policy.mjs"),
  "the check chain must run the entitlement policy verifier.",
);
const databaseIndex = await read("packages/database/src/index.ts");
assert(
  databaseIndex.includes('export * from "./entitlement"'),
  'packages/database/src/index.ts must export "./entitlement".',
);
const auditTypes = await read("packages/database/src/audit/audit-types.ts");
for (const entry of [
  '"subscription.access_granted"',
  '"subscription.access_suspended"',
  '"subscription.access_reinstated"',
  '"subscription.access_blocked"',
  '"subscription.webhook_processed"',
  '"subscription.state_advanced"',
  '"entitlement.override_granted"',
  '"entitlement.override_revoked"',
  '"usage.recorded"',
  '"plan.updated"',
  '"platform_plan"',
  '"clinic_subscription"',
  '"payment_webhook_event"',
  '"entitlement_override"',
  '"clinic_usage_daily"',
]) {
  assert(auditTypes.includes(entry), `audit-types.ts is missing ${entry}.`);
}

console.log("Entitlement policy verification passed.");
