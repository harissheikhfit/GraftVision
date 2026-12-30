import "@testing-library/jest-dom/vitest";

import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

import {
  PresentationDisplayScreen,
  type PatientDisplayViewModel,
} from "./presentation-display-screen";

const sessionId = "e9000000-0000-4000-8000-000000000001";
const otherSessionId = "e9000000-0000-4000-8000-000000000002";

function slidesView(label = "Approved graft plan"): PatientDisplayViewModel {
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
        label,
        displayOrder: 0,
        disclosureLabel: "Preliminary graft plan — not the actual surgical outcome.",
        slideKind: "graft",
      },
    ],
  };
}

function mockFetchJson(payload: PatientDisplayViewModel) {
  return vi.fn().mockResolvedValue({
    ok: true,
    status: 200,
    json: () => Promise.resolve(payload),
  });
}

async function pair(fetchMock: ReturnType<typeof vi.fn>) {
  render(<PresentationDisplayScreen sessionId={sessionId} />);
  fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
  fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
  await waitFor(() => {
    expect(fetchMock).toHaveBeenCalled();
  });
  await act(async () => {
    await Promise.resolve();
  });
}

beforeEach(() => {
  vi.stubGlobal("fetch", mockFetchJson(slidesView()));
  window.localStorage.clear();
  window.sessionStorage.clear();
});

/**
 * PRESENT-004 — disclosure suite at the browser layer: zero internal /
 * contact / note / control exposure, no browser residue (cache, storage,
 * history), and clear-on-end.
 */
describe("presentation display disclosure", () => {
  it("fetches with no-store and writes nothing to browser storage or history", async () => {
    const pushState = vi.spyOn(window.history, "pushState");
    const replaceState = vi.spyOn(window.history, "replaceState");
    const fetchMock = vi.mocked(fetch);
    await pair(fetchMock);

    for (const call of fetchMock.mock.calls) {
      expect(call[1]).toMatchObject({ cache: "no-store", method: "POST" });
    }
    expect(window.localStorage.length).toBe(0);
    expect(window.sessionStorage.length).toBe(0);
    expect(pushState).not.toHaveBeenCalled();
    expect(replaceState).not.toHaveBeenCalled();
    pushState.mockRestore();
    replaceState.mockRestore();
  });

  it("renders hostile label content as inert text, never as markup", async () => {
    const hostile = '<img src="x" onerror="alert(1)"> Approved hairline';
    vi.stubGlobal("fetch", mockFetchJson(slidesView(hostile)));
    const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
    await waitFor(() => {
      expect(screen.getByText(hostile)).toBeInTheDocument();
    });
    expect(container.querySelector("img")).toBeNull();
    expect(container.querySelector("script")).toBeNull();
  });

  it("exposes no control surface: only the pairing read, never session control", async () => {
    const fetchMock = vi.mocked(fetch);
    const { container } = render(<PresentationDisplayScreen sessionId={sessionId} />);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
    await waitFor(() => {
      expect(screen.getByRole("heading", { name: "Approved graft plan" })).toBeInTheDocument();
    });
    for (const call of fetchMock.mock.calls) {
      expect(call[0]).toBe(`/api/present/${sessionId}`);
    }
    // No control buttons: slide navigation, contrast, and pairing only.
    const buttons = [...container.querySelectorAll("button")].map((button) =>
      button.textContent?.trim(),
    );
    for (const label of buttons) {
      expect(label).not.toMatch(/revoke|expire|control|delete|edit|save/i);
    }
  });

  it("addresses only its own session id (shared-display isolation)", async () => {
    const fetchMock = vi.mocked(fetch);
    render(<PresentationDisplayScreen sessionId={otherSessionId} />);
    fireEvent.change(screen.getByLabelText(/Pairing code/i), { target: { value: "tok" } });
    fireEvent.click(screen.getByRole("button", { name: /Connect display/i }));
    await waitFor(() => {
      expect(fetchMock).toHaveBeenCalled();
    });
    for (const call of fetchMock.mock.calls) {
      expect(call[0]).toBe(`/api/present/${otherSessionId}`);
      expect(call[0]).not.toContain(sessionId);
    }
  });

  it("leaves no residue after the session locks (clear-on-end)", async () => {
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

      vi.stubGlobal(
        "fetch",
        mockFetchJson({
          displayState: "lock",
          sessionId,
          lockReason: "expired",
          displayLabel: "Consultation room display",
        }),
      );
      await act(async () => {
        vi.advanceTimersByTime(5000);
        await Promise.resolve();
      });
      expect(screen.getByRole("heading", { name: /Presentation ended/i })).toBeInTheDocument();
      expect(window.localStorage.length).toBe(0);
      expect(window.sessionStorage.length).toBe(0);
      expect(document.body.textContent).not.toContain("Approved graft plan");
    } finally {
      vi.useRealTimers();
    }
  });
});
