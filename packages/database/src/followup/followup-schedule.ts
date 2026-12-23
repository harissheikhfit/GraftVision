import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * FOLLOW-001 — server-only boundary over the follow-up schedule domain:
 * clinic-configurable checkpoint configs (clinic data, never hard-coded
 * medical rules), revision-guarded schedule/reschedule/miss/cancel
 * transitions bound to completed (Doctor-reviewed) procedure records, and a
 * read-only schedule view with server-computed overdue flags.
 */

export type FollowupScheduleStatus =
  "scheduled" | "rescheduled" | "missed" | "completed" | "cancelled";

export type FollowupScheduleKind = "scheduled" | "unscheduled";

export interface UpsertCheckpointConfigInput {
  applicationSessionId: string;
  providerIdentityId: string;
  checkpointCode: string;
  displayName: string;
  offsetDays: number;
  windowDays: number;
  sortOrder?: number;
  active?: boolean;
  expectedRevision?: number | null;
  idempotencyKey: string;
}

export interface CheckpointConfigResult {
  checkpointConfigId: string;
  revision: number;
  isNew: boolean;
}

export interface ScheduleFollowupVisitInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  checkpointConfigId?: string | null;
  scheduledFor: string;
  clinicTimezone: string;
  reason?: string | null;
  idempotencyKey: string;
}

export interface FollowupScheduleRow {
  followupVisitScheduleId: string;
  procedureRecordId: string;
  checkpointConfigId: string | null;
  checkpointCode: string | null;
  checkpointDisplayName: string | null;
  scheduleKind: FollowupScheduleKind;
  scheduleStatus: FollowupScheduleStatus;
  scheduledFor: string;
  clinicTimezone: string;
  dueAt: string;
  isOverdue: boolean;
  reason: string | null;
  revision: number;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const checkpointCodePattern = /^[a-z0-9_]{1,64}$/;

const scheduleStatuses: readonly FollowupScheduleStatus[] = [
  "scheduled",
  "rescheduled",
  "missed",
  "completed",
  "cancelled",
];

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertCheckpointCode(code: string): void {
  if (!checkpointCodePattern.test(code)) {
    throw new DatabaseBoundaryError("checkpointCode is invalid.");
  }
}

function assertDisplayName(name: string): void {
  if (!name || name.length > 120) {
    throw new DatabaseBoundaryError("displayName must be 1-120 characters.");
  }
}

function assertOffsetDays(days: number): void {
  if (!Number.isInteger(days) || days < 0 || days > 3650) {
    throw new DatabaseBoundaryError("offsetDays must be an integer 0-3650.");
  }
}

function assertWindowDays(days: number): void {
  if (!Number.isInteger(days) || days < 0 || days > 365) {
    throw new DatabaseBoundaryError("windowDays must be an integer 0-365.");
  }
}

function assertReason(reason: string | null | undefined, name: string, required: boolean): void {
  if (reason == null) {
    if (required) throw new DatabaseBoundaryError(`${name} is required.`);
    return;
  }
  if (reason.trim().length === 0 || reason.length > 1000) {
    throw new DatabaseBoundaryError(`${name} must be 1-1000 non-blank characters.`);
  }
}

function assertTimezone(timezone: string): void {
  if (!timezone || timezone.length > 64) {
    throw new DatabaseBoundaryError("clinicTimezone must be 1-64 characters.");
  }
}

export async function upsertFollowupCheckpointConfig(
  tx: TenantTransaction,
  input: UpsertCheckpointConfigInput,
): Promise<CheckpointConfigResult> {
  assertSession(input);
  assertCheckpointCode(input.checkpointCode);
  assertDisplayName(input.displayName);
  assertOffsetDays(input.offsetDays);
  assertWindowDays(input.windowDays);
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (input.sortOrder != null && !Number.isInteger(input.sortOrder)) {
    throw new DatabaseBoundaryError("sortOrder must be an integer.");
  }
  if (
    input.expectedRevision != null &&
    (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1)
  ) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }

