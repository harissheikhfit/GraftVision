import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  buildWatermarkLines,
  canonicalRenderSnapshot,
  claimReportPdfJob,
  completeReportPdfJob,
  failReportPdfJob,
  readReportPdfJob,
  REPORT_PDF_FAILURE_CODES,
  REPORT_PDF_MAX_ATTEMPTS,
  REPORT_PDF_RULE_KEY,
  REPORT_PDF_STATUSES,
  requestReportPdf,
  retryReportPdfJob,
  sha256Hex,
} from "./report-pdf";

const SESSION = "11111111-1111-4111-8111-111111111111";
const PROVIDER = "22222222-2222-4222-8222-222222222222";
const REPORT = "33333333-3333-4333-8333-333333333333";
const JOB = "44444444-4444-4444-8444-444444444444";
const IDEM = "55555555-5555-4555-8555-555555555555";
const APPROVER = "66666666-6666-4666-8666-666666666666";
const SHA = "a".repeat(64);

function txWith(rows: unknown[]): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly tx: TenantTransaction;
} {
  const query = vi.fn().mockResolvedValue({ rows });
  return { query, tx: { query } };
}

describe("report pdf rule and vocabularies", () => {
  it("names the versioned render rule key", () => {
    expect(REPORT_PDF_RULE_KEY).toBe("report-pdf-v1");
  });

  it("exposes the exact job status vocabulary", () => {
    expect([...REPORT_PDF_STATUSES]).toEqual(["queued", "running", "succeeded", "failed"]);
  });

  it("exposes the closed failure-code vocabulary", () => {
    expect([...REPORT_PDF_FAILURE_CODES]).toEqual([
      "RENDER_TIMEOUT",
      "WORKER_ERROR",
      "SNAPSHOT_MISMATCH",
      "STORAGE_ERROR",
    ]);
  });

  it("bounds worker attempts", () => {
    expect(REPORT_PDF_MAX_ATTEMPTS).toBe(3);
  });
});

describe("buildWatermarkLines", () => {
  const base = {
    reportNumber: "GV-RPT-000001",
    versionNumber: 2,
    approverPlatformUserId: APPROVER,
    approvedAt: "2026-09-29T10:00:00.000Z",
    disclosureClass: "internal" as const,
    hasAiProposalContent: true,
    preliminaryMarking:
      "Contains AI-assisted proposal content — provisional, not a clinical decision.",
  };

  it("builds the four watermark lines for an internal report with AI content", () => {
    expect(buildWatermarkLines(base)).toEqual([
      "GraftVision report GV-RPT-000001 · version 2",
      `Approved by verified Doctor ${APPROVER} · 2026-09-29T10:00:00Z`,
      "Disclosure: INTERNAL — clinic use only",
      "Contains AI-assisted proposal content — provisional, not a clinical decision.",
    ]);
  });

  it("omits the provisional marking when no AI proposal content was rendered", () => {
    const lines = buildWatermarkLines({ ...base, hasAiProposalContent: false });
    expect(lines).toHaveLength(3);
    expect(lines.some((line) => line.includes("provisional"))).toBe(false);
  });

  it("marks patient-safe reports with the patient-safe disclosure line", () => {
    const lines = buildWatermarkLines({
      ...base,
      disclosureClass: "patient_safe",
      hasAiProposalContent: false,
    });
    expect(lines[2]).toBe("Disclosure: PATIENT-SAFE");
  });

  it("rejects a malformed report number before any database call", () => {
    expect(() => buildWatermarkLines({ ...base, reportNumber: "RPT-1" })).toThrow(
      DatabaseBoundaryError,
    );
  });

  it("rejects an invalid approval instant before any database call", () => {
    expect(() => buildWatermarkLines({ ...base, approvedAt: "not-a-date" })).toThrow(
      DatabaseBoundaryError,
    );
  });
});

