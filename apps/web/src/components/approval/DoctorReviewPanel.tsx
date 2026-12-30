"use client";

import {
  Banner,
  Button,
  DefinitionList,
  Field,
  InformationPanel,
  Section,
  Stack,
  Textarea,
} from "@graftvision/ui";

/**
 * APPROVAL-003 — Doctor review panel for a submitted clinical approval.
 *
 * Presents, in order: patient/version identity, pinned sources, system
 * information (visually and structurally distinct from clinician-approved
 * information per condition 1), system-detected material warnings,
 * doctor-recorded override reasons, and the consequence of the decision.
 * The decision itself is gated on a verified Doctor role, a non-empty
 * clinical reason, and the absence of a stale-state conflict.
 */
export interface ReviewEntry {
  readonly label: string;
  readonly detail: string;
}

export interface MaterialWarning extends ReviewEntry {
  readonly overridden: boolean;
}

export interface DoctorReviewPanelProps {
  readonly patientLabel: string;
  readonly resourceLabel: string;
  readonly versionLabel: string;
  readonly requestedByLabel: string;
  readonly requestedAtLabel: string;
  readonly sources: readonly ReviewEntry[];
  readonly systemContributions: readonly ReviewEntry[];
  readonly materialWarnings: readonly MaterialWarning[];
  readonly overrideReasons: readonly ReviewEntry[];
  readonly consequenceText: string;
  readonly canReview: boolean;
  readonly staleConflict: boolean;
  readonly busy: boolean;
  readonly error: string | null;
  readonly reason: string;
  readonly onReasonChange: (value: string) => void;
  readonly onApprove: (reason: string) => void;
  readonly onReject: (reason: string) => void;
}

export function DoctorReviewPanel(props: DoctorReviewPanelProps) {
  const trimmedReason = props.reason.trim();
  const decisionBlocked =
    !props.canReview || props.staleConflict || props.busy || trimmedReason === "";

  return (
    <Section heading="Doctor review">
      <Stack>
        <DefinitionList
          items={[
            { id: "patient", term: "Patient", value: props.patientLabel },
            { id: "resource", term: "Resource", value: props.resourceLabel },
            { id: "version", term: "Version", value: props.versionLabel },
            { id: "requested-by", term: "Requested by", value: props.requestedByLabel },
            { id: "requested-at", term: "Requested at", value: props.requestedAtLabel },
          ]}
        />

        {!props.canReview ? (
          <Banner variant="warning">
            Only a verified Doctor can approve or reject this review.
          </Banner>
        ) : null}

        {props.staleConflict ? (
          <Banner variant="error" announce>
            This review changed while you were reading it. Reload the latest version before
            deciding.
          </Banner>
        ) : null}

        {props.error !== null ? (
          <Banner variant="error" announce>
            {props.error}
          </Banner>
        ) : null}

        <Section heading="Pinned sources">
          {props.sources.length === 0 ? (
            <p>No pinned sources.</p>
          ) : (
            <ul>
              {props.sources.map((source) => (
                <li key={source.label}>
                  <strong>{source.label}</strong>: {source.detail}
                </li>
              ))}
            </ul>
          )}
        </Section>

        <Section heading="System-generated information (not clinician-approved)">
          <InformationPanel
            heading="System-generated information"
            description="Produced by the system. It is not clinician-approved and must not be treated as a clinical decision."
          >
            {props.systemContributions.length === 0 ? (
              <p>No system-generated information.</p>
            ) : (
              <ul>
                {props.systemContributions.map((entry) => (
                  <li key={entry.label}>
                    <strong>{entry.label}</strong>: {entry.detail}
                  </li>
                ))}
              </ul>
            )}
          </InformationPanel>
        </Section>

        <Section heading="Material changes detected by the system">
          {props.materialWarnings.length === 0 ? (
            <p>No material changes detected.</p>
          ) : (
            <ul>
              {props.materialWarnings.map((warning) => (
                <li key={warning.label}>
                  <strong>{warning.label}</strong>: {warning.detail}{" "}
                  {warning.overridden ? (
                    <span>(overridden by a Doctor with a recorded reason)</span>
                  ) : (
                    <span>(requires re-approval)</span>
                  )}
                </li>
              ))}
            </ul>
          )}
        </Section>

        <Section heading="Doctor-recorded override reasons">
          {props.overrideReasons.length === 0 ? (
            <p>No clinical overrides recorded.</p>
          ) : (
            <ul>
              {props.overrideReasons.map((entry) => (
                <li key={entry.label}>
                  <strong>{entry.label}</strong>: {entry.detail}
                </li>
              ))}
            </ul>
          )}
        </Section>

        <Section heading="Consequence of this decision">
          <p>{props.consequenceText}</p>
        </Section>

        <fieldset>
          <legend>Decision</legend>
          <Stack>
            <Field
              label="Decision reason (required)"
              disabled={!props.canReview || props.busy}
              description="Record the clinical reason for this decision. It is stored in the audit trail."
            >
              {(controlProps) => (
                <Textarea
                  {...controlProps}
                  value={props.reason}
                  onChange={(event) => {
                    props.onReasonChange(event.target.value);
                  }}
                  rows={4}
                />
              )}
            </Field>
            <div>
              <Button
                type="button"
                disabled={decisionBlocked}
                onClick={() => {
                  props.onApprove(trimmedReason);
                }}
              >
                Approve
              </Button>{" "}
              <Button
                type="button"
                disabled={decisionBlocked}
                onClick={() => {
                  props.onReject(trimmedReason);
                }}
              >
                Reject
              </Button>
            </div>
          </Stack>
        </fieldset>
      </Stack>
    </Section>
  );
}
