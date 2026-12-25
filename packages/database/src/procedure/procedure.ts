import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PROC-001 — server-only boundary over the procedure record domain:
 * doctor-only procedure creation bound to one surgery episode (the approved
 * plan link is copied from the episode, never caller-supplied), revision
 * guarded lifecycle transitions, doctor-only team updates, and a read-only
 * view. The surgery episode and consultation rows are never mutated here.
 */

export type ProcedureState = "draft" | "in_progress" | "counts_closed" | "completed" | "cancelled";

export interface ProcedureTeamMember {
  roleCode: "DOCTOR" | "CLINICAL_ASSISTANT" | "PROCEDURE_TECHNICIAN";
  displayName: string;
  platformUserId?: string;
}

export interface CreateProcedureRecordInput {
  applicationSessionId: string;
  providerIdentityId: string;
  surgeryEpisodeId: string;
  surgeonDoctorId: string;
  team?: ProcedureTeamMember[];
  idempotencyKey: string;
}

export interface CreateProcedureRecordResult {
  procedureRecordId: string;
  revision: number;
  isNew: boolean;
}

export interface TransitionProcedureRecordInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  expectedRevision: number;
  toState: ProcedureState;
  /**
   * Doctor-supplied reason. Mandatory (1-1000 chars) for counts_closed,
   * completed and cancelled; optional otherwise. Enforced in SQL too.
   */
  reason?: string | null;
  idempotencyKey: string;
}

export interface TransitionProcedureRecordResult {
  revision: number;
  isNew: boolean;
}

export interface UpdateProcedureTeamInput {
  applicationSessionId: string;
  providerIdentityId: string;
  procedureRecordId: string;
  expectedRevision: number;
  team: ProcedureTeamMember[];
  /** Mandatory 1-1000 char doctor reason. Enforced in SQL too. */
  reason: string;
  idempotencyKey: string;
}

