/**
 * SCAN-004 — realtime scan session/capture event contract (transport-agnostic).
 *
 * This module is deliberately CLIENT-SAFE: it has no `server-only` import and
 * no Node builtins, so browser components may import it via the
 * `@graftvision/database/scan-realtime-contract` subpath. It defines:
 *
 * - Scoped channel naming: `scan.{clinicId}.{scanSessionId}` — one channel per
 *   clinic + scan session. There are no global or clinic-wide broadcast
 *   channels; every subscription is bound to the exact session the user may
 *   see, and the channel name itself carries the clinic binding so a
 *   mismatched subscription is rejected before any event is processed.
 * - The event envelope: opaque event ID (dedupe key), schema version,
 *   clinic/session context, resource reference, event type, monotonic
 *   per-session sequence, occurrence time, actor class, and a minimal payload
 *   restricted to an explicit key allowlist. Payloads carry session/media
 *   references only — never diagnoses, patient lists, medical history, or
 *   other clinical content (see `SCAN_REALTIME_PAYLOAD_KEYS`).
 * - Dedupe and sequence tracking helpers: consumers dedupe by event ID and
 *   order by the per-session sequence; a sequence gap must trigger an
 *   authorised state refresh (reconcile against server state), per API_SPEC
 *   §36 and SYSTEM_ARCHITECTURE §19.
 * - The connection acknowledgement protocol: the client connects with a
 *   connection ID and its last seen sequence; the server acknowledges the
 *   join with the current head sequence so the client can request missed
 *   events from the outbox instead of replaying history.
 *
 * The actual managed transport (Supabase Realtime) is selected but not yet
 * active in the local stack; this contract is the product-owned envelope that
 * any transport (Realtime, the outbox polling transport in
 * `apps/web/src/lib/scan-realtime.ts`, or the future gateway) must honour.
 */

export class ScanRealtimeContractError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "ScanRealtimeContractError";
  }
}

export const SCAN_REALTIME_SCHEMA_VERSION = 1 as const;

/**
 * Event vocabulary. Lifecycle events mirror the scan session lifecycle;
 * capture events mirror the guided capture flow; upload events mirror the
 * media authorisation/registration pipeline; quality events mirror the
 * technical quality gate. `scan.upload.progress` is coarse progress only
 * (percentage + stage) — never byte counts that could fingerprint content.
 */
export const SCAN_REALTIME_EVENT_TYPES = [
  "scan.session.created",
  "scan.session.paired",
  "scan.session.completed",
  "scan.session.expired",
  "scan.session.revoked",
  "scan.capture.step_completed",
  "scan.capture.step_retaken",
  "scan.capture.review_ready",
  "scan.capture.completed",
  "scan.upload.authorized",
  "scan.upload.progress",
  "scan.upload.completed",
  "scan.quality.saved",
  "scan.quality.retake_requested",
  "scan.quality.overridden",
] as const;

export type ScanRealtimeEventType = (typeof SCAN_REALTIME_EVENT_TYPES)[number];

const scanRealtimeEventTypeSet = new Set<string>(SCAN_REALTIME_EVENT_TYPES);

export const SCAN_REALTIME_RESOURCE_TYPES = [
  "scan_session",
  "scan_capture_step",
  "scan_capture_asset",
] as const;

export type ScanRealtimeResourceType = (typeof SCAN_REALTIME_RESOURCE_TYPES)[number];

const scanRealtimeResourceTypeSet = new Set<string>(SCAN_REALTIME_RESOURCE_TYPES);

export const SCAN_REALTIME_ACTOR_CLASSES = ["laptop", "device", "system"] as const;

export type ScanRealtimeActorClass = (typeof SCAN_REALTIME_ACTOR_CLASSES)[number];

const scanRealtimeActorClassSet = new Set<string>(SCAN_REALTIME_ACTOR_CLASSES);

/**
 * Payload key allowlist. Payloads carry operational references and counters
 * only. Nothing here can express a diagnosis, a patient list, medical history,
 * or any other clinical content — the server enforces the same allowlist in
 * the migration check constraint, so a client can never widen it.
 */
export const SCAN_REALTIME_PAYLOAD_KEYS = [
  "status",
  "step_code",
  "asset_id",
  "capture_revision",
  "capture_status",
  "progress_percentage",
  "progress_stage",
  "quality_state",
  "reason_code",
  "retake_count",
  "completed_step_count",
  "connection_id",
] as const;

