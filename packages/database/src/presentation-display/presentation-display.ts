import "server-only";

import { createHash } from "node:crypto";

import { PRESENTATION_ITEM_KINDS, type PresentationItemKind } from "../presentation/presentation";
import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PRESENT-003 — patient-safe presentation display view model.
 *
 * The patient-facing display (a shared LED/LCD in the consultation room) is
 * token-authenticated: the Doctor creates a PRESENT-002 session and relays
 * the pairing token out of band. This boundary projects the pinned approved
 * manifest version into a patient-safe view model for the display screen.
 *
 * Disclosure model (PRESENT-SEC-001, UX-PRESENT-001):
 *   - Slides carry only item_kind, label, display_order, and a fixed
 *     disclosure label preserving the "preliminary" / "not the actual"
 *     convention. approval_id, patient_id, clinic_id, and every other
 *     internal field are stripped at the database function and re-validated
 *     here: the view model can never carry internal overlays, unapproved
 *     content, or AI provisional outputs.
 *   - Expired/revoked sessions (or a lapsed TTL) project to a neutral,
 *     patient-free lock view.
 *   - Token failures and unknown sessions share one denial code so a shared
 *     display cannot learn which session ids exist (UX-ACCESS-001).
 *
 * Display screen states (the full client state machine):
 *   waiting  — session created, waiting for the Doctor to pair/start.
 *   pairing  — the display operator is entering the pairing token.
 *   loading  — fetching the patient-safe payload.
 *   visual   — report_version slide.
 *   model3d  — 3D model view (gated on approved patient-safe model content;
 *              content resolution lands with the MODEL-track integration).
 *   region   — measurement_version slide.
 *   hairline — hairline_design_version slide.
 *   graft    — graft_plan_version slide.
 *   lock     — expired/revoked/disconnected: neutral patient-free screen.
 */

export const PRESENTATION_DISPLAY_STATES = [
  "waiting",
  "pairing",
  "loading",
  "visual",
  "model3d",
  "region",
  "hairline",
  "graft",
  "lock",
] as const;

export type PresentationDisplayState = (typeof PRESENTATION_DISPLAY_STATES)[number];

export const PRESENTATION_DISPLAY_SLIDE_KINDS = {
  graft_plan_version: "graft",
  measurement_version: "region",
  hairline_design_version: "hairline",
  report_version: "visual",
} as const satisfies Record<PresentationItemKind, string>;

export type PresentationDisplaySlideKind =
  (typeof PRESENTATION_DISPLAY_SLIDE_KINDS)[PresentationItemKind];

/**
 * Fixed disclosure labels, one per approved item kind. These mirror the
 * labels emitted by graftvision_private.read_patient_safe_display; the
 * boundary asserts every slide carries the exact label for its kind, so a
 * wording change in the migration fails loudly here instead of silently
 * dropping disclosure.
 */
export const PRESENTATION_DISCLOSURE_LABELS: Record<PresentationItemKind, string> = {
  graft_plan_version: "Preliminary graft plan — not the actual surgical outcome.",
  measurement_version: "Preliminary measurements — not the actual result.",
  hairline_design_version: "Preliminary hairline design — not the actual result.",
  report_version: "Doctor-reviewed summary — not the actual clinical record.",
};

/** Disclosure label for the 3D model view, applied when model content resolves. */
export const PRESENTATION_MODEL3D_DISCLOSURE_LABEL =
  "Preliminary 3D visualisation — not the actual surgical outcome.";

export const PRESENTATION_DISPLAY_LOCK_TEXT = {
  waitingHeading: "Waiting for the doctor",
  waitingBody: "The presentation will begin when the doctor starts it from their device.",
  pairingHeading: "Pair this display",
  pairingBody: "Enter the pairing code the doctor read out to you.",
  lockHeading: "Presentation ended",
  lockBodyRevoked: "The doctor ended this presentation. No patient information is shown.",
  lockBodyExpired: "This presentation has expired. No patient information is shown.",
  lockBodyDisconnect: "Connection lost. The screen is locked. No patient information is shown.",
} as const;

export interface PresentationDisplaySlide {
  readonly itemKind: PresentationItemKind;
  readonly label: string;
  readonly displayOrder: number;
  readonly disclosureLabel: string;
  readonly slideKind: PresentationDisplaySlideKind;
}

export type PatientSafeDisplayViewModel =
  | {
      readonly displayState: "slides";
      readonly sessionId: string;
      readonly sessionStatus: "created" | "paired";
      readonly displayLabel: string;
      readonly expiresAt: string;
      readonly manifestVersionNumber: number;
      readonly slides: readonly PresentationDisplaySlide[];
    }
  | {
      readonly displayState: "lock";
      readonly sessionId: string;
      readonly lockReason: "revoked" | "expired";
      readonly displayLabel: string;
    };

