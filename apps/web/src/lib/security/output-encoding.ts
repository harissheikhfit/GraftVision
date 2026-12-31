/**
 * SECURITY-001 — Output encoding helpers for trust boundaries.
 *
 * Framework auto-escaping covers React rendering; these helpers cover the
 * remaining sinks where the app interpolates untrusted values itself:
 * HTML built for notifications/reports, attribute values, and structured
 * logs. Untrusted display data includes patient/clinic names, notes,
 * filenames, 3D metadata, provider errors, and report fields (SECURITY §44).
 */

/** Encodes a value for interpolation into HTML text content. */
export function escapeHtmlText(value: unknown): string {
  return String(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

/** Encodes a value for interpolation into a double-quoted HTML attribute. */
export function escapeHtmlAttribute(value: unknown): string {
  return String(value)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

/**
 * Sanitises an untrusted value for structured JSON logging.
 * Strips control characters that enable log-injection / log-forging and
 * truncates so a single field cannot flood the log pipeline.
 */
export function encodeForLog(value: unknown, maxLength = 500): string {
  const text = String(value)
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f]/g, " ");
  return text.length > maxLength ? `${text.slice(0, maxLength)}…` : text;
}
