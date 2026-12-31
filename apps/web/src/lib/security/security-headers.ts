/**
 * SECURITY-001 — Browser/API security header and CSP policy construction.
 *
 * Pure, unit-testable builders. Static headers are applied through
 * `next.config.ts` `headers()` (every route, zero runtime cost); the
 * Content-Security-Policy is applied per request in `apps/web/src/proxy.ts`
 * because it carries a fresh nonce.
 *
 * Rollout note: the CSP ships in Report-Only mode by default. Promoting to
 * enforcing requires (1) a violation-free reporting window, (2) wiring the
 * per-request nonce into the root layout for hand-authored inline scripts,
 * and (3) setting `CSP_ENFORCE=true`. See `docs/SECURITY_HEADERS.md`.
 */

export type SecurityHeaderAppEnv = "local" | "test" | "staging" | "production";

export interface SecurityHeaderOptions {
  /** Application environment; HSTS and upgrade-insecure-requests apply outside local/test. */
  readonly appEnv: SecurityHeaderAppEnv;
  /** Per-request base64 CSP nonce; must be freshly generated per request. */
  readonly cspNonce: string;
  /** False (default) emits Content-Security-Policy-Report-Only; true enforces. */
  readonly enforceCsp: boolean;
  /** Where violation reports are collected (report-only mode). */
  readonly reportUri: string;
}

/** Fresh per-request CSP nonce. 16 bytes of entropy, base64url-ish. */
export function createCspNonce(
  randomBytes: (size: number) => Uint8Array = defaultRandomBytes,
): string {
  const bytes = randomBytes(16);
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function defaultRandomBytes(size: number): Uint8Array {
  const bytes = new Uint8Array(size);
  crypto.getRandomValues(bytes);
  return bytes;
}

/**
 * Builds the Content-Security-Policy value.
 *
 * Strict baseline: scripts only from self + per-request nonce, no object
 * embeds, no framing, forms post back to self. Style `unsafe-inline` is kept
 * because the Next.js app shell and component library rely on inline styles;
 * tightening it requires a nonce/hash rollout for styles (documented in
 * docs/SECURITY_HEADERS.md).
 */
export function buildContentSecurityPolicy(options: SecurityHeaderOptions): string {
  const nonce = `'nonce-${options.cspNonce}'`;
  const directives = [
    "default-src 'self'",
    `script-src 'self' ${nonce}`,
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob: https:",
    "media-src 'self' blob: https:",
    "font-src 'self' data:",
    "connect-src 'self' https: wss:",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ];
  if (options.appEnv === "production" || options.appEnv === "staging") {
    directives.push("upgrade-insecure-requests");
  }
  directives.push(`report-uri ${options.reportUri}`);
  return directives.join("; ");
}

/** Name of the CSP response header for the chosen mode. */
export function cspHeaderName(enforceCsp: boolean): string {
  return enforceCsp ? "Content-Security-Policy" : "Content-Security-Policy-Report-Only";
}

/**
 * Builds the full security header set for a response.
 *
 * `isApiRoute` drops headers that would interfere with the deliberate
 * phone-to-laptop pairing flow (cross-origin CORS fetch from the scan app):
 * Cross-Origin-Resource-Policy is a document-level header only.
 */
export function buildSecurityHeaders(
  options: SecurityHeaderOptions & { readonly isApiRoute: boolean },
): Record<string, string> {
  const headers: Record<string, string> = {
    "X-Content-Type-Options": "nosniff",
    // Defense in depth alongside CSP frame-ancestors.
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "strict-origin-when-cross-origin",
    "X-Permitted-Cross-Domain-Policies": "none",
    "X-DNS-Prefetch-Control": "off",
    // Restrictive capability policy: the app never needs these in the browser.
    "Permissions-Policy":
      "camera=(), microphone=(), geolocation=(), payment=(), usb=(), " +
      "magnetometer=(), gyroscope=(), accelerometer=(), fullscreen=(self)",
    // Isolate the browsing context from cross-origin popups.
    "Cross-Origin-Opener-Policy": "same-origin",
    [cspHeaderName(options.enforceCsp)]: buildContentSecurityPolicy(options),
  };

  if (options.appEnv === "production" || options.appEnv === "staging") {
    headers["Strict-Transport-Security"] = "max-age=63072000; includeSubDomains; preload";
  }

  if (!options.isApiRoute) {
    // Document-level only: API routes serve the paired scan app cross-origin
    // via explicit CORS and must not be blocked by CORP.
    headers["Cross-Origin-Resource-Policy"] = "same-origin";
  }

  return headers;
}

/**
 * Static headers applied to every route through `next.config.ts`.
 * CSP is intentionally excluded: it needs a per-request nonce.
 */
export function buildStaticSecurityHeaders(appEnv: SecurityHeaderAppEnv): Array<{
  readonly key: string;
  readonly value: string;
}> {
  const headers: Array<{ key: string; value: string }> = [
    { key: "X-Content-Type-Options", value: "nosniff" },
    { key: "X-Frame-Options", value: "DENY" },
    { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
    { key: "X-Permitted-Cross-Domain-Policies", value: "none" },
    { key: "X-DNS-Prefetch-Control", value: "off" },
    {
      key: "Permissions-Policy",
      value:
        "camera=(), microphone=(), geolocation=(), payment=(), usb=(), " +
        "magnetometer=(), gyroscope=(), accelerometer=(), fullscreen=(self)",
    },
    { key: "Cross-Origin-Opener-Policy", value: "same-origin" },
  ];
  if (appEnv === "production" || appEnv === "staging") {
    headers.push({
      key: "Strict-Transport-Security",
      value: "max-age=63072000; includeSubDomains; preload",
    });
  }
  return headers;
}
