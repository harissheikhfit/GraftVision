import { refreshAuthSession } from "@graftvision/auth/server";
import { getSecurityEnvironment } from "@graftvision/config/env/security";

import { buildSecurityHeaders, createCspNonce } from "./lib/security/security-headers";

import type { NextRequest } from "next/server";

export async function proxy(request: NextRequest) {
  const response = await refreshAuthSession(request);

  // Validated environment (repo convention: no raw process.env reads).
  // CSP enforcement stays opt-in until the reporting window and layout
  // nonce wiring are complete (docs/SECURITY_HEADERS.md).
  const environment = getSecurityEnvironment();
  const isApiRoute = request.nextUrl.pathname.startsWith("/api/");
  const headers = buildSecurityHeaders({
    appEnv: environment.APP_ENV,
    cspNonce: createCspNonce(),
    enforceCsp: environment.CSP_ENFORCE,
    isApiRoute,
    reportUri: "/api/security/csp-report",
  });
  for (const [name, value] of Object.entries(headers)) {
    response.headers.set(name, value);
  }

  return response;
}

export const config = {
  matcher: ["/login", "/locked", "/clinic/:path*", "/platform/:path*"],
};
