"use client";

import { useTransition } from "react";

import {
  OwnerDashboard,
  type ClinicOverviewCard,
} from "../../../../components/platform/owner-dashboard";

interface OverviewActions {
  readonly grant: (clinicId: string) => Promise<void>;
  readonly suspend: (clinicId: string) => Promise<void>;
  readonly block: (clinicId: string) => Promise<void>;
  readonly reactivate: (clinicId: string) => Promise<void>;
}

export function OverviewClient({
  clinics,
  actions,
}: {
  readonly clinics: readonly ClinicOverviewCard[];
  readonly actions: OverviewActions;
}) {
  const [, startTransition] = useTransition();

  function run(
    operation: (clinicId: string) => Promise<void>,
    confirmMessage?: string,
  ): (clinicId: string) => void {
    return (clinicId: string) => {
      if (confirmMessage && !window.confirm(confirmMessage)) return;
      startTransition(() => {
        void operation(clinicId);
      });
    };
  }

  return (
    <OwnerDashboard
      clinics={clinics}
      onGrantAccess={run(actions.grant)}
      onSuspendAccess={run(
        actions.suspend,
        "Suspend this clinic? Their team will be unable to sign in until you reactivate them.",
      )}
      onBlockAccess={run(
        actions.block,
        "Block this clinic? This is a severe abuse control and locks the clinic out immediately.",
      )}
      onReactivateAccess={run(actions.reactivate)}
    />
  );
}
