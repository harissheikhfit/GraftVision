import { describe, expect, it, vi } from "vitest";

import {
  buildScanRealtimeEvent,
  createScanRealtimeDedupe,
  parseScanRealtimeChannel,
  type ScanRealtimeEvent,
} from "@graftvision/database/scan-realtime-contract";

import {
  createOutboxPollingTransport,
  createScanRealtimeSubscription,
  type ScanRealtimeTransport,
} from "./scan-realtime";

const clinicId = "11111111-1111-4111-8111-111111111111";
const scanSessionId = "22222222-2222-4222-8222-222222222222";
const channel = `scan.${clinicId}.${scanSessionId}`;
const assetId = "33333333-3333-4333-8333-333333333333";

function makeEnvelope(sequence: number, eventId: string): ScanRealtimeEvent {
  return buildScanRealtimeEvent({
    actorClass: "laptop",
    clinicId,
    eventId,
    eventType: "scan.session.revoked",
    occurredAt: "2026-10-14T00:00:00.000Z",
    payload: { status: "revoked" },
    resource: { id: scanSessionId, type: "scan_session" },
    scanSessionId,
    sequence,
  });
}

/** In-memory transport the tests drive by hand. */
function fakeTransport(): {
  readonly transport: ScanRealtimeTransport;
  emit: (raw: unknown) => void;
} {
  let handler: ((raw: unknown) => void) | null = null;
  return {
    emit(raw: unknown) {
      handler?.(raw);
    },
    transport: {
      subscribe(subscribedChannel, handlers) {
        expect(subscribedChannel).toBe(channel);
        handler = handlers.onRawEnvelope;
        return () => {
          handler = null;
        };
      },
    },
  };
}

describe("createScanRealtimeSubscription", () => {
  it("rejects a channel that is not bound to this clinic and session", () => {
    const fake = fakeTransport();
    expect(() =>
      createScanRealtimeSubscription({
        channel: `scan.99999999-9999-4999-8999-999999999999.${scanSessionId}`,
        clinicId,
        deviceRole: "device",
        onEvent: vi.fn(),
        onGap: vi.fn(),
        scanSessionId,
        transport: fake.transport,
      }),
    ).toThrow();
  });

  it("delivers in-order events once and drops replays", () => {
    const fake = fakeTransport();
    const onEvent = vi.fn();
    const onGap = vi.fn();
    const subscription = createScanRealtimeSubscription({
      channel,
      clinicId,
      deviceRole: "device",
      onEvent,
      onGap,
      scanSessionId,
      transport: fake.transport,
    });
    fake.emit(makeEnvelope(1, "aaaaaaaa-0000-4000-8000-000000000001"));
    fake.emit(makeEnvelope(1, "aaaaaaaa-0000-4000-8000-000000000001"));
    fake.emit(makeEnvelope(2, "aaaaaaaa-0000-4000-8000-000000000002"));
    expect(onEvent).toHaveBeenCalledTimes(2);
    expect(onGap).not.toHaveBeenCalled();
    expect(subscription.lastSequence()).toBe(2);
    subscription.unsubscribe();
  });

  it("hands sequence gaps to onGap for an authorised refresh instead of processing out of order", () => {
    const fake = fakeTransport();
    const onEvent = vi.fn();
    const onGap = vi.fn();
    const subscription = createScanRealtimeSubscription({
      channel,
      clinicId,
      deviceRole: "device",
      onEvent,
      onGap,
      scanSessionId,
      transport: fake.transport,
    });
    fake.emit(makeEnvelope(1, "aaaaaaaa-0000-4000-8000-000000000001"));
    fake.emit(makeEnvelope(3, "aaaaaaaa-0000-4000-8000-000000000003"));
    expect(onGap).toHaveBeenCalledWith(1);
    expect(onEvent).toHaveBeenCalledTimes(1);
    // the gapped event is not consumed: filling the gap resumes cleanly
    fake.emit(makeEnvelope(2, "aaaaaaaa-0000-4000-8000-000000000002"));
    expect(onEvent).toHaveBeenCalledTimes(2);
    expect(subscription.lastSequence()).toBe(2);
    subscription.unsubscribe();
  });

  it("drops malformed and mis-scoped envelopes without breaking the subscription", () => {
    const fake = fakeTransport();
    const onEvent = vi.fn();
    const subscription = createScanRealtimeSubscription({
      channel,
      clinicId,
      deviceRole: "device",
      onEvent,
      onGap: vi.fn(),
      scanSessionId,
      transport: fake.transport,
    });
    fake.emit({ not: "an envelope" });
    fake.emit({ ...makeEnvelope(1, "aaaaaaaa-0000-4000-8000-000000000001"), sequence: 0 });
    const foreign = buildScanRealtimeEvent({
      actorClass: "laptop",
      clinicId: "99999999-9999-4999-8999-999999999999",
      eventId: "bbbbbbbb-0000-4000-8000-000000000001",
      eventType: "scan.session.revoked",
      occurredAt: "2026-10-14T00:00:00.000Z",
      payload: { status: "revoked" },
      resource: { id: scanSessionId, type: "scan_session" },
      scanSessionId,
      sequence: 1,
    });
    fake.emit(foreign);
    expect(onEvent).not.toHaveBeenCalled();
    fake.emit(makeEnvelope(1, "aaaaaaaa-0000-4000-8000-000000000001"));
    expect(onEvent).toHaveBeenCalledTimes(1);
    subscription.unsubscribe();
  });

  it("sends a connection acknowledgement on join", async () => {
    const fake = fakeTransport();
    const acknowledge = vi.fn().mockResolvedValue({
      acknowledgedAt: "2026-10-14T00:01:00.000Z",
      clinicId,
      connectionId: "cccccccc-0000-4000-8000-000000000001",
      currentSequence: 2,
      deviceRole: "device",
      lastSeenSequence: 0,
      scanSessionId,
    });
    const subscription = createScanRealtimeSubscription({
      acknowledge,
      channel,
      clinicId,
      deviceRole: "device",
      onEvent: vi.fn(),
      onGap: vi.fn(),
      scanSessionId,
      transport: fake.transport,
    });
    await vi.waitFor(() => {
      expect(acknowledge).toHaveBeenCalled();
    });
    expect(acknowledge).toHaveBeenCalledWith({
      connectionId: subscription.connectionId,
      lastSeenSequence: 0,
    });
    subscription.unsubscribe();
  });
});

