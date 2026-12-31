import { Section, Stack, StatusBadge } from "@graftvision/ui";

export interface ReportShareView {
  readonly reportNumber: string;
  readonly versionNumber: number;
  readonly recipientLabel: string;
  readonly status: "active" | "revoked" | "expired";
  readonly expiresAt: string;
  readonly maxDownloads: number;
  readonly downloadCount: number;
  readonly revokeReason: string | null;
}

export interface ReportSharePanelProps {
  readonly model: ReportShareView;
  readonly onRevoke?: () => void;
}

function statusVariant(status: ReportShareView["status"]): "in-progress" | "failed" | "archived" {
  if (status === "active") return "in-progress";
  if (status === "revoked") return "failed";
  return "archived";
}

function statusLabel(status: ReportShareView["status"]): string {
  if (status === "active") return "Link active";
  if (status === "revoked") return "Link revoked";
  return "Link expired";
}

export function ReportSharePanel({ model, onRevoke }: ReportSharePanelProps) {
  const remaining = Math.max(0, model.maxDownloads - model.downloadCount);
  return (
    <Section heading="Report share link">
      <Stack gap="4">
        <p>
          <StatusBadge label={statusLabel(model.status)} variant={statusVariant(model.status)} />
        </p>
        <dl>
          <div>
            <dt>Report</dt>
            <dd>
              {model.reportNumber} · version {model.versionNumber}
            </dd>
          </div>
          <div>
            <dt>Recipient</dt>
            <dd>{model.recipientLabel}</dd>
          </div>
          <div>
            <dt>Expires</dt>
            <dd>{model.expiresAt}</dd>
          </div>
          <div>
            <dt>Downloads</dt>
            <dd>
              {model.downloadCount} of {model.maxDownloads} used · {remaining} remaining
            </dd>
          </div>
          {model.revokeReason ? (
            <div>
              <dt>Revoke reason</dt>
              <dd>{model.revokeReason}</dd>
            </div>
          ) : null}
        </dl>
        <p>
          The link token was issued once at creation and is never shown here. Hand it to the patient
          out of band; there is no in-app messaging.
        </p>
        {model.status === "revoked" || model.status === "expired" ? (
          <p>This link no longer resolves to the report.</p>
        ) : null}
        {model.status === "active" && onRevoke ? (
          <p>
            <button type="button" onClick={onRevoke}>
              Revoke link
            </button>
          </p>
        ) : null}
      </Stack>
    </Section>
  );
}
