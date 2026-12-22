import { NextRequest } from "next/server";
import { describe, expect, it } from "vitest";

import {
  assertAllowedOrigin,
  assertSameOrigin,
  csrfDeniedResponse,
  isAllowedOriginRequest,
  isSameOriginRequest,
} from "./csrf";

function requestTo(url: string, origin: string | null): NextRequest {
  const headers = new Headers();
  if (origin !== null) headers.set("origin", origin);
  return new NextRequest(new Request(url, { headers }));
}

describe("isSameOriginRequest", () => {
  it("accepts a matching origin", () => {
    expect(
      isSameOriginRequest(
        requestTo("https://app.example.test/api/session/lock", "https://app.example.test"),
      ),
    ).toBe(true);
  });

  it("rejects a missing origin header", () => {
    expect(isSameOriginRequest(requestTo("https://app.example.test/api/session/lock", null))).toBe(
      false,
    );
  });

  it("rejects a cross-site origin", () => {
    expect(
      isSameOriginRequest(
        requestTo("https://app.example.test/api/session/lock", "https://evil.example.test"),
      ),
    ).toBe(false);
  });

  it("rejects scheme and subdomain mismatches", () => {
    expect(
      isSameOriginRequest(requestTo("https://app.example.test/x", "http://app.example.test")),
    ).toBe(false);
    expect(
      isSameOriginRequest(requestTo("https://app.example.test/x", "https://other.example.test")),
    ).toBe(false);
  });
});

describe("isAllowedOriginRequest", () => {
  const allowlist = ["http://localhost:3001"];

  it("accepts an allowlisted origin", () => {
    expect(
      isAllowedOriginRequest(
        requestTo("https://app.example.test/api/scan/pair", "http://localhost:3001"),
        allowlist,
      ),
    ).toBe(true);
  });

  it("rejects origins outside the allowlist", () => {
    expect(
      isAllowedOriginRequest(
        requestTo("https://app.example.test/api/scan/pair", "https://evil.example.test"),
        allowlist,
      ),
    ).toBe(false);
  });
});

describe("csrfDeniedResponse", () => {
  it("returns a generic 403 without endpoint details", async () => {
    const response = csrfDeniedResponse();
    expect(response.status).toBe(403);
    await expect(response.json()).resolves.toEqual({ error: "REQUEST_DENIED" });
  });
});

describe("assertSameOrigin / assertAllowedOrigin", () => {
  it("returns null on success and a 403 response on failure", () => {
    expect(
      assertSameOrigin(requestTo("https://app.example.test/x", "https://app.example.test")),
    ).toBeNull();
    const denied = assertSameOrigin(requestTo("https://app.example.test/x", null));
    expect(denied?.status).toBe(403);
  });

  it("allowlist variant returns null on success and 403 on failure", () => {
    expect(
      assertAllowedOrigin(
        requestTo("https://app.example.test/api/scan/pair", "http://localhost:3001"),
        ["http://localhost:3001"],
      ),
    ).toBeNull();
    expect(
      assertAllowedOrigin(requestTo("https://app.example.test/api/scan/pair", null), [
        "http://localhost:3001",
      ])?.status,
    ).toBe(403);
  });
});
