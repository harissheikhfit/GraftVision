import { redirect } from "next/navigation";

import {
  createRequestAuthClient,
  getActiveApplicationSession,
  getCurrentUser,
  requireVerifiedAuthSession,
} from "@graftvision/auth/server";
import {
  createDatabasePool,
  DatabaseBoundaryError,
  readClinicAudit,
  type ClinicAuditRow,
} from "@graftvision/database";
import {
  Button,
  ClinicShell,
  DateField,
  EmptyState,
  Field,
  InformationPanel,
  KeyValueList,
  Section,
  ShellNavigation,
  ShellNavigationItem,
  ShellToolbar,
  Stack,
  TextInput,
} from "@graftvision/ui";

import { SessionActivityBoundary } from "../../../session-activity-boundary";

export const dynamic = "force-dynamic";

const PAGE_SIZE = 25;

interface AuditSearchParams {
  readonly action?: string | undefined;
  readonly beforeId?: string | undefined;
  readonly beforeOccurredAt?: string | undefined;
  readonly from?: string | undefined;
  readonly patientId?: string | undefined;
  readonly to?: string | undefined;
}

function firstParam(value: string | string[] | undefined): string | undefined {
  return Array.isArray(value) ? value[0] : value;
}

function normaliseParams(raw: AuditSearchParams): AuditSearchParams {
  return {
    action: firstParam(raw.action)?.trim() || undefined,
    beforeId: firstParam(raw.beforeId)?.trim() || undefined,
    beforeOccurredAt: firstParam(raw.beforeOccurredAt)?.trim() || undefined,
    from: firstParam(raw.from)?.trim() || undefined,
    patientId: firstParam(raw.patientId)?.trim() || undefined,
    to: firstParam(raw.to)?.trim() || undefined,
  };
}

function friendlyAction(action: string): string {
  return action.replaceAll(".", " ").replaceAll("_", " ");
}

function friendlyDateTime(value: string): string {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "Unavailable";
  return date.toLocaleString("en-GB", {
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    month: "short",
    year: "numeric",
  });
}

function friendlyResource(row: ClinicAuditRow): string {
  if (!row.resourceId) return row.resourceType;
  return `${row.resourceType} ••••${row.resourceId.replaceAll("-", "").slice(-6)}`;
}

function cursorQuery(params: AuditSearchParams, last: ClinicAuditRow): string {
  const query = new URLSearchParams();
  if (params.action) query.set("action", params.action);
  if (params.from) query.set("from", params.from);
  if (params.to) query.set("to", params.to);
  if (params.patientId) query.set("patientId", params.patientId);
  query.set("beforeOccurredAt", last.occurredAt);
  query.set("beforeId", last.id);
  return `/clinic/audit?${query.toString()}`;
}

function OlderEventsLink({
  events,
  params,
}: {
  readonly events: readonly ClinicAuditRow[];
  readonly params: AuditSearchParams;
}) {
  if (events.length < PAGE_SIZE) return null;
  const last = events[events.length - 1];
  if (!last) return null;
  return (
    <p>
      <a href={cursorQuery(params, last)}>Show older events</a>
    </p>
  );
}

function AuditEventList({ events }: { readonly events: readonly ClinicAuditRow[] }) {
  return (
    <Stack gap="4">
      {events.map((event) => (
        <InformationPanel
          key={event.id}
          description="Clinic audit event"
          heading={friendlyAction(event.action)}
        >
          <KeyValueList
            items={[
              { id: "time", label: "Time", value: friendlyDateTime(event.occurredAt) },
              { id: "actor", label: "Actor", value: event.actorReference },
              { id: "resource", label: "Resource", value: friendlyResource(event) },
              { id: "outcome", label: "Outcome", value: event.outcome },
              { id: "reason", label: "Reason", value: event.reasonCode ?? "—" },
            ]}
          />
        </InformationPanel>
      ))}
    </Stack>
  );
}