const scanRealtimePayloadKeySet = new Set<string>(SCAN_REALTIME_PAYLOAD_KEYS);

export type ScanRealtimePayload = Readonly<Record<string, unknown>>;

export interface ScanRealtimeEvent {
  readonly id: string;
  readonly schemaVersion: typeof SCAN_REALTIME_SCHEMA_VERSION;
  readonly channel: string;
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly resource: { readonly type: ScanRealtimeResourceType; readonly id: string };
  readonly eventType: ScanRealtimeEventType;
  readonly sequence: number;
  readonly occurredAt: string;
  readonly actorClass: ScanRealtimeActorClass;
  readonly payload: ScanRealtimePayload;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (typeof value !== "string" || !uuidPattern.test(value)) {
    throw new ScanRealtimeContractError(`${name} must be a UUID.`);
  }
}

/**
 * Channel naming: `scan.{clinicId}.{scanSessionId}`. Exactly one channel per
 * clinic + scan session; no global broadcasts, no clinic-wide fan-out, no
 * patient-wide topics. The initiating laptop and the paired phone join only
 * this channel.
 */
export function buildScanRealtimeChannel(clinicId: string, scanSessionId: string): string {
  assertUuid(clinicId, "clinicId");
  assertUuid(scanSessionId, "scanSessionId");
  return `scan.${clinicId}.${scanSessionId}`;
}

export function parseScanRealtimeChannel(channel: unknown): {
  readonly clinicId: string;
  readonly scanSessionId: string;
} {
  if (typeof channel !== "string") {
    throw new ScanRealtimeContractError("Channel must be a string.");
  }
  const match = /^scan\.([0-9a-f-]{36})\.([0-9a-f-]{36})$/iu.exec(channel);
  if (!match) {
    throw new ScanRealtimeContractError(
      "Channel must be scoped as scan.{clinicId}.{scanSessionId}; global or wildcard channels are forbidden.",
    );
  }
  const clinicId = match[1];
  const scanSessionId = match[2];
  if (clinicId === undefined || scanSessionId === undefined) {
    throw new ScanRealtimeContractError(
      "Channel must be scoped as scan.{clinicId}.{scanSessionId}; global or wildcard channels are forbidden.",
    );
  }
  assertUuid(clinicId, "clinicId");
  assertUuid(scanSessionId, "scanSessionId");
  return { clinicId, scanSessionId };
}

