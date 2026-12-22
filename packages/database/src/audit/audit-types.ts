import "server-only";

export const AUDIT_ACTIONS = [
  "approval.amended",
  "approval.approved",
  "approval.rejected",
  "approval.submitted",
  "approval.superseded",
  "audit.correct",
  "audit.create",
  "audit.read",
  "authority.cross_scope_denied",
  "authority.scope_change",
  "authorization.version_increment",
  "clinic.branding_conflict",
  "clinic.branding_update",
  "clinic.branding_view",
  "clinic.create",
  "clinic.inactivate",
  "clinic.onboarding_attest",
  "clinic.onboarding_blocked",
  "clinic.onboarding_ready",
  "clinic.onboarding_reopened",
  "clinic.read",
  "clinic.reactivate",
  "clinic.settings_conflict",
  "clinic.settings_update",
  "clinic.settings_view",
  "clinic.suspend",
  "hairline.version_created",
  "hairline.version_undone",
  "clinical_rule.registered",
  "clinical_rule.retired",
  "approval.material_change_detected",
  "approval.invalidation_overridden",
  "approval.pointer_updated",
  "approval.review_requested",
  "graft.plan_invalidated",
  "graft.plan_version_created",
  "presentation.manifest_created",
  "presentation.manifest_version_created",
  "presentation.session_created",
  "presentation.session_paired",
  "presentation.session_expired",
  "presentation.session_revoked",
  "report.created",
  "report.version_created",
  "report.approved",
  "report.content_built",
  "report.checklist_completed",
  "report.pdf_requested",
  "report.pdf_succeeded",
  "report.pdf_failed",
  "report.pdf_retried",
  "report.share_created",
  "report.share_downloaded",
  "report.share_revoked",
  "report.share_expired",
  "report.corrected",
  "report.superseded",
  "consultation.create",
  "consultation.concurrency_conflict",
  "consultation.doctor_assign",
  "consultation.doctor_reassign",
  "consultation.status_change",
  "doctor.verification.expired",
  "doctor.verification.pending",
  "doctor.verification.rejected",
  "doctor.verification.revoked",
  "doctor.verification.verified",
  "entitlement.override_granted",
  "entitlement.override_revoked",
  "invitation.accept",
  "invitation.create",
  "invitation.resend",
  "invitation.revoke",
  "measurement.candidates_invalidated",
  "measurement.submitted",
  "measurement.version_created",
  "surgery.episode_created",
  "surgery.episode_transitioned",
  "membership.create",
  "membership.deactivate",
  "membership.read",
  "membership.role_assign",
  "membership.role_remove",
  "patient.create",
  "patient.duplicate_override",
  "patient.duplicate_warning",
  "patient.registration_create",
  "patient.status_change",
  "plan.created",
  "plan.deactivated",
  "plan.updated",
  "platform.admin",
  "platform.backup_recorded",
  "platform.restore_drill_recorded",
  "platform.restore_requested",
  "role.assign",
  "role.remove",
  "session.create",
  "session.deny_inactive_user",
  "session.end",
  "session.expire_absolute",
  "session.expire_idle",
  "session.lock",
  "session.logout_after_lock",
  "session.reauthentication_failed",
  "session.revoke_authorization_change",
  "session.revoke_inactive_membership",
  "session.revoke_inactive_user",
  "session.revoke_other",
  "session.revoke_others",
  "session.unlock",
  "scan_session.complete",
  "scan_session.create",
  "scan_session.expire",
  "scan_session.pair",
  "scan_session.revoke",
  "scan_quality.retake_requested",
  "scan_quality.override_recorded",
  "scan_quality.analyzer_handoff_created",
  "scan_quality.validation_saved",
  "model.annotation_package_created",
  "model.landmark_saved",
  "model.curve_saved",
  "model.region_saved",
  "model.annotation_finalized",
  "model.annotation_superseded",
  "region.archive",
  "region.restore",
  "region.version_created",
  "reconstruction.manifest_created",
  "reconstruction.job_created",
  "reconstruction.job_claimed",
  "reconstruction.job_progressed",
  "reconstruction.job_succeeded",
  "reconstruction.job_failed",
  "reconstruction.job_retried",
  "reconstruction.job_cancelled",
  "reconstruction.input_accessed",
  "reconstruction.asset_normalized",
  "reconstruction.prepared_manifest_created",
  "reconstruction.preparation_failed",
  "reconstruction.execution_started",
  "reconstruction.artifact_recorded",
  "reconstruction.output_manifest_created",
  "reconstruction.execution_succeeded",
  "reconstruction.execution_failed",
  "storage_key.validate",
  "subscription.access_blocked",
  "subscription.access_granted",
  "subscription.access_reinstated",
  "subscription.access_suspended",
  "subscription.state_advanced",
  "subscription.webhook_processed",
  "subscription.webhook_rejected",
  "support.action_logged",
  "support.grant_approved",
  "support.grant_denied",
  "support.grant_expired",
  "support.grant_requested",
  "support.grant_revoked",
  "support.session_ended",
  "support.session_started",
  "system.migration",
  "usage.recorded",
  "planning.package_created",
  "planning.calculation_completed",
  "planning.assumptions_updated",
  "planning.finalized",
  "planning.superseded",
] as const;

