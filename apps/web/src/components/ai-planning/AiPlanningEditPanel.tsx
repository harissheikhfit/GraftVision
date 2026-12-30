"use client";

import { useMemo, useState } from "react";

import type {
  AiPlanningLabeling,
  AiPlanningProposalKind,
  AiPlanningProposalStatus,
  CurveControlPoint,
  HairlineCurveVariant,
  HairlineVariantId,
  RegionRole,
} from "@graftvision/database";
import {
  Button,
  Field,
  FormSection,
  NumberField,
  RadioGroup,
  Select,
  Stack,
  Textarea,
  TextInput,
} from "@graftvision/ui";

/**
 * One proposal line item as shown in the review UI: an AI-suggested range
 * (or point value) the doctor may edit.
 */
export interface AiPlanningEditableItem {
  readonly itemId: string;
  readonly label: string;
  readonly valueMin: number | null;
  readonly valueMax: number | null;
  readonly unitCode: string | null;
  readonly regionCode?: string;
  readonly regionRole?: RegionRole;
  readonly displayNote: string;
}

/**
 * Proposal summary the edit panel works from. The provisional `labeling`
 * (badge + note) is supplied by the caller from the server-side single
 * source of truth (`AI_SUGGESTION_BADGE` / `labelPreliminary` in
 * `@graftvision/database`); the client bundle cannot import those values
 * directly because the database package is server-only.
 */
export interface AiPlanningProposalSummary {
  readonly proposalId: string;
  readonly kind: AiPlanningProposalKind;
  readonly status: AiPlanningProposalStatus;
  readonly assumptions: Record<string, unknown>;
  readonly items: readonly AiPlanningEditableItem[];
  readonly variants?: readonly HairlineCurveVariant[];
  readonly selectedVariantId?: HairlineVariantId | null;
  readonly labeling: AiPlanningLabeling;
}

export interface AiPlanningSupersedeItemInput {
  readonly itemId: string;
  readonly label: string;
  readonly valueMin: number | null;
  readonly valueMax: number | null;
  readonly unitCode: string | null;
}

/**
 * New proposal payload emitted when the doctor edits a `proposed` proposal.
 * The caller turns this into a superseding proposal via `proposeAiPlanning`;
 * the original proposal keeps its history.
 */
export interface AiPlanningSupersedeInput {
  readonly kind: AiPlanningProposalKind;
  readonly supersedesProposalId: string;
  readonly items: readonly AiPlanningSupersedeItemInput[];
  readonly assumptions: Record<string, unknown>;
  readonly regionRoles: Record<string, RegionRole>;
  readonly selectedVariantId?: HairlineVariantId | null;
  readonly variantControlPoints?: readonly CurveControlPoint[] | null;
}

export interface AiPlanningEditPanelProps {
  readonly summary: AiPlanningProposalSummary;
  /**
   * `"supersede"`: edits to a `proposed` proposal emit `onSupersede`.
   * `"decide"`: edits at decision time emit `onDecideModified` with a reason.
   */
  readonly mode: "decide" | "supersede";
  readonly onSupersede?: (input: AiPlanningSupersedeInput) => void;
  readonly onDecideModified?: (modifiedValues: Record<string, unknown>, reason: string) => void;
}

const REGION_ROLES: readonly RegionRole[] = ["recipient", "donor", "excluded"];

/** Provisional badge shown next to every AI-originated editable control. */
function ProvisionalBadge({ badge }: { readonly badge: string }) {
  return (
    <span className="gv-ai-planning-provisional-badge" role="note">
      {badge}
    </span>
  );
}

function parseNumber(raw: string): number | null {
  const trimmed = raw.trim();
  if (trimmed === "") {
    return null;
  }
  const value = Number(trimmed);
  return Number.isFinite(value) ? value : null;
}

function stringifyAssumption(value: unknown): string {
  return typeof value === "string" ? value : JSON.stringify(value);
}

