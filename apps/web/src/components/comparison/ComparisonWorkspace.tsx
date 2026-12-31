"use client";

import { useMemo, useState, useSyncExternalStore } from "react";

import { Banner, InformationPanel, Section, Stack } from "@graftvision/ui";

/**
 * COMPARE-002 — longitudinal comparison workspace.
 *
 * Renders an exact baseline/follow-up source pair (COMPARE-001) in four
 * review modes: side-by-side, slider, overlay, and a static alternative.
 * Sources are always labeled with their stage, capture angle and capture
 * date; reduced reliability is shown as an explicit warning, never hidden.
 * Suitability metadata describes source compatibility only — the workspace
 * makes no growth or outcome claim.
 */

export type ComparisonViewMode = "side-by-side" | "slider" | "overlay" | "static";

export type ComparisonSuitabilityVerdict = "suitable" | "partial" | "unsuitable";

export interface ComparisonSourceView {
  readonly assetId: string;
  readonly captureStep: string;
  readonly capturedAt: string;
  readonly stage: string;
  readonly imageUrl: string;
  readonly imageAlt: string;
}

export interface ComparisonSuitabilityView {
  readonly verdict: ComparisonSuitabilityVerdict;
  readonly angleMatched: boolean;
  readonly angleGroupMatched: boolean;
  readonly baselineCaptureStep: string;
  readonly followupCaptureStep: string;
  readonly daysBetween: number;
  readonly reasons: readonly string[];
}

export interface ComparisonWorkspaceProps {
  readonly baseline: ComparisonSourceView;
  readonly followup: ComparisonSourceView;
  readonly suitability: ComparisonSuitabilityView | null;
  readonly alignmentNotes: string | null;
}

const captureStepLabels: Record<string, string> = {
  front: "Front",
  left_profile: "Left profile",
  right_profile: "Right profile",
  crown: "Crown",
  donor_rear: "Donor — rear",
  donor_left: "Donor — left",
  donor_right: "Donor — right",
};

const angleGroupLabels: Record<string, string> = {
  frontal: "Frontal",
  profile: "Profile",
  crown: "Crown",
  donor: "Donor",
};

export function comparisonAngleGroup(captureStep: string): string {
  switch (captureStep) {
    case "front":
      return "frontal";
    case "left_profile":
    case "right_profile":
      return "profile";
    case "crown":
      return "crown";
    case "donor_rear":
    case "donor_left":
    case "donor_right":
      return "donor";
    default:
      return "unknown";
  }
}

function captureStepLabel(step: string): string {
  return captureStepLabels[step] ?? step;
}

function formatCapturedAt(value: string): string {
  const parsed = new Date(value);
  if (Number.isNaN(parsed.getTime())) return value;
  return parsed.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
}

function getReducedMotionSnapshot(): boolean {
  if (typeof window.matchMedia !== "function") return false;
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
}

function subscribeToReducedMotion(onChange: () => void): () => void {
  if (typeof window.matchMedia !== "function") return () => {};
  const query = window.matchMedia("(prefers-reduced-motion: reduce)");
  query.addEventListener("change", onChange);
  return () => {
    query.removeEventListener("change", onChange);
  };
}

function SourceFigure({
  source,
  label,
  opacity,
}: {
  source: ComparisonSourceView;
  label: string;
  opacity?: number;
}) {
  return (
    <figure data-testid={`comparison-figure-${label}`} className="m-0">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img
        src={source.imageUrl}
        alt={source.imageAlt}
        style={opacity == null ? undefined : { opacity }}
        className="block h-auto w-full rounded-md border"
      />
      <figcaption className="mt-2 text-sm">
        <strong>{label}</strong>
        <span className="block text-muted-foreground">
          {captureStepLabel(source.captureStep)} · {source.stage} ·{" "}
          {formatCapturedAt(source.capturedAt)}
        </span>
      </figcaption>
    </figure>
  );
}

