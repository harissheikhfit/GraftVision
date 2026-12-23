import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  cancelFollowupVisit,
  getFollowupSchedule,
  markFollowupVisitMissed,
  rescheduleFollowupVisit,
  scheduleFollowupVisit,
  upsertFollowupCheckpointConfig,
} from "./followup-schedule";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("upsertFollowupCheckpointConfig", () => {
  const base = {
    ...session,
    checkpointCode: "month_1",
    displayName: "1 month review",
    offsetDays: 30,
    windowDays: 7,
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("creates a checkpoint config", async () => {
    const tx = txWith([
      { checkpoint_config_id: "33333333-3333-4333-8333-333333333333", revision: 1, is_new: true },
    ]);
    const result = await upsertFollowupCheckpointConfig(tx, base);
    expect(result).toEqual({
      checkpointConfigId: "33333333-3333-4333-8333-333333333333",
      revision: 1,
      isNew: true,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("upsert_followup_checkpoint_config"),
      expect.arrayContaining(["month_1"]),
    );
  });

  it("rejects an invalid checkpoint code before the database call", async () => {
    const tx = txWith([]);
    await expect(
      upsertFollowupCheckpointConfig(tx, { ...base, checkpointCode: "Month 1!" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects out-of-range offsets and windows before the database call", async () => {
    const tx = txWith([]);
    await expect(
      upsertFollowupCheckpointConfig(tx, { ...base, offsetDays: -1 }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      upsertFollowupCheckpointConfig(tx, { ...base, windowDays: 366 }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(upsertFollowupCheckpointConfig(tx, base)).rejects.toThrow(
      "upsert_followup_checkpoint_config failed.",
    );
  });
});

describe("scheduleFollowupVisit", () => {
  const base = {
    ...session,
    procedureRecordId: "44444444-4444-4444-8444-444444444444",
    scheduledFor: "2026-11-14T09:00:00.000Z",
    clinicTimezone: "Asia/Karachi",
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("schedules an unscheduled visit without a checkpoint config", async () => {
    const tx = txWith([
      {
        followup_visit_schedule_id: "55555555-5555-4555-8555-555555555555",
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await scheduleFollowupVisit(tx, base);
    expect(result.followupVisitScheduleId).toBe("55555555-5555-4555-8555-555555555555");
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("schedule_followup_visit"),
      expect.arrayContaining([null]),
    );
  });

  it("rejects an invalid scheduledFor timestamp before the database call", async () => {
    const tx = txWith([]);
    await expect(
      scheduleFollowupVisit(tx, { ...base, scheduledFor: "not-a-time" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects an oversized reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      scheduleFollowupVisit(tx, { ...base, reason: "x".repeat(1001) }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("rescheduleFollowupVisit", () => {
  const base = {
    ...session,
    followupVisitScheduleId: "55555555-5555-4555-8555-555555555555",
    expectedRevision: 1,
    newScheduledFor: "2026-12-14T09:00:00.000Z",
    reason: "Patient requested a later date.",
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("reschedules with a mandatory reason", async () => {
    const tx = txWith([{ revision: 2, is_new: false }]);
    const result = await rescheduleFollowupVisit(tx, base);
    expect(result).toEqual({ revision: 2, isNew: false });
  });

  it("rejects a blank reason before the database call", async () => {
    const tx = txWith([]);
    await expect(rescheduleFollowupVisit(tx, { ...base, reason: "   " })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("markFollowupVisitMissed", () => {
  it("marks a visit missed", async () => {
    const tx = txWith([{ revision: 2, is_new: false }]);
    const result = await markFollowupVisitMissed(tx, {
      ...session,
      followupVisitScheduleId: "55555555-5555-4555-8555-555555555555",
      expectedRevision: 1,
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({ revision: 2, isNew: false });
  });

  it("rejects an invalid revision before the database call", async () => {
    const tx = txWith([]);
    await expect(
      markFollowupVisitMissed(tx, {
        ...session,
        followupVisitScheduleId: "55555555-5555-4555-8555-555555555555",
        expectedRevision: 0,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("cancelFollowupVisit", () => {
  it("cancels with a mandatory reason", async () => {
    const tx = txWith([{ revision: 2, is_new: false }]);
    const result = await cancelFollowupVisit(tx, {
      ...session,
      followupVisitScheduleId: "55555555-5555-4555-8555-555555555555",
      expectedRevision: 1,
      reason: "Patient relocated.",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({ revision: 2, isNew: false });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("cancel_followup_visit"),
      expect.arrayContaining(["Patient relocated."]),
    );
  });
});

describe("getFollowupSchedule", () => {
  it("returns schedule rows with server-computed overdue flags", async () => {
    const tx = txWith([
      {
        followup_visit_schedule_id: "55555555-5555-4555-8555-555555555555",
        procedure_record_id: "44444444-4444-4444-8444-444444444444",
        checkpoint_config_id: null,
        checkpoint_code: null,
        checkpoint_display_name: null,
        schedule_kind: "unscheduled",
        schedule_status: "scheduled",
        scheduled_for: "2026-11-14T09:00:00.000Z",
        clinic_timezone: "Asia/Karachi",
        due_at: "2026-11-21T09:00:00.000Z",
        is_overdue: false,
        reason: null,
        revision: 1,
      },
    ]);
    const rows = await getFollowupSchedule(tx, {
      ...session,
      patientId: "77777777-7777-4777-8777-777777777777",
    });
    expect(rows).toHaveLength(1);
    expect(rows[0]?.isOverdue).toBe(false);
    expect(rows[0]?.scheduleStatus).toBe("scheduled");
  });

  it("rejects unknown statuses from the database", async () => {
    const tx = txWith([
      {
        followup_visit_schedule_id: "55555555-5555-4555-8555-555555555555",
        procedure_record_id: "44444444-4444-4444-8444-444444444444",
        checkpoint_config_id: null,
        checkpoint_code: null,
        checkpoint_display_name: null,
        schedule_kind: "scheduled",
        schedule_status: "archived",
        scheduled_for: "2026-11-14T09:00:00.000Z",
        clinic_timezone: "Asia/Karachi",
        due_at: "2026-11-21T09:00:00.000Z",
        is_overdue: false,
        reason: null,
        revision: 1,
      },
    ]);
    await expect(
      getFollowupSchedule(tx, { ...session, patientId: "77777777-7777-4777-8777-777777777777" }),
    ).rejects.toThrow("get_followup_schedule returned an unknown status.");
  });
});
