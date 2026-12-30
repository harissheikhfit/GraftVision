"use client";

import { useCallback, useEffect, useRef, useState } from "react";

/**
 * PRESENT-003 — patient-facing presentation display screen.
 *
 * Runs on a shared LED/LCD in the consultation room. The display is
 * token-authenticated (no application session) and renders ONLY the
 * patient-safe view model from POST /api/present/[sessionId]: approved
 * slide labels plus their fixed disclosure labels. Internal overlays,
 * unapproved content, notes, contacts, and AI provisional outputs can
 * never reach this screen because the payload cannot carry them.
 *
 * Screen states: pairing → loading → waiting | slides → lock.
 * Slide renderer kinds: visual, region, hairline, graft, model3d (the 3D
 * view is gated on approved model content, which lands with the
 * MODEL-track integration; the renderer and its disclosure label ship now).
 *
 * Safety properties:
 *   - Expiry, revoke, or an unsafe disconnect all produce the neutral
 *     patient-free lock screen and clear every slide from memory
 *     (clear-on-end, PRESENT-SEC-001).
 *   - All fetches use cache: "no-store"; the API also answers
 *     Cache-Control: private, no-store.
 *   - No downloads, no search, no navigation chrome: the screen cannot
 *     leave the manifest.
 *   - Overscan-safe frame (4vmin + safe-area insets) for wall displays;
 *     high-contrast default for LED panels; honors prefers-reduced-motion.
 */

export interface PatientDisplaySlide {
  readonly itemKind:
    "graft_plan_version" | "measurement_version" | "hairline_design_version" | "report_version";
  readonly label: string;
  readonly displayOrder: number;
  readonly disclosureLabel: string;
  readonly slideKind: "visual" | "region" | "hairline" | "graft";
  /** Approved model content; only present once the MODEL-track integration lands. */
  readonly modelScreenshotUrl?: string;
}

export type PatientDisplayViewModel =
  | {
      readonly displayState: "slides";
      readonly sessionId: string;
      readonly sessionStatus: "created" | "paired";
      readonly displayLabel: string;
      readonly expiresAt: string;
      readonly manifestVersionNumber: number;
      readonly slides: readonly PatientDisplaySlide[];
    }
  | {
      readonly displayState: "lock";
      readonly sessionId: string;
      readonly lockReason: "revoked" | "expired";
      readonly displayLabel: string;
    };

type ScreenState =
  | { readonly state: "pairing" }
  | { readonly state: "loading" }
  | { readonly state: "waiting"; readonly displayLabel: string }
  | {
      readonly state: "slides";
      readonly view: Extract<PatientDisplayViewModel, { displayState: "slides" }>;
      readonly slideIndex: number;
    }
  | { readonly state: "lock"; readonly reason: "revoked" | "expired" | "disconnect" };

const MODEL3D_DISCLOSURE_LABEL = "Preliminary 3D visualisation — not the actual surgical outcome.";

const SLIDE_HEADINGS = {
  visual: "Summary",
  region: "Measurements",
  hairline: "Hairline design",
  graft: "Graft plan",
  model3d: "3D model view",
} as const;

const LOCK_COPY = {
  revoked: "The doctor ended this presentation. No patient information is shown.",
  expired: "This presentation has expired. No patient information is shown.",
  disconnect: "Connection lost. The screen is locked. No patient information is shown.",
} as const;

const POLL_INTERVAL_MS = 5000;

function ledStateFor(screen: ScreenState): "amber" | "green" | "red" | "blue" {
  switch (screen.state) {
    case "pairing":
    case "loading":
      return "blue";
    case "waiting":
      return "amber";
    case "slides":
      return "green";
    case "lock":
      return "red";
  }
}

function announcementFor(screen: ScreenState): string {
  switch (screen.state) {
    case "pairing":
      return "Enter the pairing code to connect this display.";
    case "loading":
      return "Loading the presentation.";
    case "waiting":
      return "Connected. Waiting for the doctor to start the presentation.";
    case "slides": {
      const slide = screen.view.slides[screen.slideIndex];
      return slide
        ? `Showing ${SLIDE_HEADINGS[slide.slideKind]}: ${slide.label}.`
        : "Presentation is showing.";
    }
    case "lock":
      return LOCK_COPY[screen.reason];
  }
}

