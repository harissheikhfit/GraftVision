"use client";

import { useState } from "react";

import {
  Banner,
  Button,
  Field,
  FormSection,
  InformationPanel,
  NumberField,
  PatientSafeBadge,
  Section,
  Stack,
  Textarea,
} from "@graftvision/ui";

/**
 * Doctor-authored graft plan workspace (GRAFT-002).
 *
 * Manual/authored only: this panel renders and edits the doctor-authored
 * graft plan (GRAFT-001). It never accepts or renders AI-generated estimates.
 * Every zone allocation shows the disclosed calculation formula, the
 * server-computed estimate, the doctor-supplied range, and any doctor
 * adjustment with its mandatory reason. The patient-safe summary candidate
 * shows planned values only — actual transplanted counts are never shown
 * here and are recorded separately after the procedure.
 */

export interface GraftPlanZoneViewModel {
  readonly key: string;
  readonly zoneLabel: string;
  readonly areaCm2: number;
  readonly densityPerCm2: number;
  readonly formula: string;
  readonly estimateGrafts: number;
  readonly rangeLowGrafts: number;
  readonly rangeHighGrafts: number;
  readonly effectiveGrafts: number;
  readonly doctorAdjustedGrafts: number | null;
  readonly adjustmentReason: string | null;
}

export interface GraftPlanViewModel {
  readonly planLabel: string;
  readonly revision: number;
  readonly versionNumber: number;
  readonly planState: "draft" | "final_candidate" | "stale";
  readonly zones: readonly GraftPlanZoneViewModel[];
  readonly donorNote: string;
  readonly estimatedCapacityGrafts: number | null;
  readonly totalEstimateGrafts: number;
  readonly totalRangeLowGrafts: number;
  readonly totalRangeHighGrafts: number;
  readonly staleTriggerNote: string | null;
}

export interface GraftPlanZoneDraft {
  readonly key: string;
  readonly doctorAdjustedGrafts: string;
  readonly adjustmentReason: string;
}

export interface GraftPlanDraftState {
  readonly zones: readonly GraftPlanZoneDraft[];
  readonly donorNote: string;
}

export interface GraftPlanWarning {
  readonly code: string;
  readonly message: string;
}

export interface GraftPlanPanelProps {
  /** The preliminary label issued by the server boundary; always displayed. */
  readonly preliminaryLabel: string;
  readonly plan: GraftPlanViewModel;
  readonly warnings: readonly GraftPlanWarning[];
  /** Role gating: only a verified Doctor may author or adjust plans. */
  readonly canEdit: boolean;
  /** Stale-state message when the expected revision no longer matches. */
  readonly conflict: string | null;
  readonly saving: boolean;
  readonly onSave: (draft: GraftPlanDraftState, expectedRevision: number) => void;
}

export const GRAFT_PLAN_FORMULA_DISCLOSURE =
  "area_times_density_v1: estimate = round(area cm² × density grafts/cm²). " +
  "Estimates are recomputed by the server from the recorded area and density; " +
  "a doctor adjustment overrides the computed estimate only with a written reason.";

function formatGrafts(value: number): string {
  return `${value.toLocaleString("en-US")} grafts`;
}

