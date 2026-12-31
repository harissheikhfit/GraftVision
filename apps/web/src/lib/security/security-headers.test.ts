import { describe, expect, it } from "vitest";

import {
  buildContentSecurityPolicy,
  buildSecurityHeaders,
  buildStaticSecurityHeaders,
  createCspNonce,
  cspHeaderName,
  type SecurityHeaderOptions,
} from "./security-headers";

const baseOptions: SecurityHeaderOptions = {
  appEnv: "production",
  cspNonce: "test-nonce-abc123",
  enforceCsp: false,
  reportUri: "/api/security/csp-report",
};

describe("createCspNonce", () => {
  it("generates unique nonces of sufficient entropy", () => {
    const first = createCspNonce();
    const second = createCspNonce();
    expect(first).not.toBe(second);
    expect(first.length).toBeGreaterThanOrEqual(21);
    expect(first).toMatch(/^[A-Za-z0-9_-]+$/);
  });

  it("accepts an injected entropy source", () => {
    const nonce = createCspNonce(() => new Uint8Array(16).fill(7));
    expect(nonce).toMatch(/^[A-Za-z0-9_-]+$/);
  });
});

describe("buildContentSecurityPolicy", () => {
  it("pins scripts to self plus the per-request nonce", () => {
    const csp = buildContentSecurityPolicy(baseOptions);
    expect(csp).toContain("script-src 'self' 'nonce-test-nonce-abc123'");
    const scriptSrc = csp.split(";").find((directive) => directive.includes("script-src")) ?? "";
    expect(scriptSrc).not.toContain("unsafe-inline");
    expect(scriptSrc).not.toContain("unsafe-eval");
  });

  it("blocks framing, objects, and cross-origin form posts", () => {
    const csp = buildContentSecurityPolicy(baseOptions);
    expect(csp).toContain("frame-ancestors 'none'");
    expect(csp).toContain("object-src 'none'");
    expect(csp).toContain("form-action 'self'");
    expect(csp).toContain("base-uri 'self'");
    expect(csp).toContain("default-src 'self'");
  });

  it("allows data/blob/https imagery and secure connections for media and Supabase", () => {
    const csp = buildContentSecurityPolicy(baseOptions);
    expect(csp).toContain("img-src 'self' data: blob: https:");
    expect(csp).toContain("connect-src 'self' https: wss:");
  });

  it("upgrades insecure requests outside local/test", () => {
    expect(buildContentSecurityPolicy(baseOptions)).toContain("upgrade-insecure-requests");
    expect(buildContentSecurityPolicy({ ...baseOptions, appEnv: "local" })).not.toContain(
      "upgrade-insecure-requests",
    );
  });

  it("points violation reports at the collector endpoint", () => {
    expect(buildContentSecurityPolicy(baseOptions)).toContain(
      "report-uri /api/security/csp-report",
    );
  });
});

describe("cspHeaderName", () => {
  it("uses Report-Only until enforcement is explicitly enabled", () => {
    expect(cspHeaderName(false)).toBe("Content-Security-Policy-Report-Only");
    expect(cspHeaderName(true)).toBe("Content-Security-Policy");
  });
});

describe("buildSecurityHeaders", () => {
  it("emits the full browser hardening set on documents", () => {
    const headers = buildSecurityHeaders({ ...baseOptions, isApiRoute: false });
    expect(headers["X-Content-Type-Options"]).toBe("nosniff");
    expect(headers["X-Frame-Options"]).toBe("DENY");
    expect(headers["Referrer-Policy"]).toBe("strict-origin-when-cross-origin");
    expect(headers["Cross-Origin-Opener-Policy"]).toBe("same-origin");
    expect(headers["Cross-Origin-Resource-Policy"]).toBe("same-origin");
    expect(headers["X-Permitted-Cross-Domain-Policies"]).toBe("none");
    expect(headers["Permissions-Policy"]).toContain("camera=()");
    expect(headers["Strict-Transport-Security"]).toContain("max-age=63072000");
    expect(headers["Content-Security-Policy-Report-Only"]).toContain("frame-ancestors 'none'");
  });

  it("omits Cross-Origin-Resource-Policy on API routes (paired scan app)", () => {
    const headers = buildSecurityHeaders({ ...baseOptions, isApiRoute: true });
    expect(headers["Cross-Origin-Resource-Policy"]).toBeUndefined();
    expect(headers["X-Content-Type-Options"]).toBe("nosniff");
  });

  it("omits HSTS on local/test", () => {
    const headers = buildSecurityHeaders({
      ...baseOptions,
      appEnv: "local",
      isApiRoute: false,
    });
    expect(headers["Strict-Transport-Security"]).toBeUndefined();
  });

  it("switches to the enforcing CSP header when enabled", () => {
    const headers = buildSecurityHeaders({
      ...baseOptions,
      enforceCsp: true,
      isApiRoute: false,
    });
    expect(headers["Content-Security-Policy"]).toBeDefined();
    expect(headers["Content-Security-Policy-Report-Only"]).toBeUndefined();
  });
});

describe("buildStaticSecurityHeaders", () => {
  it("covers every static header applied through next.config.ts", () => {
    const headers = buildStaticSecurityHeaders("production");
    const keys = headers.map((header) => header.key);
    for (const required of [
      "X-Content-Type-Options",
      "X-Frame-Options",
      "Referrer-Policy",
      "X-Permitted-Cross-Domain-Policies",
      "X-DNS-Prefetch-Control",
      "Permissions-Policy",
      "Cross-Origin-Opener-Policy",
      "Strict-Transport-Security",
    ]) {
      expect(keys).toContain(required);
    }
  });

  it("never includes CSP (per-request nonce lives in the proxy)", () => {
    const headers = buildStaticSecurityHeaders("production");
    expect(headers.some((header) => header.key.includes("Content-Security-Policy"))).toBe(false);
  });
});
