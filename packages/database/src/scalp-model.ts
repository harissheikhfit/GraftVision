import "server-only";
import { DatabaseBoundaryError, type TenantTransaction } from "./server";
export type ModelMode =
  "synthetic_mesh" | "sparse_point_cloud" | "dense_point_cloud" | "surface_mesh";
export const MODEL_PACKAGE_VERSION = "graftvision-model-package-v1" as const;
export const modelCapabilities: Record<ModelMode, Readonly<Record<string, boolean>>> = {
  synthetic_mesh: {
    viewer: true,
    points: true,
    curves: true,
    regions: true,
    approximateMeasurements: true,
    clinicalPlanning: false,
  },
  sparse_point_cloud: {
    viewer: true,
    points: true,
    curves: false,
    regions: false,
    approximateMeasurements: true,
    clinicalPlanning: false,
  },
  dense_point_cloud: {
    viewer: true,
    points: true,
    curves: false,
    regions: true,
    approximateMeasurements: true,
    clinicalPlanning: false,
  },
  surface_mesh: {
    viewer: true,
    points: true,
    curves: true,
    regions: true,
    approximateMeasurements: true,
    clinicalPlanning: false,
  },
};
export async function createModelPackage(
  t: TenantTransaction,
  input: {
    applicationSessionId: string;
    providerIdentityId: string;
    outputManifestId: string;
    idempotencyKey: string;
  },
) {
  const r = await t.query<{ model_package_id: string; is_new: boolean }>(
    "select * from graftvision_private.create_scalp_model_package($1::uuid,$2::uuid,$3::uuid,$4::uuid)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.outputManifestId,
      input.idempotencyKey,
    ],
  );
  if (!r.rows[0]) throw new DatabaseBoundaryError("Model package creation failed.");
  return { id: r.rows[0].model_package_id, isNew: r.rows[0].is_new };
}
export async function readModelPackage(
  t: TenantTransaction,
  input: { applicationSessionId: string; providerIdentityId: string; modelPackageId: string },
) {
  const r = await t.query<{
    model_package_id: string;
    model_mode: ModelMode;
    artifact_id: string | null;
    source_kind: "reconstruction" | "direct_upload";
    upload_object_key: string | null;
  }>("select * from graftvision_private.read_scalp_model_package($1::uuid,$2::uuid,$3::uuid)", [
    input.applicationSessionId,
    input.providerIdentityId,
    input.modelPackageId,
  ]);
  if (!r.rows[0]) throw new DatabaseBoundaryError("Model package is unavailable.");
  return r.rows[0];
}

export interface CreateUploadModelPackageInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly consultationId: string;
  readonly uploadObjectKey: string;
  readonly uploadChecksum: string;
  readonly uploadByteSize: number;
  readonly uploadVertexCount: number;
}

export interface CreateUploadModelPackageResult {
  readonly id: string;
  readonly modelMode: ModelMode;
  readonly isNew: boolean;
}

/**
 * Record a direct-upload (e.g. iPhone LiDAR GLB) model package. The caller
 * must validate the GLB bytes and store them at uploadObjectKey first; the
 * database function re-validates the metadata and gates on the assigned
 * verified doctor. Re-uploading identical bytes returns the existing package.
 */
export async function createUploadModelPackage(
  t: TenantTransaction,
  input: CreateUploadModelPackageInput,
): Promise<CreateUploadModelPackageResult> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  if (input.uploadObjectKey.length === 0 || input.uploadObjectKey.length > 1024) {
    throw new DatabaseBoundaryError("uploadObjectKey is invalid.");
  }
  const r = await t.query<{
    readonly model_package_id: string;
    readonly model_mode: ModelMode;
    readonly is_new: boolean;
  }>(
    "select * from graftvision_private.create_scalp_model_package_from_upload($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text,$6::integer,$7::integer)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.consultationId,
      input.uploadObjectKey,
      input.uploadChecksum,
      input.uploadByteSize,
      input.uploadVertexCount,
    ],
  );
  const row = r.rows[0];
  if (!row) throw new DatabaseBoundaryError("Model package creation failed.");
  return { id: row.model_package_id, isNew: row.is_new, modelMode: row.model_mode };
}

