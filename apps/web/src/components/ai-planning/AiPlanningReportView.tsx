import { Divider, Section, Stack } from "@graftvision/ui";

import {
  AI_PLANNING_REPORT_AI_HEADING,
  AI_PLANNING_REPORT_DOCTOR_HEADING,
  composeAiPlanningReport,
  type AiPlanningReportCorrectionRow,
  type AiPlanningReportInput,
} from "./ai-planning-report";

export interface AiPlanningReportViewProps {
  readonly report: AiPlanningReportInput;
}

function formatValue(value: unknown): string {
  if (value === null || value === undefined) {
    return "—";
  }
  if (typeof value === "number") {
    return value.toLocaleString("en-US");
  }
  if (typeof value === "string") {
    return value;
  }
  return JSON.stringify(value);
}

function formatRange(min: number | null, max: number | null, unitCode: string | null): string {
  const unit = unitCode ? ` ${unitCode}` : "";
  if (min === null && max === null) {
    return "—";
  }
  if (min !== null && max !== null && min === max) {
    return `${formatValue(min)}${unit}`;
  }
  return `${formatValue(min)} – ${formatValue(max)}${unit}`;
}

function CorrectionRowsTable({
  rows,
}: {
  readonly rows: readonly AiPlanningReportCorrectionRow[];
}) {
  if (rows.length === 0) {
    return <p>No corrections recorded.</p>;
  }
  return (
    <table>
      <caption>Doctor corrections to the AI suggestion</caption>
      <thead>
        <tr>
          <th scope="col">Field</th>
          <th scope="col">AI proposed</th>
          <th scope="col">Doctor set</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((row) => (
          <tr key={row.field}>
            <th scope="row">{row.field}</th>
            <td>{formatValue(row.aiValue)}</td>
            <td>{formatValue(row.doctorValue)}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

export function AiPlanningReportView({ report }: AiPlanningReportViewProps) {
  const { aiSection, doctorSection } = composeAiPlanningReport(report);

  return (
    <Stack gap="6">
      <Section heading={AI_PLANNING_REPORT_AI_HEADING}>
        <Stack gap="4">
          <p role="note">
            <strong>{aiSection.badge}</strong> {aiSection.note}
          </p>
          <dl>
            <div>
              <dt>Proposal</dt>
              <dd>{aiSection.proposalId}</dd>
            </div>
            <div>
              <dt>Kind</dt>
              <dd>{aiSection.kind}</dd>
            </div>
            <div>
              <dt>Status</dt>
              <dd>{aiSection.status}</dd>
            </div>
          </dl>

          <h3>Suggested values (provisional — not clinical)</h3>
          <table>
            <caption>AI-suggested ranges</caption>
            <thead>
              <tr>
                <th scope="col">Item</th>
                <th scope="col">Suggested range</th>
                <th scope="col">Note</th>
              </tr>
            </thead>
            <tbody>
              {aiSection.suggestedItems.map((item) => (
                <tr key={item.itemId}>
                  <th scope="row">{item.label}</th>
                  <td>{formatRange(item.valueMin, item.valueMax, item.unitCode)}</td>
                  <td>{item.displayNote}</td>
                </tr>
              ))}
            </tbody>
          </table>

          {aiSection.suggestedOverlays.length > 0 ? (
            <>
              <h3>Suggested zone overlays (provisional — not clinical)</h3>
              <ul>
                {aiSection.suggestedOverlays.map((overlay) => (
                  <li key={`${overlay.zoneKind}-${overlay.label}`}>
                    {overlay.label} ({overlay.zoneKind}) — {overlay.sourceNote}
                  </li>
                ))}
              </ul>
            </>
          ) : null}

          <h3>Assumptions</h3>
          <dl>
            {Object.entries(aiSection.assumptions).map(([key, value]) => (
              <div key={key}>
                <dt>{key}</dt>
                <dd>{formatValue(value)}</dd>
              </div>
            ))}
          </dl>

          <h3>Provenance</h3>
          <dl>
            <div>
              <dt>Pipeline</dt>
              <dd>
                {aiSection.provenance.pipeline} {aiSection.provenance.pipelineVersion}
              </dd>
            </div>
            <div>
              <dt>Formula</dt>
              <dd>
                {aiSection.provenance.formula} {aiSection.provenance.formulaVersion}
              </dd>
            </div>
            <div>
              <dt>Adapter</dt>
              <dd>
                {aiSection.provenance.adapter} {aiSection.provenance.adapterVersion}
              </dd>
            </div>
            <div>
              <dt>Generated at</dt>
              <dd>{aiSection.provenance.generatedAt}</dd>
            </div>
          </dl>
        </Stack>
      </Section>

      <Divider decorative />

      <Section heading={AI_PLANNING_REPORT_DOCTOR_HEADING}>
        <Stack gap="4">
          {doctorSection.decision ? (
            <dl>
              <div>
                <dt>Decision</dt>
                <dd>{doctorSection.decision.decision}</dd>
              </div>
              <div>
                <dt>Reason</dt>
                <dd>{doctorSection.decision.reason}</dd>
              </div>
              <div>
                <dt>Decided by</dt>
                <dd>{doctorSection.decision.decidedBy}</dd>
              </div>
              <div>
                <dt>Decided at</dt>
                <dd>{doctorSection.decision.decidedAt}</dd>
              </div>
            </dl>
          ) : (
            <p>No doctor decision recorded yet.</p>
          )}

          <h3>Corrections</h3>
          <CorrectionRowsTable rows={doctorSection.correctionRows} />

          {doctorSection.finalValues ? (
            <>
              <h3>Final values (doctor)</h3>
              <dl>
                {Object.entries(doctorSection.finalValues).map(([key, value]) => (
                  <div key={key}>
                    <dt>{key}</dt>
                    <dd>{formatValue(value)}</dd>
                  </div>
                ))}
              </dl>
            </>
          ) : null}

          {doctorSection.approvalRecord ? (
            <>
              <h3>Approval record</h3>
              <dl>
                <div>
                  <dt>Status</dt>
                  <dd>{doctorSection.approvalRecord.status}</dd>
                </div>
                <div>
                  <dt>Approver</dt>
                  <dd>{doctorSection.approvalRecord.approver}</dd>
                </div>
                <div>
                  <dt>Decided at</dt>
                  <dd>{doctorSection.approvalRecord.decidedAt}</dd>
                </div>
                {doctorSection.approvalRecord.reason ? (
                  <div>
                    <dt>Reason</dt>
                    <dd>{doctorSection.approvalRecord.reason}</dd>
                  </div>
                ) : null}
              </dl>
            </>
          ) : null}
        </Stack>
      </Section>
    </Stack>
  );
}
