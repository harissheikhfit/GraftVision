import type { NextConfig } from "next";

/**
 * SECURITY-001 — Static security headers for every route (pages and API).
 * The Content-Security-Policy is intentionally not here: it carries a
 * per-request nonce and is applied in `src/proxy.ts`.
 *
 * HSTS is staging/production-only; APP_ENV is read at build time. Local and
 * test builds omit it so loopback development is unaffected.
 */
const appEnv = process.env.APP_ENV;
const enableHsts = appEnv === "production" || appEnv === "staging";

const staticSecurityHeaders: Array<{ key: string; value: string }> = [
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

if (enableHsts) {
  staticSecurityHeaders.push({
    key: "Strict-Transport-Security",
    value: "max-age=63072000; includeSubDomains; preload",
  });
}

const nextConfig: NextConfig = {
  reactStrictMode: true,
  transpilePackages: ["@graftvision/ui"],
  headers() {
    return Promise.resolve([
      {
        source: "/:path*",
        headers: staticSecurityHeaders,
      },
    ]);
  },
};

export default nextConfig;
