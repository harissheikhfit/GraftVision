import { NextResponse, type NextRequest } from "next/server";

import {
  assertSameOrigin,
  createRequestAuthClient,
  lockCurrentApplicationSession,
  withRateLimit,
} from "@graftvision/auth/server";

/** SECURITY-002: lock-endpoint abuse budget (proposed; see docs/RATE_LIMIT_CATALOGUE.md). */
const LOCK_RATE_LIMIT = { keyPrefix: "session.lock", max: 30, windowMs: 60_000 } as const;

export async function POST(request: NextRequest) {
  const denied = assertSameOrigin(request);
  if (denied) return denied;

  const limited = withRateLimit(request, { config: LOCK_RATE_LIMIT });
  if (limited) return limited;

  const client = await createRequestAuthClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) {
    return NextResponse.json({ error: "AUTH_SESSION_REQUIRED" }, { status: 401 });
  }

  const body = (await request.json().catch(() => null)) as { reason?: unknown } | null;
  const reasonCode = body?.reason === "manual" ? "MANUAL" : "IDLE";
  const locked = await lockCurrentApplicationSession(data.user.id, reasonCode);
  return locked
    ? new NextResponse(null, { status: 204 })
    : NextResponse.json({ error: "LOCK_NOT_APPLIED" }, { status: 409 });
}
