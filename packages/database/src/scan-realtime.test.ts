import { describe, expect, it, vi } from "vitest";

import {
  acknowledgeScanRealtimeSession,
  authoriseScanRealtimeChannel,
  publishScanRealtimeEvent,
  readScanRealtimeOutbox,
} from "./scan-realtime";
import { DatabaseBoundaryError, type TenantTransaction } from "./server";

import type { QueryResult } from "pg";

const context = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};
const clinicId = "33333333-3333-4333-8333-333333333333";
const scanSessionId = "44444444-4444-4444-8444-444444444444";
const assetId = "55555555-5555-4555-8555-555555555555";
const eventId = "66666666-6666-4666-8666-666666666666";
const idempotencyKey = "77777777-7777-4777-8777-777777777777";
const connectionId = "88888888-8888-4888-8888-888888888888";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

describe("publishScanRealtimeEvent boundary", () => {
  it("dispatches the publish call with a JSON payload and returns the sequence", async () => {
    const { query, transaction } = transactionReturning({
      event_id: eventId,
      is_new: true,
      sequence_number: 4,
    });
    const result = await publishScanRealtimeEvent(transaction, {
      ...context,
      actorClass: "device",
      eventType: "scan.capture.step_completed",
      idempotencyKey,
      payload: { asset_id: assetId, step_code: "front" },
      resourceId: assetId,
      resourceType: "scan_capture_asset",
      scanSessionId,
    });
    expect(result).toEqual({ eventId, isNew: true, sequence: 4 });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("publish_scan_realtime_event"),
      expect.arrayContaining([scanSessionId, "scan.capture.step_completed", idempotencyKey]),
    );
    const payloadArg = (query.mock.calls[0] as unknown[])[1] as unknown[];
    expect(JSON.parse(payloadArg[7] as string)).toEqual({ asset_id: assetId, step_code: "front" });
  });

  it("rejects invalid identifiers before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      publishScanRealtimeEvent(transaction, {
        ...context,
        actorClass: "device",
        eventType: "scan.capture.step_completed",
        idempotencyKey,
        payload: {},
        resourceId: assetId,
        resourceType: "scan_capture_asset",
        scanSessionId: "not-a-uuid",
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("raises a boundary error when the publish row is missing", async () => {
    const { transaction } = transactionReturning(undefined);
    await expect(
      publishScanRealtimeEvent(transaction, {
        ...context,
        actorClass: "device",
        eventType: "scan.session.revoked",
        idempotencyKey,
        payload: { status: "revoked" },
        resourceId: scanSessionId,
        resourceType: "scan_session",
        scanSessionId,
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
  });
});

describe("acknowledgeScanRealtimeSession boundary", () => {
  it("records the connection acknowledgement and returns the head sequence", async () => {
    const { query, transaction } = transactionReturning({
      acknowledged_sequence: 3,
      current_sequence: 5,
      scan_session_id: scanSessionId,
    });
    const result = await acknowledgeScanRealtimeSession(transaction, {
      ...context,
      connectionId,
      deviceRole: "device",
      lastSeenSequence: 3,
      scanSessionId,
    });
    expect(result).toEqual({
      acknowledgedSequence: 3,
      currentSequence: 5,
      scanSessionId,
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("acknowledge_scan_realtime_session"),
      expect.arrayContaining([scanSessionId, "device", connectionId, 3]),
    );
  });

  it("rejects invalid device roles and negative sequences before the call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      acknowledgeScanRealtimeSession(transaction, {
        ...context,
        connectionId,
        deviceRole: "kiosk" as never,
        lastSeenSequence: 0,
        scanSessionId,
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
    await expect(
      acknowledgeScanRealtimeSession(transaction, {
        ...context,
        connectionId,
        deviceRole: "laptop",
        lastSeenSequence: -1,
        scanSessionId,
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});

describe("readScanRealtimeOutbox boundary", () => {
  it("maps outbox rows to envelope projections in sequence order", async () => {
    const { query, transaction } = transactionReturning({
      actor_class: "device",
      channel: `scan.${clinicId}.${scanSessionId}`,
      clinic_id: clinicId,
      event_id: eventId,
      event_type: "scan.upload.progress",
      occurred_at: new Date("2026-10-14T00:02:00.000Z"),
      payload: { progress_percentage: 60 },
      resource_id: assetId,
      resource_type: "scan_capture_asset",
      scan_session_id: scanSessionId,
      sequence_number: 6,
    });
    const rows = await readScanRealtimeOutbox(transaction, {
      ...context,
      fromSequence: 3,
      scanSessionId,
    });
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      channel: `scan.${clinicId}.${scanSessionId}`,
      clinicId,
      eventId,
      eventType: "scan.upload.progress",
      scanSessionId,
      sequence: 6,
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("read_scan_realtime_outbox"),
      expect.arrayContaining([scanSessionId, 3, 100]),
    );
  });

  it("rejects negative fromSequence and oversized limits", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      readScanRealtimeOutbox(transaction, { ...context, fromSequence: -1, scanSessionId }),
    ).rejects.toThrow(DatabaseBoundaryError);
    await expect(
      readScanRealtimeOutbox(transaction, {
        ...context,
        fromSequence: 0,
        limit: 500,
        scanSessionId,
      }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});

describe("authoriseScanRealtimeChannel boundary", () => {
  it("returns the server-authorised channel binding and head sequence", async () => {
    const { query, transaction } = transactionReturning({
      channel: `scan.${clinicId}.${scanSessionId}`,
      clinic_id: clinicId,
      current_sequence: 7,
      scan_session_id: scanSessionId,
    });
    const result = await authoriseScanRealtimeChannel(transaction, { ...context, scanSessionId });
    expect(result).toEqual({
      channel: `scan.${clinicId}.${scanSessionId}`,
      clinicId,
      currentSequence: 7,
      scanSessionId,
    });
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("authorise_scan_realtime_channel"),
      expect.arrayContaining([scanSessionId]),
    );
  });

  it("rejects invalid session identifiers before the database call", async () => {
    const { query, transaction } = transactionReturning({});
    await expect(
      authoriseScanRealtimeChannel(transaction, { ...context, scanSessionId: "bogus" }),
    ).rejects.toThrow(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });
});
