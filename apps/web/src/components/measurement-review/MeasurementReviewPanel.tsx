"use client";

import { Banner, Button, InformationPanel, Section, Stack } from "@graftvision/ui";

/**
 * Measurement review workspace (MEASURE-002).
 *
 * Renders the server-provided measurement review list: every version with its
 * source label, calibration state, and lifecycle status. A verified Doctor may
 * submit a preliminary measurement as a final candidate; formal clinical
 * approval still happens in the approval domain (APPROVAL-002) and is never
 * implied by this panel. Stale candidates are shown with their reason and can
 * never be submitted.
 */

export type MeasurementReviewStatus = "draft" | "preliminary" | "final_candidate";

export interface MeasurementReviewRowViewModel {
  readonly measurementId: string;
  readonly versionNumber: number;
  readonly kind: string;
  readonly displayValue: string;
  readonly unitLabel: string;
  readonly methodCode: string;
  readonly sourceLabel: string;
  readonly calibrationState: string;
  readonly measurementStatus: MeasurementReviewStatus;
  readonly staleReason: string | null;
  readonly isCurrent: boolean;
  readonly revision: number;
}

export interface MeasurementReviewPanelProps {
  /** The preliminary label issued by the server boundary; always displayed. */
  readonly preliminaryLabel: string;
  readonly rows: readonly MeasurementReviewRowViewModel[];
  /** Role gating: only a verified Doctor may submit a final candidate. */
  readonly canSubmit: boolean;
  /** Stale-state message when the expected revision no longer matches. */
  readonly conflict: string | null;
  readonly submitting: boolean;
  readonly onSubmit: (measurementId: string, expectedRevision: number) => void;
}

function statusLabel(status: MeasurementReviewStatus, staleReason: string | null): string {
  if (staleReason !== null) return `stale — ${staleReason}`;
  switch (status) {
    case "draft":
      return "draft";
    case "preliminary":
      return "preliminary";
    case "final_candidate":
      return "final candidate";
  }
}

export function MeasurementReviewPanel({
  canSubmit,
  conflict,
  onSubmit,
  preliminaryLabel,
  rows,
  submitting,
}: MeasurementReviewPanelProps) {
  const staleRows = rows.filter((row) => row.staleReason !== null);

  return (
    <Stack gap="6">
      <Banner variant="information">{preliminaryLabel}</Banner>

      {staleRows.length > 0 && (
        <Banner variant="error" announce>
          {staleRows.length === 1
            ? "One measurement candidate is stale and must not be approved as current."
            : `${staleRows.length} measurement candidates are stale and must not be approved as current.`}{" "}
          Their source measurements or regions changed after submission.
        </Banner>
      )}

      {conflict !== null && (
        <Banner variant="error" announce>
          {conflict}
        </Banner>
      )}

      <Section heading="Measurement review">
        <Stack gap="4">
          <InformationPanel
            heading="Review scope"
            description={`${rows.length} recorded versions. Only preliminary measurements can be submitted as final candidates; formal approval happens separately.`}
          />

          <table>
            <caption>Measurements with source labels and lifecycle status</caption>
            <thead>
              <tr>
                <th scope="col">Measurement</th>
                <th scope="col">Value</th>
                <th scope="col">Unit</th>
                <th scope="col">Method</th>
                <th scope="col">Source</th>
                <th scope="col">Calibration</th>
                <th scope="col">Status</th>
                <th scope="col">Action</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => {
                const submittable =
                  canSubmit &&
                  row.isCurrent &&
                  row.measurementStatus === "preliminary" &&
                  row.staleReason === null;
                return (
                  <tr key={`${row.measurementId}-v${row.versionNumber}`}>
                    <th scope="row">
                      {row.kind}
                      {!row.isCurrent && " (superseded)"}
                    </th>
                    <td>{row.displayValue}</td>
                    <td>{row.unitLabel}</td>
                    <td>{row.methodCode}</td>
                    <td>{row.sourceLabel}</td>
                    <td>{row.calibrationState}</td>
                    <td>{statusLabel(row.measurementStatus, row.staleReason)}</td>
                    <td>
                      {submittable ? (
                        <Button
                          type="button"
                          disabled={submitting}
                          onClick={() => {
                            onSubmit(row.measurementId, row.revision);
                          }}
                        >
                          Submit as final candidate
                        </Button>
                      ) : (
                        "—"
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </Stack>
      </Section>
    </Stack>
  );
}
