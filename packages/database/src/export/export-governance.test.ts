import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  cancelDataExportJob,
  cancelDataExportRequest,
  claimDataExportJob,
  decideDataExportRequest,
  EXPORT_POLICY_RULE_KEY,
  failDataExportJob,
  issueExportDeliveryGrant,
  progressDataExportJob,
  prepareDataExportPackage,
  purgeExportPackage,
  recordExportDownload,
  requestDataExport,
  requestExportPackagePurge,
  retryDataExportJob,
  revokeExportDeliveryGrant,
  sweepExpiredExportDeliveryGrants,
  type RequestDataExportInput,
} from "./export-governance";

import type { QueryResult } from "pg";

const authority = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const requestInput: RequestDataExportInput = {
  ...authority,
  scopeManifest: {
    scopeItems: [
      { domain: "patient", patientId: "33333333-3333-4333-8333-333333333333" },
      { domain: "report" },
    ],
    includeAuditTrail: false,
  },
  reason: "Patient requested their records.",
  idempotencyKey: "44444444-4444-4444-8444-444444444444",
};

function txOf(query: ReturnType<typeof vi.fn>): TenantTransaction {
  const tx: TenantTransaction = {
    query: query as unknown as TenantTransaction["query"],
  };
  return tx;
}

function rowsTx(rows: unknown[]): { query: ReturnType<typeof vi.fn>; tx: TenantTransaction } {
  const query = vi.fn(() => Promise.resolve({ rows }) as Promise<QueryResult>);
  return { query, tx: txOf(query) };
}

describe("export governance boundary constants", () => {
  it("pins the versioned export policy rule key", () => {
    expect(EXPORT_POLICY_RULE_KEY).toBe("export-policy-v1");
  });
});

describe("requestDataExport", () => {
  it("passes the request contract to PostgreSQL", async () => {
    const { query, tx } = rowsTx([
      {
        request_id: "55555555-5555-4555-8555-555555555555",
        is_new: true,
        status: "requested",
      },
    ]);
    await expect(requestDataExport(tx, requestInput)).resolves.toEqual({
      requestId: "55555555-5555-4555-8555-555555555555",
      isNew: true,
      status: "requested",
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("request_data_export"), [
      authority.applicationSessionId,
      authority.providerIdentityId,
      expect.stringContaining("scope_items"),
      requestInput.reason,
      requestInput.idempotencyKey,
    ]);
  });

  it("serialises the scope manifest to the database shape", async () => {
    const { query, tx } = rowsTx([
      { request_id: "55555555-5555-4555-8555-555555555555", is_new: true, status: "requested" },
    ]);
    await requestDataExport(tx, requestInput);
    const params = query.mock.calls[0]?.[1] as unknown;
    const manifestJson: unknown = Array.isArray(params) ? (params as unknown[])[2] : undefined;
    if (typeof manifestJson !== "string") throw new Error("expected manifest JSON");
    const manifest = JSON.parse(manifestJson) as {
      scope_items: { domain: string; patient_id?: string }[];
    };
    expect(manifest.scope_items).toEqual([
      { domain: "patient", patient_id: "33333333-3333-4333-8333-333333333333" },
      { domain: "report" },
    ]);
  });

  it("rejects an empty scope before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      requestDataExport(tx, { ...requestInput, scopeManifest: { scopeItems: [] } }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a malformed patient id in the scope before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      requestDataExport(tx, {
        ...requestInput,
        scopeManifest: { scopeItems: [{ domain: "patient", patientId: "nope" }] },
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a blank reason before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(requestDataExport(tx, { ...requestInput, reason: "   " })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects malformed request rows", async () => {
    const { tx } = rowsTx([{ request_id: "bad", is_new: true, status: "requested" }]);
    await expect(requestDataExport(tx, requestInput)).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("EXPORT_SCOPE_FOREIGN")));
    await expect(requestDataExport(txOf(query), requestInput)).rejects.toThrow(
      "Failed to request the export.",
    );
  });
});

