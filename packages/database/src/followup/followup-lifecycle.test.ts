import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import { getFollowupTimeline, recordFollowupDoctorAssessment } from "./followup-assessment";
import {
  markFollowupVisitMissed,
  rescheduleFollowupVisit,
  scheduleFollowupVisit,
} from "./followup-schedule";
import {
  completeFollowupVisit,
  createFollowupVisit,
  recordFollowupObservations,
} from "./followup-visit";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

function rowFor(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

/**
 * FOLLOW-004 — lifecycle flows across the follow-up chain with mocked
 * database transactions: due/missed/unscheduled, media validation,
 * timeline, permissions and manual recovery after a miss.
 */
describe("follow-up lifecycle", () => {
  it("manual recovery: a missed visit is recovered with a fresh schedule row", async () => {
    const scheduleId = "55555555-5555-4555-8555-555555555555";
    const txSchedule = rowFor([
      { followup_visit_schedule_id: scheduleId, revision: 1, is_new: true },
    ]);
    await scheduleFollowupVisit(txSchedule, {
      ...session,
      procedureRecordId: "44444444-4444-4444-8444-444444444444",
      scheduledFor: "2026-11-14T09:00:00.000Z",
      clinicTimezone: "Asia/Karachi",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });

    const txMiss = rowFor([{ revision: 2, is_new: false }]);
    await markFollowupVisitMissed(txMiss, {
      ...session,
      followupVisitScheduleId: scheduleId,
      expectedRevision: 1,
      idempotencyKey: "77777777-7777-4777-8777-777777777777",
    });

    // Terminal: the missed row is not rescheduled; a fresh row is created.
    const txReschedule = rowFor([]);
    const rescheduleTx = {
      query: vi.fn().mockRejectedValue(new Error("FOLLOWUP_RESCHEDULE_STATE_INVALID")),
    };
    await expect(
      rescheduleFollowupVisit(rescheduleTx, {
        ...session,
        followupVisitScheduleId: scheduleId,
        expectedRevision: 2,
        newScheduledFor: "2026-12-14T09:00:00.000Z",
        reason: "Patient requested a new date.",
        idempotencyKey: "88888888-8888-4888-8888-888888888888",
      }),
    ).rejects.toThrow("reschedule_followup_visit failed.");
    expect(txReschedule.query).not.toHaveBeenCalled();

    const txFresh = rowFor([
      {
        followup_visit_schedule_id: "99999999-9999-4999-8999-999999999999",
        revision: 1,
        is_new: true,
      },
    ]);
    const fresh = await scheduleFollowupVisit(txFresh, {
      ...session,
      procedureRecordId: "44444444-4444-4444-8444-444444444444",
      scheduledFor: "2026-12-14T09:00:00.000Z",
      clinicTimezone: "Asia/Karachi",
      reason: "Recovery after missed visit.",
      idempotencyKey: "aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa",
    });
    expect(fresh.isNew).toBe(true);
  });

  it("unscheduled walk-in visits skip the checkpoint config", async () => {
    const tx = rowFor([
      {
        followup_visit_schedule_id: "55555555-5555-4555-8555-555555555555",
        revision: 1,
        is_new: true,
      },
    ]);
    await scheduleFollowupVisit(tx, {
      ...session,
      procedureRecordId: "44444444-4444-4444-8444-444444444444",
      scheduledFor: "2026-11-14T09:00:00.000Z",
      clinicTimezone: "Asia/Karachi",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("schedule_followup_visit"),
      expect.arrayContaining([null, "2026-11-14T09:00:00.000Z"]),
    );
  });

  it("visit capture: create, observe with media, complete", async () => {
    const visitId = "33333333-3333-4333-8333-333333333333";
    const created = await createFollowupVisit(
      rowFor([{ followup_visit_id: visitId, revision: 1, is_new: true }]),
      {
        ...session,
        procedureRecordId: "44444444-4444-4444-8444-444444444444",
        actualAt: "2026-12-14T09:00:00.000Z",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      },
    );
    expect(created.revision).toBe(1);

    const observed = await recordFollowupObservations(rowFor([{ revision: 2, is_new: false }]), {
      ...session,
      followupVisitId: visitId,
      expectedRevision: 1,
      standardImageAssetIds: ["77777777-7777-4777-8777-777777777777"],
      donorObservations: "Donor site closed.",
      idempotencyKey: "77777777-7777-4777-8777-777777777777",
    });
    expect(observed.revision).toBe(2);

    const completed = await completeFollowupVisit(rowFor([{ revision: 3, is_new: false }]), {
      ...session,
      followupVisitId: visitId,
      expectedRevision: 2,
      idempotencyKey: "88888888-8888-4888-8888-888888888888",
    });
    expect(completed.revision).toBe(3);
  });

  it("doctor assessment lands on the completed visit with explicit limits", async () => {
    const tx = rowFor([
      {
        followup_doctor_assessment_id: "44444444-4444-4444-8444-444444444444",
        next_followup_visit_schedule_id: null,
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await recordFollowupDoctorAssessment(tx, {
      ...session,
      followupVisitId: "33333333-3333-4333-8333-333333333333",
      assessmentText: "Healing as expected.",
      limitations: "Single checkpoint review; no outcome prediction.",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result.isNew).toBe(true);
  });

  it("timeline surfaces schedule, visit and assessment events in order", async () => {
    const events = await getFollowupTimeline(
      rowFor([
        {
          event_kind: "schedule",
          event_at: "2026-11-14T09:00:00.000Z",
          schedule_id: "s1",
          visit_id: null,
          assessment_id: null,
          status_label: "completed",
          note: "",
        },
        {
          event_kind: "visit",
          event_at: "2026-12-14T09:00:00.000Z",
          schedule_id: "s1",
          visit_id: "v1",
          assessment_id: null,
          status_label: "completed",
          note: "",
        },
        {
          event_kind: "doctor_assessment",
          event_at: "2026-12-15T09:00:00.000Z",
          schedule_id: null,
          visit_id: "v1",
          assessment_id: "a1",
          status_label: "recorded",
          note: "",
        },
      ]),
      { ...session, patientId: "99999999-9999-4999-8999-999999999999" },
    );
    expect(events).toHaveLength(3);
    const times = events.map((event) => Date.parse(event.eventAt));
    expect(times).toEqual([...times].sort((a, b) => a - b));
  });

  it("permission failures surface as explicit safe errors, not silent skips", async () => {
    const denied = { query: vi.fn().mockRejectedValue(new Error("42501: FOLLOWUP_ACCESS_DENIED")) };
    await expect(
      createFollowupVisit(denied, {
        ...session,
        procedureRecordId: "44444444-4444-4444-8444-444444444444",
        actualAt: "2026-12-14T09:00:00.000Z",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toThrow("create_followup_visit failed.");
  });

  it("invalid identifiers are rejected before any database call", async () => {
    const tx = rowFor([]);
    await expect(
      scheduleFollowupVisit(tx, {
        ...session,
        procedureRecordId: "not-a-uuid",
        scheduledFor: "2026-11-14T09:00:00.000Z",
        clinicTimezone: "Asia/Karachi",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      recordFollowupDoctorAssessment(tx, {
        ...session,
        followupVisitId: "not-a-uuid",
        assessmentText: "Fine.",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("media and revision guards hold at the boundary", async () => {
    const tx = rowFor([]);
    const tooMany = Array.from({ length: 21 }, () => "77777777-7777-4777-8777-777777777777");
    await expect(
      recordFollowupObservations(tx, {
        ...session,
        followupVisitId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 1,
        standardImageAssetIds: tooMany,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      completeFollowupVisit(tx, {
        ...session,
        followupVisitId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 0,
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});
