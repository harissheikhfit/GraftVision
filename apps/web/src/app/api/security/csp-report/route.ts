import { NextResponse, type NextRequest } from "next/server";

import { withRateLimit } from "@graftvision/auth/server";

import { encodeForLog } from "../../../../lib/security/output-encoding";

/**
 * SECURITY-001 — CSP violation report collector (report-only rollout).
 *
 * Accepts the browser's `application/csp-report` payloads, keeps a
 * tenant-safe structured log line, and returns 204. The report body is
 * attacker-influenced, so every field is size-capped and control-character
 * stripped before logging (log-injection hardening).
 *
 * Rate limiting is applied by SECURITY-002 (`withRateLimit`); until then the
 * endpoint relies on the 64 KiB body cap and content-type allowlist.
 */

const MAX_REPORT_BYTES = 65_536;

const ALLOWED_CONTENT_TYPES = new Set(["application/csp-report", "application/json"]);

/** SECURITY-002: report-collector abuse budget (proposed; see docs/RATE_LIMIT_CATALOGUE.md). */
const CSP_REPORT_RATE_LIMIT = {
  keyPrefix: "security.csp-report",
  max: 60,
  windowMs: 60_000,
} as const;

function isAllowedContentType(value: string | null): boolean {
  if (value === null) return false;
  const mediaType = value.split(";")[0]?.trim().toLowerCase() ?? "";
  return ALLOWED_CONTENT_TYPES.has(mediaType);
}

export async function POST(request: NextRequest) {
  const limited = withRateLimit(request, { config: CSP_REPORT_RATE_LIMIT });
  if (limited) return limited;

  if (!isAllowedContentType(request.headers.get("content-type"))) {
    return NextResponse.json({ error: "REQUEST_DENIED" }, { status: 415 });
  }

  const raw = await request.text().catch(() => null);
  if (raw === null || raw.length === 0 || raw.length > MAX_REPORT_BYTES) {
    return NextResponse.json({ error: "REQUEST_DENIED" }, { status: 413 });
  }

  let report: unknown = null;
  try {
    report = JSON.parse(raw) as unknown;
  } catch {
    return NextResponse.json({ error: "REQUEST_DENIED" }, { status: 400 });
  }

  const fields =
    typeof report === "object" && report !== null && "csp-report" in report
      ? (report as Record<string, unknown>)["csp-report"]
      : report;

  if (typeof fields === "object" && fields !== null) {
    const record = fields as Record<string, unknown>;
    const summary = {
      documentUri: encodeForLog(record["document-uri"], 200),
      violatedDirective: encodeForLog(record["violated-directive"], 120),
      blockedUri: encodeForLog(record["blocked-uri"], 200),
      sourceFile: encodeForLog(record["source-file"], 200),
      lineNumber: typeof record["line-number"] === "number" ? record["line-number"] : null,
    };
    // Structured, tenant-safe: no cookies, no tokens, no full payload.
    console.info(JSON.stringify({ event: "security.csp_violation", ...summary }));
  }

  return new NextResponse(null, { status: 204 });
}
