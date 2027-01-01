import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const sessionMigrationName = migrationNames.find((name) => name.includes("presentation_sessions"));
assert(sessionMigrationName, "The PRESENT-002 presentation sessions migration must exist.");

const [migration, boundary, sessionIndex, tests, vitest, manifest] = await Promise.all([
  read(`supabase/migrations/${sessionMigrationName}`),
  read("packages/database/src/presentation-session/presentation-session.ts"),
  read("packages/database/src/presentation-session/index.ts"),
  read("supabase/tests/database/presentation_sessions.test.sql"),
  read("packages/database/src/presentation-session/presentation-session.test.ts"),
  read("package.json").then(JSON.parse),
]);

assert(migration.toLowerCase().includes("task: present-002"));

// Session tables: one active session per manifest, hash-only pairing
// tokens, monotonic session-scoped event outbox, operation idempotency.
for (const fragment of [
  "create table public.presentation_session (",
  "create table public.presentation_session_event (",
  "create table public.presentation_session_idempotency (",
  "presentation_session_one_active_per_manifest_idx",
  "pairing_token_hash",
  "sequence_number",
  "acknowledged_sequence",
  "unique (presentation_session_id, sequence_number)",
  "request_family in ('create', 'pair', 'control', 'acknowledge', 'revoke')",
  "presentation.session_created",
  "presentation.session_paired",
  "presentation.session_revoked",
  "presentation.session_expired",
  "presentation.session_limits",
  "presentation_session_limits",
]) {
  assert(migration.includes(fragment), `Session migration is missing ${fragment}.`);
}

// The raw pairing token must never be stored: only the hash column exists.
const sessionTableDefinition = migration.match(
  /create table public\.presentation_session \([\s\S]*?\n\);/u,
);
assert(sessionTableDefinition, "presentation_session table definition must be found.");
assert(
  !/(?<!_)pairing_token(?!_hash)/u.test(sessionTableDefinition[0]),
  "presentation_session must not store a raw pairing token column.",
);

// Sibling PRESENT-001 and GRAFT-001 catalog entries must survive.
for (const fragment of [
  "'presentation.manifest_created'",
  "'presentation.manifest_version_created'",
  "'graft.plan_version_created'",
  "'graft.plan_invalidated'",
  "'presentation_manifest'",
  "'presentation_manifest_version'",
]) {
  assert(migration.includes(fragment), `Session migration dropped sibling entry ${fragment}.`);
}

// Clinical-rule validator superset admits the session resource type.
assert(
  migration.includes("'presentation_session'") &&
    migration.includes("validate_clinical_rule_payload"),
  "Session migration must superset the clinical rule payload validator.",
);

// Realtime boundary: no live transport; only the outbox the future
// transport consumes.
assert(
  migration.includes("SCAN-004"),
  "Session migration must document the realtime transport boundary.",
);

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of [
  "presentation_session",
  "presentation_session_event",
  "presentation_session_idempotency",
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
    "revoke all on public.presentation_session, public.presentation_session_event, public.presentation_session_idempotency",
  ),
  "presentation session tables must revoke ordinary access.",
);
assert(
  !/create policy[\s\S]*?presentation_session/giu.test(migration),
  "Presentation session tables must expose no ordinary policies.",
);

// Controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of [
  "create_presentation_session",
  "pair_presentation_session",
  "control_presentation_session",
  "acknowledge_presentation_session",
  "expire_presentation_sessions",
  "revoke_presentation_session",
  "presentation_session_limits",
  "append_presentation_session_event",
]) {
  assert(
    new RegExp(
      `create function graftvision_private\\.${functionName}[\\s\\S]*?security definer[\\s\\S]*?set search_path = ''`,
      "iu",
    ).test(migration),
    `${functionName} must be security definer with a pinned empty search path.`,
  );
  assert(
    migration.includes(`revoke all on function graftvision_private.${functionName}`),
    `${functionName} must revoke execute from ordinary roles.`,
  );
}