/** Verifies the channel is the exact scoped channel for this clinic + session. */
export function assertScanRealtimeChannelBinding(
  channel: string,
  clinicId: string,
  scanSessionId: string,
): void {
  const parsed = parseScanRealtimeChannel(channel);
  if (parsed.clinicId !== clinicId || parsed.scanSessionId !== scanSessionId) {
    throw new ScanRealtimeContractError(
      "Channel binding mismatch: the subscription is not authorised for this clinic and scan session.",
    );
  }
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function validateScanRealtimePayload(payload: unknown): ScanRealtimePayload {
  if (!isPlainObject(payload)) {
    throw new ScanRealtimeContractError("Event payload must be an object.");
  }
  for (const key of Object.keys(payload)) {
    if (!scanRealtimePayloadKeySet.has(key)) {
      throw new ScanRealtimeContractError(
        `Event payload key "${key}" is not allowed; payloads carry operational references only.`,
      );
    }
  }
  return payload;
}

/** Constructs a contract-conformant event envelope from its parts. */
export function buildScanRealtimeEvent(input: {
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly resource: { readonly type: ScanRealtimeResourceType; readonly id: string };
  readonly eventType: ScanRealtimeEventType;
  readonly sequence: number;
  readonly actorClass: ScanRealtimeActorClass;
  readonly payload?: ScanRealtimePayload;
  readonly eventId: string;
  readonly occurredAt: string;
}): ScanRealtimeEvent {
  assertUuid(input.eventId, "eventId");
  assertUuid(input.clinicId, "clinicId");
  assertUuid(input.scanSessionId, "scanSessionId");
  assertUuid(input.resource.id, "resource.id");
  if (!scanRealtimeEventTypeSet.has(input.eventType)) {
    throw new ScanRealtimeContractError(`Unknown scan realtime event type: ${input.eventType}.`);
  }
  if (!scanRealtimeResourceTypeSet.has(input.resource.type)) {
    throw new ScanRealtimeContractError(
      `Unknown scan realtime resource type: ${input.resource.type}.`,
    );
  }
  if (!scanRealtimeActorClassSet.has(input.actorClass)) {
    throw new ScanRealtimeContractError(`Unknown scan realtime actor class: ${input.actorClass}.`);
  }
  if (!Number.isInteger(input.sequence) || input.sequence < 1) {
    throw new ScanRealtimeContractError("Event sequence must be a positive integer.");
  }
  if (Number.isNaN(Date.parse(input.occurredAt))) {
    throw new ScanRealtimeContractError("Event occurredAt must be an ISO timestamp.");
  }
  const payload = validateScanRealtimePayload(input.payload ?? {});
  return {
    actorClass: input.actorClass,
    channel: buildScanRealtimeChannel(input.clinicId, input.scanSessionId),
    clinicId: input.clinicId,
    eventType: input.eventType,
    id: input.eventId,
    occurredAt: input.occurredAt,
    payload,
    resource: { id: input.resource.id, type: input.resource.type },
    scanSessionId: input.scanSessionId,
    schemaVersion: SCAN_REALTIME_SCHEMA_VERSION,
    sequence: input.sequence,
  };
}

/** Strictly validates an inbound envelope; rejects anything non-conformant. */
export function parseScanRealtimeEvent(value: unknown): ScanRealtimeEvent {
  if (!isPlainObject(value)) {
    throw new ScanRealtimeContractError("Event must be an object.");
  }
  const eventType = value.eventType;
  const resourceType = isPlainObject(value.resource) ? value.resource.type : undefined;
  const actorClass = value.actorClass;
  const resource = value.resource;
  if (
    typeof value.id !== "string" ||
    value.schemaVersion !== SCAN_REALTIME_SCHEMA_VERSION ||
    typeof value.channel !== "string" ||
    typeof value.clinicId !== "string" ||
    typeof value.scanSessionId !== "string" ||
    !isPlainObject(resource) ||
    typeof resource.id !== "string" ||
    typeof eventType !== "string" ||
    typeof resourceType !== "string" ||
    typeof actorClass !== "string" ||
    typeof value.sequence !== "number" ||
    typeof value.occurredAt !== "string"
  ) {
    throw new ScanRealtimeContractError("Event envelope is malformed.");
  }
  return buildScanRealtimeEvent({
    actorClass: actorClass as ScanRealtimeActorClass,
    clinicId: value.clinicId,
    eventId: value.id,
    eventType: eventType as ScanRealtimeEventType,
    occurredAt: value.occurredAt,
    ...(value.payload === undefined ? {} : { payload: value.payload as ScanRealtimePayload }),
    resource: { id: resource.id, type: resourceType as ScanRealtimeResourceType },
    scanSessionId: value.scanSessionId,
    sequence: value.sequence,
  });
}

/**
 * Dedupe registry: consumers deduplicate by the opaque event ID. Bounded so a
 * long-lived subscription cannot grow without limit; when the bound is
 * exceeded the oldest entry is evicted (a replayed event is re-processed
 * rather than dropped — dedupe is a courtesy, the server remains
 * authoritative).
 */
export function createScanRealtimeDedupe(maxSize = 1000): {
  readonly shouldProcess: (eventId: string) => boolean;
  readonly size: () => number;
} {
  if (!Number.isInteger(maxSize) || maxSize < 1) {
    throw new ScanRealtimeContractError("Dedupe maxSize must be a positive integer.");
  }
  const seen = new Set<string>();
  return {
    shouldProcess(eventId: string): boolean {
      if (seen.has(eventId)) return false;
      if (seen.size >= maxSize) {
        const oldest = seen.values().next().value;
        if (oldest !== undefined) seen.delete(oldest);
      }
      seen.add(eventId);
      return true;
    },
    size(): number {
      return seen.size;
    },
  };
}

export type ScanRealtimeSequenceOutcome = "next" | "replay" | "gap";

/**
 * Per-session sequence tracker. Ordering is guaranteed only where the
 * per-session sequence is enforced, so clients must tolerate delayed or
 * repeated events:
 * - `next`: expected sequence (last + 1, or 1 for the first event) — process.
 * - `replay`: sequence at or below the last seen — already consumed, drop.
 * - `gap`: sequence beyond last + 1 — a transport loss; the consumer MUST
 *   run an authorised state refresh (read the outbox from the last sequence)
 *   instead of processing the event out of order.
 */
export function createScanRealtimeSequenceTracker(): {
  readonly observe: (sequence: number) => ScanRealtimeSequenceOutcome;
  readonly lastSequence: () => number;
  readonly reset: () => void;
} {
  let last = 0;
  return {
    observe(sequence: number): ScanRealtimeSequenceOutcome {
      if (!Number.isInteger(sequence) || sequence < 1) {
        throw new ScanRealtimeContractError("Observed sequence must be a positive integer.");
      }
      if (sequence === last + 1) {
        last = sequence;
        return "next";
      }
      if (sequence <= last) return "replay";
      return "gap";
    },
    lastSequence(): number {
      return last;
    },
    reset(): void {
      last = 0;
    },
  };
}

export const SCAN_REALTIME_DEVICE_ROLES = ["laptop", "device"] as const;

export type ScanRealtimeDeviceRole = (typeof SCAN_REALTIME_DEVICE_ROLES)[number];

const scanRealtimeDeviceRoleSet = new Set<string>(SCAN_REALTIME_DEVICE_ROLES);

/**
 * Connection acknowledgement: when a client joins (or rejoins) the scoped
 * channel it presents its connection ID and the last sequence it consumed;
 * the server records the acknowledgement (monotonic per device role) and
 * replies with the current head sequence so the client can reconcile the gap
 * from the outbox instead of replaying history.
 */
export interface ScanRealtimeConnectionAck {
  readonly scanSessionId: string;
  readonly clinicId: string;
  readonly connectionId: string;
  readonly deviceRole: ScanRealtimeDeviceRole;
  readonly lastSeenSequence: number;
  readonly currentSequence: number;
  readonly acknowledgedAt: string;
}

export function buildScanRealtimeConnectionAck(input: {
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly connectionId: string;
  readonly deviceRole: ScanRealtimeDeviceRole;
  readonly lastSeenSequence: number;
  readonly currentSequence: number;
  readonly acknowledgedAt: string;
}): ScanRealtimeConnectionAck {
  assertUuid(input.clinicId, "clinicId");
  assertUuid(input.scanSessionId, "scanSessionId");
  assertUuid(input.connectionId, "connectionId");
  if (!scanRealtimeDeviceRoleSet.has(input.deviceRole)) {
    throw new ScanRealtimeContractError(`Unknown scan realtime device role: ${input.deviceRole}.`);
  }
  for (const [name, value] of [
    ["lastSeenSequence", input.lastSeenSequence],
    ["currentSequence", input.currentSequence],
  ] as const) {
    if (!Number.isInteger(value) || value < 0) {
      throw new ScanRealtimeContractError(`${name} must be a non-negative integer.`);
    }
  }
  if (input.lastSeenSequence > input.currentSequence) {
    throw new ScanRealtimeContractError(
      "Connection acknowledgement cannot claim a sequence beyond the current head.",
    );
  }
  if (Number.isNaN(Date.parse(input.acknowledgedAt))) {
    throw new ScanRealtimeContractError("acknowledgedAt must be an ISO timestamp.");
  }
  return {
    acknowledgedAt: input.acknowledgedAt,
    clinicId: input.clinicId,
    connectionId: input.connectionId,
    currentSequence: input.currentSequence,
    deviceRole: input.deviceRole,
    lastSeenSequence: input.lastSeenSequence,
    scanSessionId: input.scanSessionId,
  };
}

export function parseScanRealtimeConnectionAck(value: unknown): ScanRealtimeConnectionAck {
  if (!isPlainObject(value)) {
    throw new ScanRealtimeContractError("Connection acknowledgement must be an object.");
  }
  const {
    clinicId,
    scanSessionId,
    connectionId,
    deviceRole,
    lastSeenSequence,
    currentSequence,
    acknowledgedAt,
  } = value;
  if (
    typeof clinicId !== "string" ||
    typeof scanSessionId !== "string" ||
    typeof connectionId !== "string" ||
    typeof deviceRole !== "string" ||
    typeof lastSeenSequence !== "number" ||
    typeof currentSequence !== "number" ||
    typeof acknowledgedAt !== "string"
  ) {
    throw new ScanRealtimeContractError("Connection acknowledgement is malformed.");
  }
  return buildScanRealtimeConnectionAck({
    acknowledgedAt,
    clinicId,
    connectionId,
    currentSequence,
    deviceRole: deviceRole as ScanRealtimeDeviceRole,
    lastSeenSequence,
    scanSessionId,
  });
}