export const AUDIT_ACTOR_TYPES = ["system", "user"] as const;

export const AUDIT_RESOURCE_TYPES = [
  "approval_request",
  "audit_event",
  "application_session",
  "clinic",
  "clinic_invitation",
  "clinic_membership",
  "clinic_membership_role",
  "backup_event",
  "clinic_backup_status",
  "clinic_restore_request",
  "clinic_subscription",
  "clinic_usage_daily",
  "consultation",
  "hairline_design",
  "hairline_design_version",
  "clinical_rule",
  "material_change_event",
  "invalidation_override",
  "approval_pointer",
  "consultation_assignment",
  "doctor_verification",
  "entitlement_override",
  "graft_plan",
  "graft_plan_version",
  "presentation_manifest",
  "presentation_manifest_version",
  "presentation_session",
  "presentation_session_event",
  "report",
  "report_version",
  "report_content_block",
  "report_pdf_job",
  "report_pdf_job_event",
  "report_share",
  "report_share_event",
  "report_correction",
  "measurement",
  "measurement_version",
  "patient",
  "review_notification",
  "payment_webhook_event",
  "platform_plan",
  "platform_user",
  "platform_user_role",
  "restore_drill",
  "scan_session",
  "scan_capture_quality_result",
  "scan_analyzer_handoff",
  "reconstruction_input_manifest",
  "reconstruction_job",
  "reconstruction_prepared_asset",
  "reconstruction_prepared_manifest",
  "reconstruction_artifact",
  "reconstruction_output_manifest",
  "region",
  "region_version",
  "scalp_region",
  "scalp_region_version",
  "storage_object_key",
  "subscription_event",
  "support_action_log",
  "support_activation",
  "support_grant",
  "support_grant_event",
  "system",
  "planning_package",
] as const;

export const AUDIT_OUTCOMES = ["denied", "failure", "success"] as const;

export const AUDIT_SOURCE_APPLICATIONS = ["database", "present", "scan", "system", "web"] as const;

export const AUDIT_METADATA_KEYS = [
  "action",
  "affected_count",
  "annotation_code",
  "annotation_kind",
  "annotation_package_id",
  "asset_id",
  "assigned_role",
  "capture_step",
  "changed_fields",
  "current_revision",
  "device_label",
  "duration_hours",
  "ended_activation_count",
  "engineer_platform_user_id",
  "error_code",
  "expected_revision",
  "expires_at",
  "geometry_revision",
  "grant_id",
  "model_package_id",
  "module_scope",
  "new_status",
  "new_version",
  "operation_code",
  "outcome_code",
  "override_reason_code",
  "package_state",
  "patient_id",
  "plan_code",
  "policy_decision_code",
  "previous_plan_code",
  "previous_status",
  "prior_quality_state",
  "quality_state",
  "reason",
  "reason_code",
  "removed_role",
  "result_revision",
  "revision",
  "route_family",
  "scan_session_id",
  "storage_object_class",
  "validator_version",
] as const;