describe("decideDataExportRequest", () => {
  const decideInput = {
    ...authority,
    requestId: "55555555-5555-4555-8555-555555555555",
    decision: "approve" as const,
    decisionReason: "Policy v1 registered; scope reviewed.",
  };

  it("passes the approval contract to PostgreSQL", async () => {
    const { query, tx } = rowsTx([
      { request_id: decideInput.requestId, is_new: false, status: "approved" },
    ]);
    await expect(decideDataExportRequest(tx, decideInput)).resolves.toEqual({
      requestId: decideInput.requestId,
      isNew: false,
      status: "approved",
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("decide_data_export_request"), [
      authority.applicationSessionId,
      authority.providerIdentityId,
      decideInput.requestId,
      "approve",
      decideInput.decisionReason,
    ]);
  });

  it("rejects an unknown decision before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      decideDataExportRequest(tx, { ...decideInput, decision: "maybe" as never }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("EXPORT_POLICY_UNDECIDED")));
    await expect(decideDataExportRequest(txOf(query), decideInput)).rejects.toThrow(
      "Failed to decide the export request.",
    );
  });
});

describe("cancelDataExportRequest", () => {
  it("passes the cancel contract to PostgreSQL", async () => {
    const { query, tx } = rowsTx([
      { request_id: "55555555-5555-4555-8555-555555555555", is_new: false, status: "cancelled" },
    ]);
    await expect(
      cancelDataExportRequest(tx, {
        ...authority,
        requestId: "55555555-5555-4555-8555-555555555555",
        reason: "Requested in error.",
      }),
    ).resolves.toEqual({
      requestId: "55555555-5555-4555-8555-555555555555",
      isNew: false,
      status: "cancelled",
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("cancel_data_export_request"),
      expect.any(Array),
    );
  });
});

describe("export job lifecycle", () => {
  const worker = { workerIdentity: "export-worker-1" };
  const jobId = "66666666-6666-4666-8666-666666666666";

  it("claim returns null when no job is due", async () => {
    const { tx } = rowsTx([]);
    await expect(claimDataExportJob(tx, worker)).resolves.toBeNull();
  });

  it("claim maps a due job", async () => {
    const { query, tx } = rowsTx([
      {
        job_id: jobId,
        clinic_id: "77777777-7777-4777-8777-777777777777",
        request_id: "55555555-5555-4555-8555-555555555555",
        attempt_count: 0,
      },
    ]);
    await expect(claimDataExportJob(tx, worker)).resolves.toEqual({
      jobId,
      clinicId: "77777777-7777-4777-8777-777777777777",
      requestId: "55555555-5555-4555-8555-555555555555",
      attemptCount: 0,
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("claim_data_export_job"), [
      "export-worker-1",
    ]);
  });

  it("progress passes worker, job and detail", async () => {
    const { query, tx } = rowsTx([]);
    await progressDataExportJob(tx, { ...worker, jobId, detail: { step: "collect" } });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("progress_data_export_job"), [
      "export-worker-1",
      jobId,
      JSON.stringify({ step: "collect" }),
    ]);
  });

  it("prepare passes the package storage key", async () => {
    const { query, tx } = rowsTx([]);
    await prepareDataExportPackage(tx, {
      ...worker,
      jobId,
      packageStorageKey: "private/exports/clinic/job/package.zip",
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("prepare_data_export_package"), [
      "export-worker-1",
      jobId,
      "private/exports/clinic/job/package.zip",
    ]);
  });

  it("prepare rejects an empty storage key before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      prepareDataExportPackage(tx, { ...worker, jobId, packageStorageKey: "" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("fail, retry and cancel follow their contracts", async () => {
    const failTx = rowsTx([]);
    await failDataExportJob(failTx.tx, {
      ...worker,
      jobId,
      failureCode: "PACKAGE_BUILD_FAILED",
      failureDetail: "zip error",
    });
    expect(failTx.query).toHaveBeenCalledWith(expect.stringContaining("fail_data_export_job"), [
      "export-worker-1",
      jobId,
      "PACKAGE_BUILD_FAILED",
      "zip error",
    ]);

    const retryTx = rowsTx([]);
    await retryDataExportJob(retryTx.tx, { ...worker, jobId });
    expect(retryTx.query).toHaveBeenCalledWith(expect.stringContaining("retry_data_export_job"), [
      "export-worker-1",
      jobId,
    ]);

    const cancelTx = rowsTx([]);
    await cancelDataExportJob(cancelTx.tx, {
      ...authority,
      jobId,
      reason: "Superseded by a new request.",
    });
    expect(cancelTx.query).toHaveBeenCalledWith(expect.stringContaining("cancel_data_export_job"), [
      authority.applicationSessionId,
      authority.providerIdentityId,
      jobId,
      "Superseded by a new request.",
    ]);
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("EXPORT_PACKAGE_POLICY_UNDECIDED")));
    await expect(
      prepareDataExportPackage(txOf(query), {
        ...worker,
        jobId,
        packageStorageKey: "private/x.zip",
      }),
    ).rejects.toThrow("Failed to prepare the export package.");
  });
});