export default async function ClinicAuditPage({
  searchParams,
}: {
  readonly searchParams: Promise<AuditSearchParams>;
}) {
  const authClient = await createRequestAuthClient();
  await requireVerifiedAuthSession(authClient, "clinic").catch(() => redirect("/login"));
  const [user, session] = await Promise.all([
    getCurrentUser(authClient),
    getActiveApplicationSession(),
  ]);
  if (!session || session.authorityScope !== "clinic" || session.clinicId !== user.clinicId) {
    redirect("/locked");
  }
  const params = normaliseParams(await searchParams);
  const pool = createDatabasePool();
  const context = {
    applicationSessionId: session.id,
    providerIdentityId: user.platformUserId,
  };

  let events: readonly ClinicAuditRow[] | null = null;
  try {
    events = await readClinicAudit(pool, context, {
      limit: PAGE_SIZE,
      ...(params.action ? { action: params.action } : {}),
      ...(params.beforeId ? { beforeId: params.beforeId } : {}),
      ...(params.beforeOccurredAt ? { beforeOccurredAt: params.beforeOccurredAt } : {}),
      ...(params.from ? { from: params.from } : {}),
      ...(params.patientId ? { patientId: params.patientId } : {}),
      ...(params.to ? { to: params.to } : {}),
    });
  } catch (error) {
    if (!(error instanceof DatabaseBoundaryError)) throw error;
  } finally {
    await pool.end();
  }

  return (
    <SessionActivityBoundary lastActivityAt={session.lastActivityAt.toISOString()}>
      <ClinicShell
        navigation={
          <ShellNavigation label="Clinic navigation">
            <ShellNavigationItem href="/clinic" label="Clinic" />
            <ShellNavigationItem href="/clinic/onboarding" label="Onboarding" />
            <ShellNavigationItem href="/clinic/settings" label="Settings" />
            <ShellNavigationItem href="/clinic/settings/branding" label="Branding" />
            <ShellNavigationItem href="/clinic/staff" label="Staff management" />
            <ShellNavigationItem active href="/clinic/audit" label="Audit log" />
          </ShellNavigation>
        }
        toolbar={<ShellToolbar title={<h1>Clinic audit log</h1>} />}
      >
        <Stack gap="8">
          {events === null ? (
            <InformationPanel
              description="Audit access is limited to clinic leadership"
              heading="Audit log unavailable for your role"
              variant="restricted"
            >
              Only the Clinic Owner and Clinic Administrator can view the clinic audit log. Every
              access attempt is recorded. If you need audit evidence, ask your Clinic Owner or
              Administrator.
            </InformationPanel>
          ) : (
            <>
              <Section heading="Filters">
                <form action="/clinic/audit" method="get">
                  <Stack gap="4">
                    <Field label="Action">
                      {(control) => (
                        <TextInput
                          {...control}
                          defaultValue={params.action ?? ""}
                          name="action"
                          placeholder="e.g. patient.archive"
                        />
                      )}
                    </Field>
                    <Field label="Patient reference (ID)">
                      {(control) => (
                        <TextInput
                          {...control}
                          defaultValue={params.patientId ?? ""}
                          name="patientId"
                          placeholder="Patient record ID"
                        />
                      )}
                    </Field>
                    <DateField defaultValue={params.from} label="From date" name="from" />
                    <DateField defaultValue={params.to} label="To date" name="to" />
                    <div>
                      <Button type="submit" variant="secondary">
                        Apply filters
                      </Button>
                    </div>
                  </Stack>
                </form>
              </Section>
              <Section heading="Events">
                <p>
                  Read-only, newest first. Actor identities are masked and clinical content is never
                  shown here. Viewing this log is itself recorded.
                </p>
                {events.length === 0 ? (
                  <EmptyState
                    description="No audit events match the selected filters."
                    heading="No audit events"
                  />
                ) : (
                  <>
                    <AuditEventList events={events} />
                    <OlderEventsLink events={events} params={params} />
                  </>
                )}
              </Section>
            </>
          )}
        </Stack>
      </ClinicShell>
    </SessionActivityBoundary>
  );
}
