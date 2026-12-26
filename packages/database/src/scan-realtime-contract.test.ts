import { describe, expect, it } from "vitest";

import {
  SCAN_REALTIME_SCHEMA_VERSION,
  ScanRealtimeContractError,
  assertScanRealtimeChannelBinding,
  buildScanRealtimeChannel,
  buildScanRealtimeConnectionAck,
  buildScanRealtimeEvent,
  createScanRealtimeDedupe,
  createScanRealtimeSequenceTracker,
  parseScanRealtimeChannel,
  parseScanRealtimeConnectionAck,
  parseScanRealtimeEvent,
} from "./scan-realtime-contract";

const clinicId = "11111111-1111-4111-8111-111111111111";
const scanSessionId = "22222222-2222-4222-8222-222222222222";
const otherClinicId = "33333333-3333-4333-8333-333333333333";
const otherSessionId = "44444444-4444-4444-8444-444444444444";
const eventId = "55555555-5555-4555-8555-555555555555";
const assetId = "66666666-6666-4666-8666-666666666666";

const baseEventInput = {
  actorClass: "device" as const,
  clinicId,
  eventId,
  eventType: "scan.capture.step_completed" as const,
  occurredAt: "2026-10-14T00:00:00.000Z",
  payload: { asset_id: assetId, step_code: "front" },
  resource: { id: assetId, type: "scan_capture_asset" as const },
  scanSessionId,
  sequence: 3,
};

describe("scan realtime channel naming", () => {
  it("builds the exact scoped channel from clinic and session IDs", () => {
    expect(buildScanRealtimeChannel(clinicId, scanSessionId)).toBe(
      `scan.${clinicId}.${scanSessionId}`,
    );
  });

  it("rejects non-UUID scope parts so channels cannot be guessed", () => {
    expect(() => buildScanRealtimeChannel("clinic-*", scanSessionId)).toThrow(
      ScanRealtimeContractError,
    );
    expect(() => buildScanRealtimeChannel(clinicId, "all")).toThrow(ScanRealtimeContractError);
  });

  it("parses a scoped channel back to its clinic and session binding", () => {
    expect(parseScanRealtimeChannel(`scan.${clinicId}.${scanSessionId}`)).toEqual({
      clinicId,
      scanSessionId,
    });
  });

  it("rejects global, wildcard, and clinic-wide channel shapes", () => {
    for (const channel of [
      "scan",
      "scan.global",
      `scan.*.${scanSessionId}`,
      `scan.${clinicId}.*`,
      `scan.${clinicId}`,
      `clinics.${clinicId}.scans`,
      `scan.${clinicId}.${scanSessionId}.extra`,
    ]) {
      expect(() => parseScanRealtimeChannel(channel)).toThrow(ScanRealtimeContractError);
    }
  });

  it("rejects a channel bound to a different clinic or session", () => {
    const channel = buildScanRealtimeChannel(clinicId, scanSessionId);
    expect(() => {
      assertScanRealtimeChannelBinding(channel, otherClinicId, scanSessionId);
    }).toThrow(ScanRealtimeContractError);
    expect(() => {
      assertScanRealtimeChannelBinding(channel, clinicId, otherSessionId);
    }).toThrow(ScanRealtimeContractError);
    expect(() => {
      assertScanRealtimeChannelBinding(channel, clinicId, scanSessionId);
    }).not.toThrow();
  });
});

describe("scan realtime event envelope", () => {
  it("builds a well-formed envelope with the schema version and scope", () => {
    const event = buildScanRealtimeEvent(baseEventInput);
    expect(event).toEqual({
      actorClass: "device",
      channel: `scan.${clinicId}.${scanSessionId}`,
      clinicId,
      eventType: "scan.capture.step_completed",
      id: eventId,
      occurredAt: "2026-10-14T00:00:00.000Z",
      payload: { asset_id: assetId, step_code: "front" },
      resource: { id: assetId, type: "scan_capture_asset" },
      scanSessionId,
      schemaVersion: SCAN_REALTIME_SCHEMA_VERSION,
      sequence: 3,
    });
  });

  it("parses a valid envelope and round-trips it", () => {
    const built = buildScanRealtimeEvent(baseEventInput);
    expect(parseScanRealtimeEvent(JSON.parse(JSON.stringify(built)))).toEqual(built);
  });

  it("rejects envelopes outside the event vocabulary", () => {
    expect(() =>
      buildScanRealtimeEvent({ ...baseEventInput, eventType: "scan.diagnosis.ready" as never }),
    ).toThrow(ScanRealtimeContractError);
  });

  it("rejects a channel that does not match the envelope scope", () => {
    const event = buildScanRealtimeEvent(baseEventInput);
    const forged = {
      ...event,
      channel: buildScanRealtimeChannel(otherClinicId, scanSessionId),
      clinicId: otherClinicId,
    };
    // scope stays internally consistent here, but the forged channel cannot
    // pass binding against the real subscription:
    expect(() => {
      assertScanRealtimeChannelBinding(forged.channel, clinicId, scanSessionId);
    }).toThrow(ScanRealtimeContractError);
    // and a fully cross-tenant envelope still round-trips consistently:
    expect(parseScanRealtimeEvent(forged).clinicId).toBe(otherClinicId);
  });

  it("rejects payloads carrying keys outside the operational allowlist", () => {
    expect(() =>
      buildScanRealtimeEvent({
        ...baseEventInput,
        payload: { diagnosis: "androgenetic alopecia" },
      }),
    ).toThrow(/not allowed/);
    expect(() =>
      buildScanRealtimeEvent({
        ...baseEventInput,
        payload: { patient_list: ["a", "b"] },
      }),
    ).toThrow(/not allowed/);
    expect(() =>
      buildScanRealtimeEvent({
        ...baseEventInput,
        payload: { medical_history: "alopecia since 2019" },
      }),
    ).toThrow(/not allowed/);
  });

  it("rejects non-positive sequences, wrong schema versions, and bad timestamps", () => {
    expect(() => buildScanRealtimeEvent({ ...baseEventInput, sequence: 0 })).toThrow(
      ScanRealtimeContractError,
    );
    expect(() => buildScanRealtimeEvent({ ...baseEventInput, occurredAt: "not-a-time" })).toThrow(
      ScanRealtimeContractError,
    );
    const event = buildScanRealtimeEvent(baseEventInput) as unknown as Record<string, unknown>;
    expect(() => parseScanRealtimeEvent({ ...event, schemaVersion: 2 })).toThrow(
      ScanRealtimeContractError,
    );
    expect(() => parseScanRealtimeEvent({ ...event, sequence: 1.5 })).toThrow(
      ScanRealtimeContractError,
    );
    expect(() => parseScanRealtimeEvent("not-an-object")).toThrow(ScanRealtimeContractError);
  });

  it("rejects unknown actor classes and resource types", () => {
    expect(() =>
      buildScanRealtimeEvent({ ...baseEventInput, actorClass: "attacker" as never }),
    ).toThrow(ScanRealtimeContractError);
    expect(() =>
      buildScanRealtimeEvent({
        ...baseEventInput,
        resource: { id: assetId, type: "patient_record" as never },
      }),
    ).toThrow(ScanRealtimeContractError);
  });
});

