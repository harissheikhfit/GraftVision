import { Section, Stack, StatusBadge } from "@graftvision/ui";

export interface ReportPdfJobStatusView {
  readonly reportNumber: string;
  readonly versionNumber: number;
  readonly disclosureClass: string;
  readonly status: "queued" | "running" | "succeeded" | "failed";
  readonly attemptCount: number;
  readonly maxAttempts: number;
  readonly retryEligible: boolean;
  readonly failureCode: string | null;
  readonly watermarkLines: readonly string[];
  readonly artifactReady: boolean;
  readonly reportSuperseded: boolean;
}

export interface ReportPdfJobStatusProps {
  readonly model: ReportPdfJobStatusView;
}

function statusVariant(
  status: ReportPdfJobStatusView["status"],
): "in-progress" | "completed" | "failed" | "pending" {
  if (status === "running") return "in-progress";
  if (status === "succeeded") return "completed";
  if (status === "failed") return "failed";
  return "pending";
}

function statusLabel(model: ReportPdfJobStatusView): string {
  if (model.status === "queued") return "Queued for rendering";
  if (statusVariant(model.status) === "in-progress") return "Rendering";
  if (model.status === "succeeded") return "PDF ready";
  return "Render failed";
}

export function ReportPdfJobStatus({ model }: ReportPdfJobStatusProps) {
  return (
    <Section heading="Report PDF">
      <Stack gap="4">
        <p>
          <StatusBadge label={statusLabel(model)} variant={statusVariant(model.status)} />
        </p>
        <dl>
          <div>
            <dt>Report</dt>
            <dd>
              {model.reportNumber} · version {model.versionNumber}
            </dd>
          </div>
          <div>
            <dt>Attempt</dt>
            <dd>
              {model.attemptCount} of {model.maxAttempts}
            </dd>
          </div>
          {model.failureCode ? (
            <div>
              <dt>Failure code</dt>
              <dd>{model.failureCode}</dd>
            </div>
          ) : null}
        </dl>
        {model.retryEligible ? <p>A retry is available for this render.</p> : null}
        {model.artifactReady && !model.reportSuperseded ? (
          <p>The watermarked PDF is ready for download.</p>
        ) : null}
        {model.reportSuperseded ? (
          <p>
            <StatusBadge label="Superseded" variant="archived" /> This render belongs to a
            superseded report version and must not be presented as current.
          </p>
        ) : null}
        <Section heading="Watermark">
          <ul>
            {model.watermarkLines.map((line) => (
              <li key={line}>{line}</li>
            ))}
          </ul>
        </Section>
      </Stack>
    </Section>
  );
}
