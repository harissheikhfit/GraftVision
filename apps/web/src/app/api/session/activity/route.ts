import { NextResponse, type NextRequest } from "next/server";

import {
  assertSameOrigin,
  createRequestAuthClient,
  recordSuccessfulApplicationActivity,
  withRateLimit,
} from "@graftvision/auth/server";

/** SECURITY-002: heartbeat abuse budget (proposed; see docs/RATE_LIMIT_CATALOGUE.md). */
const ACTIVITY_RATE_LIMIT = { keyPrefix: "session.activity", max: 60, windowMs: 60_000 } as const;

export async function POST(request: NextRequest) {
  const denied = assertSameOrigin(request);
  if (denied) return denied;

  const limited = withRateLimit(request, { config: ACTIVITY_RATE_LIMIT });
  if (limited) return limited;

  const client = await createRequestAuthClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) {
    return NextResponse.json({ error: "AUTH_SESSION_REQUIRED" }, { status: 401 });
  }

  const recorded = await recordSuccessfulApplicationActivity(data.user.id);
  return recorded
    ? new NextResponse(null, { status: 204 })
    : NextResponse.json({ error: "AUTH_SESSION_REQUIRED" }, { status: 401 });
}