// Doctor-only formal control, mandatory revoke reason, rule-driven expiry,
// fail-closed without a registered rule, replay/token/sequence guards.
for (const fragment of [
  "PRESENTATION_NOT_DOCTOR_AUTHORIZED",
  "PRESENTATION_SESSION_RULE_MISSING",
  "PRESENTATION_SESSION_MANIFEST_UNKNOWN",
  "PRESENTATION_SESSION_UNKNOWN",
  "PRESENTATION_SESSION_ALREADY_ACTIVE",
  "PRESENTATION_SESSION_NOT_ACTIVE",
  "PRESENTATION_SESSION_EXPIRED",
  "PRESENTATION_PAIRING_DENIED",
  "PRESENTATION_CONTROL_INVALID",
  "PRESENTATION_SEQUENCE_INVALID",
  "PRESENTATION_REVOKE_REASON_REQUIRED",
  "PRESENTATION_IDEMPOTENCY_MISMATCH",
  // Doctor authority is enforced by reusing PRESENT-001's assertion (which
  // carries the verified-DOCTOR check) rather than duplicating it.
  "assert_presentation_doctor_authority",
  "graftvision.consultation_controlled",
  "approved_content_only",
]) {
  assert(migration.includes(fragment), `Session migration is missing ${fragment}.`);
}

// Doctor-authored only: no generated-content concepts may enter the session
// domain (the shared audit catalog copy is out of scope for this check).
const sessionDefinition = [
  ...migration.matchAll(
    /create (?:table public\.presentation_session\w*|function graftvision_private\.(?:create|pair|control|acknowledge|expire|revoke)_presentation_session\w*)[\s\S]*?(?=;\n(?:create|alter|revoke|select|$))/giu,
  ),
]
  .map((match) => match[0])
  .join("\n");
