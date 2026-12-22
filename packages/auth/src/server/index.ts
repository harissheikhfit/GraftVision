import "server-only";

export { createAuthAdminClient } from "./admin";
export { createAuthServerClient, createRequestAuthClient } from "./client";
export {
  getCurrentUser,
  getLoginUser,
  resolveCurrentUser,
  resolveLoginUser,
  selectLoginAuthority,
  type IdentityResolver,
  type LoginIdentityResolver,
} from "./current-user";
export { inviteUserByEmail } from "./invite";
export { signOutSafely } from "./logout";
export { createPrivateReconstructionArtifactUrl } from "./private-storage";
export {
  createSupabaseMfaCapabilityProvider,
  type MfaCapabilityProvider,
  type MfaReadinessStatus,
} from "./mfa";
export { refreshAuthSession } from "./proxy";
export {
  createPrivateClinicBrandingUrl,
  createPrivateClinicalCaptureUrl,
  createPrivateModelObjectUrl,
  removePrivateClinicalCaptureObject,
  removePrivateClinicBrandingObject,
  removePrivateModelObject,
  removePrivateModelScreenshotObject,
  uploadPrivateClinicBrandingObject,
  uploadPrivateClinicalCaptureObject,
  uploadPrivateModelObject,
  uploadPrivateModelScreenshotObject,
} from "./private-storage";
export { sendPasswordRecoveryEmail } from "./recover";
export { hasVerifiedAuthSession, requireVerifiedAuthSession } from "./session";
export {
  defaultLoginAttemptTracker,
  defaultRateLimiter,
  extractClientIp,
  hashClientIp,
  LoginAttemptTracker,
  rateLimitedResponse,
  SlidingWindowRateLimiter,
  withRateLimit,
  createMemoryRateLimitStore,
  type RateLimitConfig,
  type RateLimitDecision,
  type RateLimitRouteOptions,
  type RateLimitStore,
  type SecuritySignal,
  type SecuritySignalSink,
} from "./rate-limit";
export {
  assertAllowedOrigin,
  assertSameOrigin,
  csrfDeniedResponse,
  isAllowedOriginRequest,
  isSameOriginRequest,
  CSRF_DENIED_BODY,
} from "./csrf";
export { reauthenticateAndUnlock } from "./reauthentication";
export { evaluatePermission, requirePermission } from "./rbac";
export { AuthBoundaryError, authErrorMessages, type AuthErrorCode } from "../shared/errors";
export type {
  AuthActionState,
  AuthenticatedUser,
  LoginAuthority,
  LoginIdentity,
  VerifiedProviderIdentity,
} from "../shared/types";
export type { EmailOtpType } from "@supabase/supabase-js";
export {
  establishApplicationSession,
  getActiveApplicationSession,
  getCurrentApplicationSessionState,
  lockCurrentApplicationSession,
  recordSuccessfulApplicationActivity,
  switchApplicationSessionAuthority,
  terminateCurrentSession,
  terminateOtherSession,
  terminateAllOtherSessions,
  terminateLockedSession,
  unlockCurrentApplicationSession,
} from "./registry";
export { getDeviceContext } from "./device";
