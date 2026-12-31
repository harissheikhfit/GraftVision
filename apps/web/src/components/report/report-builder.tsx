import { AIAssistedBadge, Divider, Section, Stack, StatusBadge } from "@graftvision/ui";

export interface ReportBuilderChecklistItemView {
  readonly kind: string;
  readonly label: string;
  readonly complete: boolean;
}

export interface ReportBuilderBlockView {
  readonly blockId: string;
  readonly sectionKind: string;
  readonly title: string;
  readonly body: string;
  readonly provenance: "doctor_authored" | "ai_proposal_reference";
}

export interface ReportBuilderViewModel {
  readonly reportNumber: string;
  readonly title: string;
  readonly disclosureClass: string;
  readonly status: string;
  readonly versionNumber: number;
  readonly clinicName: string | null;
  readonly doctorName: string | null;
  readonly checklistComplete: boolean;
  readonly checklistItems: readonly ReportBuilderChecklistItemView[];
  readonly blocks: readonly ReportBuilderBlockView[];
  readonly approvalReason: string | null;
}

export interface ReportBuilderProps {
  readonly model: ReportBuilderViewModel;
}

function statusVariant(status: string): "approved" | "draft" | "archived" | "neutral" {
  if (status === "approved") return "approved";
  if (status === "draft") return "draft";
  if (status === "superseded") return "archived";
  return "neutral";
}

function ChecklistSection({
  items,
  complete,
}: {
  readonly items: readonly ReportBuilderChecklistItemView[];
  readonly complete: boolean;
}) {
  return (
    <Section heading="Content checklist">
      <Stack gap="4">
        <p>
          <StatusBadge
            label={complete ? "Checklist complete" : "Checklist incomplete"}
            variant={complete ? "completed" : "pending"}
          />
        </p>
        {items.length === 0 ? (
          <p>No checklist items defined for this disclosure class.</p>
        ) : (
          <ul>
            {items.map((item) => (
              <li key={item.kind}>
                <StatusBadge
                  label={item.complete ? "Complete" : "Missing"}
                  variant={item.complete ? "completed" : "pending"}
                />{" "}
                {item.label}
              </li>
            ))}
          </ul>
        )}
      </Stack>
    </Section>
  );
}

function PreviewSection({ model }: { readonly model: ReportBuilderViewModel }) {
  const doctorBlocks = model.blocks.filter((block) => block.provenance === "doctor_authored");
  const aiBlocks = model.blocks.filter((block) => block.provenance === "ai_proposal_reference");

  return (
    <Section heading={`Preview — version ${model.versionNumber}`}>
      <Stack gap="4">
        <dl>
          <div>
            <dt>Report</dt>
            <dd>
              {model.reportNumber} — {model.title}
            </dd>
          </div>
          <div>
            <dt>Clinic</dt>
            <dd>{model.clinicName ?? "—"}</dd>
          </div>
          <div>
            <dt>Doctor</dt>
            <dd>{model.doctorName ?? "—"}</dd>
          </div>
          <div>
            <dt>Status</dt>
            <dd>
              <StatusBadge label={model.status} variant={statusVariant(model.status)} />
            </dd>
          </div>
        </dl>

        <Divider />

        <Section heading="Doctor-authored content" headingLevel={3}>
          {doctorBlocks.length === 0 ? (
            <p>No doctor-authored blocks yet.</p>
          ) : (
            <Stack gap="4">
              {doctorBlocks.map((block) => (
                <article key={block.blockId} aria-label={block.title}>
                  <h4>{block.title}</h4>
                  <p>{block.body}</p>
                </article>
              ))}
            </Stack>
          )}
        </Section>

        <Section heading="AI proposal references" headingLevel={3}>
          <Stack gap="4">
            <p role="note">
              <AIAssistedBadge /> AI proposal content is shown for reference only — provisional,
              never merged into doctor-authored sections.
            </p>
            {aiBlocks.length === 0 ? (
              <p>No AI proposal references attached.</p>
            ) : (
              <Stack gap="4">
                {aiBlocks.map((block) => (
                  <article key={block.blockId} aria-label={block.title}>
                    <h4>
                      <AIAssistedBadge /> {block.title}
                    </h4>
                    <p>{block.body}</p>
                  </article>
                ))}
              </Stack>
            )}
          </Stack>
        </Section>
      </Stack>
    </Section>
  );
}

function ApprovalSection({ model }: { readonly model: ReportBuilderViewModel }) {
  return (
    <Section heading="Doctor approval">
      <Stack gap="4">
        <p>
          <StatusBadge
            label={model.checklistComplete ? "Ready for approval" : "Not ready for approval"}
            variant={model.checklistComplete ? "review-required" : "pending"}
          />
        </p>
        {!model.checklistComplete && (
          <p>Approval is blocked until the content checklist is complete.</p>
        )}
        {model.approvalReason && (
          <dl>
            <div>
              <dt>Approval reason</dt>
              <dd>{model.approvalReason}</dd>
            </div>
          </dl>
        )}
      </Stack>
    </Section>
  );
}

export function ReportBuilder({ model }: ReportBuilderProps) {
  return (
    <Stack gap="6">
      <Section
        heading={`Report builder — ${model.reportNumber}`}
        actions={<StatusBadge label={model.disclosureClass} variant="neutral" />}
      >
        <p>{model.title}</p>
      </Section>
      <ChecklistSection items={model.checklistItems} complete={model.checklistComplete} />
      <PreviewSection model={model} />
      <ApprovalSection model={model} />
    </Stack>
  );
}
