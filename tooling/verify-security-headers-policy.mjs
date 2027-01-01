import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");

const [nextConfig, proxy, headersModule, cspReportRoute, csrfModule, manifest] = await Promise.all([
  read("apps/web/next.config.ts"),
  read("apps/web/src/proxy.ts"),
  read("apps/web/src/lib/security/security-headers.ts"),
  read("apps/web/src/app/api/security/csp-report/route.ts"),
  read("packages/auth/src/server/csrf.ts"),
  read("package.json").then(JSON.parse),
]);

// Static headers on every route via next.config.ts.
for (const required of [
  "X-Content-Type-Options",
  "X-Frame-Options",
  "Referrer-Policy",
  "Permissions-Policy",
  "Cross-Origin-Opener-Policy",
  "Strict-Transport-Security",
]) {
  assert(nextConfig.includes(required), `next.config.ts is missing static header: ${required}`);
}

// CSP is per-request (nonce) in the proxy, report-only by default.
assert(proxy.includes("buildSecurityHeaders"), "proxy must apply buildSecurityHeaders");
assert(proxy.includes("createCspNonce"), "proxy must mint a per-request CSP nonce");
assert(
  headersModule.includes("Content-Security-Policy-Report-Only"),
  "CSP must ship report-only by default",
);
assert(headersModule.includes("frame-ancestors 'none'"), "CSP must block framing");
assert(headersModule.includes("object-src 'none'"), "CSP must block object embeds");
assert(!headersModule.includes("unsafe-eval"), "CSP must never allow unsafe-eval");

// CSP report collector: attacker-influenced input must be validated and sanitised.
for (const required of ["application/csp-report", "MAX_REPORT_BYTES", "encodeForLog", "204"]) {
  assert(cspReportRoute.includes(required), `csp-report route is missing: ${required}`);
}

// Centralised CSRF helpers exist and the session mutation routes use them.
for (const required of ["assertSameOrigin", "REQUEST_DENIED", "isAllowedOriginRequest"]) {
  assert(csrfModule.includes(required), `csrf.ts is missing: ${required}`);
}
const sessionRoutes = ["activity", "lock", "revoke", "revoke-all"];
for (const route of sessionRoutes) {
  const source = await read(`apps/web/src/app/api/session/${route}/route.ts`);
  assert(
    source.includes("assertSameOrigin(request)"),
    `session/${route} must use assertSameOrigin`,
  );
  assert(
    !/request\.headers\.get\("origin"\)/.test(source),
    `session/${route} must not reimplement the origin check inline`,
  );
}

// The deliberate cross-origin pairing flow keeps its allowlist and is untouched.
const pairRoute = await read("apps/web/src/app/api/scan/pair/route.ts");
assert(pairRoute.includes("scanOrigin"), "scan pairing must keep its explicit origin allowlist");

// XSS-safe rendering: no dangerous HTML APIs anywhere in app source.
async function sourceFiles(directory) {
  const entries = await readdir(path.join(root, directory), { withFileTypes: true });
  const files = [];
  for (const entry of entries) {
    const relative = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      files.push(...(await sourceFiles(relative)));
    } else if (/\.(ts|tsx)$/.test(entry.name) && !/\.test\.(ts|tsx)$/.test(entry.name)) {
      files.push(relative);
    }
  }
  return files;
}
for (const directory of ["apps/web/src", "packages/ui/src"]) {
  for (const file of await sourceFiles(directory)) {
    const source = await read(file);
    assert(
      !source.includes("dangerouslySetInnerHTML"),
      `XSS policy violation: dangerouslySetInnerHTML in ${file}`,
    );
    assert(!/document\.write\(/.test(source), `XSS policy violation: document.write in ${file}`);
  }
}

assert(
  manifest.scripts["verify:security-headers-policy"] ===
    "node tooling/verify-security-headers-policy.mjs",
  "package.json must register verify:security-headers-policy",
);

console.log("verify:security-headers-policy ok");
