import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "./server";

export * from "./scan-realtime-contract";

import type { ScanRealtimeActorClass, ScanRealtimeEventType } from "./scan-realtime-contract";
import type { ScanSessionContext } from "./scan-session";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

function assertContext(context: ScanSessionContext): void {
  assertUuid(context.applicationSessionId, "applicationSessionId");
  assertUuid(context.providerIdentityId, "providerIdentityId");
}

export interface ScanRealtimeEventProjection {
  readonly channel: string;
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly eventId: string;
  readonly eventType: ScanRealtimeEventType;
  readonly sequence: number;
  readonly resourceType: "scan_session" | "scan_capture_step" | "scan_capture_asset";
  readonly resourceId: string;
  readonly actorClass: ScanRealtimeActorClass;
  readonly payload: Readonly<Record<string, unknown>>;
  readonly occurredAt: Date;
}

/**
 * Emits a scan realtime event into the tenant-scoped outbox with the next
 * monotonic per-session sequence number. The server is the only publisher:
 * trusted server code calls this after a lifecycle, capture, upload, or
 * quality mutation; the managed transport (when active) fans the envelope out
 * from the outbox. Payloads must stay within the contract's key allowlist and
 * carry session/media references only — never clinical content.
 */
export async function publishScanRealtimeEvent(
  transaction: TenantTransaction,
  input: ScanSessionContext & {
    readonly scanSessionId: string;
    readonly eventType: ScanRealtimeEventType;
    readonly resourceType: "scan_session" | "scan_capture_step" | "scan_capture_asset";
    readonly resourceId: string;
    readonly actorClass: ScanRealtimeActorClass;
    readonly payload: Readonly<Record<string, unknown>>;
    readonly idempotencyKey: string;
  },
): Promise<{ readonly eventId: string; readonly sequence: number; readonly isNew: boolean }> {
  assertContext(input);
  assertUuid(input.scanSessionId, "scanSessionId");
  assertUuid(input.resourceId, "resourceId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  const result = await transaction.query<{
    readonly event_id: string;
    readonly sequence_number: number;
    readonly is_new: boolean;
  }>(
    "select * from graftvision_private.publish_scan_realtime_event($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::uuid,$7::text,$8::jsonb,$9::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.scanSessionId,
      input.eventType,
      input.resourceType,
      input.resourceId,
      input.actorClass,
      JSON.stringify(input.payload),
      input.idempotencyKey,
    ],
  );
  const row = result.rows[0];
  if (!row || !uuidPattern.test(row.event_id) || !Number.isInteger(row.sequence_number)) {
    throw new DatabaseBoundaryError("Scan realtime event publish failed.");
  }
  return { eventId: row.event_id, sequence: row.sequence_number, isNew: row.is_new };
}

/**
 * Connection acknowledgement: records how far a device role (laptop / paired
 * phone) has consumed the session outbox. Progress is monotonic and bounded by
 * the last emitted sequence; the server answers with the current head
 * sequence so the client can reconcile any gap from the outbox.
 */
export async function acknowledgeScanRealtimeSession(
  transaction: TenantTransaction,
  input: ScanSessionContext & {
    readonly scanSessionId: string;
    readonly deviceRole: "laptop" | "device";
    readonly connectionId: string;
    readonly lastSeenSequence: number;
  },
): Promise<{
  readonly scanSessionId: string;
  readonly acknowledgedSequence: number;
  readonly currentSequence: number;
}> {
  assertContext(input);
  assertUuid(input.scanSessionId, "scanSessionId");
  assertUuid(input.connectionId, "connectionId");
  if (input.deviceRole !== "laptop" && input.deviceRole !== "device") {
    throw new DatabaseBoundaryError("deviceRole is invalid.");
  }
  if (!Number.isInteger(input.lastSeenSequence) || input.lastSeenSequence < 0) {
    throw new DatabaseBoundaryError("lastSeenSequence must be a non-negative integer.");
  }
  const result = await transaction.query<{
    readonly scan_session_id: string;
    readonly acknowledged_sequence: number;
    readonly current_sequence: number;
  }>(
    "select * from graftvision_private.acknowledge_scan_realtime_session($1::uuid,$2::uuid,$3::uuid,$4::text,$5::uuid,$6::bigint)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.scanSessionId,
      input.deviceRole,
      input.connectionId,
      input.lastSeenSequence,
    ],
  );
  const row = result.rows[0];
  if (!row || !uuidPattern.test(row.scan_session_id)) {
    throw new DatabaseBoundaryError("Scan realtime acknowledgement failed.");
  }
  return {
    acknowledgedSequence: row.acknowledged_sequence,
    currentSequence: row.current_sequence,
    scanSessionId: row.scan_session_id,
  };
}

