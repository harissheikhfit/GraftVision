import "server-only";

import { z } from "zod";

import { optionalEnvironmentBoolean } from "./parsers";
import { getServerEnvironment } from "./server";
import { validateEnvironment } from "./validation";

/**
 * SECURITY-001 — Validated environment for the browser/API security headers.
 *
 * CSP enforcement is opt-in (`CSP_ENFORCE=true`); anything else — including
 * an unset variable — keeps the policy in Report-Only mode (fail-closed
 * rollout, docs/SECURITY_HEADERS.md).
 */

const securityEnvironmentInputSchema = z.object({
  CSP_ENFORCE: optionalEnvironmentBoolean,
});

const securityEnvironmentSchema = securityEnvironmentInputSchema.transform((values) => ({
  CSP_ENFORCE: values.CSP_ENFORCE ?? false,
}));

export type SecurityEnvironment = z.infer<typeof securityEnvironmentSchema> & {
  readonly APP_ENV: "local" | "production" | "staging" | "test";
};

export function getSecurityEnvironment(
  values: NodeJS.ProcessEnv = process.env,
): SecurityEnvironment {
  const server = getServerEnvironment(values);
  const security = validateEnvironment(securityEnvironmentSchema, values, "security");
  return { APP_ENV: server.APP_ENV, CSP_ENFORCE: security.CSP_ENFORCE };
}
