import { Section, Stack, StatusBadge } from "@graftvision/ui";

/**
 * REPORT-005 — report history timeline.
 *
 * Renders the full lifecycle of a report's correction chain: creates,
 * approvals, supersessions, corrections and share delivery events. Old
 * versions are explicitly badged as superseded so a reader can never
 * mistake them for the current version; share events show which links
 * were live and which were revoked or expired.
 *
 * Presentational only: the timeline rows come from the server boundary
 * (`readReportHistory`), which is doctor-only and tenant-scoped.
 */

export interface ReportHistoryEventView {
  readonly eventAt: string;
  readonly eventType: string;
  readonly reportNumber: string;
  readonly versionNumber: number | null;
  readonly detail: string;
}

export interface ReportHistoryTimelineProps {
  readonly events: readonly ReportHistoryEventView[];
}

function eventBadge(eventType: string): {
  label: string;
  variant: "in-progress" | "failed" | "archived";
} {
  if (eventType === "report.superseded") return { label: "Superseded", variant: "archived" };
  if (eventType === "report.corrected") return { label: "Corrected", variant: "in-progress" };
  if (eventType === "report.approved") return { label: "Approved", variant: "in-progress" };
  if (eventType === "report.share_revoked" || eventType === "report.share_expired") {
    return { label: "Share ended", variant: "failed" };
  }
  if (eventType.startsWith("report.share_")) return { label: "Share", variant: "in-progress" };
  return { label: "Event", variant: "in-progress" };
}

function formatEventAt(eventAt: string): string {
  const parsed = new Date(eventAt);
  if (Number.isNaN(parsed.getTime())) return eventAt;
  return parsed.toLocaleString();
}

export function ReportHistoryTimeline({ events }: ReportHistoryTimelineProps) {
  if (events.length === 0) {
    return (
      <Section heading="Report history">
        <p>No history recorded for this report.</p>
      </Section>
    );
  }
  return (
    <Section heading="Report history">
      <Stack gap="4">
        <ol>
          {events.map((event) => {
            const badge = eventBadge(event.eventType);
            return (
              <li key={`${event.eventType}:${event.reportNumber}:${event.eventAt}:${event.detail}`}>
                <StatusBadge label={badge.label} variant={badge.variant} />{" "}
                <strong>{event.reportNumber}</strong>
                {event.versionNumber !== null ? ` · version ${event.versionNumber}` : null}{" "}
                <span>{formatEventAt(event.eventAt)}</span>
                <p>{event.detail}</p>
              </li>
            );
          })}
        </ol>
      </Stack>
    </Section>
  );
}