/**
 * Gap reconciliation: reads outbox events after the given sequence in order.
 * Used on reconnect after a gap or a missed acknowledgement so the client
 * reconciles against server state instead of processing stale history.
 */
export async function readScanRealtimeOutbox(
  transaction: TenantTransaction,
  input: ScanSessionContext & {
    readonly scanSessionId: string;
    readonly fromSequence: number;
    readonly limit?: number;
  },
): Promise<readonly ScanRealtimeEventProjection[]> {
  assertContext(input);
  assertUuid(input.scanSessionId, "scanSessionId");
  if (!Number.isInteger(input.fromSequence) || input.fromSequence < 0) {
    throw new DatabaseBoundaryError("fromSequence must be a non-negative integer.");
  }
  const limit = input.limit ?? 100;
  if (!Number.isInteger(limit) || limit < 1 || limit > 200) {
    throw new DatabaseBoundaryError("limit must be between 1 and 200.");
  }
  const result = await transaction.query<{
    readonly channel: string;
    readonly clinic_id: string;
    readonly scan_session_id: string;
    readonly event_id: string;
    readonly event_type: string;
    readonly sequence_number: number;
    readonly resource_type: string;
    readonly resource_id: string;
    readonly actor_class: string;
    readonly payload: Readonly<Record<string, unknown>>;
    readonly occurred_at: Date;
  }>(
    "select * from graftvision_private.read_scan_realtime_outbox($1::uuid,$2::uuid,$3::uuid,$4::bigint,$5::integer)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.scanSessionId,
      input.fromSequence,
      limit,
    ],
  );
  return result.rows.map((row) => ({
    actorClass: row.actor_class as ScanRealtimeActorClass,
    channel: row.channel,
    clinicId: row.clinic_id,
    eventId: row.event_id,
    eventType: row.event_type as ScanRealtimeEventType,
    occurredAt: row.occurred_at,
    payload: row.payload,
    resourceId: row.resource_id,
    resourceType: row.resource_type as ScanRealtimeEventProjection["resourceType"],
    scanSessionId: row.scan_session_id,
    sequence: row.sequence_number,
  }));
}

/**
 * Join-time authorisation: verifies the caller may subscribe to this session's
 * channel and returns the clinic binding plus the current head sequence. The
 * client must use the returned channel (never a guessed or global one) and
 * may request outbox events from its last seen sequence to reconcile.
 */
export async function authoriseScanRealtimeChannel(
  transaction: TenantTransaction,
  input: ScanSessionContext & { readonly scanSessionId: string },
): Promise<{
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly channel: string;
  readonly currentSequence: number;
}> {
  assertContext(input);
  assertUuid(input.scanSessionId, "scanSessionId");
  const result = await transaction.query<{
    readonly clinic_id: string;
    readonly scan_session_id: string;
    readonly channel: string;
    readonly current_sequence: number;
  }>(
    "select * from graftvision_private.authorise_scan_realtime_channel($1::uuid,$2::uuid,$3::uuid)",
    [input.applicationSessionId, input.providerIdentityId, input.scanSessionId],
  );
  const row = result.rows[0];
  if (!row || !uuidPattern.test(row.clinic_id) || !uuidPattern.test(row.scan_session_id)) {
    throw new DatabaseBoundaryError("Scan realtime channel authorisation failed.");
  }
  return {
    channel: row.channel,
    clinicId: row.clinic_id,
    currentSequence: row.current_sequence,
    scanSessionId: row.scan_session_id,
  };
}
