import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * APPROVAL-003 — doctor review notifications and the review queue.
 *
 * Server-only boundary over the controlled SQL functions in
 * `20260929150000_approval_review_notifications.sql`. A review notification
 * is a durable, auditable "review requested" ledger row written when a
 * clinical approval is submitted; delivery channels (email, push) are out of
 * scope and documented as such. The live review queue is read from the
 * approval ledger itself.
 */

export interface RequestReviewNotificationInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly clinicId: string;
  readonly approvalId: string;
  readonly idempotencyKey: string;
}

export interface ReviewNotificationResult {
  readonly notificationId: string;
  readonly alreadyRequested: boolean;
}

export interface ReviewQueueItem {
  readonly approvalId: string;
  readonly resourceType: string;
  readonly resourceRootId: string;
  readonly resourceId: string;
  readonly sourceRevision: number;
  readonly dependencyRevisions: Readonly<Record<string, number>>;
  readonly patientId: string | null;
  readonly requestedByPlatformUserId: string;
  readonly createdAt: string;
  readonly notificationRequested: boolean;
  readonly notificationRequestedAt: string | null;
}

interface RawReviewQueueItem {
  readonly approval_id: string;
  readonly resource_type: string;
  readonly resource_root_id: string;
  readonly resource_id: string;
  readonly source_revision: number;
  readonly dependency_revisions: Readonly<Record<string, number>> | null;
  readonly patient_id: string | null;
  readonly requested_by_platform_user_id: string;
  readonly created_at: string;
  readonly notification_requested: boolean;
  readonly notification_requested_at: string | null;
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function assertUuid(value: string, name: string): void {
  if (!UUID_PATTERN.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a UUID.`);
  }
}

function mapDatabaseError(error: unknown, operation: string): never {
  throw new DatabaseBoundaryError(
    `${operation} failed: ${error instanceof Error ? error.message : "unknown database error"}`,
  );
}

export async function requestReviewNotification(
  tx: TenantTransaction,
  input: RequestReviewNotificationInput,
): Promise<ReviewNotificationResult> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.clinicId, "clinicId");
  assertUuid(input.approvalId, "approvalId");
  assertUuid(input.idempotencyKey, "idempotencyKey");

  try {
    const { rows } = await tx.query<{
      notification_id: string;
      already_requested: boolean;
    }>(
      "select * from graftvision_private.request_review_notification($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.approvalId,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (row === undefined) {
      throw new DatabaseBoundaryError("requestReviewNotification returned no row.");
    }
    return { notificationId: row.notification_id, alreadyRequested: row.already_requested };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "requestReviewNotification");
  }
}

export async function readReviewQueue(
  tx: TenantTransaction,
  input: {
    readonly applicationSessionId: string;
    readonly providerIdentityId: string;
    readonly clinicId: string;
  },
): Promise<readonly ReviewQueueItem[]> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.clinicId, "clinicId");

  try {
    const { rows } = await tx.query<{ queue: RawReviewQueueItem[] }>(
      "select graftvision_private.read_review_queue($1::uuid, $2::uuid, $3::uuid) as queue",
      [input.applicationSessionId, input.providerIdentityId, input.clinicId],
    );
    const queue = rows[0]?.queue;
    if (!Array.isArray(queue)) {
      throw new DatabaseBoundaryError("readReviewQueue returned an invalid queue.");
    }
    return queue.map((item) => ({
      approvalId: item.approval_id,
      resourceType: item.resource_type,
      resourceRootId: item.resource_root_id,
      resourceId: item.resource_id,
      sourceRevision: item.source_revision,
      dependencyRevisions: item.dependency_revisions ?? {},
      patientId: item.patient_id,
      requestedByPlatformUserId: item.requested_by_platform_user_id,
      createdAt: item.created_at,
      notificationRequested: item.notification_requested,
      notificationRequestedAt: item.notification_requested_at,
    }));
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    mapDatabaseError(error, "readReviewQueue");
  }
}