export function ComparisonWorkspace({
  baseline,
  followup,
  suitability,
  alignmentNotes,
}: ComparisonWorkspaceProps) {
  const [mode, setMode] = useState<ComparisonViewMode>("side-by-side");
  const [sliderPosition, setSliderPosition] = useState(50);
  const [overlayOpacity, setOverlayOpacity] = useState(50);
  const reducedMotion = useSyncExternalStore(
    subscribeToReducedMotion,
    getReducedMotionSnapshot,
    getReducedMotionSnapshot,
  );

  const modes: ReadonlyArray<{ id: ComparisonViewMode; label: string }> = useMemo(
    () => [
      { id: "side-by-side", label: "Side by side" },
      { id: "slider", label: "Slider" },
      { id: "overlay", label: "Overlay" },
      { id: "static", label: "Static" },
    ],
    [],
  );

  const baselineGroup = comparisonAngleGroup(baseline.captureStep);
  const followupGroup = comparisonAngleGroup(followup.captureStep);
  const angleMatched = suitability?.angleMatched ?? baseline.captureStep === followup.captureStep;

  const transitionClass = reducedMotion ? "" : "transition-[clip-path,opacity] duration-200";

  return (
    <div data-testid="comparison-workspace">
      <Section heading="Longitudinal comparison" aria-label="Longitudinal comparison workspace">
        <Stack>
          {suitability?.verdict === "unsuitable" ? (
            <div data-testid="comparison-unsuitable-warning">
              <Banner variant="error" title="Sources are unsuitable for comparison">
                These sources were assessed as unsuitable for longitudinal comparison. They are
                shown for reference only — no visual conclusion should be drawn from them.
                {suitability.reasons.length > 0 && (
                  <ul className="mt-2 list-disc pl-5">
                    {suitability.reasons.map((reason) => (
                      <li key={reason}>{reason}</li>
                    ))}
                  </ul>
                )}
              </Banner>
            </div>
          ) : suitability?.verdict === "partial" ? (
            <div data-testid="comparison-partial-warning">
              <Banner variant="warning" title="Reduced comparison reliability">
                These sources are only partially comparable (for example, matching angle group but
                different capture angles). Interpret differences cautiously.
                {suitability.reasons.length > 0 && (
                  <ul className="mt-2 list-disc pl-5">
                    {suitability.reasons.map((reason) => (
                      <li key={reason}>{reason}</li>
                    ))}
                  </ul>
                )}
              </Banner>
            </div>
          ) : null}

          {!angleMatched && suitability?.verdict !== "unsuitable" && (
            <div data-testid="comparison-angle-warning">
              <Banner variant="warning" title="Capture angles differ">
                Capture angles differ — baseline{" "}
                {captureStepLabel(suitability?.baselineCaptureStep ?? baseline.captureStep)} vs
                follow-up{" "}
                {captureStepLabel(suitability?.followupCaptureStep ?? followup.captureStep)}.
                Comparison reliability is reduced.
              </Banner>
            </div>
          )}

          <div
            role="group"
            aria-label="Comparison view mode"
            data-testid="comparison-mode-switcher"
          >
            {modes.map((entry) => (
              <button
                key={entry.id}
                type="button"
                data-testid={`comparison-mode-${entry.id}`}
                aria-pressed={mode === entry.id}
                onClick={() => {
                  setMode(entry.id);
                }}
                className={mode === entry.id ? "font-semibold underline" : "text-muted-foreground"}
              >
                {entry.label}
              </button>
            ))}
          </div>

          <div data-testid={`comparison-view-${mode}`}>
            {mode === "side-by-side" && (
              <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
                <SourceFigure source={baseline} label="Baseline" />
                <SourceFigure source={followup} label="Follow-up" />
              </div>
            )}

            {mode === "slider" && (
              <div>
                <div className="relative overflow-hidden rounded-md border">
                  <SourceFigure source={followup} label="Follow-up" />
                  <div
                    aria-hidden="true"
                    className={`pointer-events-none absolute inset-0 ${transitionClass}`}
                    style={{ clipPath: `inset(0 ${100 - sliderPosition}% 0 0)` }}
                  >
                    {/* eslint-disable-next-line @next/next/no-img-element */}
                    <img
                      src={baseline.imageUrl}
                      alt=""
                      className="block h-full w-full object-cover"
                    />
                  </div>
                </div>
                <label className="mt-2 block text-sm">
                  Reveal baseline
                  <input
                    type="range"
                    min={0}
                    max={100}
                    value={sliderPosition}
                    onChange={(event) => {
                      setSliderPosition(Number(event.target.value));
                    }}
                    aria-label="Baseline reveal position"
                    data-testid="comparison-slider"
                    className="mt-1 w-full"
                  />
                </label>
                <p className="text-sm text-muted-foreground">
                  Baseline: {captureStepLabel(baseline.captureStep)} · {baseline.stage} ·{" "}
                  {formatCapturedAt(baseline.capturedAt)}. Follow-up:{" "}
                  {captureStepLabel(followup.captureStep)} · {followup.stage} ·{" "}
                  {formatCapturedAt(followup.capturedAt)}.
                </p>
              </div>
            )}

            {mode === "overlay" && (
              <div>
                <div className="relative overflow-hidden rounded-md border">
                  <SourceFigure source={baseline} label="Baseline" />
                  <div aria-hidden="true" className="pointer-events-none absolute inset-0">
                    {/* eslint-disable-next-line @next/next/no-img-element */}
                    <img
                      src={followup.imageUrl}
                      alt=""
                      style={{ opacity: overlayOpacity / 100 }}
                      className={`block h-full w-full object-cover ${transitionClass}`}
                    />
                  </div>
                </div>
                <label className="mt-2 block text-sm">
                  Follow-up layer opacity
                  <input
                    type="range"
                    min={0}
                    max={100}
                    value={overlayOpacity}
                    onChange={(event) => {
                      setOverlayOpacity(Number(event.target.value));
                    }}
                    aria-label="Follow-up layer opacity"
                    data-testid="comparison-overlay-opacity"
                    className="mt-1 w-full"
                  />
                </label>
              </div>
            )}

            {mode === "static" && (
              <div className="grid grid-cols-1 gap-4">
                <SourceFigure source={baseline} label="Baseline (static)" />
                <SourceFigure source={followup} label="Follow-up (static)" />
                <p className="text-sm text-muted-foreground">
                  Static alternative for keyboard-only review, screen readers and print.
                </p>
              </div>
            )}
          </div>

          <InformationPanel
            data-testid="comparison-source-details"
            variant="information"
            heading="Source details"
            description="Exact sources, angles and suitability for this comparison."
          >
            <dl className="grid grid-cols-1 gap-2 text-sm md:grid-cols-2">
              <div>
                <dt className="font-semibold">Angle groups</dt>
                <dd>
                  {angleGroupLabels[baselineGroup] ?? baselineGroup} →{" "}
                  {angleGroupLabels[followupGroup] ?? followupGroup}
                </dd>
              </div>
              {suitability && (
                <div>
                  <dt className="font-semibold">Suitability</dt>
                  <dd data-testid="comparison-suitability-verdict">
                    {suitability.verdict} · {suitability.daysBetween} days between captures
                  </dd>
                </div>
              )}
              {alignmentNotes && (
                <div className="md:col-span-2">
                  <dt className="font-semibold">Alignment notes</dt>
                  <dd>{alignmentNotes}</dd>
                </div>
              )}
            </dl>
          </InformationPanel>

          <p className="text-sm text-muted-foreground" data-testid="comparison-disclaimer">
            For visual reference only. This workspace makes no assessment of treatment outcome.
          </p>
        </Stack>
      </Section>
    </div>
  );
}