function parseAssumption(raw: string): unknown {
  const trimmed = raw.trim();
  if (trimmed === "") {
    return null;
  }
  const numeric = Number(trimmed);
  if (trimmed !== "" && Number.isFinite(numeric) && String(numeric) === trimmed) {
    return numeric;
  }
  try {
    return JSON.parse(trimmed);
  } catch {
    return trimmed;
  }
}

interface ItemEdit {
  min: string;
  max: string;
}

export function AiPlanningEditPanel({
  mode,
  onDecideModified,
  onSupersede,
  summary,
}: AiPlanningEditPanelProps) {
  const [itemEdits, setItemEdits] = useState<Record<string, ItemEdit>>(() =>
    Object.fromEntries(
      summary.items.map((item) => [
        item.itemId,
        {
          max: item.valueMax === null ? "" : String(item.valueMax),
          min: item.valueMin === null ? "" : String(item.valueMin),
        },
      ]),
    ),
  );
  const [assumptionEdits, setAssumptionEdits] = useState<Record<string, string>>(() =>
    Object.fromEntries(
      Object.entries(summary.assumptions).map(([key, value]) => [key, stringifyAssumption(value)]),
    ),
  );
  const [regionRoles, setRegionRoles] = useState<Record<string, RegionRole>>(() =>
    Object.fromEntries(
      summary.items
        .filter((item) => item.regionCode && item.regionRole)
        .map((item) => [item.regionCode as string, item.regionRole as RegionRole]),
    ),
  );
  const [selectedVariantId, setSelectedVariantId] = useState<HairlineVariantId | null>(
    summary.selectedVariantId ?? null,
  );
  const [variantPointsJson, setVariantPointsJson] = useState<string>(() => {
    const selected = summary.variants?.find(
      (variant) => variant.variantId === summary.selectedVariantId,
    );
    return selected ? JSON.stringify(selected.controlPoints, null, 2) : "";
  });
  const [reason, setReason] = useState("");

  const parsedVariantPoints = useMemo<readonly CurveControlPoint[] | null>(() => {
    if (summary.kind !== "hairline_suggestion" || variantPointsJson.trim() === "") {
      return null;
    }
    try {
      const parsed: unknown = JSON.parse(variantPointsJson);
      if (!Array.isArray(parsed)) {
        return null;
      }
      return parsed as CurveControlPoint[];
    } catch {
      return null;
    }
  }, [summary.kind, variantPointsJson]);

  const modifiedValues = useMemo<Record<string, unknown>>(() => {
    const modified: Record<string, unknown> = {};
    for (const item of summary.items) {
      const edit = itemEdits[item.itemId];
      if (!edit) {
        continue;
      }
      const doctorMin = parseNumber(edit.min);
      const doctorMax = parseNumber(edit.max);
      if (doctorMin !== item.valueMin) {
        modified[`items.${item.itemId}.valueMin`] = {
          aiValue: item.valueMin,
          doctorValue: doctorMin,
        };
      }
      if (doctorMax !== item.valueMax) {
        modified[`items.${item.itemId}.valueMax`] = {
          aiValue: item.valueMax,
          doctorValue: doctorMax,
        };
      }
    }
    for (const [key, raw] of Object.entries(assumptionEdits)) {
      const doctorValue = parseAssumption(raw);
      const aiValue = summary.assumptions[key] ?? null;
      if (JSON.stringify(doctorValue) !== JSON.stringify(aiValue)) {
        modified[`assumptions.${key}`] = { aiValue, doctorValue };
      }
    }
    for (const [regionCode, role] of Object.entries(regionRoles)) {
      const original =
        summary.items.find((item) => item.regionCode === regionCode)?.regionRole ?? null;
      if (role !== original) {
        modified[`regionRoles.${regionCode}`] = { aiValue: original, doctorValue: role };
      }
    }
    if (summary.kind === "hairline_suggestion") {
      if (selectedVariantId !== (summary.selectedVariantId ?? null)) {
        modified["hairline.selectedVariantId"] = {
          aiValue: summary.selectedVariantId ?? null,
          doctorValue: selectedVariantId,
        };
      }
      if (parsedVariantPoints !== null) {
        const originalPoints =
          summary.variants?.find(
            (variant) => variant.variantId === (selectedVariantId ?? summary.selectedVariantId),
          )?.controlPoints ?? null;
        if (JSON.stringify(parsedVariantPoints) !== JSON.stringify(originalPoints)) {
          modified["hairline.controlPoints"] = {
            aiValue: originalPoints,
            doctorValue: parsedVariantPoints,
          };
        }
      }
    }
    return modified;
  }, [
    assumptionEdits,
    itemEdits,
    parsedVariantPoints,
    regionRoles,
    selectedVariantId,
    summary.assumptions,
    summary.items,
    summary.kind,
    summary.selectedVariantId,
    summary.variants,
  ]);

  const changeCount = Object.keys(modifiedValues).length;
  const variantJsonInvalid =
    summary.kind === "hairline_suggestion" &&
    variantPointsJson.trim() !== "" &&
    parsedVariantPoints === null;

  const handleSupersede = () => {
    if (!onSupersede || changeCount === 0 || variantJsonInvalid) {
      return;
    }
    const items: AiPlanningSupersedeItemInput[] = summary.items.map((item) => {
      const edit = itemEdits[item.itemId];
      return {
        itemId: item.itemId,
        label: item.label,
        unitCode: item.unitCode,
        valueMax: edit ? parseNumber(edit.max) : item.valueMax,
        valueMin: edit ? parseNumber(edit.min) : item.valueMin,
      };
    });
    const assumptions: Record<string, unknown> = Object.fromEntries(
      Object.entries(assumptionEdits).map(([key, raw]) => [key, parseAssumption(raw)]),
    );
    onSupersede({
      assumptions,
      items,
      kind: summary.kind,
      regionRoles: { ...regionRoles },
      supersedesProposalId: summary.proposalId,
      ...(summary.kind === "hairline_suggestion"
        ? { selectedVariantId, variantControlPoints: parsedVariantPoints }
        : {}),
    });
  };

  const handleDecideModified = () => {
    if (!onDecideModified || changeCount === 0 || reason.trim() === "" || variantJsonInvalid) {
      return;
    }
    onDecideModified(modifiedValues, reason.trim());
  };

  const showHairlineSection =
    summary.kind === "hairline_suggestion" && summary.variants && summary.variants.length > 0;

  return (
    <div aria-label="AI planning manual edit panel">
      <Stack gap="6">
        <FormSection
          description="Every value below originated from the AI suggestion. Edit any of them; the original suggestion is preserved in the proposal history."
          heading="Suggested values"
          status={<ProvisionalBadge badge={summary.labeling.badge} />}
        >
          <Stack gap="4">
            {summary.items.map((item) => {
              const edit = itemEdits[item.itemId] ?? { max: "", min: "" };
              return (
                <fieldset key={item.itemId}>
                  <legend>
                    {item.label} <ProvisionalBadge badge={summary.labeling.badge} />
                  </legend>
                  <Stack gap="3">
                    <NumberField
                      label="Range minimum"
                      min="0"
                      name={`edit-${item.itemId}-min`}
                      onChange={(event) => {
                        setItemEdits((previous) => ({
                          ...previous,
                          [item.itemId]: { ...edit, min: event.target.value },
                        }));
                      }}
                      step="1"
                      {...(item.unitCode ? { unit: item.unitCode } : {})}
                      value={edit.min}
                    />
                    <NumberField
                      label="Range maximum"
                      min="0"
                      name={`edit-${item.itemId}-max`}
                      onChange={(event) => {
                        setItemEdits((previous) => ({
                          ...previous,
                          [item.itemId]: { ...edit, max: event.target.value },
                        }));
                      }}
                      step="1"
                      {...(item.unitCode ? { unit: item.unitCode } : {})}
                      value={edit.max}
                    />
                    <p>{item.displayNote}</p>
                  </Stack>
                </fieldset>
              );
            })}
          </Stack>
        </FormSection>

        <FormSection
          description="Formula inputs recorded with the suggestion."
          heading="Assumptions"
        >
          <Stack gap="3">
            {Object.entries(assumptionEdits).map(([key, raw]) => (
              <Field
                key={key}
                label={
                  <>
                    {key} <ProvisionalBadge badge={summary.labeling.badge} />
                  </>
                }
              >
                {(control) => (
                  <TextInput
                    {...control}
                    name={`assumption-${key}`}
                    onChange={(event) => {
                      setAssumptionEdits((previous) => ({
                        ...previous,
                        [key]: event.target.value,
                      }));
                    }}
                    value={raw}
                  />
                )}
              </Field>
            ))}
          </Stack>
        </FormSection>

        <FormSection
          description="Reassign the planning role of each region. The formula never hardcodes the taxonomy; the doctor owns the mapping."
          heading="Region role mapping"
        >
          <Stack gap="3">
            {Object.entries(regionRoles).map(([regionCode, role]) => (
              <Field key={regionCode} label={`Role for ${regionCode}`}>
                {(control) => (
                  <Select
                    {...control}
                    name={`role-${regionCode}`}
                    onChange={(event) => {
                      setRegionRoles((previous) => ({
                        ...previous,
                        [regionCode]: event.target.value as RegionRole,
                      }));
                    }}
                    value={role}
                  >
                    {REGION_ROLES.map((candidate) => (
                      <option key={candidate} value={candidate}>
                        {candidate}
                      </option>
                    ))}
                  </Select>
                )}
              </Field>
            ))}
            {Object.keys(regionRoles).length === 0 ? (
              <p>No region roles recorded on this proposal.</p>
            ) : null}
          </Stack>
        </FormSection>

        {showHairlineSection ? (
          <FormSection
            description={summary.labeling.note}
            heading="Hairline variant"
            status={<ProvisionalBadge badge={summary.labeling.badge} />}
          >
            <Stack gap="3">
              <RadioGroup
                label="Selected variant"
                name="hairline-variant"
                onChange={(event) => {
                  setSelectedVariantId(event.target.value as HairlineVariantId);
                }}
                options={(summary.variants ?? []).map((variant) => ({
                  description: [variant.offsetNote, variant.ageNote]
                    .filter((note) => note !== "")
                    .join(" "),
                  label: variant.label,
                  value: variant.variantId,
                }))}
                {...(selectedVariantId ? { value: selectedVariantId } : {})}
              />
              <Field
                description="JSON array of control points for the selected variant."
                error={
                  variantJsonInvalid ? "Control points must be a valid JSON array." : undefined
                }
                label="Variant control points (JSON)"
              >
                {(control) => (
                  <Textarea
                    {...control}
                    name="variant-control-points"
                    onChange={(event) => {
                      setVariantPointsJson(event.target.value);
                    }}
                    rows={6}
                    value={variantPointsJson}
                  />
                )}
              </Field>
            </Stack>
          </FormSection>
        ) : null}

        {mode === "decide" ? (
          <FormSection
            description="Required. Recorded with the decision."
            heading="Decision reason"
          >
            <Field label="Reason for modifying" required>
              {(control) => (
                <Textarea
                  {...control}
                  name="decision-reason"
                  onChange={(event) => {
                    setReason(event.target.value);
                  }}
                  rows={3}
                  value={reason}
                />
              )}
            </Field>
          </FormSection>
        ) : null}

        <div>
          <p role="status">
            {changeCount === 0
              ? "No changes yet. Edit a value above to record a correction."
              : `${changeCount} field${changeCount === 1 ? "" : "s"} changed from the AI suggestion.`}
          </p>
          {mode === "supersede" ? (
            <Button
              disabled={changeCount === 0 || variantJsonInvalid}
              onClick={handleSupersede}
              type="button"
            >
              Save as new proposal (supersede)
            </Button>
          ) : (
            <Button
              disabled={changeCount === 0 || reason.trim() === "" || variantJsonInvalid}
              onClick={handleDecideModified}
              type="button"
            >
              Record decision as modified
            </Button>
          )}
        </div>
      </Stack>
    </div>
  );
}
