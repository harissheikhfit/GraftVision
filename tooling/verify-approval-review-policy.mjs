// Verifies the APPROVAL-003 review-notification migration contract.
// Usage: node tooling/verify-approval-review-policy.mjs

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const repoRoot = new URL("..", import.meta.url).pathname;
const migrationsDir = join(repoRoot, "supabase", "migrations");
const testsDir = join(repoRoot, "supabase", "tests", "database");

const failures = [];
function check(condition, message) {
  if (!condition) failures.push(message);
}

const migrationFile = readdirSync(migrationsDir).find((name) =>
  name.endsWith("_approval_review_notifications.sql"),
);
check(migrationFile !== undefined, "APPROVAL-003 migration is missing.");
const migration = migrationFile ? readFileSync(join(migrationsDir, migrationFile), "utf8") : "";

check(
  migration.includes("create table public.review_notification"),
  "review_notification table is not defined.",
);
check(
  migration.includes("constraint review_notification_approval_unique unique (approval_request_id)"),
  "exactly-once review notification per approval is not enforced.",
);
check(
  migration.includes("force row level security") &&
    migration.includes("public.review_notification"),
  "review_notification does not force RLS.",
);
check(
  migration.includes("request_review_notification") && migration.includes("read_review_queue"),
  "review notification functions are not defined.",
);
check(
  migration.includes("set search_path = ''") && migration.includes("security definer"),
  "review notification functions are not SECURITY DEFINER with an empty search path.",
);
check(
  migration.includes("revoke all on public.review_notification from public, anon, authenticated"),
  "review_notification is not revoked from ordinary roles.",
);
check(
  migration.includes("revoke all on function graftvision_private.request_review_notification"),
  "request_review_notification is not revoked from ordinary roles.",
);
check(
  migration.includes("revoke all on function graftvision_private.read_review_queue"),
  "read_review_queue is not revoked from ordinary roles.",
);
check(
  migration.includes("assert_approval_doctor_authority"),
  "review notification functions do not require verified Doctor authority.",
);
check(
  migration.includes("REVIEW_NOTIFICATION_NOT_SUBMITTED"),
  "notification does not require a submitted approval.",
);
check(
  migration.includes("approval.review_requested"),
  "notification does not write the review requested audit action.",
);
check(
  migration.includes("graftvision:corrective-plan"),
  "migration is missing the corrective-plan annotation.",
);

const testFile = join(testsDir, "approval_review.test.sql");
let test = "";
try {
  test = readFileSync(testFile, "utf8");
} catch {
  check(false, "APPROVAL-003 pgTAP test is missing.");
}
if (test) {
  check(
    test.includes("request_review_notification"),
    "pgTAP does not cover request_review_notification.",
  );
  check(test.includes("read_review_queue"), "pgTAP does not cover read_review_queue.");
  check(
    test.includes("APPROVAL_NOT_DOCTOR_AUTHORIZED"),
    "pgTAP does not cover Doctor authority on notifications.",
  );
  check(test.includes("rollback;"), "pgTAP test does not roll back.");
}

const boundaryDir = join(repoRoot, "packages", "database", "src", "approval-review");
for (const file of ["approval-review.ts", "approval-review.test.ts", "index.ts"]) {
  try {
    readFileSync(join(boundaryDir, file), "utf8");
  } catch {
    check(false, `approval-review boundary file ${file} is missing.`);
  }
}

const componentDir = join(repoRoot, "apps", "web", "src", "components", "approval");
for (const file of ["DoctorReviewPanel.tsx", "DoctorReviewPanel.test.tsx"]) {
  try {
    readFileSync(join(componentDir, file), "utf8");
  } catch {
    check(false, `approval UI file ${file} is missing.`);
  }
}

const panel = readFileSync(join(componentDir, "DoctorReviewPanel.tsx"), "utf8");
check(
  panel.includes("System-generated information (not clinician-approved)"),
  "review panel does not keep system information distinct.",
);
check(panel.includes("Decision reason"), "review panel does not require a decision reason.");
check(panel.includes("staleConflict"), "review panel does not handle stale state.");

if (failures.length > 0) {
  console.error("Approval review policy verification failed:");
  for (const failure of failures) console.error(` - ${failure}`);
  process.exit(1);
}
console.log("Approval review policy verification passed.");
