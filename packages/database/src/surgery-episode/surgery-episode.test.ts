import { describe, expect, it, vi } from "vitest";

import { DatabaseBoundaryError } from "../server";

import {
  createSurgeryEpisode,
  getSurgeryEpisode,
  transitionSurgeryEpisode,
} from "./surgery-episode";

const session = {
  applicationSessionId: "11111111-1111-4111-8111-111111111111",
  providerIdentityId: "22222222-2222-4222-8222-222222222222",
};

function txWith(rows: unknown[]) {
  return { query: vi.fn().mockResolvedValue({ rows }) };
}

describe("createSurgeryEpisode", () => {
  it("creates an episode anchored to the approved plan", async () => {
    const tx = txWith([
      {
        episode_id: "33333333-3333-4333-8333-333333333333",
        revision: 1,
        is_new: true,
      },
    ]);
    const result = await createSurgeryEpisode(tx, {
      ...session,
      consultationId: "44444444-4444-4444-8444-444444444444",
      episodeDate: "2026-10-05",
      approvalRequestId: "55555555-5555-4555-8555-555555555555",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({
      episodeId: "33333333-3333-4333-8333-333333333333",
      revision: 1,
      isNew: true,
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("create_surgery_episode"),
      expect.arrayContaining(["2026-10-05"]),
    );
  });

  it("rejects a malformed episode date before the database call", async () => {
    const tx = txWith([]);
    await expect(
      createSurgeryEpisode(tx, {
        ...session,
        consultationId: "44444444-4444-4444-8444-444444444444",
        episodeDate: "05/10/2026",
        approvalRequestId: "55555555-5555-4555-8555-555555555555",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("maps database failures to explicit safe errors", async () => {
    const tx = { query: vi.fn().mockRejectedValue(new Error("db down")) };
    await expect(
      createSurgeryEpisode(tx, {
        ...session,
        consultationId: "44444444-4444-4444-8444-444444444444",
        episodeDate: "2026-10-05",
        approvalRequestId: "55555555-5555-4555-8555-555555555555",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toThrow("create_surgery_episode failed.");
  });
});

describe("transitionSurgeryEpisode", () => {
  it("transitions the episode lifecycle", async () => {
    const tx = txWith([{ revision: 2, is_new: true }]);
    const result = await transitionSurgeryEpisode(tx, {
      ...session,
      episodeId: "33333333-3333-4333-8333-333333333333",
      expectedRevision: 1,
      toState: "in_progress",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(result).toEqual({ revision: 2, isNew: true });
  });

  it("rejects an invalid target state before the database call", async () => {
    const tx = txWith([]);
    await expect(
      transitionSurgeryEpisode(tx, {
        ...session,
        episodeId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 1,
        // @ts-expect-error testing invalid input
        toState: "archived",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a stale revision before the database call", async () => {
    const tx = txWith([]);
    await expect(
      transitionSurgeryEpisode(tx, {
        ...session,
        episodeId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 0,
        toState: "completed",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("rejects a blank reason before the database call", async () => {
    const tx = txWith([]);
    await expect(
      transitionSurgeryEpisode(tx, {
        ...session,
        episodeId: "33333333-3333-4333-8333-333333333333",
        expectedRevision: 2,
        toState: "cancelled",
        reason: "   ",
        idempotencyKey: "66666666-6666-4666-8666-666666666666",
      }),
    ).rejects.toBeInstanceOf(DatabaseBoundaryError);
    expect(tx.query).not.toHaveBeenCalled();
  });

  it("passes the transition reason through to the database call", async () => {
    const tx = txWith([{ revision: 3, is_new: true }]);
    await transitionSurgeryEpisode(tx, {
      ...session,
      episodeId: "33333333-3333-4333-8333-333333333333",
      expectedRevision: 2,
      toState: "completed",
      reason: "Surgery completed without complications.",
      idempotencyKey: "66666666-6666-4666-8666-666666666666",
    });
    expect(tx.query).toHaveBeenCalledWith(
      expect.stringContaining("transition_surgery_episode"),
      expect.arrayContaining(["Surgery completed without complications."]),
    );
  });
});

describe("getSurgeryEpisode", () => {
  it("returns the episode with the pinned plan link", async () => {
    const tx = txWith([
      {
        episode_id: "33333333-3333-4333-8333-333333333333",
        consultation_id: "44444444-4444-4444-8444-444444444444",
        patient_id: "77777777-7777-4777-8777-777777777777",
        episode_date: "2026-10-05",
        episode_state: "scheduled",
        preliminary_plan_link: {
          approval_request_id: "55555555-5555-4555-8555-555555555555",
          resource_root_id: "88888888-8888-4888-8888-888888888888",
          resource_id: "99999999-9999-4999-8999-999999999999",
          source_revision: 3,
          dependency_revisions: { region_version: 2 },
        },
        revision: 1,
        created_at: "2026-09-29T12:00:00.000Z",
      },
    ]);
    const result = await getSurgeryEpisode(tx, {
      ...session,
      episodeId: "33333333-3333-4333-8333-333333333333",
    });
    expect(result.episodeState).toBe("scheduled");
    expect(result.preliminaryPlanLink.sourceRevision).toBe(3);
    expect(result.preliminaryPlanLink.resourceId).toBe("99999999-9999-4999-8999-999999999999");
  });

  it("rejects a malformed plan link from the database", async () => {
    const tx = txWith([
      {
        episode_id: "33333333-3333-4333-8333-333333333333",
        consultation_id: "44444444-4444-4444-8444-444444444444",
        patient_id: "77777777-7777-4777-8777-777777777777",
        episode_date: "2026-10-05",
        episode_state: "scheduled",
        preliminary_plan_link: { source_revision: "three" },
        revision: 1,
        created_at: "2026-09-29T12:00:00.000Z",
      },
    ]);
    await expect(
      getSurgeryEpisode(tx, {
        ...session,
        episodeId: "33333333-3333-4333-8333-333333333333",
      }),
    ).rejects.toThrow("malformed plan link");
  });
});