describe("canonicalRenderSnapshot", () => {
  const blocks = [
    {
      blockId: "aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa",
      displayOrder: 1,
      sectionKind: "findings",
      provenance: "doctor_authored",
      title: "Findings",
      body: "Clinical findings.",
    },
    {
      blockId: "bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb",
      displayOrder: 0,
      sectionKind: "summary",
      provenance: "doctor_authored",
      title: "Summary",
      body: "Consultation summary.",
    },
  ];

  it("orders blocks by display order with the header first", () => {
    const text = canonicalRenderSnapshot(blocks);
    const lines = text.split("\n");
    expect(lines[0]).toBe("graftvision-report-pdf-snapshot-v1");
    expect(lines[1]).toContain("bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb");
    expect(lines[2]).toContain("aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa");
  });

  it("is deterministic across input order", () => {
    expect(canonicalRenderSnapshot(blocks)).toBe(canonicalRenderSnapshot([...blocks].reverse()));
  });

  it("separates fields with the ASCII unit separator", () => {
    const text = canonicalRenderSnapshot(blocks);
    expect(text).toContain("block\u001fbbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb\u001f0\u001fsummary");
  });

  it("produces a stable sha256", () => {
    const first = sha256Hex(canonicalRenderSnapshot(blocks));
    const second = sha256Hex(canonicalRenderSnapshot(blocks));
    expect(first).toBe(second);
    expect(first).toMatch(/^[0-9a-f]{64}$/);
  });

  it("rejects blocks with control characters before any database call", () => {
    expect(() => canonicalRenderSnapshot([{ ...blocks[0]!, body: "bad\u001fbody" }])).toThrow(
      DatabaseBoundaryError,
    );
  });
});

