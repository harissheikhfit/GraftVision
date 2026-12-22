import { NextRequest } from "next/server";
import { describe, expect, it } from "vitest";

import {
  createMemoryRateLimitStore,
  defaultLoginAttemptTracker,
  extractClientIp,
  hashClientIp,
  LoginAttemptTracker,
  rateLimitedResponse,
  SlidingWindowRateLimiter,
  withRateLimit,
  type SecuritySignal,
} from "./rate-limit";

function postRequest(
  url = "https://app.example.test/api/session/lock",
  ip = "203.0.113.7",
): NextRequest {
  return new NextRequest(new Request(url, { method: "POST", headers: { "x-forwarded-for": ip } }));
}

const config = { keyPrefix: "test.action", max: 3, windowMs: 60_000 };

describe("SlidingWindowRateLimiter", () => {
  it("allows up to max hits per window then denies", () => {
    const now = 1_000_000;
    const limiter = new SlidingWindowRateLimiter(createMemoryRateLimitStore(), () => now);
    for (let index = 0; index < 3; index += 1) {
      expect(limiter.evaluate("key", config).allowed).toBe(true);
    }
    const denied = limiter.evaluate("key", config);
    expect(denied.allowed).toBe(false);
    expect(denied.remaining).toBe(0);
    expect(denied.retryAfterMs).toBeGreaterThan(0);
  });

  it("resets the window after expiry", () => {
    let now = 1_000_000;
    const limiter = new SlidingWindowRateLimiter(createMemoryRateLimitStore(), () => now);
    for (let index = 0; index < 4; index += 1) limiter.evaluate("key", config);
    now += 61_000;
    expect(limiter.evaluate("key", config).allowed).toBe(true);
  });

  it("isolates buckets per key (actor/IP/tenant/action)", () => {
    const limiter = new SlidingWindowRateLimiter();
    for (let index = 0; index < 3; index += 1) limiter.evaluate("actor-a", config);
    expect(limiter.evaluate("actor-a", config).allowed).toBe(false);
    expect(limiter.evaluate("actor-b", config).allowed).toBe(true);
  });

  it("shares counts across limiter instances on the same store (distributed contract)", () => {
    const store = createMemoryRateLimitStore();
    const nodeA = new SlidingWindowRateLimiter(store);
    const nodeB = new SlidingWindowRateLimiter(store);
    nodeA.evaluate("shared-key", config);
    nodeA.evaluate("shared-key", config);
    nodeB.evaluate("shared-key", config);
    expect(nodeB.evaluate("shared-key", config).allowed).toBe(false);
  });

  it("reset clears the bucket after successful authentication", () => {
    const limiter = new SlidingWindowRateLimiter();
    for (let index = 0; index < 4; index += 1) limiter.evaluate("key", config);
    limiter.reset("key");
    expect(limiter.evaluate("key", config).allowed).toBe(true);
  });
});

describe("hashClientIp / extractClientIp", () => {
  it("hashes IPs deterministically and never returns the raw IP", () => {
    const first = hashClientIp("203.0.113.7");
    expect(first).toBe(hashClientIp("203.0.113.7"));
    expect(first).not.toContain("203.0.113.7");
    expect(hashClientIp("198.51.100.9")).not.toBe(first);
    expect(hashClientIp(null)).toBe("unknown");
  });

  it("takes the first forwarded address", () => {
    const request = new NextRequest(
      new Request("https://app.example.test/x", {
        headers: { "x-forwarded-for": "203.0.113.7, 70.41.3.18" },
      }),
    );
    expect(extractClientIp(request)).toBe("203.0.113.7");
  });
});

describe("rateLimitedResponse", () => {
  it("returns a generic 429 with safe retry headers", async () => {
    const response = rateLimitedResponse({
      allowed: false,
      limit: 3,
      remaining: 0,
      resetMs: 45_000,
      retryAfterMs: 45_000,
    });
    expect(response.status).toBe(429);
    expect(response.headers.get("Retry-After")).toBe("45");
    await expect(response.json()).resolves.toEqual({ error: "RATE_LIMITED" });
  });
});

