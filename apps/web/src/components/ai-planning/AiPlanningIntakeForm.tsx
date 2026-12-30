"use client";

import { useMemo, useState } from "react";

import type {
  AreaCalibration,
  DonorAssessmentInput,
  DonorZoneInput,
  GraftEstimateInput,
  GraftEstimateRegionInput,
} from "@graftvision/database";
import {
  Button,
  Field,
  FormSection,
  NumberField,
  Select,
  Stack,
  Textarea,
  TextInput,
} from "@graftvision/ui";

/**
 * Payload emitted by the AI-planning required-data intake form. The estimator
 * inputs are the typed inputs of the pure calculation library
 * (`GraftEstimateInput` / `DonorAssessmentInput` from `@graftvision/database`);
 * the form collects them plus the required patient age and hands them to the
 * caller — it never runs the estimators itself.
 */
export interface AiPlanningIntakePayload {
  readonly age: number;
  readonly graftEstimate: GraftEstimateInput;
  readonly donorAssessment: DonorAssessmentInput;
}

export interface AiPlanningIntakeFormProps {
  readonly onSubmit: (payload: AiPlanningIntakePayload) => void;
}

interface RecipientRow {
  readonly key: string;
  readonly regionCode: string;
  readonly areaCm2: string;
  readonly targetDensity: string;
}

interface DonorRow {
  readonly key: string;
  readonly zoneCode: string;
  readonly safeAreaCm2: string;
  readonly density: string;
  readonly miniaturizationRatio: string;
}

const DEFAULT_UNCERTAINTY = "0.15";
const DEFAULT_AREA_METHOD = "region-boundary-planimetry-v1-prototype";
const DEFAULT_AREA_LIMITS = "Uncalibrated areas are approximate.";

/**
 * Prototype placeholder yields. These mirror GRAFT_ESTIMATOR_DEFAULTS in
 * @graftvision/database (a server-only module whose values cannot be imported
 * into client bundles); they are defaults only and every value stays editable
 * in the manual-edit panel.
 */
const METHOD_YIELD_FUE = 0.9;
const METHOD_YIELD_FUT = 0.95;
const COVERAGE_FACTOR_DEFAULT = 1.0;
/** Mirrors DONOR_ASSESSMENT_DEFAULTS.safetyFactor (see note above). */
const DONOR_SAFETY_FACTOR_DEFAULT = 0.7;

let rowCounter = 0;

function nextRowKey(prefix: string): string {
  rowCounter += 1;
  return `${prefix}-${rowCounter}`;
}

/**
 * Region version ids for doctor-entered rows. The estimator requires UUIDs;
 * these are synthetic placeholders for rows that do not come from a
 * REGION-001 region version yet.
 */
function newRegionVersionId(): string {
  if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
    return crypto.randomUUID();
  }
  rowCounter += 1;
  const suffix = rowCounter.toString(16).padStart(12, "0");
  return `00000000-0000-4000-8000-${suffix}`;
}

function parseNumber(raw: string): number | null {
  const trimmed = raw.trim();
  if (trimmed === "") {
    return null;
  }
  const value = Number(trimmed);
  return Number.isFinite(value) ? value : null;
}

function emptyRecipientRow(): RecipientRow {
  return { areaCm2: "", key: nextRowKey("recipient"), regionCode: "", targetDensity: "" };
}

function emptyDonorRow(): DonorRow {
  return {
    density: "",
    key: nextRowKey("donor"),
    miniaturizationRatio: "",
    safeAreaCm2: "",
    zoneCode: "",
  };
}

function ageError(raw: string): string | null {
  const value = parseNumber(raw);
  if (value === null) {
    return raw.trim() === "" ? "Patient age is required." : "Age must be a number.";
  }
  if (!Number.isInteger(value)) {
    return "Age must be a whole number of years.";
  }
  if (value < 18) {
    return "Age must be 18 or older.";
  }
  if (value > 90) {
    return "Age must be 90 or younger.";
  }
  return null;
}