describe("export delivery", () => {
  const grantInput = {
    ...authority,
    jobId: "66666666-6666-4666-8666-666666666666",
    recipientName: "Clinic Records Officer",
    idempotencyKey: "88888888-8888-4888-8888-888888888888",
  };

  it("issue maps the grant with its once-revealed token", async () => {
    const { query, tx } = rowsTx([
      {
        grant_id: "99999999-9999-4999-8999-999999999999",
        is_new: true,
        token: "deadbeef",
        expires_at: new Date("2026-10-20T00:00:00.000Z"),
      },
    ]);
    await expect(issueExportDeliveryGrant(tx, grantInput)).resolves.toEqual({
      grantId: "99999999-9999-4999-8999-999999999999",
      isNew: true,
      token: "deadbeef",
      expiresAt: "2026-10-20T00:00:00.000Z",
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("issue_export_delivery_grant"),
      expect.any(Array),
    );
  });

  it("replay returns the grant without the token", async () => {
    const { tx } = rowsTx([
      {
        grant_id: "99999999-9999-4999-8999-999999999999",
        is_new: false,
        token: null,
        expires_at: "2026-10-20T00:00:00.000Z",
      },
    ]);
    await expect(issueExportDeliveryGrant(tx, grantInput)).resolves.toMatchObject({
      isNew: false,
      token: null,
    });
  });

  it("rejects a blank recipient name before the database", async () => {
    const { query, tx } = rowsTx([]);
    await expect(
      issueExportDeliveryGrant(tx, { ...grantInput, recipientName: "  " }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("record download validates the token hash shape", async () => {
    const { query, tx } = rowsTx([]);
    await expect(recordExportDownload(tx, { grantTokenHash: "not-a-hash" })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    expect(query).not.toHaveBeenCalled();
  });

  it("record download maps the count", async () => {
    const { query, tx } = rowsTx([
      { grant_id: "99999999-9999-4999-8999-999999999999", download_count: 3 },
    ]);
    await expect(
      recordExportDownload(tx, {
        grantTokenHash: "a".repeat(64),
        downloadContext: "records-office",
      }),
    ).resolves.toEqual({
      grantId: "99999999-9999-4999-8999-999999999999",
      downloadCount: 3,
    });
    expect(query).toHaveBeenCalledWith(expect.stringContaining("record_export_download"), [
      "a".repeat(64),
      "records-office",
    ]);
  });

  it("revoke follows its contract", async () => {
    const { query, tx } = rowsTx([]);
    await revokeExportDeliveryGrant(tx, {
      ...authority,
      grantId: "99999999-9999-4999-8999-999999999999",
      reason: "Recipient left the clinic.",
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("revoke_export_delivery_grant"),
      expect.any(Array),
    );
  });

  it("sweep maps the expired count", async () => {
    const { query, tx } = rowsTx([{ expired_count: 2 }]);
    await expect(sweepExpiredExportDeliveryGrants(tx)).resolves.toBe(2);
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("sweep_expired_export_delivery_grants"),
    );
  });

  it("purge request and purge follow their contracts", async () => {
    const purgeRequestTx = rowsTx([]);
    await requestExportPackagePurge(purgeRequestTx.tx, {
      ...authority,
      jobId: grantInput.jobId,
      reason: "Grant expired; retention window elapsed.",
    });
    expect(purgeRequestTx.query).toHaveBeenCalledWith(
      expect.stringContaining("request_export_package_purge"),
      expect.any(Array),
    );

    const purgeTx = rowsTx([]);
    await purgeExportPackage(purgeTx.tx, {
      workerIdentity: "export-worker-1",
      jobId: grantInput.jobId,
    });
    expect(purgeTx.query).toHaveBeenCalledWith(expect.stringContaining("purge_export_package"), [
      "export-worker-1",
      grantInput.jobId,
    ]);
  });

  it("wraps database errors safely", async () => {
    const query = vi.fn(() => Promise.reject(new Error("EXPORT_POLICY_UNDECIDED")));
    await expect(issueExportDeliveryGrant(txOf(query), grantInput)).rejects.toThrow(
      "Failed to issue the export delivery grant.",
    );
  });
});