export function PresentationDisplayScreen({ sessionId }: { readonly sessionId: string }) {
  const [screen, setScreen] = useState<ScreenState>({ state: "pairing" });
  const [pairingToken, setPairingToken] = useState("");
  const [token, setToken] = useState<string | null>(null);
  const [denied, setDenied] = useState(false);
  const [highContrast, setHighContrast] = useState(true);
  const [model3d, setModel3d] = useState(false);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const pollTimer = useRef<ReturnType<typeof setInterval> | null>(null);

  const clearSensitiveState = useCallback(() => {
    setToken(null);
    setPairingToken("");
    if (pollTimer.current) {
      clearInterval(pollTimer.current);
      pollTimer.current = null;
    }
  }, []);

  const applyView = useCallback(
    (view: PatientDisplayViewModel, current: ScreenState) => {
      if (view.displayState === "lock") {
        clearSensitiveState();
        setScreen({ state: "lock", reason: view.lockReason });
        return;
      }
      if (view.sessionStatus === "paired") {
        const slideIndex =
          current.state === "slides" ? Math.min(current.slideIndex, view.slides.length - 1) : 0;
        setScreen({ state: "slides", view, slideIndex });
        setModel3d(false);
      } else {
        setScreen({ state: "waiting", displayLabel: view.displayLabel });
      }
    },
    [clearSensitiveState],
  );

  const fetchView = useCallback(
    async (activeToken: string, current: ScreenState): Promise<void> => {
      try {
        const response = await fetch(`/api/present/${sessionId}`, {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ pairingToken: activeToken }),
          cache: "no-store",
        });
        if (!response.ok) {
          // Expiry/revoke surface as 403 from the boundary; an unsafe
          // disconnect (network failure) throws and is handled below. A
          // denied token returns to the pairing screen with a generic
          // message that reveals nothing (UX-ACCESS-001).
          clearSensitiveState();
          if (response.status === 403 && current.state === "pairing") {
            setDenied(true);
            setScreen({ state: "pairing" });
          } else {
            setScreen({ state: "lock", reason: "expired" });
          }
          return;
        }
        const view = (await response.json()) as PatientDisplayViewModel;
        setDenied(false);
        applyView(view, current);
      } catch {
        // Unsafe disconnect: blank to the neutral lock screen and drop all
        // patient content from memory.
        clearSensitiveState();
        setScreen({ state: "lock", reason: "disconnect" });
      }
    },
    [applyView, clearSensitiveState, sessionId],
  );

  // Poll the session while it is live: expiry, revoke, or pairing progress
  // all surface through the token-authenticated read.
  useEffect(() => {
    if (token === null || (screen.state !== "waiting" && screen.state !== "slides")) {
      return;
    }
    pollTimer.current = setInterval(() => {
      void fetchView(token, screen);
    }, POLL_INTERVAL_MS);
    return () => {
      if (pollTimer.current) {
        clearInterval(pollTimer.current);
        pollTimer.current = null;
      }
    };
  }, [token, screen, fetchView]);

  // Clear patient content when the screen unmounts.
  useEffect(() => clearSensitiveState, [clearSensitiveState]);

  // Move focus to the state heading so screen readers announce transitions.
  useEffect(() => {
    headingRef.current?.focus();
  }, [screen.state]);

  // Keyboard slide navigation (UX-A11Y-001): arrow keys move between
  // approved slides only; nothing else on the display is focusable content.
  useEffect(() => {
    if (screen.state !== "slides") return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "ArrowRight" && event.key !== "ArrowLeft") return;
      event.preventDefault();
      const direction = event.key === "ArrowRight" ? 1 : -1;
      setScreen((current) => {
        if (current.state !== "slides") return current;
        return {
          state: "slides",
          view: current.view,
          slideIndex:
            (current.slideIndex + direction + current.view.slides.length) %
            current.view.slides.length,
        };
      });
      setModel3d(false);
    };
    window.addEventListener("keydown", onKeyDown);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
    };
  }, [screen.state]);

  const submitPairing = (event: React.FormEvent) => {
    event.preventDefault();
    const activeToken = pairingToken.trim();
    if (!activeToken) return;
    setToken(activeToken);
    setScreen({ state: "loading" });
    void fetchView(activeToken, { state: "pairing" });
  };

  const currentSlide =
    screen.state === "slides" ? screen.view.slides[screen.slideIndex] : undefined;
  const showModel3d = screen.state === "slides" && model3d && currentSlide?.modelScreenshotUrl;

  return (
    <div
      className="gv-display-overscan-safe"
      data-contrast={highContrast ? "high" : "standard"}
      data-screen={screen.state}
    >
      <div
        className="gv-display-led"
        data-led={ledStateFor(screen)}
        role="status"
        aria-label={`Display status: ${ledStateFor(screen)}`}
      />
      <p className="gv-display-visually-hidden" role="status" aria-live="polite">
        {announcementFor(screen)}
      </p>

      <div className="gv-display-controls">
        <button
          type="button"
          onClick={() => {
            setHighContrast((value) => !value);
          }}
          aria-pressed={highContrast}
        >
          {highContrast ? "High contrast: on" : "High contrast: off"}
        </button>
      </div>

      {screen.state === "pairing" && (
        <section aria-labelledby="display-pairing-title" className="gv-display-panel">
          <h1 id="display-pairing-title" ref={headingRef} tabIndex={-1}>
            Pair this display
          </h1>
          <p>Enter the pairing code the doctor read out to you.</p>
          <form onSubmit={submitPairing}>
            <label htmlFor="display-pairing-code">Pairing code</label>
            <input
              id="display-pairing-code"
              name="pairingCode"
              type="text"
              autoComplete="off"
              autoCapitalize="none"
              spellCheck={false}
              value={pairingToken}
              onChange={(event) => {
                setPairingToken(event.target.value);
              }}
            />
            <button type="submit">Connect display</button>
          </form>
          {denied && (
            <p role="alert">That code didn&apos;t work. Check with the doctor and try again.</p>
          )}
        </section>
      )}

      {screen.state === "loading" && (
        <section aria-labelledby="display-loading-title" className="gv-display-panel">
          <h1 id="display-loading-title" ref={headingRef} tabIndex={-1}>
            Loading
          </h1>
          <p>Fetching the presentation.</p>
        </section>
      )}

      {screen.state === "waiting" && (
        <section aria-labelledby="display-waiting-title" className="gv-display-panel">
          <h1 id="display-waiting-title" ref={headingRef} tabIndex={-1}>
            Waiting for the doctor
          </h1>
          <p>The presentation will begin when the doctor starts it from their device.</p>
          <p className="gv-display-display-label">{screen.displayLabel}</p>
        </section>
      )}

      {screen.state === "slides" && currentSlide && (
        <section aria-labelledby="display-slide-title" className="gv-display-panel">
          <p className="gv-display-kind-badge">{SLIDE_HEADINGS[currentSlide.slideKind]}</p>
          <h1 id="display-slide-title" ref={headingRef} tabIndex={-1}>
            {currentSlide.label}
          </h1>
          <p className="gv-display-disclosure">{currentSlide.disclosureLabel}</p>

          {(currentSlide.slideKind === "region" || currentSlide.slideKind === "hairline") &&
            currentSlide.modelScreenshotUrl && (
              <button
                type="button"
                onClick={() => {
                  setModel3d((value) => !value);
                }}
                aria-pressed={model3d}
              >
                {model3d ? "Exit 3D view" : "Open 3D view"}
              </button>
            )}

          {showModel3d && currentSlide.modelScreenshotUrl ? (
            <figure className="gv-display-model3d">
              {/* eslint-disable-next-line @next/next/no-img-element -- clinical model screenshot from a signed storage URL; next/image remote optimisation is not configured for this host */}
              <img
                src={currentSlide.modelScreenshotUrl}
                alt={`3D model view for ${currentSlide.label}`}
              />
              <figcaption>{MODEL3D_DISCLOSURE_LABEL}</figcaption>
            </figure>
          ) : null}

          <nav aria-label="Presentation slides" className="gv-display-nav">
            <button
              type="button"
              onClick={() => {
                setScreen({
                  state: "slides",
                  view: screen.view,
                  slideIndex:
                    (screen.slideIndex - 1 + screen.view.slides.length) % screen.view.slides.length,
                });
              }}
              aria-label="Previous slide"
            >
              Previous
            </button>
            <p aria-live="polite">
              Slide {screen.slideIndex + 1} of {screen.view.slides.length}
            </p>
            <button
              type="button"
              onClick={() => {
                setScreen({
                  state: "slides",
                  view: screen.view,
                  slideIndex: (screen.slideIndex + 1) % screen.view.slides.length,
                });
              }}
              aria-label="Next slide"
            >
              Next
            </button>
          </nav>
        </section>
      )}

      {screen.state === "lock" && (
        <section aria-labelledby="display-lock-title" className="gv-display-panel gv-display-lock">
          <h1 id="display-lock-title" ref={headingRef} tabIndex={-1}>
            Presentation ended
          </h1>
          <p>{LOCK_COPY[screen.reason]}</p>
        </section>
      )}
    </div>
  );
}