function recipientRowErrors(row: RecipientRow): {
  area?: string;
  density?: string;
  regionCode?: string;
} {
  const errors: { area?: string; density?: string; regionCode?: string } = {};
  const area = parseNumber(row.areaCm2);
  const density = parseNumber(row.targetDensity);
  const hasValues = area !== null || density !== null;
  if (hasValues && row.regionCode.trim() === "") {
    errors.regionCode = "Region code is required when the row has values.";
  }
  if (row.areaCm2.trim() !== "" && (area === null || area < 0)) {
    errors.area = "Area must be a number, 0 or more.";
  }
  if (row.targetDensity.trim() !== "" && (density === null || density < 0)) {
    errors.density = "Target density must be a number, 0 or more.";
  }
  return errors;
}

function donorRowErrors(row: DonorRow): {
  density?: string;
  miniaturizationRatio?: string;
  safeArea?: string;
  zoneCode?: string;
} {
  const errors: {
    density?: string;
    miniaturizationRatio?: string;
    safeArea?: string;
    zoneCode?: string;
  } = {};
  const included =
    row.zoneCode.trim() !== "" ||
    row.safeAreaCm2.trim() !== "" ||
    row.density.trim() !== "" ||
    row.miniaturizationRatio.trim() !== "";
  if (!included) {
    return errors;
  }
  if (row.zoneCode.trim() === "") {
    errors.zoneCode = "Zone code is required when the row has values.";
  }
  const safeArea = parseNumber(row.safeAreaCm2);
  if (row.safeAreaCm2.trim() !== "" && (safeArea === null || safeArea < 0)) {
    errors.safeArea = "Safe area must be a number, 0 or more.";
  }
  const density = parseNumber(row.density);
  if (row.density.trim() !== "" && (density === null || density < 0)) {
    errors.density = "Density must be a number, 0 or more.";
  }
  const ratio = parseNumber(row.miniaturizationRatio);
  if (row.miniaturizationRatio.trim() !== "" && (ratio === null || ratio < 0 || ratio >= 1)) {
    errors.miniaturizationRatio = "Miniaturization ratio must be 0 or more and less than 1.";
  }
  return errors;
}

function uncertaintyError(raw: string): string | null {
  const trimmed = raw.trim();
  if (trimmed === "") {
    return null;
  }
  const value = parseNumber(trimmed);
  if (value === null || value < 0 || value > 0.5) {
    return "Uncertainty must be a number between 0 and 0.5.";
  }
  return null;
}

function hasErrors(record: Record<string, string | undefined>): boolean {
  return Object.values(record).some((message) => message !== undefined);
}

