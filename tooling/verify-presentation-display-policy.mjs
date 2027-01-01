import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const displayMigrationName = migrationNames.find((name) => name.includes("presentation_display"));
assert(displayMigrationName, "The PRESENT-003 presentation display migration must exist.");

const [migration, boundary, screen, route, pgTap, guide] = await Promise.all([
  read(`supabase/migrations/${displayMigrationName}`),
  read("packages/database/src/presentation-display/presentation-display.ts"),
  read("apps/web/src/app/(public)/present/[sessionId]/presentation-display-screen.tsx"),
  read("apps/web/src/app/api/present/[sessionId]/route.ts"),
  read("supabase/tests/database/presentation_display.test.sql"),
  read("docs/presentation-operator-guide.md"),
]);

assert(migration.toLowerCase().includes("task: present-003"));

// Controlled read-only display projection with a single denial code.
for (const fragment of [
  "create function graftvision_private.read_patient_safe_display(",
  "returns jsonb",
  "security definer",
  "PRESENTATION_DISPLAY_DENIED",
  "revoke all on function graftvision_private.read_patient_safe_display(uuid, text)",
  "from public, anon, authenticated",
]) {
  assert(migration.includes(fragment), `Display migration is missing ${fragment}.`);
}

// Fixed disclosure labels preserving the preliminary / not-actual convention.
for (const fragment of [
  "Preliminary graft plan — not the actual surgical outcome.",
  "Preliminary measurements — not the actual result.",
  "Preliminary hairline design — not the actual result.",
  "Doctor-reviewed summary — not the actual clinical record.",
  "'display_state', 'lock'",
  "'display_state', 'slides'",
]) {
  assert(migration.includes(fragment), `Display migration is missing ${fragment}.`);
}

// Boundary: token hashing, slide-kind mapping, lock copy, disclosure labels.
for (const fragment of [
  "readPatientSafeDisplay",
  "PRESENTATION_DISPLAY_STATES",
  '"lock"',
  "PRESENTATION_DISCLOSURE_LABELS",
  "PRESENTATION_DISPLAY_LOCK_TEXT",
  "presentationSlideKind",
  "createHash",
]) {
  assert(boundary.includes(fragment), `Display boundary is missing ${fragment}.`);
}

// The display screen: no-store fetch, aria-live announcements, no
// downloads/search/navigation chrome.
for (const fragment of ['cache: "no-store"', 'aria-live="polite"', "gv-display-overscan-safe"]) {
  assert(screen.includes(fragment), `Display screen is missing ${fragment}.`);
}
assert(!screen.includes("<a "), "Display screen must not render links.");
assert(!/download\s*=/.test(screen), "Display screen must not offer downloads.");
assert(!screen.includes('type="search"'), "Display screen must not offer search.");

// The display API: no-store on every response, generic denials.
for (const fragment of ["private, no-store", "force-dynamic", "denied"]) {
  assert(route.includes(fragment), `Display API route is missing ${fragment}.`);
}

// pgTAP plan count must match the assertion count.
const planMatch = pgTap.match(/select plan\((\d+)\);/);
assert(planMatch, "Display pgTAP suite must declare a plan.");
const planned = Number(planMatch[1]);
const assertions = (pgTap.match(/^\s*select (?:is|ok|throws_like|has_function)\(/gmu) || []).length;
assert.equal(
  assertions,
  planned,
  `Display pgTAP suite plans ${planned} but contains ${assertions} assertions.`,
);

// Operator guide exists and covers the display lifecycle.
for (const fragment of ["pairing", "lock", "revoke", "disconnect", "contrast", "overscan"]) {
  assert(guide.toLowerCase().includes(fragment), `Operator guide is missing ${fragment}.`);
}

console.log(
  `Presentation display policy passed: migration ${displayMigrationName}, boundary, screen, API route, pgTAP plan(${planned}), operator guide.`,
);
