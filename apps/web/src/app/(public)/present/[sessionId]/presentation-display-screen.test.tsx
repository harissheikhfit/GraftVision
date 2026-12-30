import "@testing-library/jest-dom/vitest";

import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

import {
  PresentationDisplayScreen,
  type PatientDisplayViewModel,
} from "./presentation-display-screen";

const sessionId = "e9000000-0000-4000-8000-000000000001";

function slidesView(sessionStatus: "created" | "paired" = "paired"): PatientDisplayViewModel {
  return {
    displayState: "slides",
    sessionId,
    sessionStatus,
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
      {
        itemKind: "measurement_version",
        label: "Approved measurements",
        displayOrder: 1,
        disclosureLabel: "Preliminary measurements — not the actual result.",
        slideKind: "region",
        modelScreenshotUrl: "https://storage.example.test/model-3d.png",
      },
    ],
  };
}

function lockView(): PatientDisplayViewModel {
  return {
    displayState: "lock",
    sessionId,
    lockReason: "revoked",
    displayLabel: "Consultation room display",
  };
}

function mockFetchJson(payload: PatientDisplayViewModel, status = 200) {
  return vi.fn().mockResolvedValue({
    ok: status >= 200 && status < 300,
    status,
    json: () => Promise.resolve(payload),
  });
}

beforeEach(() => {
  vi.stubGlobal("fetch", mockFetchJson(slidesView()));
});

