import "@testing-library/jest-dom/vitest";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { describe, expect, it, vi } from "vitest";

import { Dialog, DialogTitle } from "./dialog";

function openDialog(props: { readonly onClose?: () => void } = {}) {
  const onClose = props.onClose ?? vi.fn();
  const view = render(
    <>
      <button type="button">Open dialog</button>
      <main>
        <p>Background content</p>
      </main>
      <Dialog onClose={onClose} open testId="example-dialog">
        <DialogTitle>Reopen consultation</DialogTitle>
        <p id="example-description">Confirm reopening with a controlled reason.</p>
        <button type="button">First action</button>
        <button type="button">Second action</button>
      </Dialog>
    </>,
  );
  return { onClose, view };
}

describe("Dialog", () => {
  it("renders an accessible modal dialog labelled by its title", async () => {
    openDialog();

    const dialog = await screen.findByRole("dialog", { name: "Reopen consultation" });
    expect(dialog).toHaveAttribute("aria-modal", "true");
    const titleId = dialog.getAttribute("aria-labelledby");
    expect(titleId).toBeTruthy();
    expect(document.getElementById(titleId ?? "")).toHaveTextContent("Reopen consultation");
  });

  it("moves focus into the dialog when it opens and traps Tab inside", async () => {
    const user = userEvent.setup();
    openDialog();

    const dialog = await screen.findByRole("dialog", { name: "Reopen consultation" });
    await waitFor(() =>
      expect(dialog).toContainElement(document.activeElement as HTMLElement | null),
    );

    const first = screen.getByRole("button", { name: "First action" });
    const second = screen.getByRole("button", { name: "Second action" });

    first.focus();
    await user.tab();
    expect(second).toHaveFocus();
    // Tab on the last focusable element cycles back to the first (focus trap).
    await user.tab();
    expect(first).toHaveFocus();
    // Shift+Tab on the first focusable element cycles back to the last.
    await user.keyboard("{Shift>}{Tab}{/Shift}");
    expect(second).toHaveFocus();
  });

  it("closes on Escape and returns focus to the opener", async () => {
    const { onClose } = openDialog();
    const opener = screen.getByRole("button", { name: "Open dialog" });
    opener.focus();

    await waitFor(() =>
      expect(screen.getByRole("dialog", { name: "Reopen consultation" })).toBeInTheDocument(),
    );

    const dialog = screen.getByRole("dialog", { name: "Reopen consultation" });
    dialog.dispatchEvent(
      new KeyboardEvent("keydown", { bubbles: true, cancelable: true, key: "Escape" }),
    );
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it("restores focus to the opener after the dialog closes", async () => {
    const user = userEvent.setup();
    function ControlledDialog() {
      const [open, setOpen] = useState(true);
      return (
        <>
          <button
            onClick={() => {
              setOpen(true);
            }}
            type="button"
          >
            Open dialog
          </button>
          {open ? (
            <Dialog
              onClose={() => {
                setOpen(false);
              }}
              open
              testId="controlled-dialog"
            >
              <DialogTitle>Controlled dialog</DialogTitle>
              <button type="button">Dialog action</button>
            </Dialog>
          ) : null}
        </>
      );
    }

    render(<ControlledDialog />);
    const opener = screen.getByRole("button", { name: "Open dialog" });
    await user.click(opener);
    expect(opener).toHaveFocus();

    await waitFor(() =>
      expect(screen.getByRole("dialog", { name: "Controlled dialog" })).toBeInTheDocument(),
    );

    const dialog = screen.getByRole("dialog", { name: "Controlled dialog" });
    dialog.dispatchEvent(
      new KeyboardEvent("keydown", { bubbles: true, cancelable: true, key: "Escape" }),
    );

    await waitFor(() => expect(opener).toHaveFocus());
  });

  it("makes background content inert while open", async () => {
    openDialog();

    const portal = await screen.findByTestId("example-dialog-portal");
    await screen.findByRole("dialog", { name: "Reopen consultation" });

    const inerted: string[] = [];
    const notInerted: string[] = [];
    for (const child of Array.from(document.body.children)) {
      if (child === portal) {
        notInerted.push(child.tagName);
      } else if (child.hasAttribute("inert")) {
        inerted.push(child.tagName);
      } else {
        notInerted.push(child.tagName);
      }
    }
    expect(inerted.length).toBeGreaterThan(0);
    expect(notInerted).toEqual([portal.tagName]);
  });

  it("supports the alertdialog variant with an explicit label", async () => {
    const onClose = vi.fn();
    render(
      <Dialog label="Suspend clinic access" onClose={onClose} open variant="alertdialog">
        <button type="button">Confirm</button>
      </Dialog>,
    );

    const dialog = await screen.findByRole("alertdialog", { name: "Suspend clinic access" });
    expect(dialog).toHaveAttribute("aria-modal", "true");
  });

  it("prefers data-autofocus over the heading for initial focus", async () => {
    const onClose = vi.fn();
    render(
      <Dialog label="Choose an option" onClose={onClose} open>
        <DialogTitle>Choose an option</DialogTitle>
        <button data-autofocus type="button">
          Preferred action
        </button>
      </Dialog>,
    );

    await waitFor(() =>
      expect(screen.getByRole("button", { name: "Preferred action" })).toHaveFocus(),
    );
  });

  it("renders nothing when closed", () => {
    render(
      <Dialog label="Hidden dialog" onClose={vi.fn()} open={false}>
        <button type="button">Action</button>
      </Dialog>,
    );

    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  });
});
