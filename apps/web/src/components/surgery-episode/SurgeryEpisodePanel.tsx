"use client";

import { Banner, Button, InformationPanel, Section, Stack } from "@graftvision/ui";

/**
 * Surgery-day episode workspace (SURGERY-001).
 *
 * Presents one surgery episode: its lifecycle state, the preserved
 * consultation reference (the consultation itself is never modified here),
 * and the exact approved graft-plan revision pinned at creation. A verified
 * Doctor may advance the episode lifecycle; terminal states offer no actions.
 * This panel creates no clinical content and implies no approval.
 */

export type SurgeryEpisodeState = "scheduled" | "in_progress" | "completed" | "cancelled";

export interface SurgeryEpisodePlanLinkViewModel {
  readonly approvalRequestId: string;
  readonly planVersionId: string;
  readonly sourceRevision: number;
}

export interface SurgeryEpisodeViewModel {
  readonly episodeId: string;
  readonly consultationId: string;
  readonly episodeDate: string;
  readonly episodeState: SurgeryEpisodeState;
  readonly planLink: SurgeryEpisodePlanLinkViewModel;
  readonly revision: number;
}

export interface SurgeryEpisodePanelProps {
  readonly episode: SurgeryEpisodeViewModel;
  /** Role gating: only a verified Doctor may transition the episode. */
  readonly canTransition: boolean;
  readonly conflict: string | null;
  readonly transitioning: boolean;
  readonly onTransition: (toState: SurgeryEpisodeState, expectedRevision: number) => void;
}

const nextStates: Record<SurgeryEpisodeState, readonly SurgeryEpisodeState[]> = {
  scheduled: ["in_progress", "cancelled"],
  in_progress: ["completed", "cancelled"],
  completed: [],
  cancelled: [],
};

const stateLabels: Record<SurgeryEpisodeState, string> = {
  scheduled: "Scheduled",
  in_progress: "In progress",
  completed: "Completed",
  cancelled: "Cancelled",
};

const transitionLabels: Record<SurgeryEpisodeState, string> = {
  scheduled: "Reopen as scheduled",
  in_progress: "Start surgery",
  completed: "Complete episode",
  cancelled: "Cancel episode",
};

export function SurgeryEpisodePanel({
  canTransition,
  conflict,
  episode,
  onTransition,
  transitioning,
}: SurgeryEpisodePanelProps) {
  const available = nextStates[episode.episodeState];

  return (
    <Stack gap="6">
      <Banner variant="information">
        Preliminary surgery schedule — the consultation record stays unchanged; the episode
        references it and the exact approved plan revision below.
      </Banner>

      {conflict !== null && (
        <Banner variant="error" announce>
          {conflict}
        </Banner>
      )}

      <Section heading="Surgery-day episode">
        <Stack gap="4">
          <InformationPanel
            heading={`${stateLabels[episode.episodeState]} — ${episode.episodeDate}`}
            description={`Episode ${episode.episodeId} · revision ${episode.revision}`}
          />

          <table>
            <caption>Episode references</caption>
            <tbody>
              <tr>
                <th scope="row">Consultation reference</th>
                <td>{episode.consultationId} (preserved, read-only)</td>
              </tr>
              <tr>
                <th scope="row">Approved plan</th>
                <td>
                  Plan version {episode.planLink.planVersionId} · revision{" "}
                  {episode.planLink.sourceRevision} · approval {episode.planLink.approvalRequestId}
                </td>
              </tr>
            </tbody>
          </table>

          {available.length > 0 ? (
            <Stack gap="2">
              {available.map((toState) =>
                canTransition ? (
                  <Button
                    key={toState}
                    type="button"
                    disabled={transitioning}
                    onClick={() => {
                      onTransition(toState, episode.revision);
                    }}
                  >
                    {transitionLabels[toState]}
                  </Button>
                ) : null,
              )}
              {!canTransition && <p>Lifecycle transitions are limited to a verified Doctor.</p>}
            </Stack>
          ) : (
            <p>
              This episode is {stateLabels[episode.episodeState].toLowerCase()} and can no longer
              change state.
            </p>
          )}
        </Stack>
      </Section>
    </Stack>
  );
}
