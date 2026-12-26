import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * SURGERY-001 — server-only boundary over the surgery-day episode lifecycle:
 * Doctor-only episode creation anchored to the exact approved graft-plan
 * revision, revision-guarded lifecycle transitions, and a read-only episode
 * view. The original consultation is never mutated here.
 */

export type SurgeryEpisodeState = "scheduled" | "in_progress" | "completed" | "cancelled";

export interface CreateSurgeryEpisodeInput {
  applicationSessionId: string;
  providerIdentityId: string;
  consultationId: string;
  /** ISO calendar date (YYYY-MM-DD) of the surgery day. */
  episodeDate: string;
  approvalRequestId: string;
  idempotencyKey: string;
}

export interface CreateSurgeryEpisodeResult {
  episodeId: string;
  revision: number;
  isNew: boolean;
}

export interface TransitionSurgeryEpisodeInput {
  applicationSessionId: string;
  providerIdentityId: string;
  episodeId: string;
  expectedRevision: number;
  toState: SurgeryEpisodeState;
  /**
   * Doctor-supplied reason for the transition. Mandatory (1-1000 chars) for
   * lifecycle endings under the versioned `surgery-transition-v1` rule
   * (cancellation, completion); optional otherwise. Enforced in SQL too.
   */
  reason?: string | null;
  idempotencyKey: string;
}

export interface TransitionSurgeryEpisodeResult {
  revision: number;
  isNew: boolean;
}

export interface SurgeryEpisodeView {
  episodeId: string;
  consultationId: string;
  patientId: string;
  episodeDate: string;
  episodeState: SurgeryEpisodeState;
  preliminaryPlanLink: {
    approvalRequestId: string;
    resourceRootId: string;
    resourceId: string;
    sourceRevision: number;
    dependencyRevisions: Record<string, unknown>;
  };
  revision: number;
  createdAt: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;
const datePattern = /^\d{4}-\d{2}-\d{2}$/;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

const episodeStates: readonly SurgeryEpisodeState[] = [
  "scheduled",
  "in_progress",
  "completed",
  "cancelled",
];

function validateCreate(input: CreateSurgeryEpisodeInput): void {
  assertSession(input);
  assertUuid(input.consultationId, "consultationId");
  assertUuid(input.approvalRequestId, "approvalRequestId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!datePattern.test(input.episodeDate)) {
    throw new DatabaseBoundaryError("episodeDate must be YYYY-MM-DD.");
  }
}

function validateTransition(input: TransitionSurgeryEpisodeInput): void {
  assertSession(input);
  assertUuid(input.episodeId, "episodeId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (!episodeStates.includes(input.toState)) {
    throw new DatabaseBoundaryError("toState is invalid.");
  }
  if (input.reason != null) {
    const trimmed = input.reason.trim();
    if (trimmed.length === 0 || input.reason.length > 1000) {
      throw new DatabaseBoundaryError("reason must be 1-1000 characters.");
    }
  }
}

export async function createSurgeryEpisode(
  tx: TenantTransaction,
  input: CreateSurgeryEpisodeInput,
): Promise<CreateSurgeryEpisodeResult> {
  validateCreate(input);

  try {
    const { rows } = await tx.query<{
      episode_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.create_surgery_episode($1::uuid, $2::uuid, $3::uuid, $4::date, $5::uuid, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.consultationId,
        input.episodeDate,
        input.approvalRequestId,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("create_surgery_episode returned no row.");
    return { episodeId: row.episode_id, revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("create_surgery_episode failed.");
  }
}

export async function transitionSurgeryEpisode(
  tx: TenantTransaction,
  input: TransitionSurgeryEpisodeInput,
): Promise<TransitionSurgeryEpisodeResult> {
  validateTransition(input);

  try {
    const { rows } = await tx.query<{
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.transition_surgery_episode($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::text, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.episodeId,
        input.expectedRevision,
        input.toState,
        input.reason ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("transition_surgery_episode returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("transition_surgery_episode failed.");
  }
}

export async function getSurgeryEpisode(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    episodeId: string;
  },
): Promise<SurgeryEpisodeView> {
  assertSession(input);
  assertUuid(input.episodeId, "episodeId");

  try {
    const { rows } = await tx.query<{
      episode_id: string;
      consultation_id: string;
      patient_id: string;
      episode_date: string;
      episode_state: SurgeryEpisodeState;
      preliminary_plan_link: {
        approval_request_id: string;
        resource_root_id: string;
        resource_id: string;
        source_revision: number;
        dependency_revisions: Record<string, unknown>;
      };
      revision: number;
      created_at: string;
    }>("select * from graftvision_private.get_surgery_episode($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.episodeId,
    ]);
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_surgery_episode returned no row.");
    const link = row.preliminary_plan_link;
    if (
      !link ||
      typeof link.approval_request_id !== "string" ||
      typeof link.resource_id !== "string" ||
      typeof link.source_revision !== "number"
    ) {
      throw new DatabaseBoundaryError("get_surgery_episode returned a malformed plan link.");
    }
    return {
      episodeId: row.episode_id,
      consultationId: row.consultation_id,
      patientId: row.patient_id,
      episodeDate: row.episode_date,
      episodeState: row.episode_state,
      preliminaryPlanLink: {
        approvalRequestId: link.approval_request_id,
        resourceRootId: link.resource_root_id,
        resourceId: link.resource_id,
        sourceRevision: link.source_revision,
        dependencyRevisions: link.dependency_revisions ?? {},
      },
      revision: row.revision,
      createdAt: row.created_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_surgery_episode failed.");
  }
}