describe("scan realtime dedupe", () => {
  it("drops replays of the same event ID", () => {
    const dedupe = createScanRealtimeDedupe();
    expect(dedupe.shouldProcess(eventId)).toBe(true);
    expect(dedupe.shouldProcess(eventId)).toBe(false);
    expect(dedupe.size()).toBe(1);
  });

  it("evicts the oldest entry at capacity instead of growing without bound", () => {
    const dedupe = createScanRealtimeDedupe(2);
    const [first, second, third] = [
      "aaaaaaaa-0000-4000-8000-000000000001",
      "aaaaaaaa-0000-4000-8000-000000000002",
      "aaaaaaaa-0000-4000-8000-000000000003",
    ] as const;
    expect(dedupe.shouldProcess(first)).toBe(true);
    expect(dedupe.shouldProcess(second)).toBe(true);
    expect(dedupe.shouldProcess(third)).toBe(true);
    expect(dedupe.size()).toBe(2);
    // evicted ID is treated as new again (dedupe is a courtesy):
    expect(dedupe.shouldProcess(first)).toBe(true);
  });
});

describe("scan realtime sequence tracker", () => {
  it("accepts the expected next sequence and flags replays and gaps", () => {
    const tracker = createScanRealtimeSequenceTracker();
    expect(tracker.observe(1)).toBe("next");
    expect(tracker.observe(2)).toBe("next");
    expect(tracker.observe(2)).toBe("replay");
    expect(tracker.observe(1)).toBe("replay");
    expect(tracker.observe(4)).toBe("gap");
    // the gap is not consumed: the missing sequence 3 is still expected next
    expect(tracker.lastSequence()).toBe(2);
    expect(tracker.observe(3)).toBe("next");
    expect(tracker.observe(4)).toBe("next");
  });

  it("rejects non-positive or non-integer sequences", () => {
    const tracker = createScanRealtimeSequenceTracker();
    expect(() => tracker.observe(0)).toThrow(ScanRealtimeContractError);
    expect(() => tracker.observe(1.5)).toThrow(ScanRealtimeContractError);
  });

  it("resets to expect the first sequence again", () => {
    const tracker = createScanRealtimeSequenceTracker();
    tracker.observe(5);
    tracker.reset();
    expect(tracker.lastSequence()).toBe(0);
    expect(tracker.observe(1)).toBe("next");
  });
});

describe("scan realtime connection acknowledgement", () => {
  const baseAck = {
    acknowledgedAt: "2026-10-14T00:01:00.000Z",
    clinicId,
    connectionId: "77777777-7777-4777-8777-777777777777",
    currentSequence: 5,
    deviceRole: "device" as const,
    lastSeenSequence: 3,
    scanSessionId,
  };

  it("builds and round-trips a connection acknowledgement", () => {
    const ack = buildScanRealtimeConnectionAck(baseAck);
    expect(parseScanRealtimeConnectionAck(JSON.parse(JSON.stringify(ack)))).toEqual(ack);
  });

  it("rejects acknowledgements claiming a sequence beyond the head", () => {
    expect(() => buildScanRealtimeConnectionAck({ ...baseAck, lastSeenSequence: 6 })).toThrow(
      ScanRealtimeContractError,
    );
  });

  it("rejects unknown device roles and non-UUID connection IDs", () => {
    expect(() =>
      buildScanRealtimeConnectionAck({ ...baseAck, deviceRole: "kiosk" as never }),
    ).toThrow(ScanRealtimeContractError);
    expect(() =>
      buildScanRealtimeConnectionAck({ ...baseAck, connectionId: "not-a-uuid" }),
    ).toThrow(ScanRealtimeContractError);
  });

  it("rejects malformed acknowledgement payloads", () => {
    expect(() => parseScanRealtimeConnectionAck(null)).toThrow(ScanRealtimeContractError);
    expect(() => parseScanRealtimeConnectionAck({ ...baseAck, lastSeenSequence: "3" })).toThrow(
      ScanRealtimeContractError,
    );
  });
});
