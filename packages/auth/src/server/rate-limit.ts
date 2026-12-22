import "server-only";

import { createHash } from "node:crypto";

import { NextResponse, type NextRequest } from "next/server";

/**
 * SECURITY-002 — Rate, brute-force and abuse controls (SECURITY §52, RATE-SEC-001).
 *
 * Layered sliding-window limits keyed by actor / IP / tenant / action.
 * The store is injectable: the default is an in-memory store for a single
 * instance; multi-instance deployments must inject a shared store (Redis)
 * — see docs/RATE_LIMIT_CATALOGUE.md. Two limiter instances sharing one
 * store aggregate counts, which is what the distributed test asserts.
 *
 * All denials are generic (`RATE_LIMITED`, `AUTH_INVALID_CREDENTIALS`) so
 * probes learn nothing; every denial emits a security signal through the
 * injected sink for alerting (§53).
 */

export interface RateLimitConfig {
  /** Bucket namespace, e.g. "login" or "session.revoke". */
  readonly keyPrefix: string;
  /** Maximum hits per window. */
  readonly max: number;
  /** Window length in milliseconds. */
  readonly windowMs: number;
}

export interface RateLimitDecision {
  readonly allowed: boolean;
  readonly limit: number;
  readonly remaining: number;
  /** Milliseconds until the window resets. */
  readonly resetMs: number;
  /** Milliseconds the caller should wait before retrying (0 when allowed). */
  readonly retryAfterMs: number;
}

export interface RateLimitStore {
  /**
   * Records a hit at `nowMs` for `key` and returns the timestamps (ms) of
   * all hits inside the open window, oldest first. Implementations must be
   * safe to share across limiter instances (the distributed contract).
   */
  recordHit(key: string, nowMs: number, windowMs: number): number[];
  /** Clears bookkeeping for `key` (used after successful authentication). */
  clear(key: string): void;
}

export function createMemoryRateLimitStore(): RateLimitStore {
  const buckets = new Map<string, number[]>();
  return {
    recordHit(key, nowMs, windowMs) {
      const cutoff = nowMs - windowMs;
      const hits = (buckets.get(key) ?? []).filter((timestamp) => timestamp > cutoff);
      hits.push(nowMs);
      buckets.set(key, hits);
      return hits;
    },
    clear(key) {
      buckets.delete(key);
    },
  };
}

export type RateLimitClock = () => number;

export class SlidingWindowRateLimiter {
  private readonly store: RateLimitStore;
  private readonly clock: RateLimitClock;

  constructor(
    store: RateLimitStore = createMemoryRateLimitStore(),
    clock: RateLimitClock = Date.now,
  ) {
    this.store = store;
    this.clock = clock;
  }

  evaluate(key: string, config: RateLimitConfig): RateLimitDecision {
    const nowMs = this.clock();
    const hits = this.store.recordHit(key, nowMs, config.windowMs);
    const allowed = hits.length <= config.max;
    const oldestInWindow = hits[0] ?? nowMs;
    const resetMs = Math.max(0, oldestInWindow + config.windowMs - nowMs);
    return {
      allowed,
      limit: config.max,
      remaining: Math.max(0, config.max - hits.length),
      resetMs,
      retryAfterMs: allowed ? 0 : resetMs,
    };
  }

  reset(key: string): void {
    this.store.clear(key);
  }
}

/** Default process-wide limiter (single-instance deployments). */
export const defaultRateLimiter = new SlidingWindowRateLimiter();

/** SHA-256 hash of the client IP for bucket keys — raw IPs are never stored. */
export function hashClientIp(ip: string | null): string {
  if (ip === null || ip.trim() === "") return "unknown";
  return createHash("sha256").update(`ratelimit-ip:${ip.trim()}`).digest("hex").slice(0, 32);
}

/** Best-effort client IP from trusted proxy headers. */
export function extractClientIp(request: NextRequest): string | null {
  const forwarded = request.headers.get("x-forwarded-for");
  if (forwarded) {
    const first = forwarded.split(",")[0]?.trim();
    if (first) return first;
  }
  const realIp = request.headers.get("x-real-ip");
  return realIp?.trim() || null;
}

export interface SecuritySignal {
  readonly signalType: string;
  readonly actorKey: string;
  readonly ipHash: string;
  readonly action: string;
  readonly detail: Readonly<Record<string, string | number | boolean | null>>;
}

export type SecuritySignalSink = (signal: SecuritySignal) => void;

const noopSink: SecuritySignalSink = () => {};

export function rateLimitedResponse(decision: RateLimitDecision): NextResponse {
  const retryAfterSeconds = Math.max(1, Math.ceil(decision.retryAfterMs / 1000));
  const response = NextResponse.json({ error: "RATE_LIMITED" }, { status: 429 });
  response.headers.set("Retry-After", String(retryAfterSeconds));
  response.headers.set("X-RateLimit-Limit", String(decision.limit));
  response.headers.set("X-RateLimit-Remaining", String(decision.remaining));
  response.headers.set("X-RateLimit-Reset", String(retryAfterSeconds));
  return response;
}

