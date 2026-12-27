import "@testing-library/jest-dom/vitest";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";

import { ReopenDialog } from "./reopen-dialog";

import type { ConsultationCompletionActionState } from "./completion-actions";

function renderDialog(overrides: { readonly onClose?: () => void } = {}) {
  const onClose = overrides.onClose ?? vi.fn();
  const reopenAction = vi.fn((): Promise<ConsultationCompletionActionState> => Promise.resolve({}));
  render(
    <ReopenDialog consultationRevision={3} isOpen onClose={onClose} reopenAction={reopenAction} />,
  );
  return { onClose, reopenAction };
}

describe("ReopenDialog", () => {
  it("renders an accessible modal dialog with a controlled-reason form", async () => {
    renderDialog();

    const dialog = await screen.findByRole("dialog", { name: "Reopen Consultation" });
    expect(dialog).toHaveAttribute("aria-modal", "true");
    expect(dialog).toHaveAccessibleDescription(
      "Reopening returns this consultation to a draft state. A controlled reason is required and the action is logged with the current revision.",
    );
    expect(screen.getByLabelText(/reason for reopening/i)).toBeRequired();
    // Hidden integrity fields ride the form without affecting the tab order.
    expect(screen.getByDisplayValue("3")).toHaveAttribute("name", "expectedRevision");
  });

  it("closes on Escape and submits a controlled reason", async () => {
    const user = userEvent.setup();
    const { onClose, reopenAction } = renderDialog();

    const dialog = await screen.findByRole("dialog", { name: "Reopen Consultation" });
    dialog.dispatchEvent(
      new KeyboardEvent("keydown", { bubbles: true, cancelable: true, key: "Escape" }),
    );
    expect(onClose).toHaveBeenCalledTimes(1);

    const select = screen.getByLabelText(/reason for reopening/i);
    await user.selectOptions(select, "WORKFLOW_RECOVERY");
    await user.click(screen.getByRole("button", { name: "Confirm Reopen" }));
    await waitFor(() => {
      expect(reopenAction).toHaveBeenCalledTimes(1);
    });
  });
});
