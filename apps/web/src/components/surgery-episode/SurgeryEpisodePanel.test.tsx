import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import { SurgeryEpisodePanel, type SurgeryEpisodeViewModel } from "./SurgeryEpisodePanel";

function buildEpisode(overrides: Partial<SurgeryEpisodeViewModel> = {}): SurgeryEpisodeViewModel {
  return {
    episodeId: "ep1",
    consultationId: "consult1",
    episodeDate: "2026-10-05",
    episodeState: "scheduled",
    planLink: {
      approvalRequestId: "appr1",
      planVersionId: "plan-v3",
      sourceRevision: 3,
    },
    revision: 1,
    ...overrides,
  };
}

function renderPanel(overrides: Partial<Parameters<typeof SurgeryEpisodePanel>[0]> = {}) {
  const onTransition = vi.fn();
  render(
    <SurgeryEpisodePanel
      episode={buildEpisode()}
      canTransition
      conflict={null}
      transitioning={false}
      onTransition={onTransition}
      {...overrides}
    />,
  );
  return { onTransition };
}

describe("SurgeryEpisodePanel", () => {
  it("shows the preserved consultation reference and the exact plan revision", () => {
    renderPanel();
    expect(screen.getByText(/consult1 \(preserved, read-only\)/)).toBeInTheDocument();
    expect(screen.getByText(/Plan version plan-v3/)).toBeInTheDocument();
    expect(screen.getByText(/revision 3/)).toBeInTheDocument();
  });

  it("offers the legal next transitions for a scheduled episode", () => {
    renderPanel();
    expect(screen.getByRole("button", { name: "Start surgery" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Cancel episode" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Complete episode" })).not.toBeInTheDocument();
  });

  it("transitions with the current revision", async () => {
    const user = userEvent.setup();
    const { onTransition } = renderPanel();
    await user.click(screen.getByRole("button", { name: "Start surgery" }));
    expect(onTransition).toHaveBeenCalledWith("in_progress", 1);
  });

  it("hides transitions when the viewer cannot transition", () => {
    renderPanel({ canTransition: false });
    expect(screen.queryByRole("button", { name: "Start surgery" })).not.toBeInTheDocument();
    expect(
      screen.getByText("Lifecycle transitions are limited to a verified Doctor."),
    ).toBeInTheDocument();
  });

  it("shows no actions for a terminal episode", () => {
    renderPanel({ episode: buildEpisode({ episodeState: "completed" }) });
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(
      screen.getByText(/This episode is completed and can no longer change state./),
    ).toBeInTheDocument();
  });

  it("shows the conflict message when the revision no longer matches", () => {
    renderPanel({ conflict: "Another doctor already started this episode." });
    expect(screen.getByText("Another doctor already started this episode.")).toBeInTheDocument();
  });

  it("disables transitions while one is in flight", () => {
    renderPanel({ transitioning: true });
    expect(screen.getByRole("button", { name: "Start surgery" })).toBeDisabled();
  });
});
