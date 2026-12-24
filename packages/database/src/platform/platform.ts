import "server-only";

import { DatabaseBoundaryError, type TenantTransaction } from "../server";

/**
 * PLATFORM-001 / PLATFORM-002 — platform administration server boundary.
 *
 * The platform owner manages clinics (list/detail, grant/suspend/block/reactivate
 * access, plan assignment) and platform users (list, assign/remove platform
 * roles) through the controlled `graftvision_private` functions. Every read
 * projection is operational metadata only: identifiers, statuses, plan limits,
 * usage aggregates, backup coverage, and payment standing. No patient,
 * consultation, report, or scan content ever crosses this boundary.
 *
 * All functions require the caller's application session to carry platform
 * authority scope bound to a live PLATFORM_OWNER role; the database enforces
 * this on every call and fails closed otherwise.
 */

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

export const PLATFORM_CLINIC_STATUSES = ["active", "suspended", "inactive", "blocked"] as const;

export type PlatformClinicStatus = (typeof PLATFORM_CLINIC_STATUSES)[number];

export const PLATFORM_GRANTABLE_ROLES = ["PLATFORM_ADMIN", "PLATFORM_SUPPORT"] as const;

export type PlatformGrantableRole = (typeof PLATFORM_GRANTABLE_ROLES)[number];

export const PLATFORM_ACCESS_REASON_MAX_LENGTH = 1000;

const statusSet = new Set<string>(PLATFORM_CLINIC_STATUSES);
const grantableRoleSet = new Set<string>(PLATFORM_GRANTABLE_ROLES);

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) {
    throw new DatabaseBoundaryError(`${name} must be a valid UUID.`);
  }
}

function assertReason(value: string): void {
  if (!value || !value.trim() || value.length > PLATFORM_ACCESS_REASON_MAX_LENGTH) {
    throw new DatabaseBoundaryError("reason is invalid.");
  }
}

export interface PlatformAuthorityInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
}

function validateAuthority(input: PlatformAuthorityInput): void {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
}

export interface ClinicSummary {
  readonly clinicId: string;
  readonly name: string;
  readonly status: string;
  readonly subscriptionStatus: string | null;
  readonly planCode: string | null;
  readonly billingPeriod: string | null;
  readonly createdAt: string;
}

export interface ListClinicsInput extends PlatformAuthorityInput {
  readonly statusFilter?: PlatformClinicStatus | null;
}

function assertStatusFilter(
  value: string | null | undefined,
): asserts value is PlatformClinicStatus | null | undefined {
  if (value !== null && value !== undefined && !statusSet.has(value)) {
    throw new DatabaseBoundaryError("statusFilter is invalid.");
  }
}

/**
 * Lists clinics for the platform owner. Metadata only.
 */
