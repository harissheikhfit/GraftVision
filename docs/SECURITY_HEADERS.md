# Security Headers & CSRF/CSP Policy

**SECURITY-001** — Implements SECURITY §§41–49 (API security, CSRF §45, XSS §46).
Policy code: `apps/web/src/lib/security/security-headers.ts`.
Policy verifier: `node tooling/verify-security-headers-policy.mjs`
(`pnpm verify:security-headers-policy`).

## Header policy

Static headers are applied to **every** route (pages and API) through
`apps/web/next.config.ts` `headers()`:

| Header | Value | Notes |
|---|---|---|
| `Strict-Transport-Security` | `max-age=63072000; includeSubDomains; preload` | staging/production only |
| `X-Content-Type-Options` | `nosniff` | blocks MIME sniffing |
| `X-Frame-Options` | `DENY` | defense in depth under CSP `frame-ancestors` |
| `Referrer-Policy` | `strict-origin-when-cross-origin` | no full URLs leak cross-origin |
| `Permissions-Policy` | `camera=(), microphone=(), geolocation=(), payment=(), usb=(), magnetometer=(), gyroscope=(), accelerometer=(), fullscreen=(self)` | capabilities the app never needs are off |
| `X-Permitted-Cross-Domain-Policies` | `none` | |
| `X-DNS-Prefetch-Control` | `off` | |
| `Cross-Origin-Opener-Policy` | `same-origin` | isolates the browsing context |

The Content-Security-Policy is **not** static: it carries a per-request
nonce and is applied in `apps/web/src/proxy.ts` via `buildSecurityHeaders()`.

## Content-Security-Policy

Strict baseline directives:

- `default-src 'self'`
- `script-src 'self' 'nonce-<per-request>'` — no `unsafe-inline`, no `unsafe-eval`
- `style-src 'self' 'unsafe-inline'` — kept for the Next.js app shell and the
  component library; tightening styles to nonce/hash is a documented follow-up
- `img-src 'self' data: blob: https:`, `media-src 'self' blob: https:`
- `font-src 'self' data:`, `connect-src 'self' https: wss:` (Supabase, realtime)
- `object-src 'none'`, `base-uri 'self'`, `form-action 'self'`
- `frame-ancestors 'none'`
- `upgrade-insecure-requests` (staging/production)
- `report-uri /api/security/csp-report`

API routes (`/api/*`) omit `Cross-Origin-Resource-Policy` on purpose: the
phone-to-laptop scan pairing flow is a deliberate cross-origin CORS fetch
from the scan app and must not be blocked by CORP. Documents keep
`Cross-Origin-Resource-Policy: same-origin`.

### Rollout: report-only first

The CSP ships as `Content-Security-Policy-Report-Only` until **all** of the
following hold:

1. A violation-free reporting window on staging (reports land at
   `POST /api/security/csp-report`, logged as `security.csp_violation`
   with tenant-safe fields only).
2. The per-request nonce is wired into the root layout for any
   hand-authored inline scripts (`x-csp-nonce` propagation).
3. `CSP_ENFORCE=true` is set in the environment.

Enforcement is deliberately a conscious promotion, never a default, so the
rollout cannot break rendering or accessibility.

## CSRF policy

State-changing cookie-authenticated requests require a matching `Origin`
header (SECURITY §45). `SameSite=Lax` is set on the auth cookies as the
second layer; Next.js server actions additionally get the framework's own
host validation.

Centralised helpers — `packages/auth/src/server/csrf.ts`:

- `assertSameOrigin(request)` → `403 { error: "REQUEST_DENIED" }` or `null`
- `assertAllowedOrigin(request, allowlist)` → allowlist variant for
  deliberate cross-origin flows
- `csrfDeniedResponse()` — intentionally generic; probes learn nothing

Applied to all same-origin session mutation routes
(`/api/session/activity`, `/lock`, `/revoke`, `/revoke-all`).
The scan pairing and capture routes keep their explicit pairing-origin
allowlist (`scanOrigin`) and are **not** converted to same-origin —
that flow is cross-origin by design.

## XSS-safe rendering

- React auto-escaping is the default; `dangerouslySetInnerHTML` and
  `document.write` are banned in `apps/web/src` and `packages/ui/src`
  (enforced by the policy verifier).
- `apps/web/src/lib/security/output-encoding.ts` covers the remaining
  hand-built sinks: `escapeHtmlText`, `escapeHtmlAttribute`, and
  `encodeForLog` (strips control characters, truncates — used by the CSP
  report collector against log injection).

## Tests

- `apps/web/src/lib/security/security-headers.test.ts` — nonce uniqueness,
  CSP directives, header set, API/document split, enforce/report-only switch.
- `apps/web/src/lib/security/output-encoding.test.ts` — stored-XSS payloads,
  attribute breakout, log forging.
- `packages/auth/src/server/csrf.test.ts` — origin matching, missing/cross
  origin rejection, allowlist variant, generic 403 body.
- `tooling/verify-security-headers-policy.mjs` — structural policy guard
  (headers present, CSRF helper used everywhere, no dangerous HTML APIs).

## Open decisions

- Exact CSP `style-src` tightening (nonce/hash for styles) — follow-up.
- `CSP_ENFORCE=true` promotion after the staging reporting window.
- Any future vendor CDN (fonts, analytics) must be allowlisted in
  `buildContentSecurityPolicy` with Security approval; no unapproved vendor.
