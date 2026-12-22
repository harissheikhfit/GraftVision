import { describe, expect, it } from "vitest";

import { APPROVAL_RESOURCE_TYPES } from "../approval";

import {
  APPROVAL_DECISION_ROLES,
  APPROVAL_IDEMPOTENCY_FAMILIES,
  canDecideApproval,
  isApprovableResourceType,
  isApprovalIdempotencyFamily,
  isDoctorAuthorizedDecider,
  isHumanDeciderOnly,
  isIdempotencyKeyReuse,
  isReviewNotificationEligible,
} from "./approval-gates";

const baseDecision = {
  approvalStatus: "submitted",
  expectedSourceRevision: 3,
  pinnedSourceRevision: 3,
  deciderRoles: ["DOCTOR"],
  doctorVerification: "verified" as const,
  deciderClinicId: "clinic-alpha",
  requestClinicId: "clinic-alpha",
};

describe("approval bypass gates", () => {
  describe("decider authority mirrors the database Doctor gate", () => {
    it("admits a verified same-clinic Doctor for the exact pinned revision", () => {
      expect(canDecideApproval(baseDecision)).toBe(true);
    });

    it("refuses clinic owners, admins and assistants", () => {
      for (const roles of [["CLINIC_OWNER"], ["CLINIC_ADMIN"], ["CLINICAL_ASSISTANT"], []]) {
        expect(canDecideApproval({ ...baseDecision, deciderRoles: roles })).toBe(false);
      }
    });

    it("refuses combined roles that are not a verified Doctor", () => {
      expect(
        canDecideApproval({
          ...baseDecision,
          deciderRoles: ["DOCTOR", "CLINIC_OWNER"],
          doctorVerification: "missing",
        }),
      ).toBe(false);
    });

    it("refuses expired or missing Doctor verification", () => {
      expect(canDecideApproval({ ...baseDecision, doctorVerification: "expired" })).toBe(false);
      expect(canDecideApproval({ ...baseDecision, doctorVerification: "missing" })).toBe(false);
    });

    it("refuses a verified Doctor from another clinic", () => {
      expect(canDecideApproval({ ...baseDecision, deciderClinicId: "clinic-beta" })).toBe(false);
    });

    it("refuses stale expected revisions", () => {
      expect(canDecideApproval({ ...baseDecision, expectedSourceRevision: 2 })).toBe(false);
      expect(canDecideApproval({ ...baseDecision, expectedSourceRevision: 4 })).toBe(false);
    });

    it("refuses anything that is not a submitted request", () => {
      for (const status of ["approved", "rejected", "amended", "superseded", "draft"]) {
        expect(canDecideApproval({ ...baseDecision, approvalStatus: status })).toBe(false);
      }
    });
  });

  describe("role and resource contracts", () => {
    it("exposes the Doctor-only decision role", () => {
      expect([...APPROVAL_DECISION_ROLES]).toEqual(["DOCTOR"]);
      expect(isDoctorAuthorizedDecider(["DOCTOR"])).toBe(true);
      expect(isDoctorAuthorizedDecider(["CLINIC_OWNER"])).toBe(false);
    });

    it("accepts only the canonical approval resource types", () => {
      expect([...APPROVAL_RESOURCE_TYPES]).toEqual([
        "graft_plan_version",
        "measurement_version",
        "hairline_design_version",
        "report_version",
        "surgery_final_assessment",
      ]);
      expect(isApprovableResourceType("graft_plan_version")).toBe(true);
      expect(isApprovableResourceType("ai_proposal")).toBe(false);
    });

    it("keeps idempotency families fixed and separate", () => {
      expect([...APPROVAL_IDEMPOTENCY_FAMILIES]).toEqual([
        "submit",
        "approve",
        "reject",
        "amend",
        "supersede",
      ]);
      expect(isApprovalIdempotencyFamily("submit")).toBe(true);
      expect(isApprovalIdempotencyFamily("decide")).toBe(false);
    });
  });

  describe("replay and notification gates", () => {
    it("flags an idempotency key migrating between approvals", () => {
      expect(
        isIdempotencyKeyReuse({
          storedResultResourceId: "approval-1",
          attemptedResourceId: "approval-2",
        }),
      ).toBe(true);
      expect(
        isIdempotencyKeyReuse({
          storedResultResourceId: "approval-1",
          attemptedResourceId: "approval-1",
        }),
      ).toBe(false);
    });

    it("eligibility of review notifications mirrors the database gate", () => {
      expect(isReviewNotificationEligible("submitted")).toBe(true);
      expect(isReviewNotificationEligible("approved")).toBe(false);
      expect(isReviewNotificationEligible("rejected")).toBe(false);
    });

    it("never lets an automated actor decide", () => {
      expect(isHumanDeciderOnly("user")).toBe(true);
      expect(isHumanDeciderOnly("system")).toBe(false);
      expect(isHumanDeciderOnly("ai_proposal")).toBe(false);
    });
  });
});