  try {
    const { rows } = await tx.query<{
      checkpoint_config_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.upsert_followup_checkpoint_config($1::uuid, $2::uuid, $3::text, $4::text, $5::integer, $6::integer, $7::integer, $8::boolean, $9::integer, $10::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.checkpointCode,
        input.displayName,
        input.offsetDays,
        input.windowDays,
        input.sortOrder ?? 0,
        input.active ?? true,
        input.expectedRevision ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("upsert_followup_checkpoint_config returned no row.");
    return {
      checkpointConfigId: row.checkpoint_config_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("upsert_followup_checkpoint_config failed.");
  }
}

export async function scheduleFollowupVisit(
  tx: TenantTransaction,
  input: ScheduleFollowupVisitInput,
): Promise<{ followupVisitScheduleId: string; revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  if (input.checkpointConfigId != null) assertUuid(input.checkpointConfigId, "checkpointConfigId");
  if (!input.scheduledFor || Number.isNaN(Date.parse(input.scheduledFor))) {
    throw new DatabaseBoundaryError("scheduledFor must be a valid timestamp.");
  }
  assertTimezone(input.clinicTimezone);
  assertReason(input.reason, "reason", false);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      followup_visit_schedule_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.schedule_followup_visit($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::timestamptz, $6::text, $7::text, $8::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.checkpointConfigId ?? null,
        input.scheduledFor,
        input.clinicTimezone,
        input.reason ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("schedule_followup_visit returned no row.");
    return {
      followupVisitScheduleId: row.followup_visit_schedule_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("schedule_followup_visit failed.");
  }
}

export async function rescheduleFollowupVisit(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    followupVisitScheduleId: string;
    expectedRevision: number;
    newScheduledFor: string;
    reason: string;
    idempotencyKey: string;
  },
): Promise<{ revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.followupVisitScheduleId, "followupVisitScheduleId");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (!input.newScheduledFor || Number.isNaN(Date.parse(input.newScheduledFor))) {
    throw new DatabaseBoundaryError("newScheduledFor must be a valid timestamp.");
  }
  assertReason(input.reason, "reason", true);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      "select * from graftvision_private.reschedule_followup_visit($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::timestamptz, $6::text, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.followupVisitScheduleId,
        input.expectedRevision,
        input.newScheduledFor,
        input.reason,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("reschedule_followup_visit returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("reschedule_followup_visit failed.");
  }
}

export async function markFollowupVisitMissed(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    followupVisitScheduleId: string;
    expectedRevision: number;
    idempotencyKey: string;
  },
): Promise<{ revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.followupVisitScheduleId, "followupVisitScheduleId");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      "select * from graftvision_private.mark_followup_visit_missed($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.followupVisitScheduleId,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("mark_followup_visit_missed returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("mark_followup_visit_missed failed.");
  }
}

export async function cancelFollowupVisit(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    followupVisitScheduleId: string;
    expectedRevision: number;
    reason: string;
    idempotencyKey: string;
  },
): Promise<{ revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.followupVisitScheduleId, "followupVisitScheduleId");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  assertReason(input.reason, "reason", true);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      "select * from graftvision_private.cancel_followup_visit($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.followupVisitScheduleId,
        input.expectedRevision,
        input.reason,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("cancel_followup_visit returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("cancel_followup_visit failed.");
  }
}

export async function getFollowupSchedule(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    patientId: string;
  },
): Promise<FollowupScheduleRow[]> {
  assertSession(input);
  assertUuid(input.patientId, "patientId");

  try {
    const { rows } = await tx.query<{
      followup_visit_schedule_id: string;
      procedure_record_id: string;
      checkpoint_config_id: string | null;
      checkpoint_code: string | null;
      checkpoint_display_name: string | null;
      schedule_kind: FollowupScheduleKind;
      schedule_status: FollowupScheduleStatus;
      scheduled_for: string;
      clinic_timezone: string;
      due_at: string;
      is_overdue: boolean;
      reason: string | null;
      revision: number;
    }>("select * from graftvision_private.get_followup_schedule($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.patientId,
    ]);
    return rows.map((row) => {
      if (!scheduleStatuses.includes(row.schedule_status)) {
        throw new DatabaseBoundaryError("get_followup_schedule returned an unknown status.");
      }
      return {
        followupVisitScheduleId: row.followup_visit_schedule_id,
        procedureRecordId: row.procedure_record_id,
        checkpointConfigId: row.checkpoint_config_id,
        checkpointCode: row.checkpoint_code,
        checkpointDisplayName: row.checkpoint_display_name,
        scheduleKind: row.schedule_kind,
        scheduleStatus: row.schedule_status,
        scheduledFor: row.scheduled_for,
        clinicTimezone: row.clinic_timezone,
        dueAt: row.due_at,
        isOverdue: row.is_overdue,
        reason: row.reason,
        revision: row.revision,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_followup_schedule failed.");
  }
}
