"use server";

import { revalidatePath } from "next/cache";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  requireVerifiedAuthSession,
} from "@graftvision/auth/server";
import {
  blockClinic,
  createDatabasePool,
  grantClinicAccess,
  reactivateClinic,
  suspendClinic,
} from "@graftvision/database";

async function authority() {
  const client = await createRequestAuthClient();
  await requireVerifiedAuthSession(client, "platform");
  const session = await getActiveApplicationSession();
  if (!session || session.authorityScope !== "platform")
    throw new Error("Platform context denied.");
  return {
    applicationSessionId: session.id,
    providerIdentityId: session.platformUserId,
  };
}

async function run(
  operation: "grant" | "suspend" | "block" | "reactivate",
  clinicId: string,
): Promise<void> {
  const pool = createDatabasePool();
  try {
    const trusted = await authority();
    const input = {
      ...trusted,
      clinicId,
      reason: `Owner console: clinic ${operation} by the platform owner.`,
    };
    if (operation === "grant") await grantClinicAccess(pool, input);
    else if (operation === "suspend") await suspendClinic(pool, input);
    else if (operation === "block") await blockClinic(pool, input);
    else await reactivateClinic(pool, input);
    revalidatePath("/platform/overview");
  } finally {
    await pool.end().catch(() => undefined);
  }
}

export async function overviewGrantAccess(clinicId: string): Promise<void> {
  await run("grant", clinicId);
}

export async function overviewSuspendAccess(clinicId: string): Promise<void> {
  await run("suspend", clinicId);
}

export async function overviewBlockAccess(clinicId: string): Promise<void> {
  await run("block", clinicId);
}

export async function overviewReactivateAccess(clinicId: string): Promise<void> {
  await run("reactivate", clinicId);
}
