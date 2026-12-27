import Link from "next/link";
import { redirect } from "next/navigation";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  getCurrentUser,
  requireVerifiedAuthSession,
} from "@graftvision/auth/server";

import { SessionActivityBoundary } from "../../../../../../../../session-activity-boundary";

import { ScanCapturePanel } from "./scan-capture-panel";

export const dynamic = "force-dynamic";

export default async function ScanCapturePage({
  params,
}: {
  readonly params: Promise<{
    readonly consultationId: string;
    readonly patientId: string;
    readonly scanSessionId: string;
  }>;
}) {
  const authClient = await createRequestAuthClient();
  await requireVerifiedAuthSession(authClient, "clinic").catch(() => redirect("/login"));
  const [user, session, route] = await Promise.all([
    getCurrentUser(authClient),
    getActiveApplicationSession(),
    params,
  ]);
  if (!session || session.authorityScope !== "clinic" || session.clinicId !== user.clinicId) {
    redirect("/locked");
  }
  return (
    <SessionActivityBoundary lastActivityAt={session.lastActivityAt.toISOString()}>
      <main className="gv-capture__page">
        <nav aria-label="Capture navigation" className="gv-capture__topnav">
          <Link href={`/clinic/patients/${route.patientId}/consultations/${route.consultationId}`}>
            ← Back to consultation
          </Link>
        </nav>
        <ScanCapturePanel scanSessionId={route.scanSessionId} />
      </main>
    </SessionActivityBoundary>
  );
}
