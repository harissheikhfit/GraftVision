"use client";

import { useCallback, useMemo, useRef, useState } from "react";

import {
  Banner,
  Button,
  Checkbox,
  DefinitionList,
  Field,
  FormSection,
  InformationPanel,
  Inline,
  NumberField,
  Section,
  Select,
  Stack,
  Textarea,
  TextInput,
} from "@graftvision/ui";

/**
 * Form-based manual hairline design editor (HAIRLINE-001).
 *
 * Deliberately not a canvas editor: the UI-canvas ADR decision does not exist
 * (REGION-002 is blocked on it), so the doctor edits control points, landmarks,
 * and design options as labeled form fields — the keyboard alternative the
 * acceptance criteria require. Manual-only: this panel never accepts or
 * renders AI-generated hairline geometry.
 */

export interface HairlineDesignPointInput {
  readonly x: number;
  readonly y: number;
}

interface KeyedPoint extends HairlineDesignPointInput {
  readonly key: string;
}

export interface HairlineDesignFormState {
  readonly designLabel: string;
  readonly existingLinePoints: readonly HairlineDesignPointInput[];
  readonly proposedLinePoints: readonly HairlineDesignPointInput[];
  readonly landmarks: readonly string[];
  readonly foreheadProfile: string;
  readonly templeClosure: string;
  readonly designNote: string;
  readonly sourceRegionVersionId: string;
  readonly sourceMeasurementVersionId: string;
}

export interface HairlineDesignPanelProps {
  /** The illustrative label issued by the server boundary; always displayed. */
  readonly illustrativeLabel: string;
  readonly initial: HairlineDesignFormState;
  readonly revision: number;
  readonly versionCount: number;
  readonly lastVersionIsUndo: boolean;
  /** Role gating: only a verified Doctor may author or undo designs. */
  readonly canEdit: boolean;
  /** Stale-state message when the expected revision no longer matches. */
  readonly conflict: string | null;
  readonly saving: boolean;
  readonly onSave: (draft: HairlineDesignFormState, expectedRevision: number) => void;
  readonly onUndo: () => void;
}

export const HAIRLINE_LANDMARK_OPTIONS = [
  { code: "glabella", label: "Glabella" },
  { code: "mid_frontal", label: "Mid-frontal" },
  { code: "left_frontal", label: "Left frontal" },
  { code: "right_frontal", label: "Right frontal" },
  { code: "left_temporal_peak", label: "Left temporal peak" },
  { code: "right_temporal_peak", label: "Right temporal peak" },
  { code: "left_temple", label: "Left temple" },
  { code: "right_temple", label: "Right temple" },
] as const;

function clampPoint(value: number): number {
  if (!Number.isFinite(value)) return 0;
  return Math.min(1, Math.max(0, value));
}

function stripKeys(points: readonly KeyedPoint[]): HairlineDesignPointInput[] {
  return points.map((point) => ({ x: point.x, y: point.y }));
}