describe("createOutboxPollingTransport", () => {
  it("validates the channel binding before polling", () => {
    const transport = createOutboxPollingTransport({
      clinicId,
      fetchEvents: () => Promise.resolve([]),
      pollIntervalMs: 50,
      scanSessionId,
    });
    expect(() =>
      transport.subscribe("scan.global", {
        onConnected: vi.fn(),
        onDisconnected: vi.fn(),
        onRawEnvelope: vi.fn(),
      }),
    ).toThrow();
  });

  it("polls the outbox and re-validates rows through the contract envelope", async () => {
    const fetchEvents = vi.fn().mockResolvedValue([
      {
        actorClass: "laptop",
        eventId: "aaaaaaaa-0000-4000-8000-000000000001",
        eventType: "scan.session.revoked",
        occurredAt: "2026-10-14T00:00:00.000Z",
        payload: { status: "revoked" },
        resourceId: scanSessionId,
        resourceType: "scan_session",
        sequence: 1,
      },
    ]);
    const transport = createOutboxPollingTransport({
      clinicId,
      fetchEvents,
      pollIntervalMs: 50,
      scanSessionId,
    });
    const received: unknown[] = [];
    const unsubscribe = transport.subscribe(channel, {
      onConnected: vi.fn(),
      onDisconnected: vi.fn(),
      onRawEnvelope: (raw) => received.push(raw),
    });
    await vi.waitFor(() => {
      expect(fetchEvents).toHaveBeenCalled();
    });
    expect(received).toHaveLength(1);
    expect((received[0] as ScanRealtimeEvent).channel).toBe(channel);
    unsubscribe();
  });

  it("keeps using the contract dedupe module for outbox rows", () => {
    const dedupe = createScanRealtimeDedupe(10);
    expect(dedupe.shouldProcess(assetId)).toBe(true);
    expect(dedupe.shouldProcess(assetId)).toBe(false);
  });

  it("parses channels through the same contract the transport enforces", () => {
    expect(parseScanRealtimeChannel(channel)).toEqual({ clinicId, scanSessionId });
  });
});
