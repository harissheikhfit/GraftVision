import "server-only";

import type { AiPlanningProposalKind } from "./types";

/**
 * Single source of provisional UI strings for AI-assisted planning output.
 * Every AI-planning output carries this labeling; there is no path that
 * produces an unlabeled suggestion.
 */
export const AI_SUGGESTION_BADGE = "AI suggestion — provisional, doctor review required";

export const ILLUSTRATIVE_SUGGESTION_NOTE =
  "Illustrative suggestion — not a prediction of outcome.";

export const PRELIMINARY_RANGE_NOTE =
  "Preliminary estimate range — doctor review required before clinical use.";

export const DONOR_LIMITS_NOTE =
  "Donor capacity excludes prior scarring and depletion; doctor must confirm scalp laxity and miniaturization.";

/**
 * Returns the badge/note pair for a proposal kind. Range outputs use the
 * preliminary-range note; hairline geometry variants use the illustrative
 * note.
 */
export function labelPreliminary(kind: AiPlanningProposalKind): {
  badge: string;
  note: string;
} {
  return {
    badge: AI_SUGGESTION_BADGE,
    note: kind === "hairline_suggestion" ? ILLUSTRATIVE_SUGGESTION_NOTE : PRELIMINARY_RANGE_NOTE,
  };
}
