"use client";

import { Section, Stack, StatusBadge } from "@graftvision/ui";

/**
 * Owner subscription panel (ENTITLEMENT-001).
 *
 * Operational metadata only: plan code, billing period, subscription status,
 * and period dates. It never renders patient data, clinical content, or
 * pricing internals beyond what the owner recorded. Suspended or blocked
 * clinics keep their data; access resumes on payment or owner reinstatement.
 * Non-payment never deletes patient data.
 */
export interface SubscriptionPanelView {
  readonly planCode: string;
  readonly planName: string;
  readonly billingPeriod: "monthly" | "quarterly" | "annual";
  readonly status: "trial" | "active" | "grace" | "suspended" | "blocked";
  readonly trialEndsAt: string | null;
  readonly currentPeriodStart: string | null;
  readonly currentPeriodEnd: string | null;
  readonly graceUntil: string | null;
}

export interface SubscriptionPanelProps {
  readonly model: SubscriptionPanelView;
}

function statusVariant(
  status: SubscriptionPanelView["status"],
): "pending" | "approved" | "review-required" | "failed" | "restricted" {
  if (status === "trial") return "pending";
  if (status === "active") return "approved";
  if (status === "grace") return "review-required";
  if (status === "suspended") return "failed";
  return "restricted";
}

function statusLabel(status: SubscriptionPanelView["status"]): string {
  if (status === "trial") return "Trial";
  if (status === "active") return "Active";
  if (status === "grace") return "Grace period";
  if (status === "suspended") return "Suspended";
  return "Blocked";
}

function formatPeriod(start: string | null, end: string | null): string | null {
  if (!start || !end) return null;
  return `${start} → ${end}`;
}

export function SubscriptionPanel({ model }: SubscriptionPanelProps) {
  const period = formatPeriod(model.currentPeriodStart, model.currentPeriodEnd);
  return (
    <Section heading="Subscription">
      <Stack gap="4">
        <p>
          <StatusBadge label={statusLabel(model.status)} variant={statusVariant(model.status)} />
        </p>
        <dl>
          <div>
            <dt>Plan</dt>
            <dd>
              {model.planName} · {model.planCode}
            </dd>
          </div>
          <div>
            <dt>Billing period</dt>
            <dd>{model.billingPeriod}</dd>
          </div>
          {model.status === "trial" && model.trialEndsAt ? (
            <div>
              <dt>Trial ends</dt>
              <dd>{model.trialEndsAt}</dd>
            </div>
          ) : null}
          {period ? (
            <div>
              <dt>Current period</dt>
              <dd>{period}</dd>
            </div>
          ) : null}
          {model.status === "grace" && model.graceUntil ? (
            <div>
              <dt>Grace until</dt>
              <dd>{model.graceUntil}</dd>
            </div>
          ) : null}
        </dl>
        <p>
          Operational metadata only. Suspended clinics keep their data; access resumes on payment or
          owner reinstatement. Non-payment never deletes patient data.
        </p>
      </Stack>
    </Section>
  );
}
