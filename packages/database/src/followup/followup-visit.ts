import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * FOLLOW-002 — server-only boundary over the follow-up visit domain:
 * draft visit capture bound to completed (Doctor-reviewed) procedure
 * records and optionally an open schedule row, descriptive donor/recipient
 * observations with clinic-validated standard images (media domain reuse),
 * and completion that moves the linked schedule row to completed.
 */

export type FollowupVisitStatus = "draft" | "completed";

const visitStatuses: readonly FollowupVisitStatus[] = ["draft", "completed"];
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const maxStandardImages = 20;
const maxTextLength = 4000;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertExpectedRevision(revision: number): void {
  if (!Number.isInteger(revision) || revision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
}

function assertObservationText(value: string | null | undefined, name: string): void {
  if (value == null) return;
  if (value.length === 0 || value.length > maxTextLength) {
    throw new DatabaseBoundaryError(`${name} must be 1-${maxTextLength} characters.`);
  }
}

function assertConditions(
  value: unknown,
): asserts value is Record<string, unknown> | null | undefined {
  if (value == null) return;
  if (typeof value !== "object" || Array.isArray(value)) {
    throw new DatabaseBoundaryError("conditions must be a JSON object.");
  }
}

export interface CreateFollowupVisitInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  followupVisitScheduleId?: string | null;
  actualAt: string;
  idempotencyKey: string;
}

export interface RecordFollowupObservationsInput {
  applicationSessionId: string;
  providerIdentityId: string;
  followupVisitId: string;
  expectedRevision: number;
  standardImageAssetIds?: string[] | null;
  donorObservations?: string | null;
  recipientObservations?: string | null;
  conditions?: Record<string, unknown> | null;
  patientReport?: string | null;
  idempotencyKey: string;
}

export interface FollowupVisitRow {
  followupVisitId: string;
  clinicId: string;
  patientId: string;
  consultationId: string;
  procedureRecordId: string;
  followupVisitScheduleId: string | null;
  actualAt: string;
  visitStatus: FollowupVisitStatus;
  standardImageAssetIds: string[];
  donorObservations: string | null;
  recipientObservations: string | null;
  conditions: Record<string, unknown> | null;
  patientReport: string | null;
  revision: number;
  createdAt: string;
}

export async function createFollowupVisit(
  tx: TenantTransaction,
  input: CreateFollowupVisitInput,
): Promise<{ followupVisitId: string; revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  if (input.followupVisitScheduleId != null) {
    assertUuid(input.followupVisitScheduleId, "followupVisitScheduleId");
  }
  if (!input.actualAt || Number.isNaN(Date.parse(input.actualAt))) {
    throw new DatabaseBoundaryError("actualAt must be a valid timestamp.");
  }
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      followup_visit_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.create_followup_visit($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::timestamptz, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.followupVisitScheduleId ?? null,
        input.actualAt,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("create_followup_visit returned no row.");
    return {
      followupVisitId: row.followup_visit_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("create_followup_visit failed.");
  }
}

export async function recordFollowupObservations(
  tx: TenantTransaction,
  input: RecordFollowupObservationsInput,
): Promise<{ revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.followupVisitId, "followupVisitId");
  assertExpectedRevision(input.expectedRevision);
  if (input.standardImageAssetIds != null) {
    if (input.standardImageAssetIds.length > maxStandardImages) {
      throw new DatabaseBoundaryError(
        `standardImageAssetIds may hold at most ${maxStandardImages} images.`,
      );
    }
    for (const assetId of input.standardImageAssetIds) {
      assertUuid(assetId, "standardImageAssetIds[]");
    }
  }
  assertObservationText(input.donorObservations, "donorObservations");
  assertObservationText(input.recipientObservations, "recipientObservations");
  assertConditions(input.conditions);
  assertObservationText(input.patientReport, "patientReport");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      "select * from graftvision_private.record_followup_observations($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::uuid[], $6::text, $7::text, $8::jsonb, $9::text, $10::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.followupVisitId,
        input.expectedRevision,
        input.standardImageAssetIds ?? null,
        input.donorObservations ?? null,
        input.recipientObservations ?? null,
        input.conditions == null ? null : JSON.stringify(input.conditions),
        input.patientReport ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("record_followup_observations returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("record_followup_observations failed.");
  }
}

export async function completeFollowupVisit(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    followupVisitId: string;
    expectedRevision: number;
    idempotencyKey: string;
  },
): Promise<{ revision: number; isNew: boolean }> {
  assertSession(input);
  assertUuid(input.followupVisitId, "followupVisitId");
  assertExpectedRevision(input.expectedRevision);
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{ revision: number; is_new: boolean }>(
      "select * from graftvision_private.complete_followup_visit($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.followupVisitId,
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("complete_followup_visit returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("complete_followup_visit failed.");
  }
}

export async function getFollowupVisit(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    followupVisitId: string;
  },
): Promise<FollowupVisitRow> {
  assertSession(input);
  assertUuid(input.followupVisitId, "followupVisitId");

  try {
    const { rows } = await tx.query<{
      followup_visit_id: string;
      clinic_id: string;
      patient_id: string;
      consultation_id: string;
      procedure_record_id: string;
      followup_visit_schedule_id: string | null;
      actual_at: string;
      visit_status: FollowupVisitStatus;
      standard_image_asset_ids: string[];
      donor_observations: string | null;
      recipient_observations: string | null;
      conditions: Record<string, unknown> | null;
      patient_report: string | null;
      revision: number;
      created_at: string;
    }>("select * from graftvision_private.get_followup_visit($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.followupVisitId,
    ]);
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_followup_visit returned no row.");
    if (!visitStatuses.includes(row.visit_status)) {
      throw new DatabaseBoundaryError("get_followup_visit returned an unknown status.");
    }
    return {
      followupVisitId: row.followup_visit_id,
      clinicId: row.clinic_id,
      patientId: row.patient_id,
      consultationId: row.consultation_id,
      procedureRecordId: row.procedure_record_id,
      followupVisitScheduleId: row.followup_visit_schedule_id,
      actualAt: row.actual_at,
      visitStatus: row.visit_status,
      standardImageAssetIds: row.standard_image_asset_ids ?? [],
      donorObservations: row.donor_observations,
      recipientObservations: row.recipient_observations,
      conditions: row.conditions,
      patientReport: row.patient_report,
      revision: row.revision,
      createdAt: row.created_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_followup_visit failed.");
  }
}
