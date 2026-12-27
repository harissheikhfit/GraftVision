"use server";

import { randomUUID } from "node:crypto";

import { revalidatePath } from "next/cache";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  getCurrentUser,
  requireVerifiedAuthSession,
} from "@graftvision/auth/server";
import {
  createDatabasePool,
  readScalpRegions,
  saveScalpRegion,
  transitionScalpRegionLifecycle,
  type ScalpRegionBoundaryPoint,
  type ScalpRegionCode,
  type ScalpRegionReadRow,
} from "@graftvision/database";

/**
 * REGION-002 — server actions for the manual region editor (ADR-006).
 *
 * The editor works against the REGION-001 `scalp_region` domain: saves are
 * doctor-only, revision-pinned, idempotent, and audited. The editor saves
 * draft versions and submits them for review; approval itself stays in the
 * approval domain — no action here approves a region. Delete is the
 * DELETE-001 archive transition (reversible via restore; nothing is
 * hard-deleted). No auto segmentation anywhere in this path.
 */

export interface RegionEditorActionContext {
  readonly consultationId: string;
  readonly patientId: string;
}

export interface RegionEditorActionState {
  readonly message?: string;
  readonly status?: "conflict" | "denied" | "error" | "success";
  readonly revision?: number;
  readonly versionId?: string;
}

async function context() {
  const auth = await createRequestAuthClient();
  await requireVerifiedAuthSession(auth, "clinic");
  const [session, user] = await Promise.all([getActiveApplicationSession(), getCurrentUser(auth)]);
  if (!session || session.authorityScope !== "clinic" || session.clinicId !== user.clinicId) {
    throw new Error("REGION_EDITOR_DENIED");
  }
  return { session, user };
}

function state(error: unknown): RegionEditorActionState {
  const message = error instanceof Error ? error.message : "";
  if (message.includes("CONFLICT")) {
    return {
      message: "This region was updated by someone else. Refresh and try again.",
      status: "conflict",
    };
  }
  if (message.includes("DENIED")) {
    return { message: "This action is not available.", status: "denied" };
  }
  return { message: "Unable to update the region.", status: "error" };
}

export async function readScalpRegionsAction(
  _route: RegionEditorActionContext,
  consultationId: string,
): Promise<readonly ScalpRegionReadRow[] | null> {
  try {
    const { session, user } = await context();
    const pool = createDatabasePool();
    try {
      return await readScalpRegions(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        consultationId,
      });
    } finally {
      await pool.end().catch(() => undefined);
    }
  } catch {
    return null;
  }
}

async function saveRegion(
  route: RegionEditorActionContext,
  formData: FormData,
  regionStatus: "draft" | "review",
): Promise<RegionEditorActionState> {
  try {
    const { session, user } = await context();
    const pool = createDatabasePool();
    let result;
    try {
      const regionId = formData.get("regionId") as string | null;
      const points = JSON.parse(formData.get("points") as string) as ScalpRegionBoundaryPoint[];
      const regionIdValue = regionId && regionId !== "" ? regionId : undefined;
      result = await saveScalpRegion(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        consultationId: route.consultationId,
        ...(regionIdValue !== undefined ? { regionId: regionIdValue } : {}),
        regionCode: formData.get("regionCode") as string as ScalpRegionCode,
        // Editor regions are always drawn on the 3D model: the model
        // package id + geometry revision pin the exact model version.
        sourceKind: "model",
        sourceReferenceId: formData.get("modelPackageId") as string,
        sourceRevision: Number(formData.get("geometryRevision")),
        coordinateFrameVersion: "graftvision-model-normalization-v1",
        authoringMethod: "manual_draw",
        regionStatus,
        boundaryPoints: points,
        expectedRevision: Number(formData.get("expectedRevision")),
        idempotencyKey: (formData.get("idempotencyKey") as string) || randomUUID(),
      });
    } finally {
      await pool.end().catch(() => undefined);
    }
    revalidatePath(`/clinic/patients/${route.patientId}/consultations/${route.consultationId}`);
    return {
      message: regionStatus === "review" ? "Region submitted for review." : "Region draft saved.",
      status: "success",
      revision: result.revision,
      versionId: result.regionVersionId,
    };
  } catch (error) {
    return state(error);
  }
}

export async function saveRegionDraftAction(
  route: RegionEditorActionContext,
  _previous: RegionEditorActionState,
  formData: FormData,
): Promise<RegionEditorActionState> {
  return saveRegion(route, formData, "draft");
}

export async function submitRegionForReviewAction(
  route: RegionEditorActionContext,
  _previous: RegionEditorActionState,
  formData: FormData,
): Promise<RegionEditorActionState> {
  return saveRegion(route, formData, "review");
}

async function transitionRegion(
  route: RegionEditorActionContext,
  formData: FormData,
  targetState: "archived" | "active",
  verb: string,
): Promise<RegionEditorActionState> {
  try {
    const { session, user } = await context();
    const pool = createDatabasePool();
    let result;
    try {
      result = await transitionScalpRegionLifecycle(pool, {
        applicationSessionId: session.id,
        providerIdentityId: user.platformUserId,
        regionId: formData.get("regionId") as string,
        expectedRevision: Number(formData.get("expectedRevision")),
        targetState,
        reasonCode: formData.get("reasonCode") as string as
          | "marked_in_error"
          | "duplicate_region"
          | "excluded_from_plan"
          | "administrative_cleanup"
          | "other_controlled"
          | "archived_in_error"
          | "reinstated_to_plan"
          | "administrative_restore",
        idempotencyKey: (formData.get("idempotencyKey") as string) || randomUUID(),
      });
    } finally {
      await pool.end().catch(() => undefined);
    }
    revalidatePath(`/clinic/patients/${route.patientId}/consultations/${route.consultationId}`);
    return {
      message: `Region ${verb}.`,
      status: "success",
      revision: result.revision,
    };
  } catch (error) {
    return state(error);
  }
}

export async function archiveRegionAction(
  route: RegionEditorActionContext,
  _previous: RegionEditorActionState,
  formData: FormData,
): Promise<RegionEditorActionState> {
  return transitionRegion(route, formData, "archived", "archived");
}

export async function restoreRegionAction(
  route: RegionEditorActionContext,
  _previous: RegionEditorActionState,
  formData: FormData,
): Promise<RegionEditorActionState> {
  return transitionRegion(route, formData, "active", "restored");
}
