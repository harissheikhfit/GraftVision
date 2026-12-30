import { NextResponse, type NextRequest } from "next/server";

import {
  createDatabasePool,
  DatabaseBoundaryError,
  readPatientSafeDisplay,
} from "@graftvision/database";

/**
 * PRESENT-003 — token-authenticated patient display endpoint.
 *
 * The shared display in the consultation room holds no application session:
 * it presents the PRESENT-002 pairing token and receives only the
 * patient-safe view model (approved manifest labels + fixed disclosure
 * labels). Every response carries `Cache-Control: private, no-store` so
 * browsers never retain presentation content (PRESENT-SEC-001). Denials are
 * generic: unknown sessions and wrong tokens both return 403.
 */

export const dynamic = "force-dynamic";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/iu;

const noStoreHeaders = { "cache-control": "private, no-store" } as const;

function respond(body: Record<string, unknown>, status: number): NextResponse {
  return NextResponse.json(body, { headers: { ...noStoreHeaders }, status });
}

export async function POST(
  request: NextRequest,
  { params }: { readonly params: Promise<{ readonly sessionId: string }> },
): Promise<NextResponse> {
  const { sessionId } = await params;
  if (!uuidPattern.test(sessionId)) {
    return respond({ error: "invalid_request" }, 400);
  }

  let pairingToken: unknown;
  try {
    const parsed: unknown = await request.json();
    pairingToken = (parsed as { readonly pairingToken?: unknown }).pairingToken;
  } catch {
    return respond({ error: "invalid_request" }, 400);
  }
  if (typeof pairingToken !== "string" || pairingToken === "" || pairingToken.length > 256) {
    return respond({ error: "invalid_request" }, 400);
  }

  const pool = createDatabasePool();
  try {
    const view = await readPatientSafeDisplay(pool, { sessionId, pairingToken });
    return respond(view, 200);
  } catch (error) {
    if (error instanceof DatabaseBoundaryError) {
      return respond({ error: "denied" }, 403);
    }
    return respond({ error: "unavailable" }, 503);
  } finally {
    await pool.end().catch(() => undefined);
  }
}

export function GET(): NextResponse {
  return respond({ error: "method_not_allowed" }, 405);
}