export function HairlineDesignPanel({
  canEdit,
  conflict,
  illustrativeLabel,
  initial,
  lastVersionIsUndo,
  onSave,
  onUndo,
  revision,
  saving,
  versionCount,
}: HairlineDesignPanelProps) {
  const keyCounter = useRef(0);
  const nextKey = useCallback(() => {
    keyCounter.current += 1;
    return `point-${keyCounter.current}`;
  }, []);
  // Initial keys are derived from content; they only need to be stable
  // within this mount. Keys for added points come from the counter ref.
  const seedKeyed = (which: string, points: readonly HairlineDesignPointInput[]): KeyedPoint[] =>
    points.map((point, index) => ({ ...point, key: `seed-${which}-${index}` }));

  const [designLabel, setDesignLabel] = useState(initial.designLabel);
  const [existingLinePoints, setExistingLinePoints] = useState<KeyedPoint[]>(() =>
    seedKeyed("existing", initial.existingLinePoints),
  );
  const [proposedLinePoints, setProposedLinePoints] = useState<KeyedPoint[]>(() =>
    seedKeyed("proposed", initial.proposedLinePoints),
  );
  const [landmarks, setLandmarks] = useState<readonly string[]>(initial.landmarks);
  const [foreheadProfile, setForeheadProfile] = useState(initial.foreheadProfile);
  const [templeClosure, setTempleClosure] = useState(initial.templeClosure);
  const [designNote, setDesignNote] = useState(initial.designNote);
  const [sourceRegionVersionId, setSourceRegionVersionId] = useState(initial.sourceRegionVersionId);
  const [sourceMeasurementVersionId, setSourceMeasurementVersionId] = useState(
    initial.sourceMeasurementVersionId,
  );

  const toggleLandmark = useCallback((code: string) => {
    setLandmarks((current) =>
      current.includes(code) ? current.filter((item) => item !== code) : [...current, code],
    );
  }, []);

  const updatePoint = useCallback(
    (which: "existing" | "proposed", key: string, axis: "x" | "y", rawValue: string) => {
      const value = clampPoint(Number(rawValue));
      const setter = which === "existing" ? setExistingLinePoints : setProposedLinePoints;
      setter((points) =>
        points.map((point) => (point.key === key ? { ...point, [axis]: value } : point)),
      );
    },
    [],
  );

  const addPoint = useCallback(
    (which: "existing" | "proposed") => {
      const setter = which === "existing" ? setExistingLinePoints : setProposedLinePoints;
      setter((points) => [...points, { x: 0.5, y: 0.5, key: nextKey() }]);
    },
    [nextKey],
  );

  const removePoint = useCallback((which: "existing" | "proposed", key: string) => {
    const setter = which === "existing" ? setExistingLinePoints : setProposedLinePoints;
    setter((points) => points.filter((point) => point.key !== key));
  }, []);

  const handleSave = useCallback(() => {
    onSave(
      {
        designLabel,
        designNote,
        existingLinePoints: stripKeys(existingLinePoints),
        foreheadProfile,
        landmarks,
        proposedLinePoints: stripKeys(proposedLinePoints),
        sourceMeasurementVersionId,
        sourceRegionVersionId,
        templeClosure,
      },
      revision,
    );
  }, [
    designLabel,
    designNote,
    existingLinePoints,
    foreheadProfile,
    landmarks,
    onSave,
    proposedLinePoints,
    revision,
    sourceMeasurementVersionId,
    sourceRegionVersionId,
    templeClosure,
  ]);

  const statusItems = useMemo(
    () => [
      { id: "revision", term: "Revision", value: String(revision) },
      { id: "versions", term: "Versions", value: String(versionCount) },
      {
        id: "last-change",
        term: "Last change",
        value: lastVersionIsUndo ? "Undo (restored previous)" : "Saved edit",
      },
    ],
    [lastVersionIsUndo, revision, versionCount],
  );

  const pointEditor = (
    which: "existing" | "proposed",
    points: readonly KeyedPoint[],
    legend: string,
  ) => (
    <fieldset disabled={!canEdit}>
      <legend>{legend}</legend>
      <Stack gap="2">
        {points.map((point, index) => (
          <div key={point.key}>
            <NumberField
              label={`Point ${index + 1} — X (0 to 1)`}
              max="1"
              min="0"
              step="0.01"
              value={String(point.x)}
              onChange={(event) => {
                updatePoint(which, point.key, "x", event.target.value);
              }}
            />
            <NumberField
              label={`Point ${index + 1} — Y (0 to 1)`}
              max="1"
              min="0"
              step="0.01"
              value={String(point.y)}
              onChange={(event) => {
                updatePoint(which, point.key, "y", event.target.value);
              }}
            />
            <Button
              type="button"
              variant="secondary"
              disabled={!canEdit}
              onClick={() => {
                removePoint(which, point.key);
              }}
            >
              Remove point {index + 1}
            </Button>
          </div>
        ))}
        <Button
          type="button"
          variant="secondary"
          disabled={!canEdit}
          onClick={() => {
            addPoint(which);
          }}
        >
          Add control point
        </Button>
      </Stack>
    </fieldset>
  );

  return (
    <Section heading="Manual hairline design">
      <Stack gap="4">
        <Banner variant="information">{illustrativeLabel}</Banner>

        {conflict !== null && (
          <Banner variant="error" announce>
            {conflict}
          </Banner>
        )}

        <DefinitionList items={statusItems} />

        {!canEdit && (
          <Banner variant="restricted">
            Only a verified Doctor may author or undo hairline designs. This view is read-only.
          </Banner>
        )}

        <FormSection
          heading="Design identity"
          description="A short clinical label for this design."
        >
          <Field label="Design label" disabled={!canEdit}>
            {(controlProps) => (
              <TextInput
                {...controlProps}
                value={designLabel}
                maxLength={120}
                onChange={(event) => {
                  setDesignLabel(event.target.value);
                }}
              />
            )}
          </Field>
        </FormSection>

        <FormSection
          heading="Existing hairline"
          description="Control points tracing the patient's current hairline, left to right in design-frame coordinates."
        >
          {pointEditor("existing", existingLinePoints, "Existing hairline control points")}
        </FormSection>

        <FormSection
          heading="Proposed hairline"
          description="Control points for the doctor-drawn proposed hairline. At least one point is required."
        >
          {pointEditor("proposed", proposedLinePoints, "Proposed hairline control points")}
        </FormSection>

        <FormSection
          heading="Landmarks"
          description="Anatomical landmarks referenced by the design."
        >
          <fieldset disabled={!canEdit}>
            <legend>Landmarks</legend>
            <Stack gap="2">
              {HAIRLINE_LANDMARK_OPTIONS.map((option) => (
                <Checkbox
                  key={option.code}
                  label={option.label}
                  checked={landmarks.includes(option.code)}
                  disabled={!canEdit}
                  onChange={() => {
                    toggleLandmark(option.code);
                  }}
                />
              ))}
            </Stack>
          </fieldset>
        </FormSection>

        <FormSection heading="Design options" description="Closed clinical vocabulary only.">
          <Field label="Forehead profile" disabled={!canEdit}>
            {(controlProps) => (
              <Select
                {...controlProps}
                value={foreheadProfile}
                onChange={(event) => {
                  setForeheadProfile(event.target.value);
                }}
              >
                <option value="">Not set</option>
                <option value="rounded">Rounded</option>
                <option value="straight">Straight</option>
                <option value="m_shape">M-shape</option>
              </Select>
            )}
          </Field>
          <Field label="Temple closure" disabled={!canEdit}>
            {(controlProps) => (
              <Select
                {...controlProps}
                value={templeClosure}
                onChange={(event) => {
                  setTempleClosure(event.target.value);
                }}
              >
                <option value="">Not set</option>
                <option value="conservative">Conservative</option>
                <option value="moderate">Moderate</option>
                <option value="full">Full</option>
              </Select>
            )}
          </Field>
          <Field label="Design note" disabled={!canEdit}>
            {(controlProps) => (
              <Textarea
                {...controlProps}
                value={designNote}
                maxLength={500}
                onChange={(event) => {
                  setDesignNote(event.target.value);
                }}
              />
            )}
          </Field>
        </FormSection>

        <FormSection
          heading="Sources"
          description="Opaque references to the region and measurement versions this design was drawn against."
        >
          <Field label="Source region version ID" disabled={!canEdit}>
            {(controlProps) => (
              <TextInput
                {...controlProps}
                value={sourceRegionVersionId}
                onChange={(event) => {
                  setSourceRegionVersionId(event.target.value);
                }}
              />
            )}
          </Field>
          <Field label="Source measurement version ID" disabled={!canEdit}>
            {(controlProps) => (
              <TextInput
                {...controlProps}
                value={sourceMeasurementVersionId}
                onChange={(event) => {
                  setSourceMeasurementVersionId(event.target.value);
                }}
              />
            )}
          </Field>
        </FormSection>

        <InformationPanel
          variant="neutral"
          heading="Manual design"
          description="Manual draw only. This panel never accepts or renders AI-generated hairline geometry."
        />

        <Inline gap="4">
          <Button type="button" disabled={!canEdit || saving} onClick={handleSave}>
            {saving ? "Saving…" : "Save new version"}
          </Button>
          <Button
            type="button"
            variant="secondary"
            disabled={!canEdit || saving || versionCount < 2}
            onClick={onUndo}
          >
            Undo last change
          </Button>
        </Inline>
      </Stack>
    </Section>
  );
}
