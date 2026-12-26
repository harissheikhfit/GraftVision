import { useEffect, useId, useRef } from "react";
import { createPortal } from "react-dom";

import { classNames } from "../internal/class-names";

import type { ReactNode } from "react";

export type DialogVariant = "alertdialog" | "dialog";

export interface DialogProps {
  readonly children: ReactNode;
  readonly className?: string;
  /** Accessible name for the dialog. Takes precedence over `labelledBy` when both are set. */
  readonly label?: string;
  /** id of the element that labels the dialog (usually the heading). Ignored when `label` is set. */
  readonly labelledBy?: string;
  /** id of the element that describes the dialog. */
  readonly describedBy?: string;
  readonly onClose: () => void;
  readonly open: boolean;
  readonly testId?: string;
  readonly variant?: DialogVariant;
}

const FOCUSABLE_SELECTOR = [
  "a[href]",
  "button:not([disabled])",
  "input:not([disabled])",
  "select:not([disabled])",
  "textarea:not([disabled])",
  '[tabindex]:not([tabindex="-1"])',
].join(",");

/**
 * Visibility check that works both in real layout engines and in jsdom
 * (where offsetParent/getClientRects never report layout). Elements hidden
 * via attributes or inline styles are excluded from the focus order.
 */
function isFocusableCandidate(element: HTMLElement): boolean {
  let current: HTMLElement | null = element;
  while (current !== null) {
    if (current.hasAttribute("hidden")) return false;
    const style = current.getAttribute("style") ?? "";
    if (/display\s*:\s*none/i.test(style) || /visibility\s*:\s*hidden/i.test(style)) {
      return false;
    }
    current = current.parentElement;
  }
  return true;
}

function focusableElements(root: HTMLElement): HTMLElement[] {
  return Array.from(root.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR)).filter(
    isFocusableCandidate,
  );
}

function findInitialFocus(container: HTMLElement): HTMLElement | null {
  const auto = container.querySelector<HTMLElement>("[data-autofocus]");
  if (auto !== null) return auto;
  const heading = container.querySelector<HTMLElement>("h1, h2, h3, h4, h5, h6");
  if (heading !== null) {
    if (!heading.hasAttribute("tabindex")) heading.setAttribute("tabindex", "-1");
    return heading;
  }
  return focusableElements(container).at(0) ?? null;
}

/**
 * Accessible modal dialog primitive.
 *
 * Contract (UX-A11Y-001 / UI-FOUNDATION-002):
 * - `role="dialog"` (or `alertdialog`) with `aria-modal="true"`;
 * - focus moves into the dialog when it opens (autofocus-marked element,
 *   otherwise the dialog heading, otherwise the first focusable control);
 * - Tab and Shift+Tab cycle inside the dialog (focus trap);
 * - Escape calls `onClose`;
 * - focus returns to the opener when the dialog closes;
 * - background content is `inert` while the dialog is open;
 * - page scroll is locked while the dialog is open.
 */
export function Dialog({
  children,
  className,
  label,
  labelledBy,
  describedBy,
  onClose,
  open,
  testId,
  variant = "dialog",
}: DialogProps): ReactNode {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const dialogRef = useRef<HTMLDivElement | null>(null);
  const openerRef = useRef<HTMLElement | null>(null);
  const generatedId = useId();

  useEffect(() => {
    if (!open) return;
    if (typeof document === "undefined") return;

    const container = containerRef.current;
    const dialog = dialogRef.current;
    if (container === null || dialog === null) return;

    if (!label && !labelledBy) {
      const title = dialog.querySelector<HTMLElement>("[data-dialog-title]");
      if (title !== null) {
        if (!title.id) title.id = `${generatedId}-title`;
        dialog.setAttribute("aria-labelledby", title.id);
      }
    }

    openerRef.current =
      document.activeElement instanceof HTMLElement ? document.activeElement : null;

    const inerted: HTMLElement[] = [];
    for (const sibling of Array.from(document.body.children)) {
      if (
        sibling !== container &&
        sibling instanceof HTMLElement &&
        !sibling.hasAttribute("inert")
      ) {
        sibling.setAttribute("inert", "");
        inerted.push(sibling);
      }
    }

    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";

    const focusTimer = window.setTimeout(() => {
      findInitialFocus(dialog)?.focus({ preventScroll: true });
    }, 0);

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.stopPropagation();
        onClose();
        return;
      }
      if (event.key !== "Tab") return;
      const focusables = focusableElements(dialog);
      if (focusables.length === 0) {
        event.preventDefault();
        return;
      }
      const first = focusables.at(0);
      const last = focusables.at(-1);
      if (first === undefined || last === undefined) return;
      const active = document.activeElement;
      if (event.shiftKey && (active === first || !dialog.contains(active))) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && active === last) {
        event.preventDefault();
        first.focus();
      }
    };

    document.addEventListener("keydown", handleKeyDown, true);

    return () => {
      window.clearTimeout(focusTimer);
      document.removeEventListener("keydown", handleKeyDown, true);
      for (const sibling of inerted) sibling.removeAttribute("inert");
      document.body.style.overflow = previousOverflow;
      if (openerRef.current !== null && document.contains(openerRef.current)) {
        openerRef.current.focus({ preventScroll: true });
      }
      openerRef.current = null;
    };
  }, [generatedId, label, labelledBy, open, onClose]);

  if (!open || typeof document === "undefined") return null;

  return createPortal(
    <div ref={containerRef} data-testid={testId ? `${testId}-portal` : undefined}>
      <div aria-hidden="true" className="gv-dialog__backdrop" onClick={onClose} />
      <div
        aria-describedby={describedBy}
        aria-label={label}
        aria-labelledby={label ? undefined : labelledBy}
        aria-modal="true"
        className={classNames("gv-dialog", `gv-dialog--${variant}`, className)}
        ref={dialogRef}
        role={variant}
        data-testid={testId}
      >
        {children}
      </div>
    </div>,
    document.body,
  );
}

/** Heading slot for Dialog content; provides the aria-labelledby target automatically. */
export function DialogTitle({
  children,
  id,
  level = 2,
}: {
  readonly children: ReactNode;
  readonly id?: string;
  readonly level?: 1 | 2 | 3 | 4;
}): ReactNode {
  const Heading = `h${level}` as const;
  return (
    <Heading className="gv-dialog__title" data-dialog-title id={id} tabIndex={-1}>
      {children}
    </Heading>
  );
}