export async function listClinics(
  tx: TenantTransaction,
  input: ListClinicsInput,
): Promise<readonly ClinicSummary[]> {
  validateAuthority(input);
  assertStatusFilter(input.statusFilter);

  try {
    const { rows } = await tx.query<{
      clinic_id: string;
      name: string;
      status: string;
      subscription_status: string | null;
      plan_code: string | null;
      billing_period: string | null;
      created_at: string;
    }>(
      "select * from graftvision_private.list_clinics_for_platform($1::uuid, $2::uuid, $3::text)",
      [input.applicationSessionId, input.providerIdentityId, input.statusFilter ?? null],
    );

    return rows.map((row) => {
      if (
        !uuidPattern.test(row.clinic_id) ||
        typeof row.name !== "string" ||
        typeof row.status !== "string" ||
        typeof row.created_at !== "string" ||
        (row.subscription_status !== null && typeof row.subscription_status !== "string") ||
        (row.plan_code !== null && typeof row.plan_code !== "string") ||
        (row.billing_period !== null && typeof row.billing_period !== "string")
      ) {
        throw new DatabaseBoundaryError("Failed to list clinics for the platform.");
      }
      return {
        clinicId: row.clinic_id,
        name: row.name,
        status: row.status,
        subscriptionStatus: row.subscription_status,
        planCode: row.plan_code,
        billingPeriod: row.billing_period,
        createdAt: row.created_at,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to list clinics for the platform.");
  }
}

export interface ClinicDetail {
  readonly clinicId: string;
  readonly name: string;
  readonly clinicCode: string;
  readonly status: string;
  readonly timezone: string | null;
  readonly createdAt: string;
  readonly subscriptionStatus: string | null;
  readonly planCode: string | null;
  readonly planName: string | null;
  readonly billingPeriod: string | null;
  readonly maxDoctors: number | null;
  readonly maxPatients: number | null;
  /** bigint arrives as a decimal string. */
  readonly maxStorageBytes: string | null;
  readonly maxConsultationsPerMonth: number | null;
  readonly currentPeriodStart: string | null;
  readonly currentPeriodEnd: string | null;
  readonly graceUntil: string | null;
  readonly doctorCount: number | null;
  readonly patientCount: number | null;
  readonly reportsGenerated: number | null;
  /** bigint arrives as a decimal string. */
  readonly dataVolumeBytes: string | null;
  /** numeric arrives as a decimal string; null when never backed up. */
  readonly backupCoveragePct: string | null;
  readonly lastSuccessfulBackupAt: string | null;
  readonly consecutiveBackupFailures: number | null;
}

export interface GetClinicDetailInput extends PlatformAuthorityInput {
  readonly clinicId: string;
}

function assertNullableInt(value: unknown, name: string): asserts value is number | null {
  if (value !== null && (!Number.isInteger(value) || (value as number) < 0)) {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

function assertNullableText(value: unknown, name: string): asserts value is string | null {
  if (value !== null && typeof value !== "string") {
    throw new DatabaseBoundaryError(`${name} is invalid.`);
  }
}

/**
 * Reads one clinic's operational detail. Metadata only: plan limits, current
 * usage aggregates, backup coverage, and payment standing.
 */
export async function getClinicDetail(
  tx: TenantTransaction,
  input: GetClinicDetailInput,
): Promise<ClinicDetail> {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");

  try {
    const { rows } = await tx.query<Record<string, unknown>>(
      "select * from graftvision_private.get_clinic_detail_for_platform($1::uuid, $2::uuid, $3::uuid)",
      [input.applicationSessionId, input.providerIdentityId, input.clinicId],
    );
    const row = rows[0];
    if (!row || !uuidPattern.test(String(row.clinic_id))) {
      throw new DatabaseBoundaryError("Failed to read the clinic detail.");
    }
    assertNullableText(row.name, "name");
    assertNullableText(row.clinic_code, "clinicCode");
    assertNullableText(row.status, "status");
    assertNullableText(row.timezone, "timezone");
    assertNullableText(row.created_at, "createdAt");
    assertNullableText(row.subscription_status, "subscriptionStatus");
    assertNullableText(row.plan_code, "planCode");
    assertNullableText(row.plan_name, "planName");
    assertNullableText(row.billing_period, "billingPeriod");
    assertNullableInt(row.max_doctors, "maxDoctors");
    assertNullableInt(row.max_patients, "maxPatients");
    assertNullableText(row.max_storage_bytes, "maxStorageBytes");
    assertNullableInt(row.max_consultations_per_month, "maxConsultationsPerMonth");
    assertNullableText(row.current_period_start, "currentPeriodStart");
    assertNullableText(row.current_period_end, "currentPeriodEnd");
    assertNullableText(row.grace_until, "graceUntil");
    assertNullableInt(row.doctor_count, "doctorCount");
    assertNullableInt(row.patient_count, "patientCount");
    assertNullableInt(row.reports_generated, "reportsGenerated");
    assertNullableText(row.data_volume_bytes, "dataVolumeBytes");
    assertNullableText(row.backup_coverage_pct, "backupCoveragePct");
    assertNullableText(row.last_successful_backup_at, "lastSuccessfulBackupAt");
    assertNullableInt(row.consecutive_backup_failures, "consecutiveBackupFailures");
    if (
      typeof row.name !== "string" ||
      typeof row.clinic_code !== "string" ||
      typeof row.status !== "string" ||
      typeof row.created_at !== "string"
    ) {
      throw new DatabaseBoundaryError("Failed to read the clinic detail.");
    }
    return {
      clinicId: String(row.clinic_id),
      name: row.name,
      clinicCode: row.clinic_code,
      status: row.status,
      timezone: row.timezone,
      createdAt: row.created_at,
      subscriptionStatus: row.subscription_status,
      planCode: row.plan_code,
      planName: row.plan_name,
      billingPeriod: row.billing_period,
      maxDoctors: row.max_doctors,
      maxPatients: row.max_patients,
      maxStorageBytes: row.max_storage_bytes,
      maxConsultationsPerMonth: row.max_consultations_per_month,
      currentPeriodStart: row.current_period_start,
      currentPeriodEnd: row.current_period_end,
      graceUntil: row.grace_until,
      doctorCount: row.doctor_count,
      patientCount: row.patient_count,
      reportsGenerated: row.reports_generated,
      dataVolumeBytes: row.data_volume_bytes,
      backupCoveragePct: row.backup_coverage_pct,
      lastSuccessfulBackupAt: row.last_successful_backup_at,
      consecutiveBackupFailures: row.consecutive_backup_failures,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the clinic detail.");
  }
}

export interface ClinicOverviewRow {
  readonly clinicId: string;
  readonly name: string;
  readonly clinicCode: string;
  readonly status: string;
  readonly subscriptionStatus: string | null;
  readonly planCode: string | null;
  readonly planName: string | null;
  readonly billingPeriod: string | null;
  readonly onboardingStage: string | null;
  readonly doctorCount: number | null;
  readonly maxDoctors: number | null;
  readonly patientCount: number | null;
  readonly maxPatients: number | null;
  readonly reportsGenerated: number | null;
  readonly maxConsultationsPerMonth: number | null;
  /** bigint arrives as a decimal string. */
  readonly dataVolumeBytes: string | null;
  /** bigint arrives as a decimal string. */
  readonly maxStorageBytes: string | null;
  /** numeric arrives as a decimal string; null when never backed up. */
  readonly backupCoveragePct: string | null;
  readonly lastSuccessfulBackupAt: string | null;
  readonly graceUntil: string | null;
  readonly daysUntilPeriodEnd: number | null;
}

/**
 * Reads the complete per-clinic operational overview. Metadata only:
 * onboarding stage, usage vs plan limits, data volume, backup coverage %,
 * and payment standing.
 */
export async function getClinicOverview(
  tx: TenantTransaction,
  input: PlatformAuthorityInput,
): Promise<readonly ClinicOverviewRow[]> {
  validateAuthority(input);

  try {
    const { rows } = await tx.query<Record<string, unknown>>(
      "select * from graftvision_private.platform_clinic_overview($1::uuid, $2::uuid)",
      [input.applicationSessionId, input.providerIdentityId],
    );

    return rows.map((row, index): ClinicOverviewRow => {
      try {
        if (!uuidPattern.test(String(row.clinic_id))) throw new Error("clinicId");
        assertNullableText(row.name, "name");
        assertNullableText(row.clinic_code, "clinicCode");
        assertNullableText(row.status, "status");
        if (
          typeof row.name !== "string" ||
          typeof row.clinic_code !== "string" ||
          typeof row.status !== "string"
        ) {
          throw new Error("identity");
        }
        assertNullableText(row.subscription_status, "subscriptionStatus");
        assertNullableText(row.plan_code, "planCode");
        assertNullableText(row.plan_name, "planName");
        assertNullableText(row.billing_period, "billingPeriod");
        assertNullableText(row.onboarding_stage, "onboardingStage");
        assertNullableInt(row.doctor_count, "doctorCount");
        assertNullableInt(row.max_doctors, "maxDoctors");
        assertNullableInt(row.patient_count, "patientCount");
        assertNullableInt(row.max_patients, "maxPatients");
        assertNullableInt(row.reports_generated, "reportsGenerated");
        assertNullableInt(row.max_consultations_per_month, "maxConsultationsPerMonth");
        assertNullableText(row.data_volume_bytes, "dataVolumeBytes");
        assertNullableText(row.max_storage_bytes, "maxStorageBytes");
        assertNullableText(row.backup_coverage_pct, "backupCoveragePct");
        assertNullableText(row.last_successful_backup_at, "lastSuccessfulBackupAt");
        assertNullableText(row.grace_until, "graceUntil");
        assertNullableInt(row.days_until_period_end, "daysUntilPeriodEnd");
      } catch {
        throw new DatabaseBoundaryError(`Failed to read the clinic overview (row ${index}).`);
      }
      return {
        clinicId: String(row.clinic_id),
        name: row.name,
        clinicCode: row.clinic_code,
        status: row.status,
        subscriptionStatus: row.subscription_status,
        planCode: row.plan_code,
        planName: row.plan_name,
        billingPeriod: row.billing_period,
        onboardingStage: row.onboarding_stage,
        doctorCount: row.doctor_count,
        maxDoctors: row.max_doctors,
        patientCount: row.patient_count,
        maxPatients: row.max_patients,
        reportsGenerated: row.reports_generated,
        maxConsultationsPerMonth: row.max_consultations_per_month,
        dataVolumeBytes: row.data_volume_bytes,
        maxStorageBytes: row.max_storage_bytes,
        backupCoveragePct: row.backup_coverage_pct,
        lastSuccessfulBackupAt: row.last_successful_backup_at,
        graceUntil: row.grace_until,
        daysUntilPeriodEnd: row.days_until_period_end,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to read the clinic overview.");
  }
}

export interface ClinicAccessInput extends PlatformAuthorityInput {
  readonly clinicId: string;
  readonly reason: string;
}

export interface ClinicAccessResult {
  readonly isNew: boolean;
  readonly clinicId: string;
  readonly previousStatus: string;
  readonly newStatus: string;
}

function validateClinicAccessInput(input: ClinicAccessInput): void {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");
  assertReason(input.reason);
}

async function transitionClinicAccess(
  tx: TenantTransaction,
  functionName: string,
  input: ClinicAccessInput,
): Promise<ClinicAccessResult> {
  validateClinicAccessInput(input);
  try {
    const { rows } = await tx.query<{
      is_new: boolean;
      clinic_id: string;
      previous_status: string;
      new_status: string;
    }>(
      `select * from graftvision_private.${functionName}($1::uuid, $2::uuid, $3::uuid, $4::text)`,
      [input.applicationSessionId, input.providerIdentityId, input.clinicId, input.reason],
    );
    const row = rows[0];
    if (
      !row ||
      typeof row.is_new !== "boolean" ||
      !uuidPattern.test(row.clinic_id) ||
      typeof row.previous_status !== "string" ||
      typeof row.new_status !== "string"
    ) {
      throw new DatabaseBoundaryError("Failed to change the clinic access state.");
    }
    return {
      isNew: row.is_new,
      clinicId: row.clinic_id,
      previousStatus: row.previous_status,
      newStatus: row.new_status,
    };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to change the clinic access state.");
  }
}

/** Grants access to an inactive clinic (inactive -> active). */
export async function grantClinicAccess(
  tx: TenantTransaction,
  input: ClinicAccessInput,
): Promise<ClinicAccessResult> {
  return transitionClinicAccess(tx, "platform_grant_clinic_access", input);
}

/** Suspends an active clinic (active -> suspended). */
export async function suspendClinic(
  tx: TenantTransaction,
  input: ClinicAccessInput,
): Promise<ClinicAccessResult> {
  return transitionClinicAccess(tx, "platform_suspend_clinic", input);
}

/** Blocks a clinic for abuse (active/suspended -> blocked). */
export async function blockClinic(
  tx: TenantTransaction,
  input: ClinicAccessInput,
): Promise<ClinicAccessResult> {
  return transitionClinicAccess(tx, "platform_block_clinic", input);
}

/** Reinstates a suspended or blocked clinic (suspended/blocked -> active). */
export async function reactivateClinic(
  tx: TenantTransaction,
  input: ClinicAccessInput,
): Promise<ClinicAccessResult> {
  return transitionClinicAccess(tx, "platform_reactivate_clinic", input);
}

export interface AssignPlanInput extends PlatformAuthorityInput {
  readonly clinicId: string;
  readonly planCode: string;
  readonly reason: string;
}

export interface AssignPlanResult {
  readonly isNew: boolean;
  readonly clinicId: string;
  readonly planCode: string;
}

const planCodePattern = /^[a-z][a-z0-9-]{2,62}$/;

/**
 * Assigns a subscription plan to a clinic. Deactivated plans are refused by
 * the database; assigning the current plan is an idempotent no-op.
 */
export async function assignPlan(
  tx: TenantTransaction,
  input: AssignPlanInput,
): Promise<AssignPlanResult> {
  validateAuthority(input);
  assertUuid(input.clinicId, "clinicId");
  if (!planCodePattern.test(input.planCode)) {
    throw new DatabaseBoundaryError("planCode is invalid.");
  }
  assertReason(input.reason);

  try {
    const { rows } = await tx.query<{
      is_new: boolean;
      clinic_id: string;
      plan_code: string;
    }>(
      "select * from graftvision_private.platform_assign_plan($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text)",
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.clinicId,
        input.planCode,
        input.reason,
      ],
    );
    const row = rows[0];
    if (
      !row ||
      typeof row.is_new !== "boolean" ||
      !uuidPattern.test(row.clinic_id) ||
      typeof row.plan_code !== "string"
    ) {
      throw new DatabaseBoundaryError("Failed to assign the plan.");
    }
    return { isNew: row.is_new, clinicId: row.clinic_id, planCode: row.plan_code };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to assign the plan.");
  }
}

export interface PlatformUserSummary {
  readonly id: string;
  readonly externalIdentityId: string | null;
  readonly status: string;
  readonly roleCodes: readonly string[];
  readonly createdAt: string;
}

/** Lists platform users with their platform roles. Operational metadata only. */
export async function listPlatformUsers(
  tx: TenantTransaction,
  input: PlatformAuthorityInput,
): Promise<readonly PlatformUserSummary[]> {
  validateAuthority(input);

  try {
    const { rows } = await tx.query<{
      id: string;
      external_identity_id: string | null;
      status: string;
      role_codes: string[];
      created_at: string;
    }>("select * from graftvision_private.list_platform_users($1::uuid, $2::uuid)", [
      input.applicationSessionId,
      input.providerIdentityId,
    ]);

    return rows.map((row) => {
      if (
        !uuidPattern.test(row.id) ||
        (row.external_identity_id !== null && typeof row.external_identity_id !== "string") ||
        typeof row.status !== "string" ||
        !Array.isArray(row.role_codes) ||
        !row.role_codes.every((code) => typeof code === "string") ||
        typeof row.created_at !== "string"
      ) {
        throw new DatabaseBoundaryError("Failed to list platform users.");
      }
      return {
        id: row.id,
        externalIdentityId: row.external_identity_id,
        status: row.status,
        roleCodes: row.role_codes,
        createdAt: row.created_at,
      };
    });
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to list platform users.");
  }
}

export interface PlatformRoleChangeInput extends PlatformAuthorityInput {
  readonly targetUserId: string;
  readonly roleCode: PlatformGrantableRole;
  readonly reason: string;
}

export interface PlatformRoleChangeResult {
  readonly isNew: boolean;
  readonly platformUserId: string;
  readonly roleCode: string;
}

function assertGrantableRole(value: string): asserts value is PlatformGrantableRole {
  if (!grantableRoleSet.has(value)) {
    throw new DatabaseBoundaryError("roleCode is not a grantable platform role.");
  }
}

function validateRoleChangeInput(input: PlatformRoleChangeInput): void {
  validateAuthority(input);
  assertUuid(input.targetUserId, "targetUserId");
  assertGrantableRole(input.roleCode);
  assertReason(input.reason);
}

async function changePlatformRole(
  tx: TenantTransaction,
  functionName: string,
  input: PlatformRoleChangeInput,
): Promise<PlatformRoleChangeResult> {
  validateRoleChangeInput(input);
  try {
    const { rows } = await tx.query<{
      is_new: boolean;
      platform_user_id: string;
      role_code: string;
    }>(
      `select * from graftvision_private.${functionName}($1::uuid, $2::uuid, $3::uuid, $4::text, $5::text)`,
      [
        input.applicationSessionId,
        input.providerIdentityId,
        input.targetUserId,
        input.roleCode,
        input.reason,
      ],
    );
    const row = rows[0];
    if (
      !row ||
      typeof row.is_new !== "boolean" ||
      !uuidPattern.test(row.platform_user_id) ||
      typeof row.role_code !== "string"
    ) {
      throw new DatabaseBoundaryError("Failed to change the platform role.");
    }
    return { isNew: row.is_new, platformUserId: row.platform_user_id, roleCode: row.role_code };
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) throw error;
    throw new DatabaseBoundaryError("Failed to change the platform role.");
  }
}

/**
 * Assigns PLATFORM_ADMIN or PLATFORM_SUPPORT to an active platform user.
 * PLATFORM_OWNER is never grantable through this path.
 */
export async function assignPlatformConsoleRole(
  tx: TenantTransaction,
  input: PlatformRoleChangeInput,
): Promise<PlatformRoleChangeResult> {
  return changePlatformRole(tx, "assign_platform_role", input);
}

/** Removes PLATFORM_ADMIN or PLATFORM_SUPPORT from a platform user. */
export async function removePlatformConsoleRole(
  tx: TenantTransaction,
  input: PlatformRoleChangeInput,
): Promise<PlatformRoleChangeResult> {
  return changePlatformRole(tx, "remove_platform_role", input);
}
