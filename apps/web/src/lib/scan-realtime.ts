/**
 * SCAN-004 — client subscription helpers for the scan realtime event contract.
 *
 * The contract itself (`packages/database/src/scan-realtime-contract.ts`,
 * importable here via the client-safe `@graftvision/database/scan-realtime-contract`
 * subpath) is transport-agnostic. This module adds:
 *
 * - `ScanRealtimeTransport`: the documented transport interface. Any
 *   transport (Supabase Realtime when enabled, or the outbox polling
 *   transport below) must subscribe to exactly one scoped channel and
 *   deliver raw envelopes to the subscription.
 * - `createOutboxPollingTransport`: a contract-conformant transport backed by
 *   the server-side event outbox (`readScanRealtimeOutbox` via the
 *   `getScanRealtimeEventsAction` server action). It exists because the
 *   managed Realtime transport is selected but not yet active in the local
 *   stack; it preserves every contract guarantee (scoped channel, envelope
 *   validation, dedupe by event ID, per-session sequencing, gap-driven
 *   reconciliation) and is a drop-in replacement target for the future
 *   Supabase Realtime adapter.
 * - `createScanRealtimeSubscription`: binds a channel to one clinic +
 *   session, validates every inbound envelope, dedupes by event ID, orders
 *   by sequence, and hands sequence gaps back to the consumer for an
 *   authorised state refresh. Realtime is notification-only: it never edits
 *   state, and events carry session/media references — never clinical content.
 */

import {
  assertScanRealtimeChannelBinding,
  buildScanRealtimeEvent,
  createScanRealtimeDedupe,
  createScanRealtimeSequenceTracker,
  parseScanRealtimeEvent,
  type ScanRealtimeConnectionAck,
  type ScanRealtimeDeviceRole,
  type ScanRealtimeEvent,
} from "@graftvision/database/scan-realtime-contract";

export interface ScanRealtimeTransportHandlers {
  readonly onRawEnvelope: (raw: unknown) => void;
  readonly onConnected: () => void;
  readonly onDisconnected: () => void;
}

/**
 * Documented transport interface for the scan realtime contract. The
 * transport subscribes to exactly one scoped channel (`scan.{clinicId}.
 * {scanSessionId}` — never a global or wildcard channel) and delivers raw
 * inbound payloads; parsing, validation, dedupe, and ordering are owned by
 * `createScanRealtimeSubscription`.
 */
export interface ScanRealtimeTransport {
  readonly subscribe: (channel: string, handlers: ScanRealtimeTransportHandlers) => () => void;
}

export interface ScanRealtimeOutboxRow {
  readonly eventId: string;
  readonly eventType: string;
  readonly sequence: number;
  readonly resourceType: "scan_session" | "scan_capture_step" | "scan_capture_asset";
  readonly resourceId: string;
  readonly actorClass: "laptop" | "device" | "system";
  readonly payload: Readonly<Record<string, unknown>>;
  readonly occurredAt: string;
}

/**
 * Contract-conformant transport backed by the authoritative outbox. Polls
 * `fetchEvents(fromSequence)` and re-validates every row through the contract
 * envelope before delivery, so even this fallback honours the schema.
 */
export function createOutboxPollingTransport(options: {
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly fetchEvents: (fromSequence: number) => Promise<readonly ScanRealtimeOutboxRow[]>;
  readonly pollIntervalMs?: number;
}): ScanRealtimeTransport {
  const pollIntervalMs = options.pollIntervalMs ?? 10_000;
  return {
    subscribe(channel, handlers) {
      assertScanRealtimeChannelBinding(channel, options.clinicId, options.scanSessionId);
      let stopped = false;
      let cursor = 0;
      const poll = async () => {
        if (stopped) return;
        try {
          const rows = await options.fetchEvents(cursor);
          if (stopped) return;
          for (const row of rows) {
            const envelope = buildScanRealtimeEvent({
              actorClass: row.actorClass,
              clinicId: options.clinicId,
              eventId: row.eventId,
              eventType: row.eventType as ScanRealtimeEvent["eventType"],
              occurredAt: row.occurredAt,
              payload: row.payload,
              resource: { id: row.resourceId, type: row.resourceType },
              scanSessionId: options.scanSessionId,
              sequence: row.sequence,
            });
            handlers.onRawEnvelope(envelope);
          }
          const maxSequence = rows.reduce((max, row) => Math.max(max, row.sequence), cursor);
          cursor = Math.max(cursor, maxSequence);
          handlers.onConnected();
        } catch {
          handlers.onDisconnected();
        }
      };
      void poll();
      const timer = setInterval(() => {
        void poll();
      }, pollIntervalMs);
      // Avoid keeping the process alive for the transport in tests.
      if (typeof timer === "object" && "unref" in timer) timer.unref?.();
      return () => {
        stopped = true;
        clearInterval(timer);
      };
    },
  };
}

