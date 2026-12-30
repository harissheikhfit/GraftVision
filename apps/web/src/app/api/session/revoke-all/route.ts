import { NextResponse, type NextRequest } from "next/server";

import {
  assertSameOrigin,
  createRequestAuthClient,
  terminateAllOtherSessions,
  withRateLimit,
} from "@graftvision/auth/server";

/** SECURITY-002: revoke-all is sensitive; tight budget (proposed; see docs/RATE_LIMIT_CATALOGUE.md). */
const REVOKE_ALL_RATE_LIMIT = {
  keyPrefix: "session.revoke-all",
  max: 10,
  windowMs: 60_000,
} as const;

export async function POST(request: NextRequest) {
  const denied = assertSameOrigin(request);
  if (denied) return denied;

  const limited = withRateLimit(request, { config: REVOKE_ALL_RATE_LIMIT });
  if (limited) return limited;

  const client = await createRequestAuthClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) {
    return NextResponse.json({ error: "AUTH_SESSION_REQUIRED" }, { status: 401 });
  }

  await terminateAllOtherSessions(data.user.id);
  return NextResponse.json({ success: true });
}
