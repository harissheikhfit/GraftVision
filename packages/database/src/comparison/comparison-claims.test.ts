import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import { submitComparisonCandidate } from "./comparison-candidate";
import {
  assertNoUnsupportedOutcomeClaims,
  findUnsupportedOutcomeClaims,
} from "./comparison-claims";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

/**
 * COMPARE-004 — claim validation: no quantitative or outcome claim may
 * arise from unsuitable sources, and patient-facing comparison copy is
 * screened for unsupported outcome language.
 */
describe("findUnsupportedOutcomeClaims", () => {
  it("flags guarantee language", () => {
    expect(findUnsupportedOutcomeClaims("Results are guaranteed.")).toContain("guarantee");
  });

  it("flags success-rate and percent-growth claims", () => {
    expect(findUnsupportedOutcomeClaims("A 95% success rate.")).toContain("success rate");
    expect(findUnsupportedOutcomeClaims("40% more growth.")).toContain("percent growth");
  });

  it("flags outcome-prediction language", () => {
    expect(findUnsupportedOutcomeClaims("Our outcome prediction model says.")).toContain(
      "outcome prediction",
    );
  });

  it("passes clean descriptive copy", () => {
    expect(
      findUnsupportedOutcomeClaims(
        "Baseline front view and the month-6 front view are shown side by side for reference.",
      ),
    ).toEqual([]);
  });

  it("passes empty or missing copy", () => {
    expect(findUnsupportedOutcomeClaims(null)).toEqual([]);
    expect(findUnsupportedOutcomeClaims("   ")).toEqual([]);
  });
});

describe("assertNoUnsupportedOutcomeClaims", () => {
  it("throws a boundary error naming the offending terms", () => {
    expect(() => {
      assertNoUnsupportedOutcomeClaims("Guaranteed full recovery.", "limitations");
    }).toThrowError(DatabaseBoundaryError);
    expect(() => {
      assertNoUnsupportedOutcomeClaims("Guaranteed full recovery.", "limitations");
    }).toThrowError(/guarantee/);
  });

  it("accepts clean copy silently", () => {
    expect(() => {
      assertNoUnsupportedOutcomeClaims("Single frontal pair; lighting differs.", "limitations");
    }).not.toThrow();
  });
});

describe("no quantitative claim from unsuitable sources", () => {
  it("unsuitable sources are refused before a candidate is created", async () => {
    const tx = {
      query: vi.fn().mockRejectedValue(new Error("25001: COMPARE_SOURCE_UNSUITABLE")),
    };
    await expect(
      submitComparisonCandidate(tx, {
        ...session,
        comparisonSessionId: "33333333-3333-4333-8333-333333333333",
        limitations: "Baseline and follow-up from different angle groups.",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toThrow("submit_comparison_candidate failed.");
    expect(tx.query).toHaveBeenCalledTimes(1);
  });
});