export interface ScanRealtimeSubscriptionOptions {
  readonly clinicId: string;
  readonly scanSessionId: string;
  readonly channel: string;
  readonly deviceRole: ScanRealtimeDeviceRole;
  readonly transport: ScanRealtimeTransport;
  readonly onEvent: (event: ScanRealtimeEvent) => void;
  /**
   * Called when a sequence gap is detected (transport loss). The consumer
   * MUST run an authorised state refresh — e.g. read the outbox from
   * `lastSequence` — instead of processing the event out of order. Realtime
   * is never the authority for state.
   */
  readonly onGap: (lastSequence: number) => void;
  readonly onConnected?: () => void;
  readonly onDisconnected?: () => void;
  /**
   * Optional connection acknowledgement sender: called with the connection
   * ID and the last seen sequence when the subscription starts and whenever
   * the consumer wants to checkpoint. The server answers with the current
   * head sequence for reconciliation.
   */
  readonly acknowledge?: (input: {
    readonly connectionId: string;
    readonly lastSeenSequence: number;
  }) => Promise<ScanRealtimeConnectionAck>;
}

export interface ScanRealtimeSubscription {
  readonly connectionId: string;
  readonly unsubscribe: () => void;
  /** Checkpoints the consumed position with the server (connection ack). */
  readonly acknowledge: () => Promise<ScanRealtimeConnectionAck | null>;
  readonly lastSequence: () => number;
}

/**
 * Subscribes to one scoped scan channel with full contract semantics:
 * channel binding validation, strict envelope parsing, dedupe by event ID,
 * and per-session sequence tracking. Malformed or mis-scoped envelopes are
 * dropped without affecting the subscription; replays are dropped silently.
 */
export function createScanRealtimeSubscription(
  options: ScanRealtimeSubscriptionOptions,
): ScanRealtimeSubscription {
  assertScanRealtimeChannelBinding(options.channel, options.clinicId, options.scanSessionId);
  const connectionId =
    typeof crypto !== "undefined" && "randomUUID" in crypto
      ? crypto.randomUUID()
      : `${Date.now()}-${Math.random().toString(36).slice(2)}`;
  const dedupe = createScanRealtimeDedupe();
  const tracker = createScanRealtimeSequenceTracker();
  let stopped = false;

  const handleRaw = (raw: unknown) => {
    if (stopped) return;
    let event: ScanRealtimeEvent;
    try {
      event = parseScanRealtimeEvent(raw);
    } catch {
      // Malformed envelopes are dropped; the authorised state refresh is
      // the recovery path, never a guessed interpretation.
      return;
    }
    // The envelope must belong to this exact subscription.
    try {
      assertScanRealtimeChannelBinding(event.channel, options.clinicId, options.scanSessionId);
    } catch {
      return;
    }
    if (!dedupe.shouldProcess(event.id)) return;
    const outcome = tracker.observe(event.sequence);
    if (outcome === "replay") return;
    if (outcome === "gap") {
      options.onGap(tracker.lastSequence());
      return;
    }
    options.onEvent(event);
  };

  const unsubscribeTransport = options.transport.subscribe(options.channel, {
    onConnected: () => {
      if (!stopped) options.onConnected?.();
    },
    onDisconnected: () => {
      if (!stopped) options.onDisconnected?.();
    },
    onRawEnvelope: handleRaw,
  });

  const acknowledge = async (): Promise<ScanRealtimeConnectionAck | null> => {
    if (!options.acknowledge || stopped) return null;
    return options.acknowledge({ connectionId, lastSeenSequence: tracker.lastSequence() });
  };
  // Join-time connection acknowledgement: checkpoint immediately so the
  // server can answer with the head sequence for reconciliation.
  void acknowledge().catch(() => undefined);

  return {
    acknowledge,
    connectionId,
    lastSequence: () => tracker.lastSequence(),
    unsubscribe: () => {
      stopped = true;
      unsubscribeTransport();
    },
  };
}