export function AiPlanningIntakeForm({ onSubmit }: AiPlanningIntakeFormProps) {
  const [age, setAge] = useState("");
  const [ageTouched, setAgeTouched] = useState(false);
  const [method, setMethod] = useState<"FUE" | "FUT">("FUE");
  const [uncertainty, setUncertainty] = useState(DEFAULT_UNCERTAINTY);
  const [areaMethod, setAreaMethod] = useState(DEFAULT_AREA_METHOD);
  const [areaCalibration, setAreaCalibration] = useState<AreaCalibration>("unverified");
  const [areaLimits, setAreaLimits] = useState(DEFAULT_AREA_LIMITS);
  const [areaMethodTouched, setAreaMethodTouched] = useState(false);
  const [recipientRows, setRecipientRows] = useState<RecipientRow[]>([emptyRecipientRow()]);
  const [donorRows, setDonorRows] = useState<DonorRow[]>([emptyDonorRow()]);
  const [touchedRows, setTouchedRows] = useState<ReadonlySet<string>>(new Set());

  const markTouched = (key: string) => {
    setTouchedRows((previous) => {
      if (previous.has(key)) {
        return previous;
      }
      const next = new Set(previous);
      next.add(key);
      return next;
    });
  };

  const validation = useMemo(() => {
    const recipientErrors = recipientRows.map(recipientRowErrors);
    const donorErrors = donorRows.map(donorRowErrors);
    const recipientAreas = recipientRows.map((row) => parseNumber(row.areaCm2) ?? 0);
    const hasRecipientArea = recipientAreas.some((area) => area > 0);
    const areaMethodError = areaMethod.trim() === "" ? "Area method is required." : null;
    const rowsValid =
      recipientErrors.every((errors) => !hasErrors(errors)) &&
      donorErrors.every((errors) => !hasErrors(errors));
    const valid =
      ageError(age) === null &&
      areaMethodError === null &&
      uncertaintyError(uncertainty) === null &&
      rowsValid &&
      hasRecipientArea;
    return { areaMethodError, donorErrors, hasRecipientArea, recipientErrors, rowsValid, valid };
  }, [age, areaMethod, donorRows, recipientRows, uncertainty]);

  const updateRecipientRow = (key: string, patch: Partial<RecipientRow>) => {
    setRecipientRows((rows) => rows.map((row) => (row.key === key ? { ...row, ...patch } : row)));
  };

  const updateDonorRow = (key: string, patch: Partial<DonorRow>) => {
    setDonorRows((rows) => rows.map((row) => (row.key === key ? { ...row, ...patch } : row)));
  };

  const handleSubmit = (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!validation.valid) {
      return;
    }
    const parsedAge = parseNumber(age);
    if (parsedAge === null) {
      return;
    }
    const regions: GraftEstimateRegionInput[] = recipientRows
      .filter((row) => row.regionCode.trim() !== "" || (parseNumber(row.areaCm2) ?? 0) > 0)
      .map((row) => ({
        areaCm2: parseNumber(row.areaCm2) ?? 0,
        regionCode: row.regionCode.trim(),
        regionRole: "recipient",
        regionVersionId: newRegionVersionId(),
        targetDensityFuPerCm2: parseNumber(row.targetDensity) ?? 0,
      }));
    const zones: DonorZoneInput[] = donorRows
      .filter(
        (row) =>
          row.zoneCode.trim() !== "" ||
          row.safeAreaCm2.trim() !== "" ||
          row.density.trim() !== "" ||
          row.miniaturizationRatio.trim() !== "",
      )
      .map((row) => ({
        densityFuPerCm2: parseNumber(row.density) ?? 0,
        miniaturizationRatio: parseNumber(row.miniaturizationRatio) ?? 0,
        regionCode: row.zoneCode.trim(),
        regionVersionId: newRegionVersionId(),
        safeAreaCm2: parseNumber(row.safeAreaCm2) ?? 0,
      }));
    const parsedUncertainty = parseNumber(uncertainty) ?? Number(DEFAULT_UNCERTAINTY);
    const graftEstimate: GraftEstimateInput = {
      areaCalibration,
      areaLimits: areaLimits
        .split("\n")
        .map((line) => line.trim())
        .filter((line) => line !== ""),
      areaMethod: areaMethod.trim(),
      coverageFactor: COVERAGE_FACTOR_DEFAULT,
      method,
      methodYield: method === "FUE" ? METHOD_YIELD_FUE : METHOD_YIELD_FUT,
      regions,
      uncertainty: parsedUncertainty,
    };
    const donorAssessment: DonorAssessmentInput = {
      safetyFactor: DONOR_SAFETY_FACTOR_DEFAULT,
      uncertainty: parsedUncertainty,
      zones,
    };
    onSubmit({ age: parsedAge, donorAssessment, graftEstimate });
  };

  const resolvedAgeError = ageTouched ? ageError(age) : null;

  return (
    <form aria-label="AI planning required-data intake" onSubmit={handleSubmit}>
      <Stack gap="6">
        <FormSection
          description="Age is required and drives the age-aware hairline defaults. No estimate runs without age and at least one recipient area."
          heading="Patient"
        >
          <NumberField
            error={resolvedAgeError ?? undefined}
            integer
            label="Patient age"
            max="90"
            min="18"
            name="age"
            onBlur={() => {
              setAgeTouched(true);
            }}
            onChange={(event) => {
              setAge(event.target.value);
            }}
            required
            unit="years"
            value={age}
          />
          <Field label="Harvest method" required>
            {(control) => (
              <Select
                {...control}
                name="method"
                onChange={(event) => {
                  setMethod(event.target.value as "FUE" | "FUT");
                }}
                value={method}
              >
                <option value="FUE">FUE</option>
                <option value="FUT">FUT</option>
              </Select>
            )}
          </Field>
          <NumberField
            description="Widens the graft range by ± this fraction. Defaults to 0.15."
            error={uncertaintyError(uncertainty) ?? undefined}
            label="Uncertainty"
            max="0.5"
            min="0"
            name="uncertainty"
            onChange={(event) => {
              setUncertainty(event.target.value);
            }}
            step="0.01"
            value={uncertainty}
          />
        </FormSection>

        <FormSection
          description="Recipient region areas in cm² with target densities. At least one region needs an area greater than 0."
          heading="Recipient regions"
        >
          <Stack gap="4">
            {recipientRows.map((row, index) => {
              const errors = validation.recipientErrors[index] ?? {};
              const showErrors = touchedRows.has(row.key);
              return (
                <fieldset
                  key={row.key}
                  onBlur={() => {
                    markTouched(row.key);
                  }}
                >
                  <legend>Recipient region {index + 1}</legend>
                  <Stack gap="3">
                    <Field
                      error={showErrors ? errors.regionCode : undefined}
                      label="Region code"
                      required
                    >
                      {(control) => (
                        <TextInput
                          {...control}
                          name={`recipient-code-${index}`}
                          onChange={(event) => {
                            updateRecipientRow(row.key, { regionCode: event.target.value });
                          }}
                          placeholder="e.g. frontal_recipient_region"
                          value={row.regionCode}
                        />
                      )}
                    </Field>
                    <NumberField
                      error={showErrors ? errors.area : undefined}
                      label="Area"
                      min="0"
                      name={`recipient-area-${index}`}
                      onChange={(event) => {
                        updateRecipientRow(row.key, { areaCm2: event.target.value });
                      }}
                      step="0.1"
                      unit="cm²"
                      value={row.areaCm2}
                    />
                    <NumberField
                      error={showErrors ? errors.density : undefined}
                      label="Target density"
                      min="0"
                      name={`recipient-density-${index}`}
                      onChange={(event) => {
                        updateRecipientRow(row.key, { targetDensity: event.target.value });
                      }}
                      step="1"
                      unit="FU/cm²"
                      value={row.targetDensity}
                    />
                    {recipientRows.length > 1 ? (
                      <Button
                        onClick={() => {
                          setRecipientRows((rows) =>
                            rows.filter((candidate) => candidate.key !== row.key),
                          );
                        }}
                        size="small"
                        type="button"
                        variant="quiet"
                      >
                        Remove region {index + 1}
                      </Button>
                    ) : null}
                  </Stack>
                </fieldset>
              );
            })}
            <Button
              onClick={() => {
                setRecipientRows((rows) => [...rows, emptyRecipientRow()]);
              }}
              size="small"
              type="button"
              variant="secondary"
            >
              Add recipient region
            </Button>
            <fieldset>
              <legend>Area measurement</legend>
              <Stack gap="3">
                <Field
                  description="How the region areas above were obtained. Stated with every estimate — the UI never claims exact areas."
                  error={areaMethodTouched ? (validation.areaMethodError ?? undefined) : undefined}
                  label="Area method"
                  required
                >
                  {(control) => (
                    <TextInput
                      {...control}
                      name="area-method"
                      onBlur={() => {
                        setAreaMethodTouched(true);
                      }}
                      onChange={(event) => {
                        setAreaMethod(event.target.value);
                      }}
                      value={areaMethod}
                    />
                  )}
                </Field>
                <Field label="Area calibration">
                  {(control) => (
                    <Select
                      {...control}
                      name="area-calibration"
                      onChange={(event) => {
                        setAreaCalibration(event.target.value as AreaCalibration);
                      }}
                      value={areaCalibration}
                    >
                      <option value="unverified">Unverified</option>
                      <option value="verified">Verified</option>
                      <option value="not_applicable">Not applicable</option>
                    </Select>
                  )}
                </Field>
                <Field description="One limit per line." label="Area limits">
                  {(control) => (
                    <Textarea
                      {...control}
                      name="area-limits"
                      onChange={(event) => {
                        setAreaLimits(event.target.value);
                      }}
                      rows={3}
                      value={areaLimits}
                    />
                  )}
                </Field>
              </Stack>
            </fieldset>
          </Stack>
        </FormSection>

        <FormSection
          description="Optional. Donor zones used for the provisional donor-capacity assessment."
          heading="Donor zones"
        >
          <Stack gap="4">
            {donorRows.map((row, index) => {
              const errors = validation.donorErrors[index] ?? {};
              const showErrors = touchedRows.has(row.key);
              return (
                <fieldset
                  key={row.key}
                  onBlur={() => {
                    markTouched(row.key);
                  }}
                >
                  <legend>Donor zone {index + 1}</legend>
                  <Stack gap="3">
                    <Field error={showErrors ? errors.zoneCode : undefined} label="Zone code">
                      {(control) => (
                        <TextInput
                          {...control}
                          name={`donor-code-${index}`}
                          onChange={(event) => {
                            updateDonorRow(row.key, { zoneCode: event.target.value });
                          }}
                          placeholder="e.g. donor_rear_region"
                          value={row.zoneCode}
                        />
                      )}
                    </Field>
                    <NumberField
                      error={showErrors ? errors.safeArea : undefined}
                      label="Safe area"
                      min="0"
                      name={`donor-area-${index}`}
                      onChange={(event) => {
                        updateDonorRow(row.key, { safeAreaCm2: event.target.value });
                      }}
                      step="0.1"
                      unit="cm²"
                      value={row.safeAreaCm2}
                    />
                    <NumberField
                      error={showErrors ? errors.density : undefined}
                      label="Density"
                      min="0"
                      name={`donor-density-${index}`}
                      onChange={(event) => {
                        updateDonorRow(row.key, { density: event.target.value });
                      }}
                      step="1"
                      unit="FU/cm²"
                      value={row.density}
                    />
                    <NumberField
                      description="Fraction of miniaturized follicles, 0 up to (but not including) 1."
                      error={showErrors ? errors.miniaturizationRatio : undefined}
                      label="Miniaturization ratio"
                      max="0.99"
                      min="0"
                      name={`donor-miniaturization-${index}`}
                      onChange={(event) => {
                        updateDonorRow(row.key, { miniaturizationRatio: event.target.value });
                      }}
                      step="0.01"
                      value={row.miniaturizationRatio}
                    />
                    {donorRows.length > 1 ? (
                      <Button
                        onClick={() => {
                          setDonorRows((rows) =>
                            rows.filter((candidate) => candidate.key !== row.key),
                          );
                        }}
                        size="small"
                        type="button"
                        variant="quiet"
                      >
                        Remove donor zone {index + 1}
                      </Button>
                    ) : null}
                  </Stack>
                </fieldset>
              );
            })}
            <Button
              onClick={() => {
                setDonorRows((rows) => [...rows, emptyDonorRow()]);
              }}
              size="small"
              type="button"
              variant="secondary"
            >
              Add donor zone
            </Button>
          </Stack>
        </FormSection>

        {!validation.hasRecipientArea ? (
          <p role="status">
            Add at least one recipient region with an area greater than 0 cm² to continue.
          </p>
        ) : null}
        <Button disabled={!validation.valid} type="submit">
          Continue to estimates
        </Button>
      </Stack>
    </form>
  );
}
