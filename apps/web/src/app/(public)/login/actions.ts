"use server";

import { headers } from "next/headers";
import { redirect } from "next/navigation";

import { normaliseLoginInput } from "@graftvision/auth";
import type { AuthActionState } from "@graftvision/auth";
import {
  authErrorMessages,
  AuthBoundaryError,
  createRequestAuthClient,
  defaultLoginAttemptTracker,
  establishApplicationSession,
  getDeviceContext,
  getLoginUser,
  hashClientIp,
  LoginAttemptTracker,
  selectLoginAuthority,
  signOutSafely,
} from "@graftvision/auth/server";

/**
 * SECURITY-002 — Best-effort client IP for the brute-force composite key.
 * Only the SHA-256 hash is ever used; the raw address is never stored.
 */
async function loginAttemptContext(email: string): Promise<{ key: string; ipHash: string }> {
  const headerList = await headers();
  const forwarded = headerList.get("x-forwarded-for");
  const ip = forwarded?.split(",")[0]?.trim() || headerList.get("x-real-ip")?.trim() || null;
  const ipHash = hashClientIp(ip);
  return { key: LoginAttemptTracker.compositeKey(email, ipHash), ipHash };
}

export async function loginAction(
  _previousState: AuthActionState,
  formData: FormData,
): Promise<AuthActionState> {
  let destination: "/clinic" | "/platform";
  const validation = normaliseLoginInput(formData.get("email"), formData.get("password"));

  if (!validation.valid) {
    return {
      code: "AUTH_INVALID_CREDENTIALS",
      message: authErrorMessages.AUTH_INVALID_CREDENTIALS,
    };
  }

  // SECURITY-002: progressive brute-force delay on the (identity, IP) key.
  // Unknown identities are delayed identically — no enumeration.
  const attempt = await loginAttemptContext(validation.input.email);
  const delayMs = defaultLoginAttemptTracker.delayFor(attempt.key);
  if (delayMs > 0) {
    await new Promise((resolve) => setTimeout(resolve, delayMs));
  }

  try {
    const client = await createRequestAuthClient();
    const { error } = await client.auth.signInWithPassword(validation.input);

    if (error) {
      defaultLoginAttemptTracker.recordFailure(attempt.key, { ipHash: attempt.ipHash });
      return {
        code: "AUTH_INVALID_CREDENTIALS",
        message: authErrorMessages.AUTH_INVALID_CREDENTIALS,
      };
    }

    try {
      const user = await getLoginUser(client);
      const authority = selectLoginAuthority(user);
      const device = await getDeviceContext();

      const session = await client.auth.getSession();
      const encodedClaims = session.data.session?.access_token.split(".")[1];
      const claims = encodedClaims
        ? (JSON.parse(Buffer.from(encodedClaims, "base64url").toString()) as {
            readonly session_id?: unknown;
          })
        : {};
      const providerSessionId =
        typeof claims.session_id === "string" ? claims.session_id : undefined;

      await establishApplicationSession({
        platformUserId: user.platformUserId,
        ...(authority.authorityScope === "platform"
          ? { authorityScope: "platform" as const }
          : { authorityScope: "clinic" as const, clinicId: authority.clinicId }),
        ...(providerSessionId === undefined ? {} : { providerSessionId }),
        deviceLabel: device.deviceLabel,
        userAgentHash: device.userAgentHash,
      });
      destination = authority.destination;
      // SECURITY-002: credential success clears the brute-force budget.
      defaultLoginAttemptTracker.recordSuccess(attempt.key);
    } catch (error) {
      await signOutSafely(client).catch(() => undefined);
      const code =
        error instanceof AuthBoundaryError ? error.code : "AUTH_APPLICATION_SCOPE_UNAVAILABLE";
      return {
        code,
        message: authErrorMessages[code],
      };
    }
  } catch {
    return {
      code: "AUTH_CONFIGURATION_INVALID",
      message: authErrorMessages.AUTH_CONFIGURATION_INVALID,
    };
  }

  redirect(destination);
}
