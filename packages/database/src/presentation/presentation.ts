import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PRESENT-001 — approved presentation manifest server boundary.
 *
 * Doctor-authored only: a presentation manifest is an ordered, audited
 * allowlist of already-APPROVED clinical items (via the APPROVAL-002
 * approval_request domain) for one patient/consultation, suitable for
 * later patient-facing display. This boundary never authors, edits, or
 * infers clinical content; the controlled database function rejects every
 * item that is not a doctor-approved approval in the same clinic, and
 * versions are immutable once written.
 */

export const PRESENTATION_ITEM_KINDS = [
  "graft_plan_version",
  "measurement_version",
  "hairline_design_version",
  "report_version",
] as const;

export type PresentationItemKind = (typeof PRESENTATION_ITEM_KINDS)[number];

export interface PresentationManifestItem {
  readonly itemKind: PresentationItemKind;
  readonly approvalId: string;
  readonly label: string;
  readonly displayOrder: number;
}

export interface SavePresentationManifestInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly consultationId: string;
  readonly manifestId?: string;
  readonly manifestLabel: string;
  readonly items: readonly PresentationManifestItem[];
  readonly expectedRevision: number;
  readonly idempotencyKey: string;
}

export interface SavePresentationManifestResult {
  readonly manifestId: string;
  readonly manifestVersionId: string;
  readonly revision: number;
  readonly isNew: boolean;
}

export interface PresentationManifestReadModel {
  readonly manifestId: string;
  readonly manifestLabel: string;
  readonly revision: number;
  readonly versionNumber: number;
  readonly items: readonly PresentationManifestItem[];
}

export interface ReadPresentationManifestInput {
  readonly manifestId: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const itemKindSet = new Set<string>(PRESENTATION_ITEM_KINDS);

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertOptionalUuid(value: string | undefined, name: string): void {
  if (value !== undefined) {
    assertUuid(value, name);
  }
}

function assertManifestItem(item: PresentationManifestItem, index: number): void {
  if (!itemKindSet.has(item.itemKind)) {
    throw new DatabaseBoundaryError(`items[${index}]: unknown presentation item kind.`);
  }
  assertUuid(item.approvalId, `items[${index}].approvalId`);
  if (!item.label || item.label.length > 160) {
    throw new DatabaseBoundaryError(`items[${index}].label is invalid.`);
  }
  if (!Number.isInteger(item.displayOrder) || item.displayOrder < 0) {
    throw new DatabaseBoundaryError(`items[${index}].displayOrder is invalid.`);
  }
}

function validateItems(items: readonly PresentationManifestItem[]): void {
  if (items.length === 0 || items.length > 100) {
    throw new DatabaseBoundaryError("items must be a non-empty array of at most 100 entries.");
  }
  const seenOrders = new Set<number>();
  items.forEach((item, index) => {
    assertManifestItem(item, index);
    if (seenOrders.has(item.displayOrder)) {
      throw new DatabaseBoundaryError(
        `items[${index}].displayOrder duplicates display order ${item.displayOrder}.`,
      );
    }
    seenOrders.add(item.displayOrder);
  });
}

function validateSaveInput(input: SavePresentationManifestInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  assertOptionalUuid(input.manifestId, "manifestId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!input.manifestLabel || input.manifestLabel.length > 120) {
    throw new DatabaseBoundaryError("manifestLabel is invalid.");
  }
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 0) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  validateItems(input.items);
}

function toItemJsonb(items: readonly PresentationManifestItem[]): string {
  return JSON.stringify(
    items.map((item) => ({
      item_kind: item.itemKind,
      approval_id: item.approvalId,
      label: item.label,
      display_order: item.displayOrder,
    })),
  );
}

/**
 * Saves a presentation manifest through the controlled database function.
 * Every item must reference an already-approved clinical approval in the
 * same clinic; the database rejects unapproved, foreign, unknown,
 * malformed, and duplicate-order items before anything is written.
 */
export async function savePresentationManifest(
  tx: TenantTransaction,
  input: SavePresentationManifestInput,
): Promise<SavePresentationManifestResult> {
  validateSaveInput(input);

  try {
    const { rows } = await tx.query<{
      manifest_id: string;
      version_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.save_presentation_manifest($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::text, $6::jsonb, $7::integer, $8::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.consultationId,
        input.manifestId ?? null,
        input.manifestLabel,
        toItemJsonb(input.items),
        input.expectedRevision,
        input.idempotencyKey,
      ],
    );

    if (
      !rows[0] ||
      !uuidPattern.test(rows[0].manifest_id) ||
      !uuidPattern.test(rows[0].version_id)
    ) {
      throw new DatabaseBoundaryError("Failed to save the presentation manifest.");
    }
    return {
      manifestId: rows[0].manifest_id,
      manifestVersionId: rows[0].version_id,
      revision: rows[0].revision,
      isNew: rows[0].is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to save the presentation manifest.");
  }
}

interface PresentationManifestReadRow {
  readonly manifest_id: string;
  readonly manifest_label: string;
  readonly revision: number;
  readonly version_number: number;
  readonly items: readonly {
    readonly item_kind: PresentationItemKind;
    readonly approval_id: string;
    readonly label: string;
    readonly display_order: number;
  }[];
}

function toReadItem(
  item: PresentationManifestReadRow["items"][number],
  index: number,
): PresentationManifestItem {
  if (
    !itemKindSet.has(item.item_kind) ||
    !uuidPattern.test(item.approval_id) ||
    !item.label ||
    !Number.isInteger(item.display_order)
  ) {
    throw new DatabaseBoundaryError(`Stored manifest item ${index} is malformed.`);
  }
  return {
    itemKind: item.item_kind,
    approvalId: item.approval_id,
    label: item.label,
    displayOrder: item.display_order,
  };
}

/**
 * Server-side read projection for the current presentation manifest
 * version. Items are carried verbatim from the controlled tables in
 * their stored order; no patient identifiers leave the boundary.
 */
export async function readPresentationManifest(
  tx: TenantTransaction,
  input: ReadPresentationManifestInput,
): Promise<PresentationManifestReadModel | null> {
  assertUuid(input.manifestId, "manifestId");

  try {
    const { rows } = await tx.query<PresentationManifestReadRow>(
      `select m.id as manifest_id, m.manifest_label, m.revision,
              v.version_number, v.items
         from public.presentation_manifest m
         join public.presentation_manifest_version v on v.id = m.current_version_id
        where m.id = $1::uuid`,
      [input.manifestId],
    );

    const row = rows[0];
    if (!row) {
      return null;
    }
    if (!Array.isArray(row.items) || row.items.length === 0) {
      throw new DatabaseBoundaryError("Stored manifest items are malformed.");
    }

    return {
      manifestId: row.manifest_id,
      manifestLabel: row.manifest_label,
      revision: row.revision,
      versionNumber: row.version_number,
      items: row.items.map(toReadItem),
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the presentation manifest.");
  }
}