assert(
  sessionDefinition.length > 0,
  "Presentation session table/function definitions must be found.",
);
for (const identifier of ["_ai_", "_model_", "suggestion_", "inference_"]) {
  assert(
    !sessionDefinition.includes(identifier),
    `PRESENT-002 must not introduce generated-content concepts (found ${identifier}).`,
  );
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(sessionIndex.includes('export * from "./presentation-session"'));
for (const functionName of [
  "createPresentationSession",
  "pairPresentationSession",
  "controlPresentationSession",
  "acknowledgePresentationSession",
  "expirePresentationSessions",
  "revokePresentationSession",
  "readPresentationSession",
]) {
  assert(boundary.includes(functionName), `Session boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "PRESENTATION_SESSION_STATUSES",
  "PRESENTATION_SESSION_EVENT_TYPES",
  "PRESENTATION_SESSION_LIMITS_RULE_KEY",
  "create_presentation_session",
  "pair_presentation_session",
  "control_presentation_session",
  "acknowledge_presentation_session",
  "expire_presentation_sessions",
  "revoke_presentation_session",
  "pairingToken",
  "idempotencyKey",
]) {
  assert(boundary.includes(fragment), `Session boundary is missing ${fragment}.`);
}
assert(!boundary.includes('from "pg"'), "Session boundary must not use a direct database client.");
// The raw pairing token is hashed at the boundary before dispatch.
assert(
  boundary.includes('createHash("sha256")'),
  "Session boundary must hash the pairing token with SHA-256 before dispatch.",
);

// pgTAP coverage: authority, rule-driven expiry, pairing tokens, control,
// acknowledgement, revocation, tenant scoping, audit registration.
for (const requiredTest of [
  "presentation session table exists",
  "presentation session event table exists",
  "controlled presentation session create function exists",
  "controlled presentation session pair function exists",
  "controlled presentation session control function exists",
  "controlled presentation session acknowledge function exists",
  "controlled presentation session expiry sweep function exists",
  "controlled presentation session revoke function exists",
  "ordinary presentation session access is denied",
  "create asserts Doctor authority",
  "create writes the session audit action",
  "pair writes the session paired audit action",
  "revoke writes the session revoked audit action",
  "expiry sweep writes the session expired audit action",
  "presentation.session_created is a registered audit action",
  "presentation.session_paired is a registered audit action",
  "presentation.session_revoked is a registered audit action",
  "presentation.session_expired is a registered audit action",
  "presentation_session is a registered audit resource type",
  "presentation_session_event is a registered audit resource type",
  "sibling PRESENT-001 audit action is preserved in the catalog",
  "sibling GRAFT-001 audit action is preserved in the catalog",
  "clinical rule validator admits the presentation_session resource type",
  "create fails closed without an effective session limits rule",
  "revoke requires a mandatory reason",
  "create enforces one active session per manifest",
  "control validates the read-only control payload",
  "acknowledge validates monotonic sequence progress",
  "pair rejects token replay and window violations",
  "create rejects an unknown manifest",
  "pair rejects an unknown session",
  "doctor can create a session for an approved manifest",
  "session creation is audited",
  "creation appends the first outbox event with sequence 1",
  "session TTL comes from the registered clinical rule, never hard-coded",
  "only the pairing token hash is stored, never the raw token",
  "replaying the create idempotency key returns the existing session",
  "a second active session for the same manifest is rejected",
  "creation fails closed without an effective session limits rule",
  "assistant cannot create a presentation session",
  "provider identity mismatch is rejected",
  "unknown manifest is rejected",
  "pairing with a replayed wrong token hash is denied",
  "display pairs with the correct token hash",
  "pairing is audited",
  "replaying the pair idempotency key returns the existing pairing",
  "control appends the next monotonic sequence number",
  "control payload is preserved in the outbox event",
  "control payload with unknown keys is rejected",
  "control pointer outside the approved manifest is rejected",
  "replaying the control idempotency key returns the existing event",
  "control replay preserves the original sequence number",
  "display acknowledges consumption through sequence 3",
  "stale acknowledgement is rejected",
  "acknowledgement beyond the last sequence is rejected",
  "session event sequence numbers stay dense and monotonic",
  "a second manifest gets its own session",
  "one session token cannot pair another session",
  "control on an unpaired session is rejected",
  "control on a TTL-expired session is rejected",
  "revocation without a reason is rejected",
  "doctor can revoke the session with a mandatory reason",
  "revocation records the mandatory reason in the audit trail",
  "control on a revoked session is rejected",
  "pairing a revoked session is rejected",
  "expiry sweep transitions the due session",
  "swept session reaches the expired terminal status",
  "session expiry is audited",
  "pairing an expired session is rejected",
]) {
  assert(tests.includes(requiredTest), `Session pgTAP coverage is missing: ${requiredTest}.`);
}

// Vitest coverage: validation, hash-only dispatch, control shape, reads, safe errors.
for (const requiredTest of [
  "creates a session and hashes the pairing token before dispatch",
  "rejects an empty display label before the database call",
  "rejects an empty pairing token before the database call",
  "pairs a display and hashes the presented token before dispatch",
  "dispatches control as snake_case jsonb limited to read-only pointers",
  "rejects unknown control fields before the database call",
  "rejects an empty control payload before the database call",
  "rejects a negative slide index before the database call",
  "acknowledges consumption progress through the controlled function",
  "rejects a non-positive expected sequence before the database call",
  "expires due sessions through the controlled sweep",
  "revokes a session with a mandatory reason",
  "rejects a missing revocation reason before the database call",
  "reads the session with its event outbox intact",
  "returns null for an unknown session",
  "rejects a malformed session id before the database call",
  "wraps database failures in a boundary error",
  "exposes the exact session status and event vocabularies",
  "resolves session limits through the versioned clinical rule key",
]) {
  assert(vitest.includes(requiredTest), `Session Vitest coverage is missing: ${requiredTest}.`);
}

// Parent-integrated wiring: package script (the parent wires package.json).
assert.equal(
  manifest.scripts["verify:presentation-session-policy"],
  "node tooling/verify-presentation-session-policy.mjs",
);

console.log("Presentation session policy verification passed.");
