import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");
const migrationName = "20260929240603_media_recovery.sql";
const [migrations, migration, actions, panel, manifest] = await Promise.all([
  readdir(path.join(root, "supabase/migrations")),
  read(`supabase/migrations/${migrationName}`),
  read(
    "apps/web/src/app/(clinic)/clinic/patients/[patientId]/consultations/[consultationId]/scan/[scanSessionId]/scan-capture-actions.ts",
  ),
  read(
    "apps/web/src/app/(clinic)/clinic/patients/[patientId]/consultations/[consultationId]/scan/[scanSessionId]/scan-capture-panel.tsx",
  ),
  read("package.json").then(JSON.parse),
]);

assert(migrations.includes(migrationName), "MEDIA-004 requires an additive recovery migration.");
for (const required of [
  "media_upload_attempt",
  "force row level security",
  "record_media_upload_attempt",
  "reconcile_media_upload",
  "delete_draft_media_asset",
  "MEDIA_DRAFT_DELETE_DENIED",
  "resume_finalise",
  "retake_required",
  "storage_cleanup_required",
  "media.draft_deleted",
]) {
  assert(migration.includes(required), `Missing MEDIA-004 boundary: ${required}`);
}
for (const prohibited of ["bytea", "public = true", "patient_number", "full_name"]) {
  assert(!migration.includes(prohibited), `Recovery must not persist or expose: ${prohibited}`);
}
// No permanent clinical deletion: draft deletion must refuse receipted assets.
assert(
  /delete_draft_media_asset[\s\S]*?media_validation_receipt/.test(migration),
  "Draft deletion must check the validation receipt",
);
for (const required of [
  "withMediaUploadAttempt",
  "reconcileMediaUploadAction",
  "deleteDraftMediaAssetAction",
  "removePrivateClinicalCaptureObject",
]) {
  assert(actions.includes(required), `Capture actions are missing: ${required}`);
}
for (const required of ["attemptKeysRef", "Retry upload"]) {
  assert(panel.includes(required), `Capture panel is missing: ${required}`);
}
assert(
  manifest.scripts["verify:media-recovery-policy"] ===
    "node tooling/verify-media-recovery-policy.mjs",
  "package.json must register verify:media-recovery-policy",
);
console.log("verify:media-recovery-policy ok");
