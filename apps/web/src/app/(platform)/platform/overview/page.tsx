import { redirect } from "next/navigation";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  requireVerifiedAuthSession,
} from "@graftvision/auth/server";
import { createDatabasePool, getClinicOverview } from "@graftvision/database";

import {
  overviewBlockAccess,
  overviewGrantAccess,
  overviewReactivateAccess,
  overviewSuspendAccess,
} from "./overview-actions";
import { OverviewClient } from "./overview-client";

export const dynamic = "force-dynamic";

export default async function PlatformOverviewPage() {
  const client = await createRequestAuthClient();
  await requireVerifiedAuthSession(client, "platform").catch(() => redirect("/login"));
  const session = await getActiveApplicationSession();
  if (!session || session.authorityScope !== "platform") redirect("/locked");

  const pool = createDatabasePool();
  const clinics = await getClinicOverview(pool, {
    applicationSessionId: session.id,
    providerIdentityId: session.platformUserId,
  }).finally(() => pool.end());

  return (
    <OverviewClient
      actions={{
        block: overviewBlockAccess,
        grant: overviewGrantAccess,
        reactivate: overviewReactivateAccess,
        suspend: overviewSuspendAccess,
      }}
      clinics={clinics}
    />
  );
}
