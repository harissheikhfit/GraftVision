import { NextResponse } from "next/server";

import { getServerEnvironment } from "@graftvision/config/env/server";
import { createDefaultProbes, mapReadiness, runHealthChecks } from "@graftvision/database";

/**
 * OBSERVE-003 — readiness probe.
 *
 * Runs the OBSERVE-002 health checks and maps them to HTTP semantics:
 * 200 when every core dependency is ok (degraded is still ready), 503
 * when any core dependency is down. The response body carries dependency
 * statuses and latencies only — never detail payloads — and AI/3D probe
 * outages never fail core readiness (they are marked optional).
 */

export const dynamic = "force-dynamic";

export async function GET(): Promise<NextResponse> {
  const version = getServerEnvironment().APP_VERSION ?? "0.0.0-dev";
  const probes = createDefaultProbes();
  try {
    const checks = await runHealthChecks(probes);
    const { httpStatus, body } = mapReadiness(checks, version);
    return NextResponse.json(body, { status: httpStatus });
  } catch {
    return NextResponse.json({ status: "not_ready", version, checks: [] }, { status: 503 });
  } finally {
    await probes.close();
  }
}