export interface ProcedureRecordView {
  procedureRecordId: string;
  clinicId: string;
  patientId: string;
  consultationId: string;
  surgeryEpisodeId: string;
  approvedPlanLink: Record<string, unknown>;
  surgeonDoctorId: string;
  team: ProcedureTeamMember[];
  procedureState: ProcedureState;
  startedAt: string | null;
  endedAt: string | null;
  revision: number;
  createdAt: string;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

const procedureStates: readonly ProcedureState[] = [
  "draft",
  "in_progress",
  "counts_closed",
  "completed",
  "cancelled",
];

const teamRoles = ["DOCTOR", "CLINICAL_ASSISTANT", "PROCEDURE_TECHNICIAN"] as const;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

function assertSession(input: { applicationSessionId: string; providerIdentityId: string }): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

function assertReason(reason: string | null | undefined, name: string): void {
  if (reason == null) throw new DatabaseBoundaryError(`${name} is required.`);
  if (reason.trim().length === 0 || reason.length > 1000) {
    throw new DatabaseBoundaryError(`${name} must be 1-1000 characters.`);
  }
}

function assertTeam(team: ProcedureTeamMember[] | undefined, name: string): void {
  if (team == null) return;
  if (!Array.isArray(team) || team.length > 20) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
  for (const member of team) {
    if (!member || !teamRoles.includes(member.roleCode)) {
      throw new DatabaseBoundaryError(`${name} has an invalid role.`);
    }
    if (
      !member.displayName ||
      member.displayName.trim().length === 0 ||
      member.displayName.length > 120
    ) {
      throw new DatabaseBoundaryError(`${name} has an invalid display name.`);
    }
    if (member.platformUserId != null) assertUuid(member.platformUserId, `${name} member`);
  }
}

export async function createProcedureRecord(
  tx: TenantTransaction,
  input: CreateProcedureRecordInput,
): Promise<CreateProcedureRecordResult> {
  assertSession(input);
  assertUuid(input.surgeryEpisodeId, "surgeryEpisodeId");
  assertUuid(input.surgeonDoctorId, "surgeonDoctorId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  assertTeam(input.team, "team");

  try {
    const { rows } = await tx.query<{
      procedure_record_id: string;
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.create_procedure_record($1::uuid, $2::uuid, $3::uuid, $4::uuid, $5::jsonb, $6::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.surgeryEpisodeId,
        input.surgeonDoctorId,
        JSON.stringify(
          (input.team ?? []).map((m) => ({
            role_code: m.roleCode,
            display_name: m.displayName,
            ...(m.platformUserId ? { platform_user_id: m.platformUserId } : {}),
          })),
        ),
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("create_procedure_record returned no row.");
    return {
      procedureRecordId: row.procedure_record_id,
      revision: row.revision,
      isNew: row.is_new,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("create_procedure_record failed.");
  }
}

export async function transitionProcedureRecord(
  tx: TenantTransaction,
  input: TransitionProcedureRecordInput,
): Promise<TransitionProcedureRecordResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  if (!procedureStates.includes(input.toState)) {
    throw new DatabaseBoundaryError("toState is invalid.");
  }
  if (input.reason != null) {
    const trimmed = input.reason.trim();
    if (trimmed.length === 0 || input.reason.length > 1000) {
      throw new DatabaseBoundaryError("reason must be 1-1000 characters.");
    }
  }

  try {
    const { rows } = await tx.query<{
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.transition_procedure_record($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::text, $6::text, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.expectedRevision,
        input.toState,
        input.reason ?? null,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("transition_procedure_record returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("transition_procedure_record failed.");
  }
}

export async function updateProcedureTeam(
  tx: TenantTransaction,
  input: UpdateProcedureTeamInput,
): Promise<TransitionProcedureRecordResult> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");
  assertUuid(input.idempotencyKey, "idempotencyKey");
  if (!Number.isInteger(input.expectedRevision) || input.expectedRevision < 1) {
    throw new DatabaseBoundaryError("expectedRevision is invalid.");
  }
  assertTeam(input.team, "team");
  assertReason(input.reason, "reason");

  try {
    const { rows } = await tx.query<{
      revision: number;
      is_new: boolean;
    }>(
      "select * from graftvision_private.update_procedure_team($1::uuid, $2::uuid, $3::uuid, $4::integer, $5::jsonb, $6::text, $7::uuid)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.procedureRecordId,
        input.expectedRevision,
        JSON.stringify(
          input.team.map((m) => ({
            role_code: m.roleCode,
            display_name: m.displayName,
            ...(m.platformUserId ? { platform_user_id: m.platformUserId } : {}),
          })),
        ),
        input.reason,
        input.idempotencyKey,
      ],
    );
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("update_procedure_team returned no row.");
    return { revision: row.revision, isNew: row.is_new };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("update_procedure_team failed.");
  }
}

export async function getProcedureRecord(
  tx: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    procedureRecordId: string;
  },
): Promise<ProcedureRecordView> {
  assertSession(input);
  assertUuid(input.procedureRecordId, "procedureRecordId");

  try {
    const { rows } = await tx.query<{
      procedure_record_id: string;
      clinic_id: string;
      patient_id: string;
      consultation_id: string;
      surgery_episode_id: string;
      approved_plan_link: Record<string, unknown>;
      surgeon_doctor_id: string;
      team: Array<{ role_code: string; display_name: string; platform_user_id?: string }>;
      procedure_state: ProcedureState;
      started_at: string | null;
      ended_at: string | null;
      revision: number;
      created_at: string;
    }>("select * from graftvision_private.get_procedure_record($1::uuid, $2::uuid, $3::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
      input.procedureRecordId,
    ]);
    const row = rows[0];
    if (!row) throw new DatabaseBoundaryError("get_procedure_record returned no row.");
    if (!row.approved_plan_link || typeof row.approved_plan_link !== "object") {
      throw new DatabaseBoundaryError("get_procedure_record returned a malformed plan link.");
    }
    return {
      procedureRecordId: row.procedure_record_id,
      clinicId: row.clinic_id,
      patientId: row.patient_id,
      consultationId: row.consultation_id,
      surgeryEpisodeId: row.surgery_episode_id,
      approvedPlanLink: row.approved_plan_link,
      surgeonDoctorId: row.surgeon_doctor_id,
      team: (row.team ?? []).map((m) => ({
        roleCode: m.role_code as ProcedureTeamMember["roleCode"],
        displayName: m.display_name,
        ...(m.platform_user_id ? { platformUserId: m.platform_user_id } : {}),
      })),
      procedureState: row.procedure_state,
      startedAt: row.started_at,
      endedAt: row.ended_at,
      revision: row.revision,
      createdAt: row.created_at,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("get_procedure_record failed.");
  }
}