export interface ModelPackageSummary {
  readonly id: string;
  readonly modelMode: ModelMode;
  readonly artifactType: string;
  readonly engineName: string;
  readonly engineVersion: string;
  readonly geometryRevision: number;
  readonly createdAt: Date;
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

function assertUuid(value: string, name: string): void {
  if (!uuidPattern.test(value)) throw new DatabaseBoundaryError(`${name} is invalid.`);
}

/**
 * List a consultation's model packages, newest first. Gated in the database
 * by the assigned-verified-doctor check, mirroring readModelPackage.
 */
export async function listModelPackages(
  t: TenantTransaction,
  input: { applicationSessionId: string; providerIdentityId: string; consultationId: string },
): Promise<readonly ModelPackageSummary[]> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  const r = await t.query<{
    readonly model_package_id: string;
    readonly model_mode: ModelMode;
    readonly artifact_type: string;
    readonly engine_name: string;
    readonly engine_version: string;
    readonly geometry_revision: number;
    readonly created_at: Date;
  }>("select * from graftvision_private.list_scalp_model_packages($1::uuid,$2::uuid,$3::uuid)", [
    input.applicationSessionId,
    input.providerIdentityId,
    input.consultationId,
  ]);
  return r.rows.map((row) => ({
    artifactType: row.artifact_type,
    createdAt: row.created_at,
    engineName: row.engine_name,
    engineVersion: row.engine_version,
    geometryRevision: row.geometry_revision,
    id: row.model_package_id,
    modelMode: row.model_mode,
  }));
}
export type ModelScreenshotViewPreset =
  "front" | "left" | "right" | "rear" | "top" | "crown" | "donor";

const modelScreenshotViewPresets: ReadonlySet<string> = new Set([
  "front",
  "left",
  "right",
  "rear",
  "top",
  "crown",
  "donor",
]);

export type ModelScreenshotDecision = "approved" | "rejected";

export interface RequestModelScreenshotCandidateInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly consultationId: string;
  readonly modelPackageId: string;
  readonly viewPreset: ModelScreenshotViewPreset;
  readonly patientSafe: boolean;
  readonly screenshotObjectKey: string;
  readonly screenshotChecksum: string;
  readonly screenshotByteSize: number;
}

/**
 * Record a version-bound screenshot candidate for a model package. The
 * database function binds the candidate to the package's current
 * model_package_version and geometry_revision; the caller must store the PNG
 * bytes at screenshotObjectKey first. Doctor-gated; never automatic.
 */
export async function requestModelScreenshotCandidate(
  t: TenantTransaction,
  input: RequestModelScreenshotCandidateInput,
): Promise<{ id: string }> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  assertUuid(input.modelPackageId, "modelPackageId");
  if (!modelScreenshotViewPresets.has(input.viewPreset)) {
    throw new DatabaseBoundaryError("viewPreset is invalid.");
  }
  if (input.screenshotObjectKey.length === 0 || input.screenshotObjectKey.length > 1024) {
    throw new DatabaseBoundaryError("screenshotObjectKey is invalid.");
  }
  if (!/^[A-Fa-f0-9]{64}$/.test(input.screenshotChecksum)) {
    throw new DatabaseBoundaryError("screenshotChecksum is invalid.");
  }
  if (
    !Number.isSafeInteger(input.screenshotByteSize) ||
    input.screenshotByteSize < 1 ||
    input.screenshotByteSize > 10_485_760
  ) {
    throw new DatabaseBoundaryError("screenshotByteSize is invalid.");
  }
  const r = await t.query<{ request_model_screenshot_candidate: string }>(
    "select graftvision_private.request_model_screenshot_candidate($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::text,$6::boolean,$7::text,$8::text,$9::integer)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.consultationId,
      input.modelPackageId,
      input.viewPreset,
      input.patientSafe,
      input.screenshotObjectKey,
      input.screenshotChecksum,
      input.screenshotByteSize,
    ],
  );
  const row = r.rows[0];
  if (!row) throw new DatabaseBoundaryError("Screenshot candidate creation failed.");
  return { id: row.request_model_screenshot_candidate };
}

export interface DecideModelScreenshotCandidateInput {
  readonly applicationSessionId: string;
  readonly providerIdentityId: string;
  readonly candidateId: string;
  readonly decision: ModelScreenshotDecision;
  readonly decisionNote?: string;
}

/**
 * Approve or reject a pending screenshot candidate. Only pending candidates
 * can be decided; the deciding doctor and timestamp are recorded on the row.
 */
