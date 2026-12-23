import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * FOLLOW-003 — server-only boundary over the doctor assessment domain:
 * doctor-only clinical assessments on completed follow-up visits
 * (FOLLOW-PERM-005; staff cannot write the doctor assessment), optional
 * next follow-up scheduling, optional link to one draft (unapproved)
 * report (report approval stays in the report domain), and a patient
 * follow-up timeline read.
 */

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const maxAssessmentLength = 8000;
const maxNoteLength = 4000;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertAssessmentText(
  value: string | null | undefined,
  name: string,
  required: boolean,
): void {
  if (value == null) {
    if (required) throw new DatabaseBoundaryError(`${name} is required.`);
    return;
  }
  const max = name === "assessmentText" ? maxAssessmentLength : maxNoteLength;
  if (value.trim().length === 0 || value.length > max) {
    throw new DatabaseBoundaryError(`${name} must be 1-${max} non-blank characters.`);
  }
}

export interface RecordDoctorAssessmentInput {
  applicationSessionId: string;
  providerIdentityId: string;
  followupVisitId: string;
  assessmentText: string;
  recommendations?: string | null;
  limitations?: string | null;
  nextCheckpointConfigId?: string | null;
  nextScheduledFor?: string | null;
  nextClinicTimezone?: string | null;
  reportDraftId?: string | null;
  expectedRevision?: number | null;
  idempotencyKey: string;
}

export interface DoctorAssessmentResult {
  followupDoctorAssessmentId: string;
  nextFollowupVisitScheduleId: string | null;
  revision: number;
  isNew: boolean;
}

export interface DoctorAssessmentRow {
  followupDoctorAssessmentId: string;
  followupVisitId: string;
  assessmentText: string;
  recommendations: string | null;
  limitations: string | null;
  nextCheckpointConfigId: string | null;
  nextFollowupVisitScheduleId: string | null;
  reportDraftId: string | null;
  revision: number;
  createdAt: string;
}

export interface FollowupTimelineEvent {
  eventKind: "schedule" | "visit" | "doctor_assessment";
  eventAt: string;
  scheduleId: string | null;
  visitId: string | null;
  assessmentId: string | null;
  statusLabel: string;
  note: string;
}

const timelineKinds = ["schedule", "visit", "doctor_assessment"] as const;

export async function recordFollowupDoctorAssessment(
  tx: TenantTransaction,
  input: RecordDoctorAssessmentInput,
): Promise<DoctorAssessmentResult> {
  assertSession(input);
  assertUuid(input.followupVisitId, "followupVisitId");
  assertAssessmentText(input.assessmentText, "assessmentText", true);
  assertAssessmentText(input.recommendations, "recommendations", false);
  assertAssessmentText(input.limitations, "limitations", false);
  if (input.nextCheckpointConfigId != null) {
    assertUuid(input.nextCheckpointConfigId, "nextCheckpointConfigId");
  }
  if (input.nextScheduledFor == null || input.nextClinicTimezone == null) {
    if (input.nextScheduledFor != null || input.nextClinicTimezone != null) {
      throw new DatabaseBoundaryError(
        "nextScheduledFor and nextClinicTimezone must be set together.",
      );
    }
  } else {
    if (Number.isNaN(Date.parse(input.nextScheduledFor))) {
      throw new DatabaseBoundaryError("nextScheduledFor must be a valid timestamp.");
    }
    if (input.nextClinicTimezone.length === 0 || input.nextClinicTimezone.length > 64) {
      throw new DatabaseBoundaryError("nextClinicTimezone must be 1-64 characters.");
    }
  }
  if (input.reportDraftId != null) assertUuid(input.reportDraftId, "reportDraftId");
  if (
    input.expectedRevision != null &&
    (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1)
  ) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      followup_doctor_assessment_id: string;
      next_followup_visit_schedule_id: string | null;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.record_followup_doctor_assessment($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::text, $7::uuid, $8::timestamptz, $9::text, $10::uuid, $11::integer, $12::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.followupVisitId,
        input.assessmentText,
        input.recommendations ?? null,
        input.limitations ?? null,
        input.nextCheckpointConfigId ?? null,
        input.nextScheduledFor ?? null,
        input.nextClinicTimezone ?? null,
        input.reportDraftId ?? null,
        input.expectedRevision ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("record_followup_doctor_assessment returned no row.");
    return {
      followupDoctorAssessmentId: row.followup_doctor_assessment_id,
      nextFollowupVisitScheduleId: row.next_followup_visit_schedule_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("record_followup_doctor_assessment failed.");
  }
}

export async function getFollowupDoctorAssessment(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    followupVisitId: string;
  },
): Promise<DoctorAssessmentRow | null> {
  assertSession(input);
  assertUuid(input.followupVisitId, "followupVisitId");

  try {
    const { rows } = await tx.query<{
      followup_doctor_assessment_id: string;
      followup_visit_id: string;
      assessment_text: string;
      recommendations: string | null;
      limitations: string | null;
      next_checkpoint_config_id: string | null;
      next_followup_visit_schedule_id: string | null;
      report_draft_id: string | null;
      revision: number;
      created_at: string;
    }>(
      "select * from graftvision_private.get_followup_doctor_assessment($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.followupVisitId],
    );
    const row = rows[0];
    if (!row) return null;
    return {
      followupDoctorAssessmentId: row.followup_doctor_assessment_id,
      followupVisitId: row.followup_visit_id,
      assessmentText: row.assessment_text,
      recommendations: row.recommendations,
      limitations: row.limitations,
      nextCheckpointConfigId: row.next_checkpoint_config_id,
      nextFollowupVisitScheduleId: row.next_followup_visit_schedule_id,
      reportDraftId: row.report_draft_id,
      revision: row.revision,
      createdAt: row.created_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_followup_doctor_assessment failed.");
  }
}

export async function getFollowupTimeline(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    patientId: string;
  },
): Promise<FollowupTimelineEvent[]> {
  assertSession(input);
  assertUuid(input.patientId, "patientId");

  try {
    const { rows } = await tx.query<{
      event_kind: string;
      event_at: string;
      schedule_id: string | null;
      visit_id: string | null;
      assessment_id: string | null;
      status_label: string;
      note: string;
    }>("select * from graftvision_private.get_followup_timeline($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.patientId,
    ]);
    return rows.map((row) => {
      if (!timelineKinds.includes(row.event_kind as (typeof timelineKinds)[number])) {
        throw new DatabaseBoundaryError("get_followup_timeline returned an unknown event kind.");
      }
      return {
        eventKind: row.event_kind as (typeof timelineKinds)[number],
        eventAt: row.event_at,
        scheduleId: row.schedule_id,
        visitId: row.visit_id,
        assessmentId: row.assessment_id,
        statusLabel: row.status_label,
        note: row.note,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_followup_timeline failed.");
  }
}
