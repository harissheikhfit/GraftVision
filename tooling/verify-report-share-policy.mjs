import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const shareMigrations = migrationNames.filter((name) => name.includes("_report_share.sql"));
assert(shareMigrations.length === 1, "Exactly one REPORT-004 share migration must exist.");
const shareMigration = shareMigrations[0];

const [migration, boundary, shareIndex, tests, vitest, component, componentTest] =
  await Promise.all([
    read(`supabase/migrations/${shareMigration}`),
    read("packages/database/src/report-share/report-share.ts"),
    read("packages/database/src/report-share/index.ts"),
    read("supabase/tests/database/report_share.test.sql"),
    read("packages/database/src/report-share/report-share.test.ts"),
    read("apps/web/src/components/report/report-share.tsx"),
    read("apps/web/src/components/report/report-share.test.tsx"),
  ]);
const manifest = await read("package.json").then(JSON.parse);

assert(migration.toLowerCase().includes("task: report-004"));

// The idempotency payload hash covers the logical request identity
// (report, recipient, expiry, downloads) only: the per-attempt token hash
// must not be part of it, or a legitimate retry with the same
// idempotency key could never replay.
assert(
  !migration.includes("|| '|' || p_token_sha256"),
  "share payload hash must not include the per-attempt token hash.",
);

// Share ledger tables: hashed expiring tokens, bounded downloads,
// eligibility pinned to approved patient_safe versions.
for (const fragment of [
  "create table public.report_share (",
  "create table public.report_share_event (",
  "create table public.report_share_attempt (",
  "token_sha256 text not null unique",
  "disclosure_class text not null check (disclosure_class = 'patient_safe')",
  "expires_at timestamptz not null",
  "max_downloads integer not null",
  "download_count integer not null default 0",
  "request_family in ('create', 'version', 'approve', 'supersede', 'content', 'pdf', 'share')",
  "result_share_id",
  "REPORT_SHARE_IMMUTABLE",
  "REPORT_SHARE_EVENT_IMMUTABLE",
  "REPORT_SHARE_ATTEMPT_IMMUTABLE",
  "report-share-v1",
  "graftvision.report_share_controlled",
]) {
  assert(migration.includes(fragment), `Share migration is missing ${fragment}.`);
}

// Fail-closed eligibility, hashed tokens, bounded downloads,
// rate-limited redemption, doctor-gated revoke.
for (const fragment of [
  "REPORT_SHARE_RULE_UNAVAILABLE",
  "REPORT_SHARE_NOT_ELIGIBLE",
  "REPORT_SHARE_TOKEN_INVALID",
  "REPORT_SHARE_EXPIRY_INVALID",
  "REPORT_SHARE_DOWNLOADS_INVALID",
  "REPORT_SHARE_RECIPIENT_INVALID",
  "REPORT_SHARE_LIMIT_REACHED",
  "REPORT_SHARE_NOT_FOUND",
  "REPORT_SHARE_REVOKED",
  "REPORT_SHARE_EXPIRED",
  "REPORT_SHARE_DOWNLOADS_EXHAUSTED",
  "REPORT_SHARE_SUPERSEDED",
  "REPORT_SHARE_REVOKE_REASON_REQUIRED",
  "REPORT_SHARE_IDEMPOTENCY_MISMATCH",
  "REPORT_SHARE_RATE_LIMITED",
  "REPORT_NOT_DOCTOR_AUTHORIZED",
  "report.share_created",
  "report.share_downloaded",
  "report.share_revoked",
  "report.share_expired",
  "re-issuing a token",
]) {
  assert(migration.includes(fragment), `Share migration is missing ${fragment}.`);
}

// Sibling catalog entries must survive the re-declaration.
for (const fragment of [
  "'report.pdf_requested'",
  "'report.created'",
  "'report.approved'",
  "'report_pdf_job'",
  "'report_version'",
]) {
  assert(
    migration.includes(fragment),
    `Share migration dropped sibling catalog entry ${fragment}.`,
  );
}

// Boundary: token generation, one-time issuance, hashed redemption.
for (const fragment of [
  "REPORT-004",
  "report-share-v1",
  "generateShareToken",
  "randomBytes",
  "createHash",
  "token: row.is_new ? token : null",
  "create_report_share",
  "redeem_report_share",
  "revoke_report_share",
  "read_report_share",
  "never stored",
]) {
  assert(boundary.includes(fragment), `Share boundary is missing ${fragment}.`);
}
assert(
  shareIndex.includes('export * from "./report-share"'),
  "Share index must re-export the boundary.",
);

// pgTAP suite: forward, replay, expiry, revoke, supersede, rate.
for (const fragment of [
  "select plan(",
  "different token hash",
  "REPORT_SHARE_RULE_UNAVAILABLE",
  "REPORT_SHARE_NOT_ELIGIBLE",
  "REPORT_SHARE_DOWNLOADS_EXHAUSTED",
  "REPORT_SHARE_REVOKED",
  "REPORT_SHARE_EXPIRED",
  "REPORT_SHARE_SUPERSEDED",
  "REPORT_SHARE_RATE_LIMITED",
  "REPORT_SHARE_LIMIT_REACHED",
  "REPORT_SHARE_REVOKE_REASON_REQUIRED",
  "internal reports can never be shared",
  "supersession kills live share links",
  "only the token hash is stored, never the plaintext",
]) {
  assert(tests.includes(fragment), `Share pgTAP suite is missing ${fragment}.`);
}

// Vitest boundary tests.
for (const fragment of [
  "generateShareToken",
  "report-share-v1",
  "rejects malformed tokens",
  "rejects empty recipient labels",
  "rejects empty revoke reasons",
]) {
  assert(vitest.includes(fragment), `Share Vitest suite is missing ${fragment}.`);
}

// UI component: shared tokens only, no raw colors, token never displayed.
for (const fragment of [
  'from "@graftvision/ui"',
  "ReportSharePanel",
  "Link active",
  "Link revoked",
  "Link expired",
  "never shown here",
]) {
  assert(component.includes(fragment), `Share component is missing ${fragment}.`);
}
assert(!component.match(/#[0-9a-fA-F]{3,8}\b/), "Share component must not use raw colors.");

for (const requiredTest of [
  "renders the active share state with remaining downloads",
  "never displays the token and notes the one-time issuance",
  "renders the revoked state with the reason",
  "renders the expired state",
  "offers revocation only for active links",
]) {
  assert(componentTest.includes(requiredTest), `Share component test is missing: ${requiredTest}.`);
}

// Wiring: package script, public barrel export, and audit type entries.
assert.equal(
  manifest.scripts["verify:report-share-policy"],
  "node tooling/verify-report-share-policy.mjs",
  "verify:report-share-policy must run this verifier.",
);
assert(
  manifest.scripts["check"].includes("node tooling/verify-report-share-policy.mjs"),
  "the check chain must run the share policy verifier.",
);
const databaseIndex = await read("packages/database/src/index.ts");
assert(
  databaseIndex.includes('export * from "./report-share"'),
  'packages/database/src/index.ts must export "./report-share".',
);
const auditTypes = await read("packages/database/src/audit/audit-types.ts");
for (const entry of [
  '"report.share_created"',
  '"report.share_downloaded"',
  '"report.share_revoked"',
  '"report.share_expired"',
  '"report_share"',
  '"report_share_event"',
]) {
  assert(auditTypes.includes(entry), `audit-types.ts is missing ${entry}.`);
}

console.log("Report share policy verification passed.");