export interface ReadPatientSafeDisplayInput {
  readonly sessionId: string;
  /** Raw pairing token presented by the display; only its hash is dispatched. */
  readonly pairingToken: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const itemKindSet = new Set<string>(PRESENTATION_ITEM_KINDS);

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function hashPairingToken(pairingToken: string): string {
  return createHash("sha256").update(pairingToken, "utf8").digest("hex");
}

/**
 * Maps an approved manifest item kind to its display slide renderer kind.
 * Unknown kinds fail closed: the display must never render content it
 * cannot classify patient-safe.
 */
export function presentationSlideKind(
  itemKind: PresentationItemKind,
): PresentationDisplaySlideKind {
  const slideKind = PRESENTATION_DISPLAY_SLIDE_KINDS[itemKind];
  if (!slideKind) {
    throw new DatabaseBoundaryError("Unknown presentation item kind.");
  }
  return slideKind;
}

interface DisplaySlideRow {
  readonly item_kind: string;
  readonly label: string;
  readonly display_order: number;
  readonly disclosure_label: string;
}

function toSlide(item: DisplaySlideRow, index: number): PresentationDisplaySlide {
  if (
    !itemKindSet.has(item.item_kind) ||
    typeof item.label !== "string" ||
    item.label === "" ||
    item.label.length > 160 ||
    !Number.isInteger(item.display_order) ||
    item.display_order < 0
  ) {
    throw new DatabaseBoundaryError(`Patient-safe display slide ${index} is malformed.`);
  }
  const itemKind = item.item_kind as PresentationItemKind;
  const expectedDisclosure = PRESENTATION_DISCLOSURE_LABELS[itemKind];
  if (item.disclosure_label !== expectedDisclosure) {
    throw new DatabaseBoundaryError(
      `Patient-safe display slide ${index} is missing its disclosure label.`,
    );
  }
  return {
    itemKind,
    label: item.label,
    displayOrder: item.display_order,
    disclosureLabel: expectedDisclosure,
    slideKind: presentationSlideKind(itemKind),
  };
}

/**
 * Reads the patient-safe display projection for a token-paired display.
 * The raw pairing token is hashed before dispatch; only the 64-hex hash
 * ever reaches the database. Expired/revoked sessions project to the
 * neutral lock view; denials never distinguish unknown sessions from wrong
 * tokens.
 */
export async function readPatientSafeDisplay(
  tx: TenantTransaction,
  input: ReadPatientSafeDisplayInput,
): Promise<PatientSafeDisplayViewModel> {
  assertUuid(input.sessionId, "sessionId");
  if (!input.pairingToken || input.pairingToken.length > 256) {
    throw new DatabaseBoundaryError("pairingToken is invalid.");
  }

  interface DisplayPayload {
    readonly display_state: string;
    readonly session_id?: string;
    readonly session_status?: string;
    readonly display_label?: string;
    readonly expires_at?: string;
    readonly manifest_version_number?: number;
    readonly items?: DisplaySlideRow[];
    readonly lock_reason?: string;
  }

  try {
    const { rows } = await tx.query<{ payload: DisplayPayload }>(
      "select graftvision_private.read_patient_safe_display($1::uuid, $2::text) as payload",
      [input.sessionId, hashPairingToken(input.pairingToken)],
    );

    const payload: DisplayPayload | undefined = rows[0]?.payload;
    if (!payload || typeof payload !== "object") {
      throw new DatabaseBoundaryError("Failed to read the patient-safe display.");
    }

    if (payload.display_state === "lock") {
      const sessionIdOut = payload.session_id;
      const lockReason =
        payload.lock_reason === "revoked" || payload.lock_reason === "expired"
          ? payload.lock_reason
          : undefined;
      const displayLabel = payload.display_label;
      if (
        !sessionIdOut ||
        !uuidPattern.test(sessionIdOut) ||
        lockReason === undefined ||
        typeof displayLabel !== "string"
      ) {
        throw new DatabaseBoundaryError("Patient-safe display lock view is malformed.");
      }
      // The lock view is the entire contract: no slides, no manifest, no
      // patient or clinical content may accompany it.
      return {
        displayState: "lock",
        sessionId: sessionIdOut,
        lockReason,
        displayLabel,
      };
    }

    if (payload.display_state !== "slides") {
      throw new DatabaseBoundaryError("Failed to read the patient-safe display.");
    }
    const sessionIdOut = payload.session_id;
    const sessionStatus =
      payload.session_status === "created" || payload.session_status === "paired"
        ? payload.session_status
        : undefined;
    const displayLabel = payload.display_label;
    const expiresAt = payload.expires_at;
    const manifestVersionNumber = payload.manifest_version_number;
    const items = payload.items;
    if (
      !sessionIdOut ||
      !uuidPattern.test(sessionIdOut) ||
      sessionStatus === undefined ||
      typeof displayLabel !== "string" ||
      typeof expiresAt !== "string" ||
      typeof manifestVersionNumber !== "number" ||
      !Number.isInteger(manifestVersionNumber) ||
      !Array.isArray(items) ||
      items.length === 0
    ) {
      throw new DatabaseBoundaryError("Patient-safe display is malformed.");
    }

    const slides = items.map(toSlide).sort((a, b) => a.displayOrder - b.displayOrder);

    return {
      displayState: "slides",
      sessionId: sessionIdOut,
      sessionStatus,
      displayLabel,
      expiresAt,
      manifestVersionNumber,
      slides,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the patient-safe display.");
  }
}
