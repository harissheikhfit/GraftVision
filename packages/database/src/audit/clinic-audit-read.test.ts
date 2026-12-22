import { describe, expect, it, vi } from "vitest";

import {
  readClinicAudit,
  readOwnClinicAudit,
  type ClinicAuditReadContext,
} from "./clinic-audit-read";

const context: ClinicAuditReadContext = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

function transactionWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("clinic audit read boundary", () => {
  it("passes the leadership view contract to PostgreSQL and maps rows", async () => {
    const tx = transactionWith([
      {
        id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
        occurred_at: new Date("2026-10-14T10:00:00.000Z"),
        actor_reference: "Clinic user 22222222",
        actor_role_snapshot: null,
        action: "patient.archive",
        resource_type: "patient",
        resource_id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
        outcome: "success",
        reason_code: "administrative_cleanup",
        metadata: { affected_count: 2 },
      },
    ]);

    await expect(
      readClinicAudit(tx, context, {
        patientId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
        action: "patient.archive",
        from: "2026-10-01T00:00:00.000Z",
        to: "2026-10-15T00:00:00.000Z",
        limit: 10,
      }),
    ).resolves.toEqual([
      {
        action: "patient.archive",
        actorReference: "Clinic user 22222222",
        actorRoleSnapshot: null,
        id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
        metadata: { affected_count: 2 },
        occurredAt: "2026-10-14T10:00:00.000Z",
        outcome: "success",
        reasonCode: "administrative_cleanup",
        resourceId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
        resourceType: "patient",
      },
    ]);
    expect(tx.query).toHaveBeenCalledWith(expect.stringContaining("read_filtered_clinic_audit"), [
      context.applicationSessionId,
      context.providerIdentityId,
      "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
      "patient.archive",
      "2026-10-01T00:00:00.000Z",
      "2026-10-15T00:00:00.000Z",
      null,
      null,
      10,
    ]);
  });

  it("defaults the page size to 25", async () => {
    const tx = transactionWith([]);
    await readClinicAudit(tx, context);
    expect(tx.query).toHaveBeenCalledWith(expect.any(String), expect.arrayContaining([25]));
  });

  it("rejects invalid session identities before any query", async () => {
    const tx = transactionWith([]);
    await expect(
      readClinicAudit(tx, { ...context, applicationSessionId: "not-a-uuid" }),
    ).rejects.toThrow("applicationSessionId is invalid.");
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects out-of-range limits", async () => {
    const tx = transactionWith([]);
    await expect(readClinicAudit(tx, context, { limit: 0 })).rejects.toThrow("limit is invalid.");
    await expect(readClinicAudit(tx, context, { limit: 51 })).rejects.toThrow("limit is invalid.");
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects inverted date windows", async () => {
    const tx = transactionWith([]);
    await expect(
      readClinicAudit(tx, context, {
        from: "2026-10-15T00:00:00.000Z",
        to: "2026-10-01T00:00:00.000Z",
      }),
    ).rejects.toThrow("from must not be after to.");
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects malformed action filters", async () => {
    const tx = transactionWith([]);
    await expect(readClinicAudit(tx, context, { action: "DROP TABLE" })).rejects.toThrow(
      "action is invalid.",
    );
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects malformed patient filters", async () => {
    const tx = transactionWith([]);
    await expect(readClinicAudit(tx, context, { patientId: "not-a-uuid" })).rejects.toThrow(
      "patientId is invalid.",
    );
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("passes the own-event view contract to PostgreSQL and maps rows", async () => {
    const tx = transactionWith([
      {
        id: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
        occurred_at: new Date("2026-10-14T11:00:00.000Z"),
        action: "audit.read",
        resource_type: "audit_event",
        resource_id: null,
        outcome: "success",
        reason_code: "OWN_AUDIT_VIEWED",
        metadata: { affected_count: 25 },
      },
    ]);

    await expect(readOwnClinicAudit(tx, context)).resolves.toEqual([
      {
        action: "audit.read",
        id: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
        metadata: { affected_count: 25 },
        occurredAt: "2026-10-14T11:00:00.000Z",
        outcome: "success",
        reasonCode: "OWN_AUDIT_VIEWED",
        resourceId: null,
        resourceType: "audit_event",
      },
    ]);
    expect(tx.query).toHaveBeenCalledWith(expect.stringContaining("read_own_clinic_audit"), [
      context.applicationSessionId,
      context.providerIdentityId,
      null,
      null,
      null,
      null,
      null,
      25,
    ]);
  });

  it("validates the own-event view inputs too", async () => {
    const tx = transactionWith([]);
    await expect(readOwnClinicAudit(tx, context, { beforeId: "nope" })).rejects.toThrow(
      "beforeId is invalid.",
    );
    expect(tx.query).not.toHaveBeenCalled();
  });
});
