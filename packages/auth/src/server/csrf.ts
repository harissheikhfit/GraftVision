import "server-only";

import { NextResponse, type NextRequest } from "next/server";

/**
 * SECURITY-001 — Centralised CSRF/origin enforcement for cookie-authenticated
 * mutation endpoints (SECURITY §45).
 *
 * Strategy: state-changing cookie-authenticated requests require a matching
 * `Origin` header (SameSite=Lax is set on the auth cookies as the second
 * layer). Endpoints with a deliberate cross-origin flow — the phone-to-laptop
 * scan pairing surface — use an explicit allowlist via
 * `assertAllowedOrigin` instead of same-origin.
 *
 * The denied response is intentionally generic (`REQUEST_DENIED`) so failure
 * probes reveal nothing about the endpoint.
 */

export const CSRF_DENIED_BODY = { error: "REQUEST_DENIED" } as const;

/** True when the request Origin exactly matches the request's own origin. */
export function isSameOriginRequest(request: NextRequest): boolean {
  const origin = request.headers.get("origin");
  return origin !== null && origin === request.nextUrl.origin;
}

/** True when the request Origin is one of the explicitly allowed origins. */
export function isAllowedOriginRequest(
  request: NextRequest,
  allowedOrigins: ReadonlyArray<string>,
): boolean {
  const origin = request.headers.get("origin");
  return origin !== null && allowedOrigins.includes(origin);
}

/** Generic 403 response for rejected cross-site requests. */
export function csrfDeniedResponse(): NextResponse {
  return NextResponse.json(CSRF_DENIED_BODY, { status: 403 });
}

/**
 * Returns a 403 response when the request is not same-origin, otherwise null.
 * Route handlers call this first and return early on a non-null result.
 */
export function assertSameOrigin(request: NextRequest): NextResponse | null {
  return isSameOriginRequest(request) ? null : csrfDeniedResponse();
}

/**
 * Allowlist variant for deliberate cross-origin flows (scan pairing).
 * Returns a 403 response when the Origin header is missing or not allowlisted.
 */
export function assertAllowedOrigin(
  request: NextRequest,
  allowedOrigins: ReadonlyArray<string>,
): NextResponse | null {
  return isAllowedOriginRequest(request, allowedOrigins) ? null : csrfDeniedResponse();
}
