import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PROC-002 — server-only boundary over the append-only count event ledger:
 * recording (clinical team), doctor-only corrections (new event + mandatory
 * reason; the superseded row is never edited), and live totals. Validation
 * happens before any database call; failures map to explicit safe errors.
 */

export type CountEventKind = "extracted" | "discarded" | "implanted";
export type ExtractionType = "fue" | "fut";

export interface RecordProcedureCountInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  eventKind: CountEventKind;
  /** Required when eventKind is "extracted". */
  extractionType?: ExtractionType | null;
  /** Required when eventKind is "implanted". */
  zone?: string | null;
  quantity: number;
  idempotencyKey: string;
}

export interface RecordProcedureCountResult {
  countEventId: string;
  procedureRevision: number;
  isNew: boolean;
}

export interface CorrectProcedureCountInput {
  applicationSessionId: string;
  providerIdentityId: string;
  countEventId: string;
  correctedQuantity: number;
  /** Mandatory 1-1000 char doctor reason. Enforced in SQL too. */
  reason: string;
  idempotencyKey: string;
}

export interface ProcedureCountTotals {
  extractedFue: number;
  extractedFut: number;
  extractedTotal: number;
  discardedTotal: number;
  implantedByZone: Record<string, number>;
  implantedTotal: number;
  liveEventCount: number;
  supersededEventCount: number;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

const eventKinds: readonly CountEventKind[] = ["extracted", "discarded", "implanted"];
const extractionTypes: readonly ExtractionType[] = ["fue", "fut"];

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertQuantity(quantity: number, name: string): void {
  if (!Number.isInteger(quantity) || quantity <= 0 || quantity > 100000) {
    throw new DatabaseBoundaryError(`${name} must be an integer 1-100000.`);
  }
}

export async function recordProcedureCount(
  tx: TenantTransaction,
  input: RecordProcedureCountInput,
): Promise<RecordProcedureCountResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!eventKinds.includes(input.eventKind)) {
    throw new DatabaseBoundaryError("eventKind is invalid.");
  }
  if (
    input.eventKind === "extracted" &&
    !extractionTypes.includes(input.extractionType as ExtractionType)
  ) {
    throw new DatabaseBoundaryError("extractionType is required for extracted counts.");
  }
  if (input.eventKind === "implanted") {
    const zone = input.zone?.trim() ?? "";
    if (zone.length === 0 || zone.length > 64) {
      throw new DatabaseBoundaryError("zone is required for implanted counts (1-64 characters).");
    }
  }
  assertQuantity(input.quantity, "quantity");

  try {
    const { rows } = await tx.query<{
      count_event_id: string;
      procedure_revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.record_procedure_count($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text, $6::text, $7::integer, $8::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.eventKind,
        input.extractionType ?? null,
        input.zone?.trim() || null,
        input.quantity,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("record_procedure_count returned no row.");
    return {
      countEventId: row.count_event_id,
      procedureRevision: row.procedure_revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("record_procedure_count failed.");
  }
}

export async function correctProcedureCount(
  tx: TenantTransaction,
  input: CorrectProcedureCountInput,
): Promise<RecordProcedureCountResult> {
  assertSession(input);
  assertUuid(input.countEventId, "countEventId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertQuantity(input.correctedQuantity, "correctedQuantity");
  if (input.reason.trim().length === 0 || input.reason.length > 1000) {
    throw new DatabaseBoundaryError("reason must be 1-1000 characters.");
  }

  try {
    const { rows } = await tx.query<{
      count_event_id: string;
      procedure_revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.correct_procedure_count($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.countEventId,
        input.correctedQuantity,
        input.reason,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("correct_procedure_count returned no row.");
    return {
      countEventId: row.count_event_id,
      procedureRevision: row.procedure_revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("correct_procedure_count failed.");
  }
}

export async function getProcedureCountTotals(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    procedureRecordId: string;
  },
): Promise<ProcedureCountTotals> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");

  try {
    const { rows } = await tx.query<{
      extracted_fue: number;
      extracted_fut: number;
      extracted_total: number;
      discarded_total: number;
      implanted_by_zone: Record<string, number>;
      implanted_total: number;
      live_event_count: number;
      superseded_event_count: number;
    }>(
      "select * from graftvision_private.get_procedure_count_totals($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.procedureRecordId],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_procedure_count_totals returned no row.");
    return {
      extractedFue: row.extracted_fue,
      extractedFut: row.extracted_fut,
      extractedTotal: row.extracted_total,
      discardedTotal: row.discarded_total,
      implantedByZone: row.implanted_by_zone ?? {},
      implantedTotal: row.implanted_total,
      liveEventCount: row.live_event_count,
      supersededEventCount: row.superseded_event_count,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_procedure_count_totals failed.");
  }
}
