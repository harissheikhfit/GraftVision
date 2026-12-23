import "server-only";

import { DatabaseBoundaryError } from "../server";

/**
 * COMPARE-004 — copy validation for longitudinal comparison: detects
 * unsupported outcome claims in patient-facing comparison copy so they can
 * never reach a workspace, candidate or report. Suitability metadata
 * describes source compatibility only; any sentence that turns a visual
 * comparison into a growth or outcome promise is flagged.
 */

const unsupportedOutcomePatterns: ReadonlyArray<{ term: string; pattern: RegExp }> = [
  { term: "guarantee", pattern: /\bguarantee[sd]?\b/i },
  { term: "will regrow", pattern: /\bwill\s+(re)?grow(th)?\b/i },
  { term: "success rate", pattern: /\bsuccess\s*rate\b/i },
  {
    term: "percent growth",
    pattern: /\b\d+\s?%\s*(more\s+|increased?\s+|better\s+)?(growth|density|regrowth|hair)\b/i,
  },
  { term: "proven results", pattern: /\bproven\s+results?\b/i },
  { term: "expected outcome", pattern: /\bexpected\s+outcome\b/i },
  { term: "outcome prediction", pattern: /\b(outcome|result)\s+predict/i },
  { term: "final result", pattern: /\bfinal\s+results?\b/i },
  { term: "full recovery", pattern: /\bfull\s+(recovery|regrowth)\b/i },
];

/**
 * Returns the unsupported outcome-claim terms found in the given copy, or
 * an empty array when the copy is clean. Matching is case-insensitive.
 */
export function findUnsupportedOutcomeClaims(copy: string | null | undefined): string[] {
  if (copy == null || copy.trim().length === 0) return [];
  const found: string[] = [];
  for (const entry of unsupportedOutcomePatterns) {
    if (entry.pattern.test(copy) && !found.includes(entry.term)) {
      found.push(entry.term);
    }
  }
  return found;
}

/**
 * Throws a DatabaseBoundaryError when the copy contains an unsupported
 * outcome claim. Intended for server-side copy checks before patient-safe
 * content is composed.
 */
export function assertNoUnsupportedOutcomeClaims(
  copy: string | null | undefined,
  fieldName: string,
): void {
  const claims = findUnsupportedOutcomeClaims(copy);
  if (claims.length > 0) {
    throw new DatabaseBoundaryError(
      `${fieldName} contains unsupported outcome claims: ${claims.join(", ")}. ` +
        "Comparison copy must stay descriptive.",
    );
  }
}
