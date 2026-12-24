import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

import { PRESENTATION_DISCLOSURE_LABELS, readPatientSafeDisplay } from "./presentation-display";

import type { QueryResult } from "pg";

const sessionId = "e9000000-0000-4000-8000-000000000001";
const pairingToken = "display-pairing-token-alpha";

function transactionReturning(payload: unknown): TenantTransaction {
  const query = vi.fn(() => Promise.resolve({ rows: [{ payload }] } as unknown as QueryResult));
  return { query };
}

/**
 * PRESENT-004 — disclosure suite at the boundary: whatever the database
 * returns, the view model must never carry internal, contact, note, or
 * control content, and the fixed disclosure labels must survive verbatim.
 */
describe("presentation disclosure gates", () => {
  it("drops smuggled internal keys from slide rows", async () => {
    const transaction = transactionReturning({
      display_state: "slides",
      session_id: sessionId,
      session_status: "paired",
      display_label: "Room display",
      expires_at: "2026-10-14T02:00:00.000Z",
      manifest_version_number: 1,
      items: [
        {
          item_kind: "hairline_design_version",
          label: "Approved hairline v1",
          display_order: 0,
          disclosure_label: PRESENTATION_DISCLOSURE_LABELS.hairline_design_version,
          internal_note: "doctor eyes only",
          contact_phone: "+92-300-0000000",
          ai_proposal_id: "e9000000-0000-4000-8000-000000000099",
          approval_id: "e9000000-0000-4000-8000-000000000098",
          patient_id: "e9000000-0000-4000-8000-000000000097",
        },
      ],
    });
    const view = await readPatientSafeDisplay(transaction, { sessionId, pairingToken });
    const serialized = JSON.stringify(view);
    for (const forbidden of [
      "internal_note",
      "contact_phone",
      "ai_proposal_id",
      "approval_id",
      "patient_id",
      "clinic_id",
      "doctor eyes only",
      "+92-300-0000000",
    ]) {
      expect(serialized).not.toContain(forbidden);
    }
    if (view.displayState !== "slides") throw new Error("unreachable");
    expect(Object.keys(view.slides[0] ?? {}).sort()).toEqual(
      ["disclosureLabel", "displayOrder", "itemKind", "label", "slideKind"].sort(),
    );
  });

  it("preserves every disclosure label verbatim per existing conventions", async () => {
    const transaction = transactionReturning({
      display_state: "slides",
      session_id: sessionId,
      session_status: "paired",
      display_label: "Room display",
      expires_at: "2026-10-14T02:00:00.000Z",
      manifest_version_number: 3,
      items: (
        Object.keys(
          PRESENTATION_DISCLOSURE_LABELS,
        ) as (keyof typeof PRESENTATION_DISCLOSURE_LABELS)[]
      ).map((itemKind, displayOrder) => ({
        item_kind: itemKind,
        label: `Approved ${itemKind}`,
        display_order: displayOrder,
        disclosure_label: PRESENTATION_DISCLOSURE_LABELS[itemKind],
      })),
    });
    const view = await readPatientSafeDisplay(transaction, { sessionId, pairingToken });
    if (view.displayState !== "slides") throw new Error("unreachable");
    for (const slide of view.slides) {
      expect(slide.disclosureLabel).toBe(PRESENTATION_DISCLOSURE_LABELS[slide.itemKind]);
      expect(slide.disclosureLabel).toMatch(/Preliminary|Doctor-reviewed/);
      expect(slide.disclosureLabel).toMatch(/not the actual/);
    }
  });

  it("strips everything from the lock view except the neutral fields", async () => {
    const transaction = transactionReturning({
      display_state: "lock",
      session_id: sessionId,
      lock_reason: "expired",
      display_label: "Room display",
      items: [{ item_kind: "graft_plan_version", label: "smuggled" }],
      patient_id: "e9000000-0000-4000-8000-000000000097",
      manifest_version_number: 9,
    });
    const view = await readPatientSafeDisplay(transaction, { sessionId, pairingToken });
    expect(view).toEqual({
      displayState: "lock",
      sessionId,
      lockReason: "expired",
      displayLabel: "Room display",
    });
  });

  it("passes doctor-authored labels through verbatim (the display layer escapes them)", async () => {
    const hostileLabel = '<img src="x" onerror="alert(1)"> Approved hairline';
    const transaction = transactionReturning({
      display_state: "slides",
      session_id: sessionId,
      session_status: "paired",
      display_label: "Room display",
      expires_at: "2026-10-14T02:00:00.000Z",
      manifest_version_number: 1,
      items: [
        {
          item_kind: "hairline_design_version",
          label: hostileLabel,
          display_order: 0,
          disclosure_label: PRESENTATION_DISCLOSURE_LABELS.hairline_design_version,
        },
      ],
    });
    const view = await readPatientSafeDisplay(transaction, { sessionId, pairingToken });
    if (view.displayState !== "slides") throw new Error("unreachable");
    // Verbatim: the boundary never interprets label content; the React
    // display renders it as inert text (asserted in the web disclosure suite).
    expect(view.slides[0]?.label).toBe(hostileLabel);
  });

  it("fails closed on a malformed payload instead of rendering it", async () => {
    const transaction = transactionReturning({
      display_state: "slides",
      session_id: sessionId,
      session_status: "paired",
      display_label: "Room display",
      expiresAt: "2026-10-14T02:00:00.000Z",
      manifest_version_number: 1,
      items: [],
    });
    await expect(
      readPatientSafeDisplay(transaction, { sessionId, pairingToken }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
  });
});