export async function decideModelScreenshotCandidate(
  t: TenantTransaction,
  input: DecideModelScreenshotCandidateInput,
): Promise<void> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.candidateId, "candidateId");
  if (input.decision !== "approved" && input.decision !== "rejected") {
    throw new DatabaseBoundaryError("decision is invalid.");
  }
  if (input.decisionNote !== undefined && input.decisionNote.length > 500) {
    throw new DatabaseBoundaryError("decisionNote is invalid.");
  }
  await t.query(
    "select graftvision_private.decide_model_screenshot_candidate($1::uuid,$2::uuid,$3::uuid,$4::text,$5::text)",
    [
      input.applicationSessionId,
      input.providerIdentityId,
      input.candidateId,
      input.decision,
      input.decisionNote ?? null,
    ],
  );
}

export interface ModelScreenshotCandidateSummary {
  readonly id: string;
  readonly modelPackageId: string;
  readonly boundModelPackageVersion: string;
  readonly boundGeometryRevision: number;
  readonly viewPreset: ModelScreenshotViewPreset;
  readonly screenshotObjectKey: string;
  readonly patientSafe: boolean;
  readonly status: "candidate" | "approved" | "rejected";
  readonly createdBy: string;
  readonly createdAt: Date;
  readonly decidedBy: string | null;
  readonly decidedAt: Date | null;
  readonly decisionNote: string | null;
}

/**
 * List a consultation's screenshot candidates, newest first, with decision
 * audit columns. Gated in the database by the assigned-verified-doctor check.
 */
export async function listModelScreenshotCandidates(
  t: TenantTransaction,
  input: { applicationSessionId: string; providerIdentityId: string; consultationId: string },
): Promise<readonly ModelScreenshotCandidateSummary[]> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  const r = await t.query<{
    readonly candidate_id: string;
    readonly model_package_id: string;
    readonly bound_model_package_version: string;
    readonly bound_geometry_revision: number;
    readonly view_preset: ModelScreenshotViewPreset;
    readonly screenshot_object_key: string;
    readonly patient_safe: boolean;
    readonly status: "candidate" | "approved" | "rejected";
    readonly created_by: string;
    readonly created_at: Date;
    readonly decided_by: string | null;
    readonly decided_at: Date | null;
    readonly decision_note: string | null;
  }>(
    "select * from graftvision_private.list_model_screenshot_candidates($1::uuid,$2::uuid,$3::uuid)",
    [input.applicationSessionId, input.providerIdentityId, input.consultationId],
  );
  return r.rows.map((row) => ({
    boundGeometryRevision: row.bound_geometry_revision,
    boundModelPackageVersion: row.bound_model_package_version,
    createdAt: row.created_at,
    createdBy: row.created_by,
    decidedAt: row.decided_at,
    decidedBy: row.decided_by,
    decisionNote: row.decision_note,
    id: row.candidate_id,
    modelPackageId: row.model_package_id,
    patientSafe: row.patient_safe,
    screenshotObjectKey: row.screenshot_object_key,
    status: row.status,
    viewPreset: row.view_preset,
  }));
}

export interface PatientSafeModelScreenshot {
  readonly id: string;
  readonly modelPackageId: string;
  readonly boundModelPackageVersion: string;
  readonly boundGeometryRevision: number;
  readonly viewPreset: ModelScreenshotViewPreset;
  readonly screenshotObjectKey: string;
  readonly approvedAt: Date;
}

/**
 * Patient-safe projection: only approved, patient-safe screenshots, with a
 * content-minimised column set. Internal overlays cannot leak through this
 * projection — the table carries no overlay references by construction.
 */
export async function listPatientSafeModelScreenshots(
  t: TenantTransaction,
  input: { applicationSessionId: string; providerIdentityId: string; consultationId: string },
): Promise<readonly PatientSafeModelScreenshot[]> {
  assertUuid(input.applicationSessionId, "applicationSessionId");
  assertUuid(input.providerIdentityId, "providerIdentityId");
  assertUuid(input.consultationId, "consultationId");
  const r = await t.query<{
    readonly candidate_id: string;
    readonly model_package_id: string;
    readonly bound_model_package_version: string;
    readonly bound_geometry_revision: number;
    readonly view_preset: ModelScreenshotViewPreset;
    readonly screenshot_object_key: string;
    readonly approved_at: Date;
  }>(
    "select * from graftvision_private.list_patient_safe_model_screenshots($1::uuid,$2::uuid,$3::uuid)",
    [input.applicationSessionId, input.providerIdentityId, input.consultationId],
  );
  return r.rows.map((row) => ({
    approvedAt: row.approved_at,
    boundGeometryRevision: row.bound_geometry_revision,
    boundModelPackageVersion: row.bound_model_package_version,
    id: row.candidate_id,
    modelPackageId: row.model_package_id,
    screenshotObjectKey: row.screenshot_object_key,
    viewPreset: row.view_preset,
  }));
}
