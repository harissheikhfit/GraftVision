import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * SURGERY-003 — server-only boundary over the final surgical plan
 * approval and patient acknowledgement:
 * - The submitted final assessment is approved through the APPROVAL domain
 *   with resource type `surgery_final_assessment`, pinning the exact
 *   assessment revision. Approval decisions stay doctor-only (enforced by
 *   the approval domain).
 * - The patient acknowledgement is recorded separately, after approval, by
 *   staff who witness the patient (doctor or clinical assistant). It is
 *   only valid when the approval pins the assessment's current revision
 *   exactly — a plan changed after approval cannot be acknowledged.
 */

export const acknowledgementMethods = ["in_person", "video_call", "digital_signature"] as const;
export type AcknowledgementMethod = (typeof acknowledgementMethods)[number];

export interface AcknowledgeSurgeryPlanInput {
  applicationSessionId: string;
  providerIdentityId: string;
  approvalRequestId: string;
  method: AcknowledgementMethod;
  /** The patient's own acknowledgement statement, recorded verbatim (1-1000 chars). */
  patientStatement: string;
  idempotencyKey: string;
}

export interface AcknowledgeSurgeryPlanResult {
  acknowledgementId: string;
  revision: number;
  isNew: boolean;
}

export interface SurgeryPatientAcknowledgementView {
  acknowledgementId: string;
  approvalRequestId: string;
  acknowledgementMethod: AcknowledgementMethod;
  patientStatement: string;
  recordedBy: string;
  acknowledgedAt: string;
  revision: number;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

export async function acknowledgeSurgeryPlan(
  tx: TenantTransaction,
  input: AcknowledgeSurgeryPlanInput,
): Promise<AcknowledgeSurgeryPlanResult> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.approvalRequestId, "approvalRequestId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!acknowledgementMethods.includes(input.method)) {
    throw new DatabaseBoundaryError("method is invalid.");
  }
  const statement = input.patientStatement.trim();
  if (statement.length === 0 || input.patientStatement.length > 1000) {
    throw new DatabaseBoundaryError("patientStatement must be 1-1000 characters.");
  }

  try {
    const { rows } = await tx.query<{
      acknowledgement_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.acknowledge_surgery_plan($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.approvalRequestId,
        input.method,
        input.patientStatement,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("acknowledge_surgery_plan returned no row.");
    return { acknowledgementId: row.acknowledgement_id, revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("acknowledge_surgery_plan failed.");
  }
}

export async function isSurgeryFinalPlanReady(
  tx: TenantTransaction,
  assessmentId: string,
): Promise<boolean> {
  assertUuid(assessmentId, "assessmentId");

  try {
    const { rows } = await tx.query<{ ready: boolean }>(
      "select graftvision_private.surgery_final_plan_approved_and_acknowledged($1::uuid) as ready",
      [assessmentId],
    );
    const row = rows[0];
    if (!row)
      throw new DatabaseBoundaryError(
        "surgery_final_plan_approved_and_acknowledged returned no row.",
      );
    return row.ready;
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("surgery_final_plan_approved_and_acknowledged failed.");
  }
}

export async function getSurgeryPatientAcknowledgement(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    assessmentId: string;
  },
): Promise<SurgeryPatientAcknowledgementView> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.assessmentId, "assessmentId");

  try {
    const { rows } = await tx.query<{
      acknowledgement_id: string;
      approval_request_id: string;
      acknowledgement_method: AcknowledgementMethod;
      patient_statement: string;
      recorded_by: string;
      acknowledged_at: string;
      revision: number;
    }>(
      "select * from graftvision_private.get_surgery_patient_acknowledgement($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.assessmentId],
    );
    const row = rows[0];
    if (!row)
      throw new DatabaseBoundaryError("get_surgery_patient_acknowledgement returned no row.");
    if (!acknowledgementMethods.includes(row.acknowledgement_method)) {
      throw new DatabaseBoundaryError(
        "get_surgery_patient_acknowledgement returned an unknown method.",
      );
    }
    return {
      acknowledgementId: row.acknowledgement_id,
      approvalRequestId: row.approval_request_id,
      acknowledgementMethod: row.acknowledgement_method,
      patientStatement: row.patient_statement,
      recordedBy: row.recorded_by,
      acknowledgedAt: row.acknowledged_at,
      revision: row.revision,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_surgery_patient_acknowledgement failed.");
  }
}
