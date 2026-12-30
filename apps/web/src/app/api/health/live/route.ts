import { NextResponse } from "next/server";

import { getServerEnvironment } from "@graftvision/config/env/server";

/**
 * OBSERVE-003 — liveness probe.
 *
 * Always 200 while the web process is alive. No dependencies, no patient
 * data, no authentication: safe for load-balancer and orchestrator probes.
 */

export const dynamic = "force-dynamic";

export function GET(): NextResponse {
  const version = getServerEnvironment().APP_VERSION ?? "0.0.0-dev";
  return NextResponse.json({ status: "ok", version }, { status: 200 });
}
