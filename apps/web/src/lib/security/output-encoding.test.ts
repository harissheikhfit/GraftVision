import { describe, expect, it } from "vitest";

import { encodeForLog, escapeHtmlAttribute, escapeHtmlText } from "./output-encoding";

const storedXssPayloads = [
  `<script>alert("patient")</script>`,
  `<img src=x onerror=alert(1)>`,
  `"><svg onload=alert(document.domain)>`,
  `'; DROP TABLE clinic; --`,
  `<iframe src="https://evil.example.test"></iframe>`,
];

describe("escapeHtmlText", () => {
  it("neutralises stored-XSS payloads in text context", () => {
    for (const payload of storedXssPayloads) {
      const encoded = escapeHtmlText(payload);
      expect(encoded).not.toContain("<script");
      expect(encoded).not.toContain("<img");
      expect(encoded).not.toContain("<svg");
      expect(encoded).not.toContain("<iframe");
      if (payload.includes("<")) {
        expect(encoded).toContain("&lt;");
      }
    }
  });

  it("encodes ampersands first to avoid double-encoding", () => {
    expect(escapeHtmlText("A&B < C")).toBe("A&amp;B &lt; C");
  });

  it("coerces non-string values safely", () => {
    expect(escapeHtmlText(null)).toBe("null");
    expect(escapeHtmlText(42)).toBe("42");
  });
});

describe("escapeHtmlAttribute", () => {
  it("neutralises attribute-breakout payloads", () => {
    for (const payload of storedXssPayloads) {
      const encoded = escapeHtmlAttribute(payload);
      expect(encoded).not.toContain(`"`);
      expect(encoded).not.toContain("<");
    }
    expect(escapeHtmlAttribute(`" autofocus onfocus=alert(1)`)).toBe(
      "&quot; autofocus onfocus=alert(1)",
    );
  });
});

describe("encodeForLog", () => {
  it("strips control characters that enable log forging", () => {
    const forged = "clinic-a\n[INFO] forged line\r\n\tevil";
    const encoded = encodeForLog(forged);
    expect(encoded).not.toContain("\n");
    expect(encoded).not.toContain("\r");
    expect(encoded).toContain("clinic-a");
  });

  it("truncates oversized fields", () => {
    expect(encodeForLog("x".repeat(600), 500).length).toBeLessThanOrEqual(501);
  });
});
