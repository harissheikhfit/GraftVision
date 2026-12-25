import { describe, expect, it } from "vitest";

import {
  REPORT_CLINICAL_READER_ROLES,
  REPORT_SHARE_AUDIT_FORBIDDEN_KEYS,
  REPORT_SHARE_REDEEM_COLUMNS,
  canReadClinicalReport,
  hasForbiddenShareAuditKey,
  isPdfRenderEligibleReport,
  isShareEligibleReport,
} from "./report-gates";

describe("report security gates", () => {
  describe("share eligibility mirrors the REPORT-004 database gate", () => {
    it("approves only approved patient_safe reports", () => {
      expect(isShareEligibleReport({ status: "approved", disclosureClass: "patient_safe" })).toBe(
        true,
      );
    });

    it("refuses internal approved reports", () => {
      expect(isShareEligibleReport({ status: "approved", disclosureClass: "internal" })).toBe(
        false,
      );
    });

    it("refuses draft patient_safe reports", () => {
      expect(isShareEligibleReport({ status: "draft", disclosureClass: "patient_safe" })).toBe(
        false,
      );
    });

    it("refuses superseded patient_safe reports", () => {
      expect(isShareEligibleReport({ status: "superseded", disclosureClass: "patient_safe" })).toBe(
        false,
      );
    });

    it("refuses unknown statuses", () => {
      expect(isShareEligibleReport({ status: "archived", disclosureClass: "patient_safe" })).toBe(
        false,
      );
    });
  });

  describe("PDF render eligibility mirrors the REPORT-003 database gate", () => {
    it("allows approved reports of any disclosure class", () => {
      expect(isPdfRenderEligibleReport({ status: "approved" })).toBe(true);
    });

    it("refuses drafts and superseded reports", () => {
      expect(isPdfRenderEligibleReport({ status: "draft" })).toBe(false);
      expect(isPdfRenderEligibleReport({ status: "superseded" })).toBe(false);
    });
  });

  describe("redeem column contract", () => {
    it("exposes identifiers and counters only", () => {
      expect([...REPORT_SHARE_REDEEM_COLUMNS]).toEqual([
        "share_id",
        "report_id",
        "report_version_id",
        "report_number",
        "version_number",
        "downloads_remaining",
      ]);
    });

    it("has exactly six columns", () => {
      expect(REPORT_SHARE_REDEEM_COLUMNS).toHaveLength(6);
    });
  });

  describe("share audit privacy", () => {
    it("flags the forbidden recipient label key", () => {
      expect(hasForbiddenShareAuditKey({ report_id: "x", recipient_label: "Handoff" })).toBe(true);
    });

    it("accepts clean metadata", () => {
      expect(hasForbiddenShareAuditKey({ report_id: "x", download_count: 1 })).toBe(false);
    });

    it("declares recipient_label forbidden", () => {
      expect([...REPORT_SHARE_AUDIT_FORBIDDEN_KEYS]).toContain("recipient_label");
    });
  });

  describe("clinical readership", () => {
    it("admits doctors only", () => {
      expect(canReadClinicalReport("DOCTOR")).toBe(true);
      expect(canReadClinicalReport("CLINICAL_ASSISTANT")).toBe(false);
      expect(canReadClinicalReport("PLATFORM_OWNER")).toBe(false);
    });

    it("declares the doctor-only reader set", () => {
      expect([...REPORT_CLINICAL_READER_ROLES]).toEqual(["DOCTOR"]);
    });
  });
});
