import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  getFollowupDoctorAssessment,
  getFollowupTimeline,
  recordFollowupDoctorAssessment,
} from "./followup-assessment";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const visitId = "33333333-3333-4333-8333-333333333333";
const assessmentId = "44444444-4444-4444-8444-444444444444";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("recordFollowupDoctorAssessment", () => {
  const base = {
    ...session,
    followupVisitId: visitId,
    assessmentText: "Healing as expected; donor site closed.",
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("records a doctor assessment and returns the row", async () => {
    const tx = txWith([
      {
        followup_doctor_assessment_id: assessmentId,
        next_followup_visit_schedule_id: null,
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await recordFollowupDoctorAssessment(tx, base);
    expect(result).toEqual({
      followupDoctorAssessmentId: assessmentId,
      nextFollowupVisitScheduleId: null,
      revision: 1,
      isNew: true,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("record_followup_doctor_assessment"),
      expect.arrayContaining([visitId, base.assessmentText]),
    );
  });

  it("schedules the next follow-up inline", async () => {
    const tx = txWith([
      {
        followup_doctor_assessment_id: assessmentId,
        next_followup_visit_schedule_id: "55555555-5555-4555-8555-555555555555",
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await recordFollowupDoctorAssessment(tx, {
      ...base,
      nextCheckpointConfigId: "77777777-7777-4777-8777-777777777777",
      nextScheduledFor: "2027-01-14T09:00:00.000Z",
      nextClinicTimezone: "Asia/Karachi",
    });
    expect(result.nextFollowupVisitScheduleId).toBe("55555555-5555-4555-8555-555555555555");
  });

  it("rejects a half-specified next visit before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordFollowupDoctorAssessment(tx, { ...base, nextScheduledFor: "2027-01-14T09:00:00.000Z" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a blank assessment before the database call", async () => {
    const tx = txWith([]);
    await expect(
      recordFollowupDoctorAssessment(tx, { ...base, assessmentText: "   " }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(recordFollowupDoctorAssessment(tx, base)).rejects.toThrow(
      "record_followup_doctor_assessment failed.",
    );
  });
});

describe("getFollowupDoctorAssessment", () => {
  it("returns null when no assessment exists", async () => {
    const tx = txWith([]);
    const row = await getFollowupDoctorAssessment(tx, { ...session, followupVisitId: visitId });
    expect(row).toBeNull();
  });

  it("returns the mapped assessment row", async () => {
    const tx = txWith([
      {
        followup_doctor_assessment_id: assessmentId,
        followup_visit_id: visitId,
        assessment_text: "Healing as expected.",
        recommendations: "Continue aftercare.",
        limitations: "Single checkpoint review.",
        next_checkpoint_config_id: null,
        next_followup_visit_schedule_id: null,
        report_draft_id: "88888888-8888-4888-8888-888888888888",
        revision: 1,
        created_at: "2026-12-15T09:00:00.000Z",
      },
    ]);
    const row = await getFollowupDoctorAssessment(tx, { ...session, followupVisitId: visitId });
    expect(row?.followupDoctorAssessmentId).toBe(assessmentId);
    expect(row?.reportDraftId).toBe("88888888-8888-4888-8888-888888888888");
  });
});

describe("getFollowupTimeline", () => {
  it("returns events in time order with explicit kinds", async () => {
    const tx = txWith([
      {
        event_kind: "schedule",
        event_at: "2026-12-01T09:00:00.000Z",
        schedule_id: "55555555-5555-4555-8555-555555555555",
        visit_id: null,
        assessment_id: null,
        status_label: "completed",
        note: "",
      },
      {
        event_kind: "visit",
        event_at: "2026-12-14T09:00:00.000Z",
        schedule_id: "55555555-5555-4555-8555-555555555555",
        visit_id: visitId,
        assessment_id: null,
        status_label: "completed",
        note: "No pain.",
      },
      {
        event_kind: "doctor_assessment",
        event_at: "2026-12-15T09:00:00.000Z",
        schedule_id: null,
        visit_id: visitId,
        assessment_id: assessmentId,
        status_label: "recorded",
        note: "Healing as expected.",
      },
    ]);
    const events = await getFollowupTimeline(tx, {
      ...session,
      patientId: "99999999-9999-4999-8999-999999999999",
    });
    expect(events).toHaveLength(3);
    expect(events.map((event) => event.eventKind)).toEqual([
      "schedule",
      "visit",
      "doctor_assessment",
    ]);
  });

  it("rejects an unknown event kind from the database", async () => {
    const tx = txWith([{ event_kind: "prophecy" }]);
    await expect(
      getFollowupTimeline(tx, { ...session, patientId: "99999999-9999-4999-8999-999999999999" }),
    ).rejects.toThrow("unknown event kind");
  });
});
