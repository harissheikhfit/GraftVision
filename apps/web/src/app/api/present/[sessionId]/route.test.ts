import { NextRequest } from "next/server";
import { beforeEach, describe, expect, it, vi } from "vitest";

const database = vi.hoisted(() => ({
  createDatabasePool: vi.fn(),
  DatabaseBoundaryError: class extends Error {
    public constructor(message: string) {
      super(message);
      this.name = "DatabaseBoundaryError";
    }
  },
  readPatientSafeDisplay: vi.fn(),
}));

vi.mock("@graftvision/database", () => database);

import { DatabaseBoundaryError } from "@graftvision/database";

import { GET, POST } from "./route";

const sessionId = "e9000000-0000-4000-8000-000000000001";

function slidesView() {
  return {
    displayState: "slides",
    sessionId,
    sessionStatus: "paired",
    displayLabel: "Consultation room display",
    expiresAt: "2026-10-14T02:00:00.000Z",
    manifestVersionNumber: 1,
    slides: [
      {
        itemKind: "graft_plan_version",
        label: "Approved graft plan",
        displayOrder: 0,
        disclosureLabel: "Preliminary graft plan — not the actual surgical outcome.",
        slideKind: "graft",
      },
    ],
  };
}

function request(body: unknown): NextRequest {
  return new NextRequest(`https://graftvision.example.test/api/present/${sessionId}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

const params = Promise.resolve({ sessionId });

beforeEach(() => {
  database.createDatabasePool.mockReturnValue({ end: vi.fn().mockResolvedValue(undefined) });
  database.readPatientSafeDisplay.mockResolvedValue(slidesView());
});

describe("POST /api/present/[sessionId]", () => {
  it("returns the patient-safe view with private no-store caching", async () => {
    const response = await POST(request({ pairingToken: "display-token-a" }), { params });
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("private, no-store");
    const body = (await response.json()) as { slides: { label: string }[] };
    expect(body.slides[0]?.label).toBe("Approved graft plan");
    // The pairing token reaches the boundary, never the URL or logs.
    expect(database.readPatientSafeDisplay).toHaveBeenCalledWith(expect.anything(), {
      sessionId,
      pairingToken: "display-token-a",
    });
  });

  it("maps boundary denials to a generic 403 with no-store headers", async () => {
    database.readPatientSafeDisplay.mockRejectedValue(new DatabaseBoundaryError("denied"));
    const response = await POST(request({ pairingToken: "wrong-token" }), { params });
    expect(response.status).toBe(403);
    expect(response.headers.get("cache-control")).toBe("private, no-store");
    expect(await response.json()).toEqual({ error: "denied" });
  });

  it("rejects malformed session ids and bodies without touching the database", async () => {
    const badSession = await POST(request({ pairingToken: "x" }), {
      params: Promise.resolve({ sessionId: "nope" }),
    });
    expect(badSession.status).toBe(400);
    const missingToken = await POST(request({}), { params });
    expect(missingToken.status).toBe(400);
    const malformed = await POST(request("not-json{"), { params });
    expect(malformed.status).toBe(400);
    expect(database.readPatientSafeDisplay).not.toHaveBeenCalled();
  });

  it("never leaks internal identifiers in the response body", async () => {
    const response = await POST(request({ pairingToken: "display-token-a" }), { params });
    const text = await response.text();
    for (const forbidden of ["approval_id", "patient_id", "clinic_id"]) {
      expect(text).not.toContain(forbidden);
    }
  });

  it("maps unexpected failures to 503", async () => {
    database.readPatientSafeDisplay.mockRejectedValue(new Error("db down"));
    const response = await POST(request({ pairingToken: "display-token-a" }), { params });
    expect(response.status).toBe(503);
    expect(response.headers.get("cache-control")).toBe("private, no-store");
  });
});

describe("GET /api/present/[sessionId]", () => {
  it("is not allowed and carries no-store headers", () => {
    const response = GET();
    expect(response.status).toBe(405);
    expect(response.headers.get("cache-control")).toBe("private, no-store");
  });
});