describe("PresentationDisplayScreen", () => {
  it("boots to the pairing screen with no downloads, search, or navigation", () => {
    const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
    expect(screen.getByRole("heading", { name: /Pair this display/i })).toBeInTheDocument();
    expect(screen.getByLabelText(/Pairing code/i)).toBeInTheDocument();
    expect(container.querySelector(".gv-display-overscan-safe")).toBeInTheDocument();
    // PRESENT-SEC-001: the display cannot download, search, or navigate away.
    expect(container.querySelector("a")).toBeNull();
    expect(container.querySelector("[download]")).toBeNull();
    expect(container.querySelector('input[type="search"]')).toBeNull();
    expect(container.querySelector("form[action]")).toBeNull();
  });

  it("targets LED panels: overscan-safe frame, high contrast default, status LED", () => {
    const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
    const frame = container.querySelector(".gv-display-overscan-safe");
    expect(frame).toHaveAttribute("data-contrast", "high");
    expect(frame).toHaveAttribute("data-screen", "pairing");
    const led = container.querySelector(".gv-display-led");
    expect(led).toHaveAttribute("data-led", "blue");
    expect(led).toHaveAttribute("role", "status");
  });

  it("toggles contrast for LED versus LCD rooms", () => {
    const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
    const toggle = screen.getByRole("button", { name: /High contrast/i });
    expect(toggle).toHaveAttribute("aria-pressed", "true");
    fireEvent.click(toggle);
    expect(container.querySelector(".gv-display-overscan-safe")).toHaveAttribute(
      "data-contrast",
      "standard",
    );
  });

  it("pairs with the token and renders slides with disclosure labels", async () => {
    render(<PresentationDisplayScreen sessionId={sessionId} />);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), {
      target: { value: "display-token-a" },
    });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));

    await waitFor(() => {
      expect(screen.getByRole("heading", { name: "Approved graft plan" })).toBeInTheDocument();
    });
    // The pairing token travels in the body, never in the URL.
    const fetchMock = vi.mocked(fetch);
    expect(fetchMock).toHaveBeenCalledWith(
      `/api/present/${sessionId}`,
      expect.objectContaining({ method: "POST", cache: "no-store" }),
    );
    const rawBody = fetchMock.mock.calls[0]?.[1]?.body;
    if (typeof rawBody !== "string") {
      throw new Error("expected the pairing request body to be a string");
    }
    const body: unknown = JSON.parse(rawBody);
    expect(body).toEqual({ pairingToken: "display-token-a" });

    // Disclosure label is preserved from the patient-safe payload.
    expect(
      screen.getByText("Preliminary graft plan — not the actual surgical outcome."),
    ).toBeInTheDocument();
    expect(screen.getByText("Graft plan")).toBeInTheDocument();

    // Next slide keeps its own disclosure label; internal ids never render.
    fireEvent.click(screen.getByRole("button", { name: /Next slide/i }));
    expect(
      screen.getByText("Preliminary measurements — not the actual result."),
    ).toBeInTheDocument();
    expect(document.body.textContent).not.toMatch(/approval/i);
  });

  it("supports keyboard slide navigation", async () => {
    render(<PresentationDisplayScreen sessionId={sessionId} />);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
    await waitFor(() => {
      expect(screen.getByRole("heading", { name: "Approved graft plan" })).toBeInTheDocument();
    });
    fireEvent.keyDown(window, { key: "ArrowRight" });
    expect(screen.getByRole("heading", { name: "Approved measurements" })).toBeInTheDocument();
    fireEvent.keyDown(window, { key: "ArrowLeft" });
    expect(screen.getByRole("heading", { name: "Approved graft plan" })).toBeInTheDocument();
  });

  it("shows the waiting state with an amber LED while the doctor has not paired", async () => {
    vi.stubGlobal("fetch", mockFetchJson(slidesView("created")));
    const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
    await waitFor(() => {
      expect(screen.getByRole("heading", { name: /Waiting for the doctor/i })).toBeInTheDocument();
    });
    expect(container.querySelector(".gv-display-led")).toHaveAttribute("data-led", "amber");
  });

  it("opens the gated 3D view with its disclosure label when model content exists", async () => {
    render(<PresentationDisplayScreen sessionId={sessionId} />);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
    await waitFor(() => {
      expect(screen.getByRole("heading", { name: "Approved graft plan" })).toBeInTheDocument();
    });
    fireEvent.click(screen.getByRole("button", { name: /Next slide/i }));
    const toggle = screen.getByRole("button", { name: /Open 3D view/i });
    fireEvent.click(toggle);
    expect(
      screen.getByText("Preliminary 3D visualisation — not the actual surgical outcome."),
    ).toBeInTheDocument();
    expect(screen.getByAltText(/3D model view for Approved measurements/i)).toBeInTheDocument();
  });

  it("locks to the neutral screen and clears slides when the session is revoked", async () => {
    vi.useFakeTimers();
    try {
      vi.stubGlobal("fetch", mockFetchJson(slidesView()));
      const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
      fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
      fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
      await act(async () => {
        await Promise.resolve();
      });
      expect(screen.getByRole("heading", { name: "Approved graft plan" })).toBeInTheDocument();

      // The doctor revokes from their device; the next 5s poll must lock.
      vi.stubGlobal("fetch", mockFetchJson(lockView()));
      await act(async () => {
        vi.advanceTimersByTime(5000);
        await Promise.resolve();
      });
      expect(screen.getByRole("heading", { name: /Presentation ended/i })).toBeInTheDocument();
      expect(
        screen.getAllByText(
          /The doctor ended this presentation\. No patient information is shown\./,
        ),
      ).toHaveLength(2); // aria-live announcer + visible panel
      // Clear-on-end: no slide content survives the lock.
      expect(
        screen.queryByRole("heading", { name: "Approved graft plan" }),
      ).not.toBeInTheDocument();
      expect(container.querySelector(".gv-display-led")).toHaveAttribute("data-led", "red");
    } finally {
      vi.useRealTimers();
    }
  });

  it("locks with the disconnect copy and clears patient content on unsafe disconnect", async () => {
    vi.useFakeTimers();
    try {
      vi.stubGlobal("fetch", mockFetchJson(slidesView()));
      render(<PresentationDisplayScreen sessionId={sessionId} />);
      fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
      fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
      await act(async () => {
        await Promise.resolve();
      });
      expect(screen.getByRole("heading", { name: "Approved graft plan" })).toBeInTheDocument();

      // Network drops mid-presentation: unsafe disconnect → neutral lock.
      vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new Error("network down")));
      await act(async () => {
        vi.advanceTimersByTime(5000);
        await Promise.resolve();
      });
      expect(screen.getByRole("heading", { name: /Presentation ended/i })).toBeInTheDocument();
      expect(
        screen.getAllByText(
          /Connection lost\. The screen is locked\. No patient information is shown\./,
        ),
      ).toHaveLength(2); // aria-live announcer + visible panel
      expect(
        screen.queryByRole("heading", { name: "Approved graft plan" }),
      ).not.toBeInTheDocument();
    } finally {
      vi.useRealTimers();
    }
  });

  it("announces state changes to assistive technology", async () => {
    const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
    const announcer = container.querySelector('[aria-live="polite"]');
    expect(announcer).toBeInTheDocument();
    expect(announcer?.textContent).toMatch(/pairing code/i);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
    await waitFor(() => {
      expect(announcer?.textContent).toMatch(/Approved graft plan/);
    });
    const heading = screen.getByRole("heading", { name: "Approved graft plan" });
    expect(heading).toHaveAttribute("tabindex", "-1");
  });
});
