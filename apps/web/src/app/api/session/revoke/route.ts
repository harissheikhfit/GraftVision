import { NextResponse, type NextRequest } from "next/server";

import {
  assertSameOrigin,
  createRequestAuthClient,
  terminateOtherSession,
  withRateLimit,
} from "@graftvision/auth/server";

const opaqueSessionIdPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

/** SECURITY-002: session-revocation abuse budget (proposed; see docs/RATE_LIMIT_CATALOGUE.md). */
const REVOKE_RATE_LIMIT = { keyPrefix: "session.revoke", max: 30, windowMs: 60_000 } as const;

export async function POST(request: NextRequest) {
  const denied = assertSameOrigin(request);
  if (denied) return denied;

  const limited = withRateLimit(request, { config: REVOKE_RATE_LIMIT });
  if (limited) return limited;

  const client = await createRequestAuthClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) {
    return NextResponse.json({ error: "AUTH_SESSION_REQUIRED" }, { status: 401 });
  }

  const body: unknown = await request.json().catch(() => null);
  if (
    typeof body === "object" &&
    body !== null &&
    "sessionId" in body &&
    typeof body.sessionId === "string" &&
    opaqueSessionIdPattern.test(body.sessionId)
  ) {
    await terminateOtherSession(body.sessionId, data.user.id);
  }
  return NextResponse.json({ success: true });
}
