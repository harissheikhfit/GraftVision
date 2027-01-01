import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");
const migrationName = "20260929240602_media_derivatives.sql";
const [migrations, migration, actions, storage, manifest] = await Promise.all([
  readdir(path.join(root, "supabase/migrations")),
  read(`supabase/migrations/${migrationName}`),
  read(
    "apps/web/src/app/(clinic)/clinic/patients/[patientId]/consultations/[consultationId]/scan/[scanSessionId]/scan-capture-actions.ts",
  ),
  read("packages/auth/src/server/private-storage.ts"),
  read("package.json").then(JSON.parse),
]);

assert(migrations.includes(migrationName), "MEDIA-003 requires an additive derivatives migration.");
for (const required of [
  "media_derivative",
  "media_derivative_event",
  "force row level security",
  "register_media_derivative",
  "read_media_derivatives",
  "read_media_capture_completion",
  "MEDIA_DERIVATIVE_UNVALIDATED_SOURCE",
  "validation_status = 'validated'",
  "thumbnail-(small|medium|large)",
  "media.derivative_registered",
]) {
  assert(migration.includes(required), `Missing MEDIA-003 boundary: ${required}`);
}
for (const prohibited of ["bytea", "public = true", "patient_number", "full_name"]) {
  assert(!migration.includes(prohibited), `Derivatives must not persist or expose: ${prohibited}`);
}
// Originals stay immutable: the derivative migration must not update the asset table.
assert(
  !/update public\.scan_capture_asset/.test(migration),
  "Derivatives must never modify the original asset",
);
for (const required of [
  "getScanCaptureCompletionAction",
  "getMediaThumbnailUrlAction",
  "readMediaCaptureCompletion",
  "readMediaDerivatives",
]) {
  assert(actions.includes(required), `Capture actions are missing: ${required}`);
}
assert(
  storage.includes("clinical-image-derivative"),
  "Private storage keys must admit trusted derivative keys",
);
assert(
  manifest.scripts["verify:media-derivatives-policy"] ===
    "node tooling/verify-media-derivatives-policy.mjs",
  "package.json must register verify:media-derivatives-policy",
);
console.log("verify:media-derivatives-policy ok");
