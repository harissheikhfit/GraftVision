import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  acknowledgeSurgeryPlan,
  getSurgeryPatientAcknowledgement,
  isSurgeryFinalPlanReady,
} from "./surgery-final-approval";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("acknowledgeSurgeryPlan", () => {
  it("records the patient's acknowledgement of the exact approved plan", async () => {
    const tx = txWith([
      {
        acknowledgement_id: "33333333-3333-4333-8333-333333333333",
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await acknowledgeSurgeryPlan(tx, {
      ...session,
      approvalRequestId: "44444444-4444-4444-8444-444444444444",
      method: "in_person",
      patientStatement:
        "I have reviewed the final surgical plan with my doctor and I consent to proceed.",
      idempotencyKey: "55555555-5555-4555-8555-555555555555",
    });
    expect(result).toEqual({
      acknowledgementId: "33333333-3333-4333-8333-333333333333",
      revision: 1,
      isNew: true,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("acknowledge_surgery_plan"),
      expect.arrayContaining(["in_person"]),
    );
  });

  it("rejects an empty patient statement before the database call", async () => {
    const tx = txWith([]);
    await expect(
      acknowledgeSurgeryPlan(tx, {
        ...session,
        approvalRequestId: "44444444-4444-4444-8444-444444444444",
        method: "video_call",
        patientStatement: "   ",
        idempotencyKey: "55555555-5555-4555-8555-555555555555",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects an unknown acknowledgement method before the database call", async () => {
    const tx = txWith([]);
    await expect(
      acknowledgeSurgeryPlan(tx, {
        ...session,
        approvalRequestId: "44444444-4444-4444-8444-444444444444",
        method: "sms" as never,
        patientStatement: "I consent.",
        idempotencyKey: "55555555-5555-4555-8555-555555555555",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("isSurgeryFinalPlanReady", () => {
  it("returns the procedure-gate predicate", async () => {
    const tx = txWith([{ ready: true }]);
    await expect(isSurgeryFinalPlanReady(tx, "66666666-6666-4666-8666-666666666666")).resolves.toBe(
      true,
    );
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("surgery_final_plan_approved_and_acknowledged"),
      ["66666666-6666-4666-8666-666666666666"],
    );
  });

  it("rejects a malformed assessment id before the database call", async () => {
    const tx = txWith([]);
    await expect(isSurgeryFinalPlanReady(tx, "nope")).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("getSurgeryPatientAcknowledgement", () => {
  it("maps the acknowledgement view", async () => {
    const tx = txWith([
      {
        acknowledgement_id: "33333333-3333-4333-8333-333333333333",
        approval_request_id: "44444444-4444-4444-8444-444444444444",
        acknowledgement_method: "in_person",
        patient_statement: "I have reviewed the final surgical plan with my doctor.",
        recorded_by: "77777777-7777-4777-8777-777777777777",
        acknowledged_at: "2026-10-05T10:00:00Z",
        revision: 1,
      },
    ]);
    const view = await getSurgeryPatientAcknowledgement(tx, {
      ...session,
      assessmentId: "66666666-6666-4666-8666-666666666666",
    });
    expect(view).toEqual({
      acknowledgementId: "33333333-3333-4333-8333-333333333333",
      approvalRequestId: "44444444-4444-4444-8444-444444444444",
      acknowledgementMethod: "in_person",
      patientStatement: "I have reviewed the final surgical plan with my doctor.",
      recordedBy: "77777777-7777-4777-8777-777777777777",
      acknowledgedAt: "2026-10-05T10:00:00Z",
      revision: 1,
    });
  });

  it("rejects an unknown method returned by the database", async () => {
    const tx = txWith([
      {
        acknowledgement_id: "33333333-3333-4333-8333-333333333333",
        approval_request_id: "44444444-4444-4444-8444-444444444444",
        acknowledgement_method: "telepathy",
        patient_statement: "x",
        recorded_by: "77777777-7777-4777-8777-777777777777",
        acknowledged_at: "2026-10-05T10:00:00Z",
        revision: 1,
      },
    ]);
    await expect(
      getSurgeryPatientAcknowledgement(tx, {
        ...session,
        assessmentId: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
