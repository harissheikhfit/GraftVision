import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * SECURITY-002 — Application-layer writer for the `security_signal` ledger.
 *
 * The ledger itself is service-only (RLS forced, SECURITY DEFINER recorder);
 * this is the typed boundary callers use to persist alert signals such as
 * rate-limit denials and suspected brute force. Raw client IPs must never
 * reach this writer — pass the truncated SHA-256 hash instead.
 */

export const SECURITY_SIGNAL_TYPES = [
  "rate_limit_exceeded",
  "brute_force_suspected",
  "account_enumeration_suspected",
  "share_token_probing",
  "invitation_spam_suspected",
  "bulk_export_suspected",
  "lockout_denial_attempt",
] as const;
export type SecuritySignalType = (typeof SECURITY_SIGNAL_TYPES)[number];

export interface SecuritySignalInput {
  readonly clinicId: string | null;
  readonly signalType: SecuritySignalType;
  readonly actorKey: string;
  readonly ipHash: string;
  readonly action: string;
  readonly detail: Readonly<Record<string, string | number | boolean | null>>;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const ipHashPattern = /^(unknown|withheld|[0-9a-f]{32})$/;

function assertSignalInput(input: SecuritySignalInput): void {
  if (input.clinicId !== null && !uuidPattern.test(input.clinicId)) {
    throw new DatabaseBoundaryError("clinicId must be a valid UUID or null.");
  }
  if (!SECURITY_SIGNAL_TYPES.includes(input.signalType)) {
    throw new DatabaseBoundaryError("signalType is invalid.");
  }
  if (input.actorKey.length < 1 || input.actorKey.length > 200) {
    throw new DatabaseBoundaryError("actorKey length is invalid.");
  }
  if (!ipHashPattern.test(input.ipHash)) {
    throw new DatabaseBoundaryError("ipHash must be a truncated hash or a sentinel.");
  }
  if (input.action.length < 1 || input.action.length > 120) {
    throw new DatabaseBoundaryError("action length is invalid.");
  }
}

export async function recordSecuritySignal(
  transaction: TenantTransaction,
  input: SecuritySignalInput,
): Promise<string> {
  assertSignalInput(input);
  const result = await transaction.query<{ readonly record_security_signal: string }>(
    "select graftvision_private.record_security_signal($1::uuid,$2::text,$3::text,$4::text,$5::text,$6::jsonb) as record_security_signal",
    [
      input.clinicId,
      input.signalType,
      input.actorKey,
      input.ipHash,
      input.action,
      JSON.stringify(input.detail),
    ],
  );
  const row = result.rows[0];
  if (!row) throw new DatabaseBoundaryError("Security signal was not recorded.");
  return row.record_security_signal;
}
