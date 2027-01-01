import assert from "node:assert/strict";
import { readdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (relativePath) => readFile(path.join(root, relativePath), "utf8");

const migrationNames = (await readdir(path.join(root, "supabase/migrations"))).filter((name) =>
  name.endsWith(".sql"),
);
const pdfMigrationName = migrationNames.find((name) => name.includes("report_pdf"));
assert(pdfMigrationName, "The REPORT-003 PDF job migration must exist.");

const [migration, boundary, pdfIndex, tests, vitest, component, componentTest] = await Promise.all([
  read(`supabase/migrations/${pdfMigrationName}`),
  read("packages/database/src/report-pdf/report-pdf.ts"),
  read("packages/database/src/report-pdf/index.ts"),
  read("supabase/tests/database/report_pdf_jobs.test.sql"),
  read("packages/database/src/report-pdf/report-pdf.test.ts"),
  read("apps/web/src/components/report/report-pdf-job.tsx"),
  read("apps/web/src/components/report/report-pdf-job.test.tsx"),
]);
const manifest = await read("package.json").then(JSON.parse);

assert(migration.toLowerCase().includes("task: report-003"));

// Job ledger tables: approved-version-only rendering, watermark,
// deterministic snapshot, worker transitions, bounded retries.
for (const fragment of [
  "create table public.report_pdf_job (",
  "create table public.report_pdf_job_event (",
  "watermark_lines text[]",
  "render_snapshot_sha256",
  "artifact_sha256",
  "metadata_sanitized",
  "request_family in ('create', 'version', 'approve', 'supersede', 'content', 'pdf')",
  "result_job_id",
  "report_pdf_job_immutable",
  "report_pdf_job_event_immutable",
  "graftvision.report_pdf_controlled",
  "watermark_required",
  "metadata_sanitization_required",
  "failure_code ~ '^[A-Z0-9_]+$'",
  "report-pdf-v1",
  "graftvision-report-pdf-snapshot-v1",
  "REPORT_PDF_JOB_IMMUTABLE",
  "REPORT_PDF_JOB_EVENT_IMMUTABLE",
]) {
  assert(migration.includes(fragment), `PDF migration is missing ${fragment}.`);
}

// Fail-closed vocabulary, approved-only rendering, worker gating,
// snapshot verification, closed failure codes, bounded retry.
for (const fragment of [
  "REPORT_PDF_RULE_UNAVAILABLE",
  "REPORT_PDF_NOT_APPROVED",
  "REPORT_PDF_WORKER_DENIED",
  "REPORT_PDF_SNAPSHOT_MISMATCH",
  "REPORT_PDF_METADATA_NOT_SANITIZED",
  "REPORT_PDF_ARTIFACT_INVALID",
  "REPORT_PDF_FAILURE_CODE_INVALID",
  "REPORT_PDF_ATTEMPTS_EXHAUSTED",
  "REPORT_PDF_CLAIM_DENIED",
  "REPORT_PDF_IDEMPOTENCY_MISMATCH",
  "REPORT_NOT_DOCTOR_AUTHORIZED",
  "graftvision.report_pdf_worker",
  "report.pdf_requested",
  "report.pdf_succeeded",
  "report.pdf_failed",
  "report.pdf_retried",
  "Approved by verified Doctor",
  "Disclosure: INTERNAL",
  "provisional, not a clinical decision",
  "never touches the report",
]) {
  assert(migration.includes(fragment), `PDF migration is missing ${fragment}.`);
}

// Sibling catalog entries must survive the re-declaration.
for (const fragment of [
  "'report.created'",
  "'report.version_created'",
  "'report.approved'",
  "'report.superseded'",
  "'report.content_built'",
  "'report.checklist_completed'",
  "'presentation.manifest_created'",
  "'report'",
  "'report_version'",
  "'report_content_block'",
]) {
  assert(migration.includes(fragment), `PDF migration dropped sibling entry ${fragment}.`);
}

// The failure-code table check must stay a bounded safe-text guard: the
// closed vocabulary itself lives in the versioned rule.
assert(
  !migration.includes("or failure_code in ('RENDER_TIMEOUT'"),
  "The job table must not hard-code the failure-code vocabulary.",
);

assert(
  (migration.match(/report_pdf_rule\(\)/g) || []).length >= 6,
  "request/claim/complete/fail/retry must each load the pdf rule.",
);

// Every mutating controlled function fails closed without the effective
// rule: request, claim, complete, fail, and retry each raise
// REPORT_PDF_RULE_UNAVAILABLE on a missing rule (the read projection
// carries no render policy by design).
for (const functionName of [
  "request_report_pdf",
  "claim_report_pdf_job",
  "complete_report_pdf_job",
  "fail_report_pdf_job",
  "retry_report_pdf_job",
]) {
  const body = migration.split(`create function graftvision_private.${functionName}(`)[1];
  assert(body, `${functionName} must exist in the migration.`);
  const functionBody = body.split("revoke all on function")[0];
  assert(
    functionBody.includes("report_pdf_rule()") &&
      functionBody.includes("REPORT_PDF_RULE_UNAVAILABLE"),
    `${functionName} must fail closed without the pdf rule.`,
  );
}

// Forced RLS with no ordinary policies and no ordinary grants.
for (const table of ["report_pdf_job", "report_pdf_job_event"]) {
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
  assert(
    migration.includes(`revoke all on public.${table}`),
    `${table} must revoke ordinary access.`,
  );
  assert(
    !new RegExp(`create policy[\\s\\S]*?public\\.${table}`, "giu").test(migration),
    `${table} must expose no ordinary policies.`,
  );
}

// Controlled SECURITY DEFINER functions with pinned search paths.
for (const functionName of [
  "report_pdf_rule",
  "require_report_pdf_worker",
  "report_pdf_canonical_snapshot",
  "request_report_pdf",
  "claim_report_pdf_job",
  "complete_report_pdf_job",
  "fail_report_pdf_job",
  "retry_report_pdf_job",
  "read_report_pdf_job",
]) {
  assert(
    new RegExp(
      `create (?:or replace )?function graftvision_private\\.${functionName}[\\s\\S]*?security definer[\\s\\S]*?set search_path = ''`,
      "iu",
    ).test(migration),
    `${functionName} must be security definer with a pinned empty search path.`,
  );
  assert(
    migration.includes(`revoke all on function graftvision_private.${functionName}`),
    `${functionName} must revoke execute from ordinary roles.`,
  );
}

// Server boundary module: controlled-function dispatch with validation and safe errors.
assert(boundary.startsWith('import "server-only";'));
assert(pdfIndex.includes('export * from "./report-pdf"'));
for (const functionName of [
  "buildWatermarkLines",
  "canonicalRenderSnapshot",
  "sha256Hex",
  "requestReportPdf",
  "claimReportPdfJob",
  "completeReportPdfJob",
  "failReportPdfJob",
  "retryReportPdfJob",
  "readReportPdfJob",
]) {
  assert(boundary.includes(functionName), `PDF boundary is missing ${functionName}.`);
}
for (const fragment of [
  "DatabaseBoundaryError",
  "REPORT_PDF_RULE_KEY",
  "REPORT_PDF_FAILURE_CODES",
  "request_report_pdf",
  "claim_report_pdf_job",
  "complete_report_pdf_job",
  "fail_report_pdf_job",
  "retry_report_pdf_job",
  "read_report_pdf_job",
  "report-pdf-v1",
  "metadataSanitized",
  "renderSha256",
  "applicationSessionId",
]) {
  assert(boundary.includes(fragment), `PDF boundary is missing ${fragment}.`);
}
assert(!boundary.includes('from "pg"'), "PDF boundary must not use a direct database client.");
assert(
  boundary.includes("\\u001f"),
  "PDF boundary must use the ASCII unit separator escape for snapshot fields.",
);

// pgTAP coverage: tables, functions, fail-closed rule, approved-only
// rendering, watermark, snapshot determinism, worker gating, failure
// recovery, audit registration, tenant isolation.
for (const requiredTest of [
  "report pdf job table exists",
  "report pdf job event table exists",
  "controlled pdf request function exists",
  "controlled pdf claim function exists",
  "controlled pdf complete function exists",
  "controlled pdf fail function exists with the failure code",
  "controlled pdf retry function exists",
  "controlled pdf read function exists",
  "pdf rule loader function exists",
  "canonical snapshot function exists",
  "pdf jobs are tenant bound",
  "ordinary pdf job access is denied",
  "pdf request asserts Doctor authority",
  "pdf request fails closed without the pdf rule",
  "platform owner registers a pdf rule version without the provisional marking",
  "pdf request fails closed without the provisional marking",
  "platform owner restores the governed pdf rule",
  "pdf request requires an approved report",
  "pdf claim requires the worker flag",
  "pdf complete verifies the snapshot sha",
  "pdf complete requires metadata sanitization",
  "pdf fail uses the closed failure vocabulary",
  "pdf retry is bounded by max attempts",
  "pdf jobs are immutable",
  "pdf job events are immutable",
  "report.pdf_requested is a registered audit action",
  "report.pdf_succeeded is a registered audit action",
  "report.pdf_failed is a registered audit action",
  "report.pdf_retried is a registered audit action",
  "report_pdf_job is a registered audit resource type",
  "platform owner registers report-pdf-v1",
  "exactly one effective pdf rule version exists",
  "pdf request fails closed without the pdf rule",
  "pdf request rejects a draft report",
  "doctor requests a PDF for the approved report",
  "the watermark carries the report number and version",
  "the watermark carries the approving doctor identity",
  "the watermark carries the provisional AI marking",
  "the render snapshot sha matches the canonical recomputation",
  "idempotent replay returns the existing job",
  "an assistant cannot request a PDF",
  "a cross-clinic request is rejected",
  "claim without the worker flag is denied",
  "the worker claims the job",
  "complete rejects a snapshot mismatch",
  "the worker completes the render",
  "the report stays approved after completion",
  "fail rejects an unknown failure code",
  "the worker fails the second job",
  "retry re-queues the failed job",
  "retry is denied once attempts are exhausted",
  "job events record the success lifecycle",
  "the pdf request is audited",
  "direct job updates are rejected",
  "superseding the report marks the job read as superseded",
]) {
  assert(tests.includes(requiredTest), `PDF pgTAP coverage is missing: ${requiredTest}.`);
}
assert(/select plan\(84\);/.test(tests), "PDF pgTAP must declare plan(84).");

// Vitest coverage: watermark, canonical snapshot, validation, dispatch shape, safe errors.
for (const requiredTest of [
  "names the versioned render rule key",
  "exposes the closed failure-code vocabulary",
  "builds the four watermark lines for an internal report with AI content",
  "omits the provisional marking when no AI proposal content was rendered",
  "marks patient-safe reports with the patient-safe disclosure line",
  "orders blocks by display order with the header first",
  "is deterministic across input order",
  "separates fields with the ASCII unit separator",
  "produces a stable sha256",
  "requests a render through the controlled function",
  "rejects a malformed report id before the database call",
  "claims a queued job and parses the snapshot",
  "completes a running job with the worker attestations",
  "rejects a malformed artifact sha before the database call",
  "requires the metadata sanitization attestation before the database call",
  "fails a running job with a closed-vocabulary code",
  "rejects an unknown failure code before the database call",
  "re-queues a failed job",
  "reads a job for a doctor-authorized caller",
  "returns null when the job is missing",
  "wraps database failures in a boundary error",
]) {
  assert(vitest.includes(requiredTest), `PDF Vitest coverage is missing: ${requiredTest}.`);
}

// Component: presentational, design tokens only, a11y-first tests.
assert(
  component.includes('from "@graftvision/ui"'),
  "ReportPdfJobStatus must use the shared design tokens.",
);
for (const fragment of ["Section", "Stack", "StatusBadge"]) {
  assert(component.includes(fragment), `ReportPdfJobStatus is missing ${fragment}.`);
}
assert(
  !component.includes("dangerouslySetInnerHTML"),
  "ReportPdfJobStatus must never inject raw HTML.",
);
assert(!/#[0-9a-f]{3,8}\b/i.test(component), "ReportPdfJobStatus must not use raw hex colors.");
assert(!/style=\{\{/.test(component), "ReportPdfJobStatus must not use inline styles.");
for (const requiredTest of [
  "renders the queued state with the report identity",
  "renders every watermark line",
  "shows the failure code and retry availability when a render fails",
  "announces the ready artifact and the superseded warning",
  "shows the attempt count against the maximum",
]) {
  assert(
    componentTest.includes(requiredTest),
    `ReportPdfJobStatus test is missing: ${requiredTest}.`,
  );
}

// Wiring: package script, public barrel export, and audit type entries.
assert.equal(
  manifest.scripts["verify:report-pdf-policy"],
  "node tooling/verify-report-pdf-policy.mjs",
  "verify:report-pdf-policy must run this verifier.",
);
assert(
  manifest.scripts["check"].includes("node tooling/verify-report-pdf-policy.mjs"),
  "the check chain must run the PDF policy verifier.",
);
const databaseIndex = await read("packages/database/src/index.ts");
assert(
  databaseIndex.includes('export * from "./report-pdf"'),
  'packages/database/src/index.ts must export "./report-pdf".',
);
const auditTypes = await read("packages/database/src/audit/audit-types.ts");
for (const entry of [
  '"report.pdf_requested"',
  '"report.pdf_succeeded"',
  '"report.pdf_failed"',
  '"report.pdf_retried"',
  '"report_pdf_job"',
  '"report_pdf_job_event"',
]) {
  assert(auditTypes.includes(entry), `audit-types.ts is missing ${entry}.`);
}

console.log("Report PDF policy verification passed.");
