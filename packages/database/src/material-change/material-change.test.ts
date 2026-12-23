import { describe, expect, it, vi } from "vitest";

import {
  evaluateMaterialChange,
  noteApprovalDecision,
  overrideMaterialChange,
  readMaterialChangeState,
  registerClinicalRule,
  retireClinicalRule,
  versionRequiresReapproval,
  type TenantTransaction,
} from "../index";
import { DatabaseBoundaryError } from "../server";

import type { QueryResult } from "pg";

const applicationSessionId = "e4000000-0000-4000-8000-000000000001";
const providerIdentityId = "e5000000-0000-4000-8000-000000000001";
const clinicId = "e2000000-0000-4000-8000-000000000001";
const resourceRootId = "e9000000-0000-4000-8000-000000000001";
const fromVersionId = "e9000000-0000-4000-8000-000000000002";
const toVersionId = "e9000000-0000-4000-8000-000000000003";
const approvalId = "e9000000-0000-4000-8000-000000000004";
const eventId = "e9000000-0000-4000-8000-000000000005";
const idempotencyKey = "e8000000-0000-4000-8000-000000000001";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const rulePayload = {
  description: "Hairline materiality",
  resourceTypes: ["hairline_design_version"] as const,
  materialFields: ["proposed_line_points"],
};

describe("material-change domain server boundary", () => {
  it("registers a clinical rule through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      rule_id: "r1",
      rule_key: "hairline.materiality",
      version: 1,
      effective: true,
    });

    await expect(
      registerClinicalRule(transaction, {
        applicationSessionId,
        providerIdentityId,
        ruleKey: "hairline.materiality",
        payload: rulePayload,
        idempotencyKey,
      }),
    ).resolves.toEqual({
      ruleId: "r1",
      ruleKey: "hairline.materiality",
      version: 1,
      effective: true,
    });
    expect(query).toHaveBeenCalledTimes(1);
    expect(String(query.mock.calls[0]?.[0])).toContain("register_clinical_rule");
  });

  it("rejects an invalid rule key before touching the database", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      registerClinicalRule(transaction, {
        applicationSessionId,
        providerIdentityId,
        ruleKey: "BAD KEY!",
        payload: rulePayload,
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a rule payload with empty material fields", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      registerClinicalRule(transaction, {
        applicationSessionId,
        providerIdentityId,
        ruleKey: "hairline.materiality",
        payload: { ...rulePayload, materialFields: [] },
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("retires a clinical rule through the controlled function", async () => {
    const { transaction } = transactionReturning({
      rule_id: "r1",
      rule_key: "hairline.materiality",
      version: 2,
    });

    await expect(
      retireClinicalRule(transaction, {
        applicationSessionId,
        providerIdentityId,
        ruleKey: "hairline.materiality",
        idempotencyKey,
      }),
    ).resolves.toEqual({
      ruleId: "r1",
      ruleKey: "hairline.materiality",
      version: 2,
      effective: false,
    });
  });

  it("evaluates a material change through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      event_id: eventId,
      material: true,
      material_fields: ["proposed_line_points"],
      rule_key: "hairline.materiality",
      rule_version: 3,
    });

    await expect(
      evaluateMaterialChange(transaction, {
        applicationSessionId,
        providerIdentityId,
        clinicId,
        resourceType: "hairline_design_version",
        resourceRootId,
        fromVersionId,
        toVersionId,
        fromRevision: 1,
        toRevision: 2,
        changedFields: ["proposed_line_points", "design_note"],
        idempotencyKey,
      }),
    ).resolves.toEqual({
      eventId,
      material: true,
      materialFields: ["proposed_line_points"],
      ruleKey: "hairline.materiality",
      ruleVersion: 3,
    });
    expect(query).toHaveBeenCalledTimes(1);
  });

  it("rejects evaluation when the versions are identical", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      evaluateMaterialChange(transaction, {
        applicationSessionId,
        providerIdentityId,
        clinicId,
        resourceType: "hairline_design_version",
        resourceRootId,
        fromVersionId,
        toVersionId: fromVersionId,
        fromRevision: 1,
        toRevision: 2,
        changedFields: ["proposed_line_points"],
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects evaluation with no changed fields", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      evaluateMaterialChange(transaction, {
        applicationSessionId,
        providerIdentityId,
        clinicId,
        resourceType: "hairline_design_version",
        resourceRootId,
        fromVersionId,
        toVersionId,
        fromRevision: 1,
        toRevision: 2,
        changedFields: [],
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("records an invalidation override with a mandatory reason", async () => {
    const { query, transaction } = transactionReturning({ override_id: "o1" });

    await expect(
      overrideMaterialChange(transaction, {
        applicationSessionId,
        providerIdentityId,
        materialChangeEventId: eventId,
        clinicalReason: "Clinically reviewed: acceptable within the conservative zone.",
        idempotencyKey,
      }),
    ).resolves.toEqual({ overrideId: "o1" });
    expect(query).toHaveBeenCalledTimes(1);
  });

  it("rejects an override with a blank clinical reason", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      overrideMaterialChange(transaction, {
        applicationSessionId,
        providerIdentityId,
        materialChangeEventId: eventId,
        clinicalReason: "   ",
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("notes an approval decision through the controlled function", async () => {
    const { transaction } = transactionReturning({ pointer_updated: true });

    await expect(
      noteApprovalDecision(transaction, {
        applicationSessionId,
        providerIdentityId,
        clinicId,
        resourceType: "hairline_design_version",
        resourceRootId,
        approvalId,
        decision: "approved",
        idempotencyKey,
      }),
    ).resolves.toEqual({ pointerUpdated: true });
  });

  it("rejects an unknown approval decision", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      noteApprovalDecision(transaction, {
        applicationSessionId,
        providerIdentityId,
        clinicId,
        resourceType: "hairline_design_version",
        resourceRootId,
        approvalId,
        decision: "pending" as "approved",
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("reads the material change state through the controlled function", async () => {
    const { transaction } = transactionReturning({
      pointer: null,
      material_change_events: [],
      invalidation_overrides: [],
    });

    await expect(
      readMaterialChangeState(transaction, {
        applicationSessionId,
        providerIdentityId,
        clinicId,
        resourceType: "hairline_design_version",
        resourceRootId,
      }),
    ).resolves.toEqual({
      pointer: null,
      materialChangeEvents: [],
      invalidationOverrides: [],
    });
  });

  it("checks the reapproval predicate through the database function", async () => {
    const { query, transaction } = transactionReturning({ requires_reapproval: true });
    await expect(versionRequiresReapproval(transaction, resourceRootId, toVersionId)).resolves.toBe(
      true,
    );
    expect(String(query.mock.calls[0]?.[0])).toContain("version_requires_reapproval");
  });

  it("wraps database failures in DatabaseBoundaryError", async () => {
    const query = vi.fn(() => Promise.reject(new Error("connection reset")));
    const transaction: TenantTransaction = { query };
    await expect(
      evaluateMaterialChange(transaction, {
        applicationSessionId,
        providerIdentityId,
        clinicId,
        resourceType: "hairline_design_version",
        resourceRootId,
        fromVersionId,
        toVersionId,
        fromRevision: 1,
        toRevision: 2,
        changedFields: ["proposed_line_points"],
        idempotencyKey,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
