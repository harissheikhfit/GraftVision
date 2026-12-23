import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  getComparisonCandidate,
  reviewComparisonCandidate,
  submitComparisonCandidate,
  validateComparisonCandidateForSharing,
} from "./comparison-candidate";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

const sessionId = "33333333-3333-4333-8333-333333333333";
const candidateId = "44444444-4444-4444-8444-444444444444";

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("submitComparisonCandidate", () => {
  const base = {
    ...session,
    comparisonSessionId: sessionId,
    limitations: "Single frontal pair; lighting differs slightly.",
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("submits a candidate with mandatory limitations", async () => {
    const tx = txWith([{ comparison_candidate_id: candidateId, revision: 1, is_new: true }]);
    const result = await submitComparisonCandidate(tx, base);
    expect(result).toEqual({ comparisonCandidateId: candidateId, revision: 1, isNew: true });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("submit_comparison_candidate"),
      expect.arrayContaining([sessionId, base.limitations]),
    );
  });

  it("rejects blank limitations before the database call", async () => {
    const tx = txWith([]);
    await expect(
      submitComparisonCandidate(tx, { ...base, limitations: "  " }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(submitComparisonCandidate(tx, base)).rejects.toThrow(
      "submit_comparison_candidate failed.",
    );
  });
});

describe("reviewComparisonCandidate", () => {
  const base = {
    ...session,
    comparisonCandidateId: candidateId,
    decision: "approved_for_report" as const,
    expectedRevision: 1,
    idempotencyKey: "66666666-6666-4666-8666-666666666666",
  };

  it("records a doctor review decision", async () => {
    const tx = txWith([{ revision: 2, is_new: false }]);
    const result = await reviewComparisonCandidate(tx, base);
    expect(result).toEqual({ revision: 2, isNew: false });
  });

  it("rejects an invalid decision before the database call", async () => {
    const tx = txWith([]);
    await expect(
      reviewComparisonCandidate(tx, { ...base, decision: "maybe" as never }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });
});

describe("validateComparisonCandidateForSharing", () => {
  const base = {
    ...session,
    comparisonCandidateId: candidateId,
    reportId: "88888888-8888-4888-8888-888888888888",
  };

  it("returns true when the sharing gate passes", async () => {
    const tx = txWith([{ validate_comparison_candidate_for_sharing: true }]);
    await expect(validateComparisonCandidateForSharing(tx, base)).resolves.toBe(true);
  });

  it("surfaces gate failures as explicit safe errors", async () => {
    const tx = {
      query: vi.fn().mockRejectedValue(new Error("25001: COMPARE_CANDIDATE_NOT_APPROVED")),
    };
    await expect(validateComparisonCandidateForSharing(tx, base)).rejects.toThrow(
      "validate_comparison_candidate_for_sharing failed.",
    );
  });
});

describe("getComparisonCandidate", () => {
  it("maps the candidate row with its source snapshot", async () => {
    const tx = txWith([
      {
        comparison_candidate_id: candidateId,
        comparison_session_id: sessionId,
        sources_snapshot: {
          baseline_capture_step: "front",
          followup_capture_step: "front",
          suitability: { verdict: "suitable" },
        },
        limitations: "Single frontal pair.",
        review_status: "approved_for_report",
        reviewed_by: "22222222-2222-4222-8222-222222222222",
        reviewed_at: "2026-10-14T00:00:00.000Z",
        review_note: "Suitable for the progress report.",
        report_draft_id: "88888888-8888-4888-8888-888888888888",
        revision: 2,
      },
    ]);
    const row = await getComparisonCandidate(tx, {
      ...session,
      comparisonCandidateId: candidateId,
    });
    expect(row.reviewStatus).toBe("approved_for_report");
    expect(row.sourcesSnapshot).toMatchObject({ baseline_capture_step: "front" });
  });

  it("rejects an unknown review status from the database", async () => {
    const tx = txWith([{ review_status: "leaked" }]);
    await expect(
      getComparisonCandidate(tx, { ...session, comparisonCandidateId: candidateId }),
    ).rejects.toThrow("unknown review status");
  });
});
