import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PROC-004 — server-only boundary over deviations and the postoperative
 * record: clinical-team deviation recording and versioned post-op drafts,
 * doctor-only finalisation (one-way), and post-op images that must reference
 * validated media assets. Validation happens before any database call.
 */

export interface RecordProcedureDeviationInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  deviationType: string;
  description: string;
}

export interface SavePostopDraftInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  /** Post-op instruction template key (1-128 chars). */
  instructionsKey: string;
  /** Pins the exact instruction template version the patient received. */
  instructionsVersion: number;
  draftPayload: Record<string, unknown>;
  /** Must reference validated media assets of this clinic. */
  mediaAssetIds?: string[];
}

export interface SavePostopDraftResult {
  postopRecordId: string;
  draftVersion: number;
}

export interface FinalisePostopResult {
  postopRecordId: string;
  finalizedAt: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertBoundedText(value: string, name: string, max: number): void {
  if (value.trim().length === 0 || value.length > max) {
    throw new DatabaseBoundaryError(`${name} must be 1-${max} characters.`);
  }
}

export async function recordProcedureDeviation(
  tx: TenantTransaction,
  input: RecordProcedureDeviationInput,
): Promise<{ deviationId: string }> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertBoundedText(input.deviationType, "deviationType", 64);
  assertBoundedText(input.description, "description", 2000);

  try {
    const { rows } = await tx.query<{ deviation_id: string }>(
      "select * from graftvision_private.record_procedure_deviation($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.deviationType,
        input.description,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("record_procedure_deviation returned no row.");
    return { deviationId: row.deviation_id };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("record_procedure_deviation failed.");
  }
}

export async function savePostopDraft(
  tx: TenantTransaction,
  input: SavePostopDraftInput,
): Promise<SavePostopDraftResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertBoundedText(input.instructionsKey, "instructionsKey", 128);
  if (!Number.isInteger(input.instructionsVersion) || input.instructionsVersion < 1) {
    throw new DatabaseBoundaryError("instructionsVersion must be a positive integer.");
  }
  if (
    !input.draftPayload ||
    typeof input.draftPayload !== "object" ||
    Array.isArray(input.draftPayload)
  ) {
    throw new DatabaseBoundaryError("draftPayload must be a JSON object.");
  }
  for (const assetId of input.mediaAssetIds ?? []) {
    assertUuid(assetId, "mediaAssetId");
  }

  try {
    const { rows } = await tx.query<{
      postop_record_id: string;
      draft_version: number;
    }>(
      "select * from graftvision_private.save_procedure_postop_draft($1::uuid, $2::uuid, $3::uuid, $4::text, $5::integer, $6::jsonb, $7::uuid[])",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.instructionsKey,
        input.instructionsVersion,
        JSON.stringify(input.draftPayload),
        input.mediaAssetIds ?? [],
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("save_procedure_postop_draft returned no row.");
    return { postopRecordId: row.postop_record_id, draftVersion: row.draft_version };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("save_procedure_postop_draft failed.");
  }
}

export async function finalisePostop(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    procedureRecordId: string;
    idempotencyKey: string;
  },
): Promise<FinalisePostopResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      postop_record_id: string;
      finalized_at: string;
    }>(
      "select * from graftvision_private.finalise_procedure_postop($1::uuid, $2::uuid, $3::uuid, $4::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("finalise_procedure_postop returned no row.");
    return { postopRecordId: row.postop_record_id, finalizedAt: row.finalized_at };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("finalise_procedure_postop failed.");
  }
}
