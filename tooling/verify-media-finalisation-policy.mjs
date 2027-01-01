import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");
const migrationName = "20260929240601_media_finalisation_pipeline.sql";
const [migrations, migration, route, actions, manifest] = await Promise.all([
  readdir(path.join(root, "supabase/migrations")),
  read(`supabase/migrations/${migrationName}`),
  read("apps/web/src/app/api/scan-sessions/[scanSessionId]/media/route.ts"),
  read(
    "apps/web/src/app/(clinic)/clinic/patients/[patientId]/consultations/[consultationId]/scan/[scanSessionId]/scan-capture-actions.ts",
  ),
  read("package.json").then(JSON.parse),
]);

assert(
  migrations.includes(migrationName),
  "MEDIA-002 requires an additive finalisation migration.",
);
for (const required of [
  "media_validation_receipt",
  "media_validation_event",
  "media_validation_idempotency",
  "force row level security",
  "finalise_media_asset",
  "read_media_validation_receipt",
  "MEDIA_VALIDATION_IDEMPOTENCY_MISMATCH",
  "validated",
  "quarantined",
  "rejected",
  "duplicate_checksum",
  "orphan_object_missing",
  "media.validation_finalised",
]) {
  assert(migration.includes(required), `Missing MEDIA-002 boundary: ${required}`);
}
for (const prohibited of [
  "bytea",
  "public = true",
  "storage.objects",
  "patient_number",
  "full_name",
]) {
  assert(!migration.includes(prohibited), `Finalisation must not persist or expose: ${prohibited}`);
}
// Receipt reads must stay checksum-free on the wire.
const readFnStart = migration.indexOf(
  "create function graftvision_private.read_media_validation_receipt",
);
assert(readFnStart >= 0, "read_media_validation_receipt must exist");
const readFnBody = migration.slice(readFnStart, readFnStart + 2500);
assert(
  !readFnBody.includes("checksum_sha256"),
  "Receipt read projection must not expose the checksum",
);
for (const required of [
  "finaliseMediaAsset",
  "stripPrivacyMetadata",
  "hasValidSignature",
  "readImageDimensions",
]) {
  assert(route.includes(required), `Upload route is missing: ${required}`);
  assert(actions.includes(required), `Capture action is missing: ${required}`);
}
for (const forbidden of ["function hasValidSignature", "function readImageDimensions"]) {
  assert(!route.includes(forbidden), `Upload route must not duplicate: ${forbidden}`);
  assert(!actions.includes(forbidden), `Capture action must not duplicate: ${forbidden}`);
}
assert(
  manifest.scripts["verify:media-finalisation-policy"] ===
    "node tooling/verify-media-finalisation-policy.mjs",
  "package.json must register verify:media-finalisation-policy",
);
console.log("verify:media-finalisation-policy ok");
