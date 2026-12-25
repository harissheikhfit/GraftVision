import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  createProcedureRecord,
  getProcedureRecord,
  transitionProcedureRecord,
  updateProcedureTeam,
} from "./procedure";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("createProcedureRecord", () => {
  it("creates a procedure bound to the surgery episode", async () => {
    const tx = txWith([
      {
        procedure_record_id: "33333333-3333-4333-8333-333333333333",
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await createProcedureRecord(tx, {
      ...session,
      surgeryEpisodeId: "44444444-4444-4444-8444-444444444444",
      surgeonDoctorId: "55555555-5555-4555-8555-555555555555",
      team: [{ roleCode: "PROCEDURE_TECHNICIAN", displayName: "Tech One" }],
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({
      procedureRecordId: "33333333-3333-4333-8333-333333333333",
      revision: 1,
      isNew: true,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("create_procedure_record"),
      expect.arrayContaining(["44444444-4444-4444-8444-444444444444"]),
    );
  });

  it("rejects an invalid team role before the database call", async () => {
    const tx = txWith([]);
    await expect(
      createProcedureRecord(tx, {
        ...session,
        surgeryEpisodeId: "44444444-4444-4444-8444-444444444444",
        surgeonDoctorId: "55555555-5555-4555-8555-555555555555",
        team: [{ roleCode: "PATIENT" as never, displayName: "Not staff" }],
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(
      createProcedureRecord(tx, {
        ...session,
        surgeryEpisodeId: "44444444-4444-4444-8444-444444444444",
        surgeonDoctorId: "55555555-5555-4555-8555-555555555555",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toThrow("create_procedure_record failed.");
  });
});

describe("transitionProcedureRecord", () => {
  it("transitions the procedure lifecycle", async () => {
    const tx = txWith([{ revision: 2, is_new: true }]);
    const result = await transitionProcedureRecord(tx, {
      ...session,
      procedureRecordId: "33333333-3333-4333-8333-333333333333",
      expectedRevision: 1,
      toState: "in_progress",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({ revision: 2, isNew: true });
  });

  it("rejects an unknown target state before the database call", async () => {
    const tx = txWith([]);
    await expect(
      transitionProcedureRecord(tx, {
        ...session,
        procedureRecordId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 1,
        toState: "archived" as never,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects an empty reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      transitionProcedureRecord(tx, {
        ...session,
        procedureRecordId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 1,
        toState: "cancelled",
        reason: "   ",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("updateProcedureTeam", () => {
  it("updates the team roster with a mandatory reason", async () => {
    const tx = txWith([{ revision: 3, is_new: true }]);
    const result = await updateProcedureTeam(tx, {
      ...session,
      procedureRecordId: "33333333-3333-4333-8333-333333333333",
      expectedRevision: 2,
      team: [{ roleCode: "CLINICAL_ASSISTANT", displayName: "Nurse Two" }],
      reason: "Shift swap at 14:00",
      idempotencyKey: "77777777-7777-4777-8777-777777777777",
    });
    expect(result).toEqual({ revision: 3, isNew: true });
  });

  it("rejects a missing reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      updateProcedureTeam(tx, {
        ...session,
        procedureRecordId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 2,
        team: [],
        reason: "  ",
        idempotencyKey: "77777777-7777-4777-8777-777777777777",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("getProcedureRecord", () => {
  it("returns the read-only view with the pinned plan link", async () => {
    const tx = txWith([
      {
        procedure_record_id: "33333333-3333-4333-8333-333333333333",
        clinic_id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
        patient_id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
        consultation_id: "44444444-4444-4444-8444-444444444444",
        surgery_episode_id: "44444444-4444-4444-8444-444444444444",
        approved_plan_link: { approval_request_id: "55555555-5555-4555-8555-555555555555" },
        surgeon_doctor_id: "55555555-5555-4555-8555-555555555555",
        team: [{ role_code: "DOCTOR", display_name: "Dr S" }],
        procedure_state: "draft",
        started_at: null,
        ended_at: null,
        revision: 1,
        created_at: "2026-10-14T01:00:00Z",
      },
    ]);
    const view = await getProcedureRecord(tx, {
      ...session,
      procedureRecordId: "33333333-3333-4333-8333-333333333333",
    });
    expect(view.procedureState).toBe("draft");
    expect(view.approvedPlanLink).toEqual({
      approval_request_id: "55555555-5555-4555-8555-555555555555",
    });
    expect(view.team).toEqual([{ roleCode: "DOCTOR", displayName: "Dr S" }]);
  });

  it("rejects a malformed plan link from the database", async () => {
    const tx = txWith([
      {
        procedure_record_id: "33333333-3333-4333-8333-333333333333",
        approved_plan_link: null,
        team: [],
        procedure_state: "draft",
        started_at: null,
        ended_at: null,
        revision: 1,
        created_at: "2026-10-14T01:00:00Z",
      },
    ]);
    await expect(
      getProcedureRecord(tx, {
        ...session,
        procedureRecordId: "33333333-3333-4333-8333-333333333333",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
