import { createHash } from "node:crypto";

import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import {
  PRESENTATION_DISCLOSURE_LABELS,
  PRESENTATION_DISPLAY_LOCK_TEXT,
  PRESENTATION_DISPLAY_SLIDE_KINDS,
  PRESENTATION_DISPLAY_STATES,
  presentationSlideKind,
  readPatientSafeDisplay,
} from "./presentation-display";

import type { QueryResult } from "pg";

const sessionId = "e9000000-0000-4000-8000-000000000001";
const pairingToken = "display-pairing-token-alpha";

function transactionReturning(payload: unknown): {
  readonly query: ReturnType<typeof vi.fn>;
  readonly transaction: TenantTransaction;
} {
  const query = vi.fn(() => Promise.resolve({ rows: [{ payload }] } as unknown as QueryResult));
  const transaction: TenantTransaction = { query };
  return { query, transaction };
}

function slidesPayload() {
  return {
    display_state: "slides",
    session_id: sessionId,
    session_status: "paired",
    display_label: "Consultation room display",
    expires_at: "2026-10-14T02:00:00.000Z",
    manifest_version_number: 2,
    items: [
      {
        item_kind: "measurement_version",
        label: "Approved measurements",
        display_order: 1,
        disclosure_label: PRESENTATION_DISCLOSURE_LABELS.measurement_version,
      },
      {
        item_kind: "graft_plan_version",
        label: "Approved graft plan",
        display_order: 0,
        disclosure_label: PRESENTATION_DISCLOSURE_LABELS.graft_plan_version,
      },
    ],
  };
}

