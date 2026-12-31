"use client";

import { Banner, DefinitionList, Section } from "@graftvision/ui";

/**
 * SUPPORT-002 — persistent banner for active support access sessions.
 *
 * Renders while a time-boxed support grant is live for the clinic, so
 * clinic leadership always sees that a named support engineer currently
 * holds limited access. The banner carries grant metadata only —
 * engineer display label, module scope, permitted actions, expiry —
 * never patient data. When no grant is active it renders nothing.
 */

export interface ActiveSupportGrantView {
  readonly grantId: string;
  readonly engineerLabel: string;
  readonly moduleScope: string;
  readonly permittedActions: readonly string[];
  readonly expiresAtLabel: string;
}

export interface SupportBannerProps {
  /** Live approved grants for the clinic; empty means no banner. */
  readonly activeGrants: readonly ActiveSupportGrantView[];
}

export function SupportBanner({ activeGrants }: SupportBannerProps) {
  if (activeGrants.length === 0) {
    return null;
  }

  return (
    <Section heading="Support access">
      {activeGrants.map((grant) => (
        <Banner
          key={grant.grantId}
          announce
          title="Support access active"
          variant="support-access-active"
        >
          <DefinitionList
            items={[
              {
                id: `${grant.grantId}-engineer`,
                term: "Support engineer",
                value: grant.engineerLabel,
              },
              {
                id: `${grant.grantId}-scope`,
                term: "Access scope",
                value: grant.moduleScope,
              },
              {
                id: `${grant.grantId}-actions`,
                term: "Permitted actions",
                value: grant.permittedActions.join(", "),
              },
              {
                id: `${grant.grantId}-expires`,
                term: "Expires",
                value: grant.expiresAtLabel,
              },
            ]}
          />
        </Banner>
      ))}
    </Section>
  );
}