describe("withRateLimit", () => {
  const freshOptions = (
    keyPrefix: string,
    extra: Partial<Parameters<typeof withRateLimit>[1]> = {},
  ): Parameters<typeof withRateLimit>[1] => ({
    config: { keyPrefix, max: 3, windowMs: 60_000 },
    limiter: new SlidingWindowRateLimiter(),
    ...extra,
  });

  it("allows under the limit and denies with 429 over it", async () => {
    const options = freshOptions("test.allow-deny");
    for (let index = 0; index < 3; index += 1) {
      expect(withRateLimit(postRequest(), options)).toBeNull();
    }
    const denied = withRateLimit(postRequest(), options);
    expect(denied?.status).toBe(429);
    await expect(denied?.json()).resolves.toEqual({ error: "RATE_LIMITED" });
  });

  it("emits a security signal on denial", () => {
    const signals: SecuritySignal[] = [];
    const options = freshOptions("test.signal", {
      onLimited: (signal: SecuritySignal) => signals.push(signal),
    });
    for (let index = 0; index < 4; index += 1) withRateLimit(postRequest(), options);
    expect(signals).toHaveLength(1);
    expect(signals[0]?.signalType).toBe("rate_limit_exceeded");
    expect(signals[0]?.ipHash).not.toContain("203.0.113.7");
  });

  it("replays with the same dedupe key without consuming extra budget", () => {
    const options = freshOptions("test.dedupe", {
      dedupeKeyFor: () => "dedupe-1",
    });
    for (let index = 0; index < 3; index += 1) {
      expect(withRateLimit(postRequest(), options)).toBeNull();
    }
    // Fourth distinct hit would be denied, but the dedupe replay reuses the
    // first decision: clinical save retries are never silently dropped.
    expect(withRateLimit(postRequest(), options)).toBeNull();
  });
});

describe("LoginAttemptTracker", () => {
  it("applies progressive delay and resets on success", () => {
    const tracker = new LoginAttemptTracker({ baseDelayMs: 1000, maxDelayMs: 8000 });
    const key = LoginAttemptTracker.compositeKey("user@example.test", "iphash");
    expect(tracker.delayFor(key)).toBe(0);
    tracker.recordFailure(key);
    expect(tracker.delayFor(key)).toBe(1000);
    tracker.recordFailure(key);
    expect(tracker.delayFor(key)).toBe(2000);
    tracker.recordFailure(key);
    tracker.recordFailure(key);
    expect(tracker.delayFor(key)).toBe(8000);
    tracker.recordSuccess(key);
    expect(tracker.delayFor(key)).toBe(0);
    expect(tracker.failureCount(key)).toBe(0);
  });

  it("signals suspected brute force without locking the identity", () => {
    const signals: SecuritySignal[] = [];
    const tracker = new LoginAttemptTracker({ hostileThreshold: 3 }, Date.now, (signal) =>
      signals.push(signal),
    );
    const key = LoginAttemptTracker.compositeKey("victim@example.test", "attacker-ip-hash");
    tracker.recordFailure(key);
    tracker.recordFailure(key);
    tracker.recordFailure(key);
    expect(signals).toHaveLength(1);
    expect(signals[0]?.signalType).toBe("brute_force_suspected");
    // No hard lockout: the identity can still authenticate after the delay.
    expect(tracker.delayFor(key)).toBeGreaterThan(0);
    tracker.recordSuccess(key);
    expect(tracker.delayFor(key)).toBe(0);
  });

  it("treats unknown identities identically (no enumeration)", () => {
    const tracker = new LoginAttemptTracker();
    const known = LoginAttemptTracker.compositeKey("known@example.test", "iphash");
    const unknown = LoginAttemptTracker.compositeKey("nobody@example.test", "iphash");
    tracker.recordFailure(known);
    tracker.recordFailure(unknown);
    expect(tracker.delayFor(known)).toBe(tracker.delayFor(unknown));
  });

  it("exposes a default process-wide tracker", () => {
    expect(defaultLoginAttemptTracker).toBeInstanceOf(LoginAttemptTracker);
  });
});