describe("patient-safe presentation display boundary", () => {
  it("rejects an invalid session id and an invalid pairing token", async () => {
    const { transaction } = transactionReturning(slidesPayload());
    await expect(
      readPatientSafeDisplay(transaction, { sessionId: "nope", pairingToken }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      readPatientSafeDisplay(transaction, { sessionId, pairingToken: "" }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    await expect(
      readPatientSafeDisplay(transaction, { sessionId, pairingToken: "x".repeat(257) }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("dispatches only the token hash, never the raw token", async () => {
    const { query, transaction } = transactionReturning(slidesPayload());
    await readPatientSafeDisplay(transaction, { sessionId, pairingToken });
    expect(query).toHaveBeenCalledTimes(1);
    const [text, values] = query.mock.calls[0] as [string, readonly unknown[]];
    expect(text).toContain("read_patient_safe_display");
    expect(values[0]).toBe(sessionId);
    const expectedHash = createHash("sha256").update(pairingToken, "utf8").digest("hex");
    expect(values[1]).toBe(expectedHash);
    expect(String(values[1])).not.toContain("alpha");
  });

  it("projects slides patient-safe: sorted, kind-mapped, disclosure-labeled", async () => {
    const { transaction } = transactionReturning(slidesPayload());
    const view = await readPatientSafeDisplay(transaction, { sessionId, pairingToken });
    expect(view.displayState).toBe("slides");
    if (view.displayState !== "slides") throw new Error("unreachable");
    expect(view.sessionStatus).toBe("paired");
    expect(view.manifestVersionNumber).toBe(2);
    expect(view.slides).toHaveLength(2);
    expect(view.slides.map((slide) => slide.displayOrder)).toEqual([0, 1]);
    expect(view.slides[0]?.slideKind).toBe("graft");
    expect(view.slides[1]?.slideKind).toBe("region");
    expect(view.slides[0]?.disclosureLabel).toBe(PRESENTATION_DISCLOSURE_LABELS.graft_plan_version);
    expect(view.slides[0]?.disclosureLabel).toContain("Preliminary");
    // No internal identifiers or fields survive the projection.
    const serialized = JSON.stringify(view);
    for (const forbidden of [
      "approval_id",
      "approvalId",
      "patient_id",
      "patientId",
      "clinic_id",
      "clinicId",
    ]) {
      expect(serialized).not.toContain(forbidden);
    }
  });

  it("rejects a slide whose disclosure label was altered", async () => {
    const payload = slidesPayload();
    const firstItem = payload.items[0];
    if (!firstItem) throw new Error("fixture malformed");
    firstItem.disclosure_label = "All good, guaranteed results!";
    const { transaction } = transactionReturning(payload);
    await expect(readPatientSafeDisplay(transaction, { sessionId, pairingToken })).rejects.toThrow(
      /disclosure label/,
    );
  });

  it("rejects unknown item kinds instead of rendering them", async () => {
    const payload = slidesPayload();
    const firstItem = payload.items[0];
    if (!firstItem) throw new Error("fixture malformed");
    firstItem.item_kind = "doctor_private_note";
    firstItem.disclosure_label = "x";
    const { transaction } = transactionReturning(payload);
    await expect(
      readPatientSafeDisplay(transaction, { sessionId, pairingToken }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("projects expired and revoked sessions to the patient-free lock view", async () => {
    for (const lockReason of ["revoked", "expired"] as const) {
      const { transaction } = transactionReturning({
        display_state: "lock",
        session_id: sessionId,
        lock_reason: lockReason,
        display_label: "Consultation room display",
      });
      const view = await readPatientSafeDisplay(transaction, { sessionId, pairingToken });
      expect(view.displayState).toBe("lock");
      if (view.displayState !== "lock") throw new Error("unreachable");
      expect(view.lockReason).toBe(lockReason);
      const serialized = JSON.stringify(view);
      expect(serialized).not.toContain("items");
      expect(serialized).not.toContain("manifest");
      expect(serialized).not.toContain("patient");
    }
  });

  it("rejects a malformed lock view", async () => {
    const { transaction } = transactionReturning({
      display_state: "lock",
      session_id: sessionId,
      lock_reason: "mystery",
      display_label: "Consultation room display",
    });
    await expect(
      readPatientSafeDisplay(transaction, { sessionId, pairingToken }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("rejects an empty slide list and unknown display states", async () => {
    const empty = slidesPayload();
    empty.items = [];
    const { transaction: emptyTx } = transactionReturning(empty);
    await expect(
      readPatientSafeDisplay(emptyTx, { sessionId, pairingToken }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    const { transaction: unknownTx } = transactionReturning({ display_state: "admin" });
    await expect(
      readPatientSafeDisplay(unknownTx, { sessionId, pairingToken }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });

  it("wraps database denials without leaking detail", async () => {
    const query = vi.fn(() => Promise.reject(new Error("PRESENTATION_DISPLAY_DENIED")));
    const transaction: TenantTransaction = { query };
    await expect(readPatientSafeDisplay(transaction, { sessionId, pairingToken })).rejects.toThrow(
      "Failed to read the patient-safe display.",
    );
  });
});

describe("presentation display slide kinds", () => {
  it("maps every approved item kind to a renderer state", () => {
    expect(presentationSlideKind("graft_plan_version")).toBe("graft");
    expect(presentationSlideKind("measurement_version")).toBe("region");
    expect(presentationSlideKind("hairline_design_version")).toBe("hairline");
    expect(presentationSlideKind("report_version")).toBe("visual");
    expect(Object.keys(PRESENTATION_DISPLAY_SLIDE_KINDS)).toHaveLength(4);
  });

  it("declares the full display state machine", () => {
    expect(PRESENTATION_DISPLAY_STATES).toEqual([
      "waiting",
      "pairing",
      "loading",
      "visual",
      "model3d",
      "region",
      "hairline",
      "graft",
      "lock",
    ]);
  });

  it("keeps lock-screen copy neutral and patient-free", () => {
    const bodies = [
      PRESENTATION_DISPLAY_LOCK_TEXT.lockBodyRevoked,
      PRESENTATION_DISPLAY_LOCK_TEXT.lockBodyExpired,
      PRESENTATION_DISPLAY_LOCK_TEXT.lockBodyDisconnect,
    ];
    for (const body of bodies) {
      // Neutral: states that nothing is shown, never names clinical content.
      expect(body).toContain("No patient information is shown.");
      for (const forbidden of ["diagnosis", "graft", "hairline", "measurement", "approval"]) {
        expect(body.toLowerCase()).not.toContain(forbidden);
      }
    }
  });
});
