import { createHash } from "node:crypto";

import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  PRESENTATION_SESSION_EVENT_TYPES,
  PRESENTATION_SESSION_LIMITS_RULE_KEY,
  PRESENTATION_SESSION_STATUSES,
  acknowledgePresentationSession,
  controlPresentationSession,
  createPresentationSession,
  expirePresentationSessions,
  pairPresentationSession,
  readPresentationSession,
  revokePresentationSession,
} from "./presentation-session";

import type { QueryResult } from "pg";

const applicationSessionId = "f4000000-0000-4000-8000-000000000001";
const providerIdentityId = "f5000000-0000-4000-8000-000000000001";
const manifestId = "f6000000-0000-4000-8000-000000000001";
const sessionId = "f9000000-0000-4000-8000-000000000001";
const idempotencyKey = "f8000000-0000-4000-8000-000000000001";
const rawPairingToken = "pair-token-alpha";

function transactionReturning(row: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [row] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

const baseCreateInput = {
  applicationSessionId,
  displayLabel: "Room 3 display",
  idempotencyKey,
  manifestId,
  pairingToken: rawPairingToken,
  providerIdentityId,
};

describe("presentation session server boundary", () => {
  it("creates a session and hashes the pairing token before dispatch", async () => {
    const { query, transaction } = transactionReturning({
      expires_at: "2026-09-29T16:48:47.000Z",
      is_new: true,
      session_id: sessionId,
      status: "created",
    });

    await expect(createPresentationSession(transaction, baseCreateInput)).resolves.toEqual({
      expiresAt: "2026-09-29T16:48:47.000Z",
      isNew: true,
      pairingToken: rawPairingToken,
      sessionId,
      status: "created",
    });

    const dispatchedCall = query.mock.calls[0] as unknown[] | undefined;
    const dispatchedArgs = dispatchedCall?.[1] as unknown[];
    const dispatchedHash = dispatchedArgs[4] as string;
    expect(dispatchedHash).toMatch(/^[a-f0-9]{64}$/);
    expect(dispatchedHash).toBe(createHash("sha256").update(rawPairingToken, "utf8").digest("hex"));
    expect(dispatchedHash).not.toBe(rawPairingToken);
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("create_presentation_session"),
      expect.arrayContaining([applicationSessionId, providerIdentityId, manifestId]),
    );
  });

  it("rejects an empty display label before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      createPresentationSession(transaction, { ...baseCreateInput, displayLabel: "" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an empty pairing token before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      createPresentationSession(transaction, { ...baseCreateInput, pairingToken: "" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("pairs a display and hashes the presented token before dispatch", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      paired_at: "2026-09-29T15:50:00.000Z",
      session_id: sessionId,
      status: "paired",
    });

    await expect(
      pairPresentationSession(transaction, {
        applicationSessionId,
        displayIdentifier: "display-alpha-01",
        idempotencyKey,
        pairingToken: rawPairingToken,
        presentationSessionId: sessionId,
        providerIdentityId,
      }),
    ).resolves.toEqual({
      isNew: true,
      pairedAt: "2026-09-29T15:50:00.000Z",
      sessionId,
      status: "paired",
    });

    const dispatchedCall = query.mock.calls[0] as unknown[] | undefined;
    const dispatchedArgs = dispatchedCall?.[1] as unknown[];
    expect(dispatchedArgs[3] as string).toMatch(/^[a-f0-9]{64}$/);
    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("pair_presentation_session"),
      expect.arrayContaining([sessionId, "display-alpha-01"]),
    );
  });

  it("dispatches control as snake_case jsonb limited to read-only pointers", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      sequence_number: 3,
      session_id: sessionId,
    });

    await expect(
      controlPresentationSession(transaction, {
        applicationSessionId,
        control: { manifestItemDisplayOrder: 0, slideIndex: 1 },
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
      }),
    ).resolves.toEqual({ isNew: true, sequenceNumber: 3, sessionId });

    const dispatchedCall = query.mock.calls[0] as unknown[] | undefined;
    const dispatchedArgs = dispatchedCall?.[1] as unknown[];
    expect(JSON.parse(dispatchedArgs[3] as string)).toEqual({
      manifest_item_display_order: 0,
      slide_index: 1,
    });
  });

  it("rejects unknown control fields before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      controlPresentationSession(transaction, {
        applicationSessionId,
        control: { suggestedLine: "ai guess" } as unknown as { slideIndex: number },
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects an empty control payload before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      controlPresentationSession(transaction, {
        applicationSessionId,
        control: {},
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("rejects a negative slide index before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      controlPresentationSession(transaction, {
        applicationSessionId,
        control: { slideIndex: -1 },
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("acknowledges consumption progress through the controlled function", async () => {
    const { query, transaction } = transactionReturning({
      acknowledged_sequence: 3,
      is_new: true,
      session_id: sessionId,
    });

    await expect(
      acknowledgePresentationSession(transaction, {
        applicationSessionId,
        expectedSequence: 3,
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
      }),
    ).resolves.toEqual({ acknowledgedSequence: 3, isNew: true, sessionId });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("acknowledge_presentation_session"),
      expect.arrayContaining([sessionId, 3]),
    );
  });

  it("rejects a non-positive expected sequence before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      acknowledgePresentationSession(transaction, {
        applicationSessionId,
        expectedSequence: 0,
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("expires due sessions through the controlled sweep", async () => {
    const { query, transaction } = transactionReturning({ expired_count: 2 });

    await expect(
      expirePresentationSessions(transaction, { applicationSessionId, providerIdentityId }),
    ).resolves.toEqual({ expiredCount: 2 });

    expect(query).toHaveBeenCalledWith(expect.stringContaining("expire_presentation_sessions"), [
      applicationSessionId,
      providerIdentityId,
    ]);
  });

  it("revokes a session with a mandatory reason", async () => {
    const { query, transaction } = transactionReturning({
      is_new: true,
      session_id: sessionId,
      status: "revoked",
    });

    await expect(
      revokePresentationSession(transaction, {
        applicationSessionId,
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
        reason: "Display no longer needed for the consultation",
      }),
    ).resolves.toEqual({ isNew: true, sessionId, status: "revoked" });

    expect(query).toHaveBeenCalledWith(
      expect.stringContaining("revoke_presentation_session"),
      expect.arrayContaining(["Display no longer needed for the consultation"]),
    );
  });

  it("rejects a missing revocation reason before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      revokePresentationSession(transaction, {
        applicationSessionId,
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
        reason: "   ",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("reads the session with its event outbox intact", async () => {
    const { transaction } = transactionReturning({
      acknowledged_sequence: 3,
      display_label: "Room 3 display",
      events: [
        {
          event_type: "created",
          occurred_at: "2026-09-29T15:48:47.000Z",
          payload: { approved_content_only: true },
          sequence_number: 1,
        },
        {
          event_type: "control",
          occurred_at: "2026-09-29T15:52:00.000Z",
          payload: { slide_index: 1 },
          sequence_number: 3,
        },
      ],
      expires_at: "2026-09-29T16:48:47.000Z",
      last_sequence: 4,
      paired_at: "2026-09-29T15:50:00.000Z",
      presentation_manifest_id: manifestId,
      presentation_manifest_version_id: "f7000000-0000-4000-8000-000000000001",
      session_id: sessionId,
      status: "paired",
    });

    await expect(readPresentationSession(transaction, { sessionId })).resolves.toEqual({
      acknowledgedSequence: 3,
      displayLabel: "Room 3 display",
      events: [
        {
          eventType: "created",
          occurredAt: "2026-09-29T15:48:47.000Z",
          payload: { approved_content_only: true },
          sequenceNumber: 1,
        },
        {
          eventType: "control",
          occurredAt: "2026-09-29T15:52:00.000Z",
          payload: { slide_index: 1 },
          sequenceNumber: 3,
        },
      ],
      expiresAt: "2026-09-29T16:48:47.000Z",
      lastSequence: 4,
      manifestId,
      manifestVersionId: "f7000000-0000-4000-8000-000000000001",
      pairedAt: "2026-09-29T15:50:00.000Z",
      sessionId,
      status: "paired",
    });
  });

  it("returns null for an unknown session", async () => {
    const query = vi.fn(() => Promise.resolve({ rows: [] } as unknown as QueryResult));
    const transaction: TenantTransaction = { query };

    await expect(readPresentationSession(transaction, { sessionId })).resolves.toBeNull();
  });

  it("rejects a malformed session id before the database call", async () => {
    const { query, transaction } = transactionReturning({});

    await expect(
      readPresentationSession(transaction, { sessionId: "bad-id" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(query).not.toHaveBeenCalled();
  });

  it("wraps database failures in a boundary error", async () => {
    const query = vi.fn(() => Promise.reject(new Error("connection lost")));
    const transaction: TenantTransaction = { query };

    await expect(createPresentationSession(transaction, baseCreateInput)).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    await expect(readPresentationSession(transaction, { sessionId })).rejects.toBeInstanceOf(
      DatabaseBoundaryError,
    );
    await expect(
      revokePresentationSession(transaction, {
        applicationSessionId,
        idempotencyKey,
        presentationSessionId: sessionId,
        providerIdentityId,
        reason: "Display no longer needed",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("exposes the exact session status and event vocabularies", () => {
    expect([...PRESENTATION_SESSION_STATUSES]).toEqual(["created", "paired", "revoked", "expired"]);
    expect([...PRESENTATION_SESSION_EVENT_TYPES]).toEqual([
      "created",
      "paired",
      "control",
      "acknowledged",
      "expired",
      "revoked",
    ]);
  });

  it("resolves session limits through the versioned clinical rule key", () => {
    expect(PRESENTATION_SESSION_LIMITS_RULE_KEY).toBe("presentation.session_limits");
  });
});