describe("requestReportPdf", () => {
  it("requests a render through the controlled function", async () => {
    const { query, tx } = txWith([
      {
        job_id: JOB,
        is_new: true,
        status: "queued",
        watermark_lines: ["a", "b", "c"],
        render_snapshot_sha256: SHA,
      },
    ]);
    const result = await requestReportPdf(tx, {
      applicationSessionId: SESSION,
      providerIdentityId: PROVIDER,
      reportId: REPORT,
      idempotencyKey: IDEM,
    });
    expect(result).toEqual({
      jobId: JOB,
      isNew: true,
      status: "queued",
      watermarkLines: ["a", "b", "c"],
      renderSnapshotSha256: SHA,
    });
    expect(query).toHaveBeenCalledWith(
      "select * from graftvision_private.request_report_pdf($1::uuid, $2::uuid, $3::uuid, $4::uuid)",
      [SESSION, PROVIDER, REPORT, IDEM],
    );
  });

  it("rejects a malformed report id before the database call", async () => {
    const { query, tx } = txWith([]);
    await expect(
      requestReportPdf(tx, {
        applicationSessionId: SESSION,
        providerIdentityId: PROVIDER,
        reportId: "nope",
        idempotencyKey: IDEM,
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database failures in a boundary error", async () => {
    const tx = {
      query: vi.fn().mockRejectedValue(new Error("REPORT_PDF_NOT_APPROVED")),
    } as unknown as TenantTransaction;
    await expect(
      requestReportPdf(tx, {
        applicationSessionId: SESSION,
        providerIdentityId: PROVIDER,
        reportId: REPORT,
        idempotencyKey: IDEM,
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
  });
});

describe("claimReportPdfJob", () => {
  it("claims a queued job and parses the snapshot", async () => {
    const { tx } = txWith([
      {
        job_id: JOB,
        attempt_count: 1,
        watermark_lines: ["a", "b", "c"],
        render_snapshot: [
          {
            block_id: "aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa",
            display_order: 0,
            section_kind: "summary",
            provenance: "doctor_authored",
            title: "Summary",
            body: "Body.",
          },
        ],
        render_snapshot_sha256: SHA,
      },
    ]);
    const result = await claimReportPdfJob(tx, JOB);
    expect(result.jobId).toBe(JOB);
    expect(result.attemptCount).toBe(1);
    expect(result.renderSnapshot).toHaveLength(1);
    expect(result.renderSnapshot[0]?.blockId).toBe("aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa");
  });

  it("rejects a malformed job id before the database call", async () => {
    const { query, tx } = txWith([]);
    await expect(claimReportPdfJob(tx, "nope")).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});

describe("completeReportPdfJob", () => {
  const input = {
    jobId: JOB,
    renderSha256: SHA,
    artifactSha256: "b".repeat(64),
    artifactStorageKey: "pdf/alpha-v1.pdf",
    metadataSanitized: true,
  };

  it("completes a running job with the worker attestations", async () => {
    const { tx } = txWith([{ job_id: JOB, status: "succeeded" }]);
    const result = await completeReportPdfJob(tx, input);
    expect(result).toEqual({ jobId: JOB, status: "succeeded" });
  });

  it("rejects a malformed artifact sha before the database call", async () => {
    const { query, tx } = txWith([]);
    await expect(completeReportPdfJob(tx, { ...input, artifactSha256: "short" })).rejects.toThrow(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("requires the metadata sanitization attestation before the database call", async () => {
    const { query, tx } = txWith([]);
    await expect(completeReportPdfJob(tx, { ...input, metadataSanitized: false })).rejects.toThrow(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an unsafe storage key before the database call", async () => {
    const { query, tx } = txWith([]);
    await expect(
      completeReportPdfJob(tx, { ...input, artifactStorageKey: "pdf/<evil>.pdf" }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});

describe("failReportPdfJob", () => {
  it("fails a running job with a closed-vocabulary code", async () => {
    const { tx } = txWith([{ job_id: JOB, status: "failed", retry_eligible: true }]);
    const result = await failReportPdfJob(tx, JOB, "WORKER_ERROR");
    expect(result).toEqual({ jobId: JOB, status: "failed", retryEligible: true });
  });

  it("rejects an unknown failure code before the database call", async () => {
    const { query, tx } = txWith([]);
    await expect(failReportPdfJob(tx, JOB, "BOGUS_CODE" as "WORKER_ERROR")).rejects.toThrow(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });
});

describe("retryReportPdfJob", () => {
  it("re-queues a failed job", async () => {
    const { tx } = txWith([{ job_id: JOB, status: "queued" }]);
    const result = await retryReportPdfJob(tx, JOB);
    expect(result).toEqual({ jobId: JOB, status: "queued" });
  });

  it("rejects a malformed job id before the database call", async () => {
    const { query, tx } = txWith([]);
    await expect(retryReportPdfJob(tx, "nope")).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});

describe("readReportPdfJob", () => {
  it("reads a job for a doctor-authorized caller", async () => {
    const { tx } = txWith([
      {
        job_id: JOB,
        report_id: REPORT,
        report_version_id: "77777777-7777-4777-8777-777777777777",
        report_number: "GV-RPT-000001",
        version_number: 1,
        disclosure_class: "internal",
        status: "succeeded",
        attempt_count: 1,
        max_attempts: 3,
        watermark_lines: ["a", "b", "c"],
        artifact_sha256: SHA,
        artifact_storage_key: "pdf/alpha-v1.pdf",
        metadata_sanitized: true,
        failure_code: null,
        retry_eligible: false,
        report_superseded: false,
        requested_at: "2026-09-29T10:00:00Z",
        completed_at: "2026-09-29T10:01:00Z",
      },
    ]);
    const result = await readReportPdfJob(tx, {
      applicationSessionId: SESSION,
      providerIdentityId: PROVIDER,
      jobId: JOB,
    });
    expect(result?.status).toBe("succeeded");
    expect(result?.reportSuperseded).toBe(false);
    expect(result?.retryEligible).toBe(false);
  });

  it("returns null when the job is missing", async () => {
    const { tx } = txWith([]);
    const result = await readReportPdfJob(tx, {
      applicationSessionId: SESSION,
      providerIdentityId: PROVIDER,
      jobId: JOB,
    });
    expect(result).toBeNull();
  });

  it("wraps database failures in a boundary error", async () => {
    const tx = {
      query: vi.fn().mockRejectedValue(new Error("REPORT_NOT_DOCTOR_AUTHORIZED")),
    } as unknown as TenantTransaction;
    await expect(
      readReportPdfJob(tx, {
        applicationSessionId: SESSION,
        providerIdentityId: PROVIDER,
        jobId: JOB,
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
  });
});
