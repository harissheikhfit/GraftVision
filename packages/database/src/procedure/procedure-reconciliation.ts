import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PROC-003 — server-only boundary over reconciliation: the usable/difference
 * equation is computed in SQL from live count events and the pinned approved
 * plan; a doctor-signed exception is the only path that closes a mismatched
 * procedure, and it is fully audited.
 */

export type ReconcileState = "balanced" | "review" | "exception";

export interface ReconciliationResult {
  reconciliationId: string;
  version: number;
  plannedTotal: number;
  extractedTotal: number;
  discardedTotal: number;
  usableTotal: number;
  implantedTotal: number;
  difference: number;
  reconcileState: ReconcileState;
}

export interface SignReconciliationExceptionInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  /** Mandatory 1-1000 char doctor reason. Enforced in SQL too. */
  reason: string;
  idempotencyKey: string;
}

export interface SignReconciliationExceptionResult {
  reconciliationId: string;
  version: number;
  reconcileState: ReconcileState;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

export async function reconcileProcedureCounts(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    procedureRecordId: string;
  },
): Promise<ReconciliationResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");

  try {
    const { rows } = await tx.query<{
      reconciliation_id: string;
      version: number;
      planned_total: number;
      extracted_total: number;
      discarded_total: number;
      usable_total: number;
      implanted_total: number;
      difference: number;
      reconcile_state: ReconcileState;
    }>(
      "select * from graftvision_private.reconcile_procedure_counts($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.procedureRecordId],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("reconcile_procedure_counts returned no row.");
    return {
      reconciliationId: row.reconciliation_id,
      version: row.version,
      plannedTotal: row.planned_total,
      extractedTotal: row.extracted_total,
      discardedTotal: row.discarded_total,
      usableTotal: row.usable_total,
      implantedTotal: row.implanted_total,
      difference: row.difference,
      reconcileState: row.reconcile_state,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("reconcile_procedure_counts failed.");
  }
}

export async function signReconciliationException(
  tx: TenantTransaction,
  input: SignReconciliationExceptionInput,
): Promise<SignReconciliationExceptionResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (input.reason.trim().length === 0 || input.reason.length > 1000) {
    throw new DatabaseBoundaryError("reason must be 1-1000 characters.");
  }

  try {
    const { rows } = await tx.query<{
      reconciliation_id: string;
      version: number;
      reconcile_state: ReconcileState;
    }>(
      "select * from graftvision_private.sign_reconciliation_exception($1::uuid, $2::uuid, $3::uuid, $4::text, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.reason,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("sign_reconciliation_exception returned no row.");
    return {
      reconciliationId: row.reconciliation_id,
      version: row.version,
      reconcileState: row.reconcile_state,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("sign_reconciliation_exception failed.");
  }
}
