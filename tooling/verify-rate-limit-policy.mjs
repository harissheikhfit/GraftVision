import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");

const [rateLimit, migration, pgTap, signalsTs, catalogue, manifest] = await Promise.all([
  read("packages/auth/src/server/rate-limit.ts"),
  read("supabase/migrations/20260929240901_security_signals.sql"),
  read("supabase/tests/database/security_signals.test.sql"),
  read("packages/database/src/security/security-signals.ts"),
  read("docs/RATE_LIMIT_CATALOGUE.md"),
  read("package.json").then(JSON.parse),
]);

// Limiter core: sliding window, injectable store/clock, generic denials.
for (const required of [
  "SlidingWindowRateLimiter",
  "createMemoryRateLimitStore",
  "withRateLimit",
  "rateLimitedResponse",
  "LoginAttemptTracker",
  "hashClientIp",
  "RATE_LIMITED",
  "Retry-After",
]) {
  assert(rateLimit.includes(required), `rate-limit.ts is missing: ${required}`);
}
// Brute-force: progressive delay, no identity-only hard lockout.
assert(rateLimit.includes("compositeKey"), "login tracker must use a composite key");
assert(
  rateLimit.includes("brute_force_suspected"),
  "brute-force episodes must emit an alert signal",
);
// Privacy: raw IPs never stored.
assert(
  !/recordHit\([^)]*rawIp|ip:\s*string[^]*store\(ip/.test(rateLimit),
  "limiter must not persist raw IPs",
);

// Signal ledger: append-only, service-only, hash-only IPs.
for (const required of [
  "security_signal",
  "force row level security",
  "SECURITY_SIGNAL_IMMUTABLE",
  "record_security_signal",
  "brute_force_suspected",
  "share_token_probing",
]) {
  assert(migration.includes(required), `security signals migration is missing: ${required}`);
}
assert(
  migration.includes("ip_hash ~ '^[0-9a-f]{32}$'"),
  "ledger must only accept hashed IPs or sentinels",
);

// pgTAP suite written (execution pending on Docker hardware).
assert(pgTap.includes("select plan("), "pgTAP suite must declare a plan");
assert(pgTap.includes("SECURITY_SIGNAL_IMMUTABLE"), "pgTAP must cover immutability");
assert(pgTap.includes("authenticated"), "pgTAP must cover the service-only write path");

// Database writer boundary.
for (const required of ["recordSecuritySignal", "DatabaseBoundaryError", "ipHashPattern"]) {
  assert(signalsTs.includes(required), `security-signals.ts is missing: ${required}`);
}

// Catalogue: exact values proposed, approval explicitly pending.
assert(catalogue.includes("requires"), "catalogue must state the approval requirement");
assert(catalogue.includes("Product + Security approval"), "catalogue values are proposed only");
assert(catalogue.includes("lockout-denial"), "catalogue must document lockout-denial resistance");

// Route wiring: sensitive endpoints guard with withRateLimit.
const migrations = await readdir(path.join(root, "supabase/migrations"));
assert(
  migrations.includes("20260929240901_security_signals.sql"),
  "SECURITY-002 requires the signals migration",
);
const guardedRoutes = [
  "apps/web/src/app/api/session/activity/route.ts",
  "apps/web/src/app/api/session/lock/route.ts",
  "apps/web/src/app/api/session/revoke/route.ts",
  "apps/web/src/app/api/session/revoke-all/route.ts",
  "apps/web/src/app/api/security/csp-report/route.ts",
  "apps/web/src/app/api/scan/pair/route.ts",
];
for (const route of guardedRoutes) {
  const source = await read(route);
  assert(source.includes("withRateLimit(request"), `${route} must use withRateLimit`);
  assert(source.includes("429") || source.includes("withRateLimit"), `${route} denial path`);
}

// Login action: progressive brute-force delay with generic errors.
const loginActions = await read("apps/web/src/app/(public)/login/actions.ts");
for (const required of [
  "defaultLoginAttemptTracker",
  "recordFailure",
  "recordSuccess",
  "AUTH_INVALID_CREDENTIALS",
]) {
  assert(loginActions.includes(required), `login actions are missing: ${required}`);
}
assert(
  !loginActions.includes("AUTH_INVALID_PASSWORD"),
  "login must not leak which credential was wrong",
);

assert(
  manifest.scripts["verify:rate-limit-policy"] === "node tooling/verify-rate-limit-policy.mjs",
  "package.json must register verify:rate-limit-policy",
);

console.log("verify:rate-limit-policy ok");