export const AUDIT_METADATA_MAX_BYTES = 2048;

export const AUDIT_ERROR_CODES = [
  "AUDIT_ACTOR_CONTEXT_REQUIRED",
  "AUDIT_METADATA_TOO_LARGE",
  "AUDIT_TENANT_CONTEXT_REQUIRED",
  "AUDIT_WRITE_FAILED",
  "INVALID_AUDIT_ACTION",
  "INVALID_AUDIT_METADATA",
  "INVALID_AUDIT_OUTCOME",
  "INVALID_AUDIT_REQUEST_ID",
  "INVALID_AUDIT_RESOURCE",
  "INVALID_AUDIT_RESOURCE_ID",
  "INVALID_AUDIT_SOURCE_APPLICATION",
] as const;

export type AuditAction = (typeof AUDIT_ACTIONS)[number];
export type AuditActorType = (typeof AUDIT_ACTOR_TYPES)[number];
export type AuditResourceType = (typeof AUDIT_RESOURCE_TYPES)[number];
export type AuditOutcome = (typeof AUDIT_OUTCOMES)[number];
export type AuditSourceApplication = (typeof AUDIT_SOURCE_APPLICATIONS)[number];
export type AuditMetadataKey = (typeof AUDIT_METADATA_KEYS)[number];
export type AuditErrorCode = (typeof AUDIT_ERROR_CODES)[number];

export interface AuditMetadata {
  readonly action?: string;
  readonly affected_count?: number;
  readonly annotation_code?: string;
  readonly annotation_kind?: string;
  readonly annotation_package_id?: string;
  readonly asset_id?: string;
  readonly assigned_role?: string;
  readonly capture_step?: string;
  readonly changed_fields?: readonly string[];
  readonly current_revision?: number;
  readonly device_label?: string;
  readonly duration_hours?: number;
  readonly ended_activation_count?: number;
  readonly engineer_platform_user_id?: string;
  readonly error_code?: string;
  readonly expected_revision?: number;
  readonly expires_at?: string;
  readonly geometry_revision?: number;
  readonly grant_id?: string;
  readonly model_package_id?: string;
  readonly module_scope?: string;
  readonly new_status?: string;
  readonly new_version?: number;
  readonly operation_code?: string;
  readonly outcome_code?: string;
  readonly override_reason_code?: string;
  readonly package_state?: string;
  readonly patient_id?: string | null;
  readonly plan_code?: string;
  readonly policy_decision_code?: string;
  readonly previous_plan_code?: string;
  readonly previous_status?: string;
  readonly prior_quality_state?: string;
  readonly quality_state?: string;
  readonly reason?: string;
  readonly reason_code?: string;
  readonly removed_role?: string;
  readonly result_revision?: number;
  readonly revision?: number;
  readonly route_family?: string;
  readonly scan_session_id?: string;
  readonly storage_object_class?: string;
  readonly validator_version?: string;
}

export interface AuditEventInput {
  readonly action: AuditAction;
  readonly metadata?: AuditMetadata;
  readonly outcome: AuditOutcome;
  readonly reasonCode?: string;
  readonly requestId?: string;
  readonly resourceId?: string;
  readonly resourceType: AuditResourceType;
  readonly sourceApplication: AuditSourceApplication;
}

export interface AuditEventRecord {
  readonly action: AuditAction;
  readonly actorPlatformUserId: string | null;
  readonly actorType: AuditActorType;
  readonly clinicId: string | null;
  readonly id: string;
  readonly metadata: AuditMetadata;
  readonly occurredAt: string;
  readonly outcome: AuditOutcome;
  readonly requestId: string | null;
  readonly resourceId: string | null;
  readonly resourceType: AuditResourceType;
  readonly sourceApplication: AuditSourceApplication;
}