export function GraftPlanPanel({
  canEdit,
  conflict,
  onSave,
  plan,
  preliminaryLabel,
  saving,
  warnings,
}: GraftPlanPanelProps) {
  const [adjustments, setAdjustments] = useState<readonly GraftPlanZoneDraft[]>(() =>
    plan.zones.map((zone) => ({
      key: zone.key,
      doctorAdjustedGrafts:
        zone.doctorAdjustedGrafts === null ? "" : String(zone.doctorAdjustedGrafts),
      adjustmentReason: zone.adjustmentReason ?? "",
    })),
  );
  const [donorNote, setDonorNote] = useState(plan.donorNote);

  const isStale = plan.planState === "stale";
  const editable = canEdit && !isStale;

  const setZoneDraft = (key: string, patch: Partial<GraftPlanZoneDraft>) => {
    setAdjustments((current) =>
      current.map((draft) => (draft.key === key ? { ...draft, ...patch } : draft)),
    );
  };

  const handleSave = () => {
    onSave({ zones: adjustments, donorNote }, plan.revision);
  };

  return (
    <Stack gap="6">
      <Banner variant="information">{preliminaryLabel}</Banner>

      {isStale && (
        <Banner variant="error" announce>
          This plan is stale and must not be presented to a patient or approved as current.
          {plan.staleTriggerNote !== null && <> Trigger: {plan.staleTriggerNote}</>}
        </Banner>
      )}

      {conflict !== null && (
        <Banner variant="error" announce>
          {conflict}
        </Banner>
      )}

      {warnings.map((warning) => (
        <Banner key={warning.code} variant="warning">
          {warning.message}
        </Banner>
      ))}

      <Section heading={`Graft plan — ${plan.planLabel}`}>
        <Stack gap="4">
          <InformationPanel
            heading="Plan status"
            description={`Revision ${plan.revision} · Version ${plan.versionNumber} · State: ${plan.planState}`}
          />

          <table>
            <caption>Zone allocations with disclosed formulas</caption>
            <thead>
              <tr>
                <th scope="col">Zone</th>
                <th scope="col">Area (cm²)</th>
                <th scope="col">Density (grafts/cm²)</th>
                <th scope="col">Formula</th>
                <th scope="col">Computed estimate</th>
                <th scope="col">Range</th>
                <th scope="col">Effective grafts</th>
                <th scope="col">Adjustment reason</th>
              </tr>
            </thead>
            <tbody>
              {plan.zones.map((zone) => (
                <tr key={zone.key}>
                  <th scope="row">{zone.zoneLabel}</th>
                  <td>{zone.areaCm2}</td>
                  <td>{zone.densityPerCm2}</td>
                  <td>{zone.formula}</td>
                  <td>{formatGrafts(zone.estimateGrafts)}</td>
                  <td>
                    {formatGrafts(zone.rangeLowGrafts)} – {formatGrafts(zone.rangeHighGrafts)}
                  </td>
                  <td>
                    {formatGrafts(zone.effectiveGrafts)}
                    {zone.doctorAdjustedGrafts !== null && " (doctor-adjusted)"}
                  </td>
                  <td>{zone.adjustmentReason ?? "—"}</td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr>
                <th scope="row">Plan total</th>
                <td colSpan={5}>—</td>
                <td>{formatGrafts(plan.totalEstimateGrafts)}</td>
                <td>
                  {formatGrafts(plan.totalRangeLowGrafts)} –{" "}
                  {formatGrafts(plan.totalRangeHighGrafts)}
                </td>
              </tr>
            </tfoot>
          </table>

          <p role="note">{GRAFT_PLAN_FORMULA_DISCLOSURE}</p>

          <InformationPanel
            heading="Donor assessment"
            description={
              plan.estimatedCapacityGrafts !== null
                ? `${plan.donorNote} Estimated donor capacity: ${formatGrafts(plan.estimatedCapacityGrafts)}.`
                : plan.donorNote
            }
          />
        </Stack>
      </Section>

      <FormSection heading="Doctor adjustments">
        <Stack gap="4">
          {plan.zones.map((zone) => {
            const draft = adjustments.find((entry) => entry.key === zone.key);
            return (
              <Stack key={zone.key} gap="2">
                <NumberField
                  label={`Adjust ${zone.zoneLabel} — grafts (computed ${formatGrafts(zone.estimateGrafts)})`}
                  value={draft?.doctorAdjustedGrafts ?? ""}
                  onChange={(event) => {
                    setZoneDraft(zone.key, { doctorAdjustedGrafts: event.target.value });
                  }}
                  disabled={!editable}
                  min="0"
                  step="1"
                  integer
                  placeholder="Leave empty to keep the computed estimate"
                />
                <Field
                  label={`Adjust ${zone.zoneLabel} — reason`}
                  disabled={!editable}
                  required
                  supportingText="A written reason is required when adjusting the estimate."
                >
                  {(controlProps) => (
                    <Textarea
                      {...controlProps}
                      value={draft?.adjustmentReason ?? ""}
                      onChange={(event) => {
                        setZoneDraft(zone.key, { adjustmentReason: event.target.value });
                      }}
                    />
                  )}
                </Field>
              </Stack>
            );
          })}
          <Field label="Donor note" disabled={!editable}>
            {(controlProps) => (
              <Textarea
                {...controlProps}
                value={donorNote}
                onChange={(event) => {
                  setDonorNote(event.target.value);
                }}
              />
            )}
          </Field>
          <Button onClick={handleSave} disabled={!editable || saving}>
            {saving ? "Saving…" : "Save new version"}
          </Button>
          {!canEdit && (
            <Banner variant="restricted">
              Only a verified doctor may author or adjust graft plans.
            </Banner>
          )}
          {isStale && (
            <Banner variant="warning">
              This plan is stale; start a new plan instead of editing this one.
            </Banner>
          )}
        </Stack>
      </FormSection>

      <Section heading="Patient-safe summary (candidate)">
        <Stack gap="3">
          <PatientSafeBadge />
          <p>
            <strong>Planned grafts (not actual):</strong> {formatGrafts(plan.totalEstimateGrafts)}{" "}
            (range {formatGrafts(plan.totalRangeLowGrafts)} –{" "}
            {formatGrafts(plan.totalRangeHighGrafts)})
          </p>
          <p role="note">
            This summary shows planned values only. Actual transplanted graft counts are recorded
            separately after the procedure and are never shown here. This plan is preliminary until
            a doctor formally approves it.
          </p>
        </Stack>
      </Section>
    </Stack>
  );
}