export interface RateLimitRouteOptions {
  readonly config: RateLimitConfig;
  /** Builds the bucket key; defaults to prefix + hashed client IP. */
  readonly keyFor?: (request: NextRequest) => string;
  readonly limiter?: SlidingWindowRateLimiter;
  readonly onLimited?: SecuritySignalSink;
  /**
   * Optional idempotency/dedupe key: retries carrying the same key within
   * the window reuse the first decision without consuming extra budget, so
   * legitimate clinical save retries are never silently dropped (§52).
   */
  readonly dedupeKeyFor?: (request: NextRequest) => string | null;
}

const dedupeDecisions = new Map<string, { decision: RateLimitDecision; expiresAt: number }>();

/**
 * Route-handler guard. Returns a 429 response when the limit is exceeded,
 * otherwise null and the handler proceeds.
 */
export function withRateLimit(
  request: NextRequest,
  options: RateLimitRouteOptions,
): NextResponse | null {
  const limiter = options.limiter ?? defaultRateLimiter;
  const sink = options.onLimited ?? noopSink;
  const ipHash = hashClientIp(extractClientIp(request));
  const key = options.keyFor ? options.keyFor(request) : `${options.config.keyPrefix}:${ipHash}`;

  const dedupeKey = options.dedupeKeyFor?.(request) ?? null;
  if (dedupeKey !== null) {
    const cached = dedupeDecisions.get(dedupeKey);
    if (cached && cached.expiresAt > Date.now()) {
      return cached.decision.allowed ? null : rateLimitedResponse(cached.decision);
    }
  }

  const decision = limiter.evaluate(key, options.config);

  if (dedupeKey !== null) {
    dedupeDecisions.set(dedupeKey, { decision, expiresAt: Date.now() + options.config.windowMs });
    if (dedupeDecisions.size > 10_000) {
      const oldest = dedupeDecisions.keys().next();
      if (!oldest.done) dedupeDecisions.delete(oldest.value);
    }
  }

  if (!decision.allowed) {
    sink({
      signalType: "rate_limit_exceeded",
      actorKey: key,
      ipHash,
      action: options.config.keyPrefix,
      detail: { limit: decision.limit, windowMs: options.config.windowMs },
    });
    return rateLimitedResponse(decision);
  }
  return null;
}

/**
 * Brute-force protection for the login action (SECURITY §52/§53).
 *
 * Progressive delay keyed on the composite (normalised identity + IP hash).
 * There is deliberately NO hard lockout keyed on identity alone: an attacker
 * must not be able to deny a victim access by burning their budget
 * (lockout-denial resistance). Failed attempts against unknown identities
 * behave identically to known ones — no enumeration.
 */
export interface LoginAttemptTrackerOptions {
  /** Base delay after the first failure; doubles per consecutive failure. */
  readonly baseDelayMs?: number;
  /** Cap for the progressive delay. */
  readonly maxDelayMs?: number;
  /** Failures after which the composite key is treated as hostile (signal only). */
  readonly hostileThreshold?: number;
}

export class LoginAttemptTracker {
  private readonly failures = new Map<string, { count: number; lastAt: number }>();
  private readonly baseDelayMs: number;
  private readonly maxDelayMs: number;
  private readonly hostileThreshold: number;
  private readonly clock: RateLimitClock;
  private readonly sink: SecuritySignalSink;

  constructor(
    options: LoginAttemptTrackerOptions = {},
    clock: RateLimitClock = Date.now,
    sink: SecuritySignalSink = noopSink,
  ) {
    this.baseDelayMs = options.baseDelayMs ?? 1000;
    this.maxDelayMs = options.maxDelayMs ?? 30_000;
    this.hostileThreshold = options.hostileThreshold ?? 10;
    this.clock = clock;
    this.sink = sink;
  }

  static compositeKey(normalisedIdentity: string, ipHash: string): string {
    return `login:${normalisedIdentity}:${ipHash}`;
  }

  /** Milliseconds to wait before processing the next attempt for this key. */
  delayFor(key: string): number {
    const record = this.failures.get(key);
    if (!record) return 0;
    return Math.min(this.baseDelayMs * 2 ** Math.min(record.count - 1, 10), this.maxDelayMs);
  }

  recordFailure(
    key: string,
    detail: Readonly<Record<string, string | number | boolean | null>> = {},
  ): void {
    const record = this.failures.get(key) ?? { count: 0, lastAt: 0 };
    record.count += 1;
    record.lastAt = this.clock();
    this.failures.set(key, record);
    if (record.count === this.hostileThreshold) {
      this.sink({
        signalType: "brute_force_suspected",
        actorKey: key,
        ipHash: "withheld",
        action: "login",
        detail: { consecutiveFailures: record.count, ...detail },
      });
    }
  }

  recordSuccess(key: string): void {
    this.failures.delete(key);
  }

  failureCount(key: string): number {
    return this.failures.get(key)?.count ?? 0;
  }
}

/** Default process-wide login tracker (single-instance deployments). */
export const defaultLoginAttemptTracker = new LoginAttemptTracker();
