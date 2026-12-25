import "server-only";

import { createHash, randomBytes } from "node:crypto";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * REPORT-004 — report share link server boundary.
 *
 * A doctor may share an approved patient_safe report through an expiring,
 * single-purpose link. The boundary generates an opaque random token and
 * sends only its SHA-256 to the database; the plaintext token is returned
 * to the caller exactly once (on creation) for out-of-band handoff. There
 * is no messaging automation.
 *
 * Eligibility is enforced in the database on every redeem: only a
 * currently-approved patient_safe version resolves. Internal reports can
 * never be shared, and supersession kills live links. Share policy comes
 * from the versioned `report-share-v1` clinical rule; the database
 * functions fail closed without it.
 */

export const REPORT_SHARE_RULE_KEY = "report-share-v1";

export const REPORT_SHARE_STATUSES = ["active", "revoked", "expired"] as const;

export type ReportShareStatus = (typeof REPORT_SHARE_STATUSES)[number];

export const REPORT_SHARE_RECIPIENT_LABEL_MAX_LENGTH = 120;
export const REPORT_SHARE_TOKEN_BYTES = 32;

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const sha256Pattern = /^[0-9a-f]{64}$/;
const statusSet = new Set<string>(REPORT_SHARE_STATUSES);

function hasControlChars(value: string): boolean {
  for (const char of value) {
    const code = char.codePointAt(0) ?? 0;
    if (code <= 0x1f || (code >= 0x7f && code <= 0x9f)) {
      return true;
    }
  }
  return false;
}

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertToken(value: string, name: string): void {
  if (!sha256Pattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a 64-character lowercase hex token.`);
  }
}

function assertRecipientLabel(value: string): void {
  if (!value || value.length > REPORT_SHARE_RECIPIENT_LABEL_MAX_LENGTH || hasControlChars(value)) {
    throw new DatabaseBoundaryError("recipientLabel is invalid.");
  }
}

function assertPositiveInt(value: number, name: string): void {
  if (!Number.isInteger(value) || value < 1) {
    throw new DatabaseBoundaryError(`${name} must be a positive integer.`);
  }
}

function assertReason(value: string): void {
  if (!value || !value.trim() || value.length > 1000) {
    throw new DatabaseBoundaryError("reason is invalid.");
  }
}

interface AuthorityInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
}

function validateAuthority(input: AuthorityInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

export interface GeneratedShareToken {
  /** Plaintext token: returned exactly once at creation, never stored. */
  readonly token: string;
  /** SHA-256 of the token: the only form persisted. */
  readonly tokenSha256: string;
}

/**
 * Generates an opaque share token. The plaintext leaves this boundary
 * once — inside `CreateShareResult` when `isNew` is true — and only the
 * SHA-256 ever reaches the database.
 */
export function generateShareToken(): GeneratedShareToken {
  const token = randomBytes(REPORT_SHARE_TOKEN_BYTES).toString("hex");
  const tokenSha256 = createHash("sha256").update(token, "utf8").digest("hex");
  return { token, tokenSha256 };
}

export interface CreateShareInput extends AuthorityInput {
  readonly reportId: string;
  readonly recipientLabel: string;
  readonly expiresInHours: number;
  readonly maxDownloads: number;
  readonly idempotencyKey: string;
}

export interface CreateShareResult {
  readonly shareId: string;
  /** Present only when `isNew` is true: hand it to the patient out of band. */
  readonly token: string | null;
  readonly isNew: boolean;
  readonly expiresAt: string;
  readonly maxDownloads: number;
}

export async function createShare(
  tx: TenantTransaction,
  input: CreateShareInput,
): Promise<CreateShareResult> {
  validateAuthority(input);
  assertUuid(input.reportId, "reportId");
  assertRecipientLabel(input.recipientLabel);
  assertPositiveInt(input.expiresInHours, "expiresInHours");
  assertPositiveInt(input.maxDownloads, "maxDownloads");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  const { token, tokenSha256 } = generateShareToken();

  try {
    const { rows } = await tx.query<{
      share_id: string;
      is_new: boolean;
      expires_at: string;
      max_downloads: number;
    }>(
      "select * from graftvision_private.create_report_share($1::uuid, $2::uuid, $3::uuid, $4::text, $5::integer, $6::integer, $7::text, $8::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.reportId,
        input.recipientLabel,
        input.expiresInHours,
        input.maxDownloads,
        tokenSha256,
        input.idempotencyKey,
      ],
    );

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.share_id) ||
      typeof row.is_new !== "boolean" ||
      typeof row.expires_at !== "string" ||
      !Number.isInteger(row.max_downloads) ||
      row.max_downloads < 1
    ) {
      throw new DatabaseBoundaryError("Failed to create the report share.");
    }
    return {
      shareId: row.share_id,
      token: row.is_new ? token : null,
      isNew: row.is_new,
      expiresAt: row.expires_at,
      maxDownloads: row.max_downloads,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to create the report share.");
  }
}

export interface RedeemShareResult {
  readonly shareId: string;
  readonly reportId: string;
  readonly reportVersionId: string;
  readonly reportNumber: string;
  readonly versionNumber: number;
  readonly downloadsRemaining: number;
}

/**
 * Redeems a patient-facing share token. The token is hashed before it
 * touches the database; the database re-checks that the pinned version is
 * still the current approved patient_safe version on every redeem.
 */
export async function redeemShare(
  tx: TenantTransaction,
  token: string,
): Promise<RedeemShareResult> {
  assertToken(token, "token");
  const tokenSha256 = createHash("sha256").update(token, "utf8").digest("hex");

  try {
    const { rows } = await tx.query<{
      share_id: string;
      report_id: string;
      report_version_id: string;
      report_number: string;
      version_number: number;
      downloads_remaining: number;
    }>("select * from graftvision_private.redeem_report_share($1::text)", [tokenSha256]);

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.share_id) ||
      !uuidPattern.test(row.report_id) ||
      !uuidPattern.test(row.report_version_id) ||
      typeof row.report_number !== "string" ||
      !Number.isInteger(row.version_number) ||
      !Number.isInteger(row.downloads_remaining)
    ) {
      throw new DatabaseBoundaryError("Failed to redeem the report share.");
    }
    return {
      shareId: row.share_id,
      reportId: row.report_id,
      reportVersionId: row.report_version_id,
      reportNumber: row.report_number,
      versionNumber: row.version_number,
      downloadsRemaining: row.downloads_remaining,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to redeem the report share.");
  }
}

export interface RevokeShareInput extends AuthorityInput {
  readonly shareId: string;
  readonly reason: string;
}

export interface RevokeShareResult {
  readonly shareId: string;
  readonly isNew: boolean;
  readonly status: ReportShareStatus;
}

export async function revokeShare(
  tx: TenantTransaction,
  input: RevokeShareInput,
): Promise<RevokeShareResult> {
  validateAuthority(input);
  assertUuid(input.shareId, "shareId");
  assertReason(input.reason);

  try {
    const { rows } = await tx.query<{
      share_id: string;
      is_new: boolean;
      status: string;
    }>(
      "select * from graftvision_private.revoke_report_share($1::uuid, $2::uuid, $3::uuid, $4::text)",
      [input.applicationSessionId, input.providerIdentityId, input.shareId, input.reason],
    );

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.share_id) ||
      typeof row.is_new !== "boolean" ||
      !statusSet.has(row.status)
    ) {
      throw new DatabaseBoundaryError("Failed to revoke the report share.");
    }
    return {
      shareId: row.share_id,
      isNew: row.is_new,
      status: row.status as ReportShareStatus,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to revoke the report share.");
  }
}

export interface ReadShareInput extends AuthorityInput {
  readonly shareId: string;
}

export interface ShareReadModel {
  readonly shareId: string;
  readonly reportId: string;
  readonly reportNumber: string;
  readonly versionNumber: number;
  readonly disclosureClass: string;
  readonly recipientLabel: string;
  readonly status: ReportShareStatus;
  readonly expiresAt: string;
  readonly maxDownloads: number;
  readonly downloadCount: number;
  readonly revokedAt: string | null;
  readonly revokeReason: string | null;
}

/**
 * Doctor read projection. The token is never returned: it was issued once
 * at creation.
 */
export async function readShare(
  tx: TenantTransaction,
  input: ReadShareInput,
): Promise<ShareReadModel> {
  validateAuthority(input);
  assertUuid(input.shareId, "shareId");

  try {
    const { rows } = await tx.query<{
      share_id: string;
      report_id: string;
      report_number: string;
      version_number: number;
      disclosure_class: string;
      recipient_label: string;
      status: string;
      expires_at: string;
      max_downloads: number;
      download_count: number;
      revoked_at: string | null;
      revoke_reason: string | null;
    }>("select * from graftvision_private.read_report_share($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.shareId,
    ]);

    const row = rows[0];
    if (
      !row ||
      !uuidPattern.test(row.share_id) ||
      !uuidPattern.test(row.report_id) ||
      typeof row.report_number !== "string" ||
      !Number.isInteger(row.version_number) ||
      !statusSet.has(row.status) ||
      typeof row.expires_at !== "string" ||
      !Number.isInteger(row.max_downloads) ||
      !Number.isInteger(row.download_count)
    ) {
      throw new DatabaseBoundaryError("Failed to read the report share.");
    }
    return {
      shareId: row.share_id,
      reportId: row.report_id,
      reportNumber: row.report_number,
      versionNumber: row.version_number,
      disclosureClass: row.disclosure_class,
      recipientLabel: row.recipient_label,
      status: row.status as ReportShareStatus,
      expiresAt: row.expires_at,
      maxDownloads: row.max_downloads,
      downloadCount: row.download_count,
      revokedAt: row.revoked_at,
      revokeReason: row.revoke_reason,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the report share.");
  }
}
