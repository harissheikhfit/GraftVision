-- GraftVision migration
-- Task: ENTITLEMENT-001
-- Purpose: Add plan catalogue and clinic subscription state
-- Created UTC: 20260929240201
-- Category: SaaS platform billing state (Phase 22 entitlements)
-- Compatibility: Additive tables, functions, and one permission; create_application_session
--   is replaced to add a subscription gate for clinic-scoped sessions only.
-- Transaction and locks: Single transaction; row-level FOR UPDATE locks inside
--   subscription functions; no table-level locks beyond DDL.
-- Tenant and RLS impact: New tables have forced RLS with no ordinary policies and
--   are revoked from public/anon/authenticated. All writes go through SECURITY
--   DEFINER functions. The subscription gate runs inside create_application_session.
-- Data impact: Seeds three structural plans (NULL pricing). No backfill of
--   subscriptions: clinics without a subscription row are grandfathered (see below).
-- Verification: supabase/tests/database/entitlement_catalogue.test.sql (pgTAP, MacBook run).
-- Corrective plan: Forward-fix from the reviewed entitlement snapshot; historical
--   migrations remain unchanged.
-- graftvision:dangerous-sql-approved task=ENTITLEMENT-001
-- graftvision:dangerous-sql-reason Reviewed additive entitlement tables, platform-owner
--   permission grant, subscription state machine, webhook ingestion with idempotent
--   replay, owner access actions, and the clinic-scoped session gate.
-- graftvision:corrective-plan Forward-fix the entitlement boundary from a reviewed
--   snapshot; historical migrations remain unchanged.
--
-- ENTITLEMENT-001: plan catalogue and clinic subscription state.
--
-- Haris (platform owner) provisions clinic tenants. Clinic access is payment-gated:
-- monthly/quarterly/annual plans are ingested through provider-agnostic payment
-- webhooks, and the owner can manually grant / suspend / reinstate / block a
-- clinic. Subscription states: trial -> active -> grace -> suspended, plus
-- owner-only blocked (abuse). A cancelled provider subscription moves the clinic
-- to suspended, never to blocked.
--
-- NON-PAYMENT NEVER DELETES DATA. This migration and every function it defines
-- contain no DELETE path for clinic, patient, or clinical rows. Suspension only
-- gates new clinic-scoped sessions; retained data becomes accessible again on
-- reinstatement or payment. Blocked is reserved for owner-judged abuse and is
-- likewise non-destructive.
--
-- Rollout note (grandfathering): clinics that predate subscription enrollment
-- have no clinic_subscription row. require_active_clinic_access treats a missing
-- subscription row as "not yet enrolled" and allows session creation, so deploy
-- never locks out existing clinics before the owner grants access. Explicit
-- suspended / blocked statuses always deny. The newer entitlement limit checks
-- (ENTITLEMENT-002) fail closed on missing subscriptions instead.
--
-- Payment webhook payload shape (public.payment_webhook_event.payload):
--   {
--     "clinic_id": "<uuid>",
--     "event_type": "payment_succeeded" | "payment_failed" | "subscription_cancelled",
--     "period_start": "<timestamptz>",   -- required for payment_succeeded
--     "period_end": "<timestamptz>"       -- required for payment_succeeded
--   }
-- Malformed payloads raise PAYMENT_WEBHOOK_INVALID and never cause a transition.
-- Webhooks never unblock an owner-blocked clinic (PAYMENT_WEBHOOK_BLOCKED_CLINIC).
--
-- Entitlement policy is versioned and centrally controlled through the
-- clinical-rule registry (APPROVAL-004): controlled functions load the effective
-- `entitlement-v1` rule payload and fail closed with ENTITLEMENT_RULE_UNAVAILABLE
-- when no effective rule version exists. The rule cannot be seeded here because
-- register_clinical_rule requires a live platform-owner session. A platform
-- owner registers it after deploy with a payload shaped like:
--   {
--     "description": "Entitlement policy v1 (ENTITLEMENT-001).",
--     "resource_types": ["clinic_subscription"],
--     "material_fields": ["grace_period_days", "max_trial_days"],
--     "grace_period_days": 7,
--     "max_trial_days": 14
--   }
-- Later policy changes are new registry versions (register/retire), never edits
-- to applied migrations.
--
-- Add reviewed PostgreSQL SQL below. Never add credentials or real patient/clinic data.

-- ---------------------------------------------------------------------------
-- Platform permission for entitlement administration
-- ---------------------------------------------------------------------------

insert into public.permission_definition (permission_id)
values ('ADMIN-PERM-008')
on conflict (permission_id) do nothing;

insert into public.role_permission (role_code, permission_id)
values ('PLATFORM_OWNER', 'ADMIN-PERM-008')
on conflict do nothing;

create or replace function graftvision_private.is_platform_metadata_permission(candidate text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select candidate in (
    'TENANT-ACCESS-002', 'ADMIN-PERM-004', 'ADMIN-PERM-005',
    'ADMIN-PERM-006', 'ADMIN-PERM-007', 'ADMIN-PERM-008', 'AUDIT-PERM-001',
    'ROLE-010', 'EXPORT-PERM-002', 'SUPPORT-PERM-002', 'SUPPORT-PERM-003'
  );
$$;

-- ---------------------------------------------------------------------------
-- Audit vocabulary for entitlement operations
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed', 'ai_map.proposal_expired',
    'ai_map.proposal_submitted', 'ai_map.reconstruction_expired', 'ai_planning.decide', 'ai_planning.feedback',
    'ai_planning.import', 'ai_planning.proposal_superseded', 'ai_planning.propose', 'ai_planning.supersede',
    'ai_planning.version_pinned', 'approval.amended', 'approval.approved', 'approval.decided',
    'approval.invalidation_overridden', 'approval.material_change_detected', 'approval.pointer_updated', 'approval.rejected',
    'approval.requested', 'approval.review_requested', 'approval.submitted', 'approval.superseded',
    'audit.correct', 'audit.create', 'auth.login_failed', 'auth.login_succeeded',
    'auth.logout', 'auth.mfa_verified', 'auth.password_changed', 'auth.password_reset_completed',
    'auth.password_reset_requested', 'auth.session_revoked', 'auth.session_rotated', 'authority.cross_scope_denied',
    'authority.scope_change', 'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_updated', 'clinic.branding_view', 'clinic.create', 'clinic.created',
    'clinic.deactivated', 'clinic.inactivate', 'clinic.onboarding_attest', 'clinic.onboarding_blocked',
    'clinic.onboarding_ready', 'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.reactivated',
    'clinic.read', 'clinic.settings_conflict', 'clinic.settings_update', 'clinic.settings_updated',
    'clinic.settings_view', 'clinic.suspend', 'clinic.suspended', 'clinical_history.amendment_request',
    'clinical_history.doctor_review', 'clinical_history.material_amend', 'clinical_history.retract', 'clinical_history.submit_review',
    'clinical_history.supersede', 'clinical_history.version_create', 'clinical_rule.registered', 'clinical_rule.retired',
    'consultation.complete', 'consultation.concurrency_conflict', 'consultation.create', 'consultation.doctor_assign',
    'consultation.doctor_reassign', 'consultation.reopen', 'consultation.status_change', 'doctor.verification.expired',
    'doctor.verification.pending', 'doctor.verification.rejected', 'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create', 'doctor_private_note.retract', 'doctor_private_note.sensitive_read',
    'entitlement.override_granted', 'entitlement.override_revoked',
    'graft.plan_invalidated', 'graft.plan_version_created', 'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.candidates_invalidated', 'measurement.submitted', 'measurement.version_created', 'membership.create',
    'membership.deactivate', 'membership.reactivate', 'membership.read', 'membership.role_assign',
    'membership.role_remove', 'membership.suspend', 'patient.archive', 'patient.create',
    'patient.duplicate_override', 'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change', 'plan.created',
    'plan.deactivated', 'plan.updated', 'planning.finalized',
    'planning.invalidated', 'platform.admin', 'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create', 'presentation.manifest_created', 'presentation.manifest_version_created',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized', 'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed', 'reconstruction.job_cancelled', 'reconstruction.job_claimed',
    'reconstruction.job_created', 'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created', 'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created', 'report.approved', 'report.checklist_completed',
    'report.content_built', 'report.corrected', 'report.created', 'report.pdf_failed',
    'report.pdf_requested', 'report.pdf_retried', 'report.pdf_succeeded', 'report.share_created',
    'report.share_downloaded', 'report.share_expired', 'report.share_revoked', 'report.superseded',
    'report.version_created', 'role.assign', 'role.remove', 'scan.analyzer_handoff_claimed',
    'scan.analyzer_handoff_created', 'scan.analyzer_handoff_failed', 'scan.capture_completed', 'scan.capture_started',
    'scan.device_paired', 'scan.device_unpaired', 'scan.media_discarded', 'scan.media_replaced',
    'scan.media_uploaded', 'scan.pairing_claimed', 'scan.pairing_expired', 'scan.pairing_revoked',
    'scan.quality_assessed', 'scan.quality_overridden', 'scan.session_cancelled', 'scan.session_completed',
    'scan.session_created', 'scan_capture.asset_superseded', 'scan_capture.preview_accessed', 'scan_capture.upload_completed',
    'scan_quality.analyzer_handoff_created', 'scan_quality.override_recorded', 'scan_quality.retake_requested', 'scan_quality.validation_saved',
    'scan_session.complete', 'scan_session.create', 'scan_session.expire', 'scan_session.pair',
    'scan_session.revoke', 'scan_session.transition', 'session.create', 'session.created',
    'session.deny_inactive_user', 'session.end', 'session.expire_absolute', 'session.expire_idle',
    'session.expired', 'session.lock', 'session.logout_after_lock', 'session.reauthentication_failed',
    'session.revoke_authorization_change', 'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.revoked', 'session.unlock', 'shared_device.lock_acquired',
    'shared_device.lock_released', 'shared_device.lock_stolen', 'storage_key.validate', 'support.action_logged',
    'support.grant_approved', 'support.grant_denied', 'support.grant_expired', 'support.grant_requested',
    'support.grant_revoked', 'support.session_ended', 'support.session_started', 'subscription.access_blocked',
    'subscription.access_granted', 'subscription.access_reinstated', 'subscription.access_suspended', 'subscription.state_advanced',
    'subscription.webhook_processed', 'subscription.webhook_rejected', 'surgery.episode_created',
    'surgery.episode_transitioned', 'system.migration', 'usage.recorded', 'user.deactivate',
    'user.reactivate'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text)
  from public, anon, authenticated;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package', 'ai_planning_proposal', 'ai_planning_proposal_decision', 'ai_planning_proposal_import',
    'application_session', 'approval_pointer', 'approval_request', 'audit_event',
    'clinic', 'clinic_invitation', 'clinic_membership', 'clinic_membership_role',
    'clinic_subscription', 'clinic_usage_daily',
    'clinical_history', 'clinical_rule', 'consultation', 'consultation_assignment',
    'consultation_lifecycle_event', 'doctor_private_note', 'doctor_verification', 'entitlement_override',
    'graft_plan',
    'graft_plan_version', 'hairline_design', 'hairline_design_version', 'invalidation_override',
    'material_change_event', 'measurement', 'measurement_version', 'model_annotation_package',
    'patient', 'patient_privacy_acknowledgement', 'payment_provider_settings', 'payment_webhook_event',
    'platform_user',
    'platform_user_role', 'platform_plan', 'preliminary_assessment', 'preliminary_assessment_version',
    'presentation_manifest',
    'presentation_manifest_version', 'reconstruction_artifact', 'reconstruction_input_manifest', 'reconstruction_job',
    'reconstruction_output_manifest', 'reconstruction_prepared_asset', 'reconstruction_prepared_manifest', 'region',
    'region_version', 'report', 'report_builder_content', 'report_content_block',
    'report_correction', 'report_idempotency', 'report_pdf_job', 'report_pdf_job_event',
    'report_share', 'report_share_attempt', 'report_share_event', 'report_version',
    'review_notification', 'role_definition', 'scan_analyzer_handoff', 'scan_capture_asset',
    'scan_capture_quality_result', 'scan_quality_report', 'scan_quality_result', 'scan_session',
    'scan_session_participant', 'storage_key_policy', 'storage_object_key', 'support_action_log',
    'support_activation', 'support_grant', 'support_grant_event', 'subscription_event',
    'system',
    'system_setting', 'user'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Clinical-rule payload validator: allow entitlement policy resource types
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.validate_clinical_rule_payload(p_payload jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_field text;
begin
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return false;
  end if;
  if p_payload ->> 'description' is null
     or length(btrim(p_payload ->> 'description')) = 0
     or octet_length(convert_to(p_payload ->> 'description', 'UTF8')) > 2000 then
    return false;
  end if;
  if jsonb_typeof(p_payload -> 'resource_types') <> 'array'
     or jsonb_array_length(p_payload -> 'resource_types') = 0 then
    return false;
  end if;
  for v_field in
    select jsonb_array_elements_text(p_payload -> 'resource_types')
  loop
    if v_field not in (
      'graft_plan_version', 'measurement_version', 'hairline_design_version',
      'clinic_subscription', 'report', 'presentation_session', 'support_grant'
    ) then
      return false;
    end if;
  end loop;
  if jsonb_typeof(p_payload -> 'material_fields') <> 'array'
     or jsonb_array_length(p_payload -> 'material_fields') = 0 then
    return false;
  end if;
  for v_field in
    select jsonb_array_elements_text(p_payload -> 'material_fields')
  loop
    if length(btrim(v_field)) = 0 or octet_length(convert_to(v_field, 'UTF8')) > 120 then
      return false;
    end if;
  end loop;
  return true;
end;
$$;

revoke all on function graftvision_private.validate_clinical_rule_payload(jsonb)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Plan catalogue
-- ---------------------------------------------------------------------------

create table public.platform_plan (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z][a-z0-9-]{2,62}$'),
  name text not null check (char_length(name) between 1 and 120),
  billing_period text not null check (billing_period in ('monthly', 'quarterly', 'annual')),
  max_doctors integer not null check (max_doctors > 0),
  max_patients integer not null check (max_patients > 0),
  max_storage_bytes bigint not null check (max_storage_bytes > 0),
  max_consultations_per_month integer not null check (max_consultations_per_month > 0),
  price_minor_units bigint check (price_minor_units is null or price_minor_units >= 0),
  currency text check (currency is null or currency ~ '^[A-Z]{3}$'),
  is_active boolean not null default true,
  created_at timestamptz not null default timezone('utc', statement_timestamp()),
  updated_at timestamptz not null default timezone('utc', statement_timestamp())
);

comment on table public.platform_plan is
  'Structural plan catalogue (codes, billing periods, capacity limits). Pricing is a commercial decision recorded by the owner via platform_update_plan; NULL pricing means unset. Plans are never hard-deleted.';

alter table public.platform_plan enable row level security;
alter table public.platform_plan force row level security;
revoke all on table public.platform_plan from public, anon, authenticated;

-- Structural seeds: one plan per billing period. Limits are structural;
-- pricing is intentionally NULL until the owner records it.
insert into public.platform_plan
  (code, name, billing_period, max_doctors, max_patients, max_storage_bytes, max_consultations_per_month, price_minor_units, currency)
values
  ('starter-monthly', 'Starter', 'monthly', 2, 200, 10737418240, 100, null, null),
  ('growth-quarterly', 'Growth', 'quarterly', 5, 1000, 107374182400, 500, null, null),
  ('scale-annual', 'Scale', 'annual', 15, 5000, 1099511627776, 2500, null, null)
on conflict (code) do nothing;

-- ---------------------------------------------------------------------------
-- Clinic subscription state
-- ---------------------------------------------------------------------------

create table public.clinic_subscription (
  clinic_id uuid primary key
    references public.clinic (id) on update restrict on delete restrict,
  plan_id uuid not null
    references public.platform_plan (id) on update restrict on delete restrict,
  status text not null check (status in ('trial', 'active', 'grace', 'suspended', 'blocked')),
  trial_ends_at timestamptz,
  current_period_start timestamptz,
  current_period_end timestamptz,
  grace_until timestamptz,
  created_at timestamptz not null default timezone('utc', statement_timestamp()),
  updated_at timestamptz not null default timezone('utc', statement_timestamp())
);

comment on table public.clinic_subscription is
  'Payment-gated access state per clinic. Non-payment moves trial/active to grace then suspended; data is retained and inaccessible until resumed. blocked is owner-only (abuse). No delete path exists anywhere.';

alter table public.clinic_subscription enable row level security;
alter table public.clinic_subscription force row level security;
revoke all on table public.clinic_subscription from public, anon, authenticated;

create index clinic_subscription_status_idx on public.clinic_subscription (status);

-- ---------------------------------------------------------------------------
-- Payment webhook ingestion ledger
-- ---------------------------------------------------------------------------

create table public.payment_webhook_event (
  id uuid primary key default gen_random_uuid(),
  provider text not null check (char_length(provider) between 1 and 64),
  provider_event_id text not null check (char_length(provider_event_id) between 1 and 256),
  payload jsonb not null,
  received_at timestamptz not null default clock_timestamp(),
  processed_at timestamptz,
  processing_result text not null default 'pending'
    check (processing_result in ('pending', 'succeeded', 'duplicate', 'invalid_payload', 'rejected')),
  constraint payment_webhook_event_provider_unique unique (provider, provider_event_id)
);

comment on table public.payment_webhook_event is
  'Provider-agnostic payment webhook ledger. unique(provider, provider_event_id) gives idempotent ingestion; rows move pending -> succeeded/duplicate/invalid_payload/rejected.';

alter table public.payment_webhook_event enable row level security;
alter table public.payment_webhook_event force row level security;
revoke all on table public.payment_webhook_event from public, anon, authenticated;

create index payment_webhook_event_received_idx
  on public.payment_webhook_event (received_at desc);

-- ---------------------------------------------------------------------------
-- Immutable subscription history
-- ---------------------------------------------------------------------------

create table public.subscription_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic (id) on update restrict on delete restrict,
  previous_status text,
  new_status text not null check (new_status in ('trial', 'active', 'grace', 'suspended', 'blocked')),
  trigger text not null check (trigger in ('webhook', 'owner_action', 'system')),
  reason text not null check (char_length(reason) between 1 and 1000),
  webhook_event_id uuid references public.payment_webhook_event (id) on update restrict on delete restrict,
  occurred_at timestamptz not null default clock_timestamp()
);

comment on table public.subscription_event is
  'Immutable history of clinic subscription transitions. Written only by controlled entitlement procedures.';

alter table public.subscription_event enable row level security;
alter table public.subscription_event force row level security;
revoke all on table public.subscription_event from public, anon, authenticated;

create index subscription_event_clinic_occurred_idx
  on public.subscription_event (clinic_id, occurred_at desc);

create function graftvision_private.prevent_subscription_event_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '55000', message = 'SUBSCRIPTION_EVENT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.prevent_subscription_event_mutation()
  from public, anon, authenticated;

create trigger subscription_event_prevent_mutation
before update or delete on public.subscription_event
for each row execute function graftvision_private.prevent_subscription_event_mutation();

-- ---------------------------------------------------------------------------
-- Entitlement rule reader (fail closed)
-- ---------------------------------------------------------------------------

create function graftvision_private.read_entitlement_rule()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payload jsonb;
  v_grace_days integer;
  v_trial_days integer;
begin
  select payload into v_payload
  from public.clinical_rule
  where rule_key = 'entitlement-v1'
    and status = 'active'
    and effective_to is null;

  if not found then
    raise exception using errcode = '55000', message = 'ENTITLEMENT_RULE_UNAVAILABLE';
  end if;

  v_grace_days := (v_payload ->> 'grace_period_days')::integer;
  v_trial_days := (v_payload ->> 'max_trial_days')::integer;

  if v_grace_days is null or v_grace_days < 1 or v_grace_days > 90
    or v_trial_days is null or v_trial_days < 1 or v_trial_days > 90 then
    raise exception using errcode = '55000', message = 'ENTITLEMENT_RULE_INVALID';
  end if;

  return v_payload;
exception
  when invalid_text_representation then
    raise exception using errcode = '55000', message = 'ENTITLEMENT_RULE_INVALID';
end;
$$;

revoke all on function graftvision_private.read_entitlement_rule()
  from public, anon, authenticated;

comment on function graftvision_private.read_entitlement_rule() is
  'Loads the effective entitlement-v1 rule payload. Fails closed when the rule is absent or malformed.';

-- ---------------------------------------------------------------------------
-- Session access gate
-- ---------------------------------------------------------------------------

create function graftvision_private.require_active_clinic_access(p_clinic_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status text;
begin
  if p_clinic_id is null then
    raise exception using errcode = '22023', message = 'CLINIC_ACCESS_CLINIC_REQUIRED';
  end if;

  select status into v_status
  from public.clinic_subscription
  where clinic_id = p_clinic_id;

  if not found then
    -- Grandfathered: clinics enrolled before subscription provisioning keep
    -- working until the owner grants access (see migration header).
    return;
  end if;

  if v_status = 'suspended' then
    raise exception using errcode = '42501', message = 'CLINIC_ACCESS_SUSPENDED';
  end if;

  if v_status = 'blocked' then
    raise exception using errcode = '42501', message = 'CLINIC_ACCESS_BLOCKED';
  end if;

  if v_status not in ('trial', 'active', 'grace') then
    raise exception using errcode = '42501', message = 'ENTITLEMENT_SUBSCRIPTION_INACTIVE';
  end if;

  return;
end;
$$;

revoke all on function graftvision_private.require_active_clinic_access(uuid)
  from public, anon, authenticated;

comment on function graftvision_private.require_active_clinic_access(uuid) is
  'Payment gate for clinic-scoped sessions. Denies suspended/blocked clinics; trial/active/grace pass; unenrolled clinics are grandfathered.';

-- ---------------------------------------------------------------------------
-- Shared transition writer: subscription_event + audit_event
-- ---------------------------------------------------------------------------

create function graftvision_private.record_subscription_transition_event(
  p_clinic_id uuid,
  p_previous_status text,
  p_new_status text,
  p_trigger text,
  p_reason text,
  p_webhook_event_id uuid,
  p_actor_platform_user_id uuid,
  p_actor_type text,
  p_audit_action text,
  p_audit_reason_code text,
  p_request_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_new_status not in ('trial', 'active', 'grace', 'suspended', 'blocked') then
    raise exception using errcode = '22023', message = 'SUBSCRIPTION_STATUS_INVALID';
  end if;

  if p_trigger not in ('webhook', 'owner_action', 'system') then
    raise exception using errcode = '22023', message = 'SUBSCRIPTION_TRIGGER_INVALID';
  end if;

  if p_reason is null or btrim(p_reason) = '' or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'SUBSCRIPTION_REASON_REQUIRED';
  end if;

  if p_actor_type not in ('user', 'system') then
    raise exception using errcode = '22023', message = 'SUBSCRIPTION_ACTOR_INVALID';
  end if;

  if (p_actor_type = 'user' and p_actor_platform_user_id is null)
    or (p_actor_type = 'system' and p_actor_platform_user_id is not null) then
    raise exception using errcode = '22023', message = 'SUBSCRIPTION_ACTOR_MISMATCH';
  end if;

  insert into public.subscription_event (
    clinic_id, previous_status, new_status, trigger, reason, webhook_event_id
  )
  values (
    p_clinic_id, p_previous_status, p_new_status, p_trigger, p_reason, p_webhook_event_id
  );

  insert into public.audit_event (
    audit_scope, actor_platform_user_id, actor_type, action, resource_type,
    resource_id, outcome, reason_code, request_id, source_application, metadata
  )
  values (
    'platform', p_actor_platform_user_id, p_actor_type, p_audit_action,
    'clinic_subscription', p_clinic_id, 'success', p_audit_reason_code,
    p_request_id, 'database',
    jsonb_build_object('previous_status', p_previous_status, 'new_status', p_new_status)
  );
end;
$$;

revoke all on function graftvision_private.record_subscription_transition_event(
  uuid, text, text, text, text, uuid, uuid, text, text, text, uuid
) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Webhook ingestion: record_payment_webhook
-- ---------------------------------------------------------------------------

create function graftvision_private.record_payment_webhook(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_provider text,
  p_provider_event_id text,
  p_payload jsonb,
  p_idempotency_key uuid
)
returns table (webhook_event_id uuid, processed boolean, result text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_type text;
  v_actor_id uuid;
  v_event_id uuid;
  v_existing record;
  v_clinic_id uuid;
  v_event_type text;
  v_period_start timestamptz;
  v_period_end timestamptz;
  v_sub record;
  v_rule jsonb;
  v_grace_days integer;
  v_previous text;
  v_reason text;
begin
  -- Authority: live platform owner, or a system caller (both null) for the
  -- provider webhook handler / cron path.
  if p_session_id is null then
    if p_provider_identity_id is not null then
      raise exception using errcode = '42501', message = 'PAYMENT_WEBHOOK_IDENTITY_MISMATCH';
    end if;
    v_actor_type := 'system';
    v_actor_id := null;
  else
    if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
      raise exception using errcode = '42501', message = 'PAYMENT_WEBHOOK_IDENTITY_MISMATCH';
    end if;
    if not graftvision_private.has_platform_owner_admin_authority(
      p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
    ) then
      raise exception using errcode = '42501', message = 'PAYMENT_WEBHOOK_NOT_AUTHORIZED';
    end if;
    v_actor_type := 'user';
    v_actor_id := p_provider_identity_id;
  end if;

  if p_provider is null or btrim(p_provider) = '' or char_length(p_provider) > 64 then
    raise exception using errcode = '22023', message = 'PAYMENT_WEBHOOK_PROVIDER_INVALID';
  end if;

  if p_provider_event_id is null or btrim(p_provider_event_id) = ''
    or char_length(p_provider_event_id) > 256 then
    raise exception using errcode = '22023', message = 'PAYMENT_WEBHOOK_EVENT_ID_INVALID';
  end if;

  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception using errcode = '22023', message = 'PAYMENT_WEBHOOK_INVALID';
  end if;

  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  -- Idempotent ingestion: a replayed provider event returns the stored result
  -- without re-driving any transition.
  begin
    insert into public.payment_webhook_event (provider, provider_event_id, payload)
    values (btrim(p_provider), btrim(p_provider_event_id), p_payload)
    returning id into v_event_id;
  exception
    when unique_violation then
      select id, processing_result into v_existing
      from public.payment_webhook_event
      where provider = btrim(p_provider)
        and provider_event_id = btrim(p_provider_event_id);
      return query select v_existing.id, false, 'duplicate';
      return;
  end;

  -- Minimal payload interpretation; anything malformed fails closed.
  if p_payload ->> 'clinic_id' is null
    or (p_payload ->> 'clinic_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
    update public.payment_webhook_event
    set processed_at = clock_timestamp(), processing_result = 'invalid_payload'
    where id = v_event_id;
    raise exception using errcode = '22023', message = 'PAYMENT_WEBHOOK_INVALID';
  end if;
  v_clinic_id := (p_payload ->> 'clinic_id')::uuid;
  v_event_type := p_payload ->> 'event_type';

  if v_event_type is null
    or v_event_type not in ('payment_succeeded', 'payment_failed', 'subscription_cancelled') then
    update public.payment_webhook_event
    set processed_at = clock_timestamp(), processing_result = 'invalid_payload'
    where id = v_event_id;
    raise exception using errcode = '22023', message = 'PAYMENT_WEBHOOK_INVALID';
  end if;

  if v_event_type = 'payment_succeeded' then
    begin
      v_period_start := (p_payload ->> 'period_start')::timestamptz;
      v_period_end := (p_payload ->> 'period_end')::timestamptz;
    exception
      when others then
        v_period_start := null;
        v_period_end := null;
    end;
    if v_period_start is null or v_period_end is null or v_period_end <= v_period_start then
      update public.payment_webhook_event
      set processed_at = clock_timestamp(), processing_result = 'invalid_payload'
      where id = v_event_id;
      raise exception using errcode = '22023', message = 'PAYMENT_WEBHOOK_INVALID';
    end if;
  end if;

  select * into v_sub
  from public.clinic_subscription
  where clinic_id = v_clinic_id
  for update;

  if not found then
    update public.payment_webhook_event
    set processed_at = clock_timestamp(), processing_result = 'rejected'
    where id = v_event_id;
    insert into public.audit_event (
      audit_scope, actor_platform_user_id, actor_type, action, resource_type,
      resource_id, outcome, reason_code, request_id, source_application, metadata
    )
    values (
      'platform', v_actor_id, v_actor_type, 'subscription.webhook_rejected',
      'payment_webhook_event', v_event_id, 'failed', 'UNKNOWN_CLINIC',
      p_idempotency_key, 'database',
      jsonb_build_object('error_code', 'PAYMENT_WEBHOOK_UNKNOWN_CLINIC')
    );
    raise exception using errcode = '22023', message = 'PAYMENT_WEBHOOK_UNKNOWN_CLINIC';
  end if;

  -- Replay-before-state-rejection: an owner-blocked clinic is never unblocked
  -- by a payment event; the owner must reinstate it.
  if v_sub.status = 'blocked' then
    update public.payment_webhook_event
    set processed_at = clock_timestamp(), processing_result = 'rejected'
    where id = v_event_id;
    raise exception using errcode = '42501', message = 'PAYMENT_WEBHOOK_BLOCKED_CLINIC';
  end if;

  if v_event_type = 'payment_succeeded' then
    v_previous := v_sub.status;
    update public.clinic_subscription
    set status = 'active',
        current_period_start = v_period_start,
        current_period_end = v_period_end,
        trial_ends_at = null,
        grace_until = null,
        updated_at = timezone('utc', statement_timestamp())
    where clinic_id = v_clinic_id;

    v_reason := 'Provider payment succeeded; period extended to ' || v_period_end::text || '.';
    perform graftvision_private.record_subscription_transition_event(
      v_clinic_id, v_previous, 'active', 'webhook', v_reason, v_event_id,
      v_actor_id, v_actor_type, 'subscription.webhook_processed', 'PAYMENT_SUCCEEDED',
      p_idempotency_key
    );
  elsif v_event_type = 'payment_failed' then
    v_rule := graftvision_private.read_entitlement_rule();
    v_grace_days := (v_rule ->> 'grace_period_days')::integer;
    v_previous := v_sub.status;
    update public.clinic_subscription
    set status = 'grace',
        grace_until = clock_timestamp() + make_interval(days => v_grace_days),
        updated_at = timezone('utc', statement_timestamp())
    where clinic_id = v_clinic_id;

    v_reason := 'Provider payment failed; grace for ' || v_grace_days::text || ' days.';
    perform graftvision_private.record_subscription_transition_event(
      v_clinic_id, v_previous, 'grace', 'webhook', v_reason, v_event_id,
      v_actor_id, v_actor_type, 'subscription.webhook_processed', 'PAYMENT_FAILED',
      p_idempotency_key
    );
  else
    -- subscription_cancelled -> suspended. Data is retained; blocked stays
    -- owner-only for abuse.
    v_previous := v_sub.status;
    update public.clinic_subscription
    set status = 'suspended',
        grace_until = null,
        updated_at = timezone('utc', statement_timestamp())
    where clinic_id = v_clinic_id;

    v_reason := 'Provider subscription cancelled; data retained, access suspended.';
    perform graftvision_private.record_subscription_transition_event(
      v_clinic_id, v_previous, 'suspended', 'webhook', v_reason, v_event_id,
      v_actor_id, v_actor_type, 'subscription.webhook_processed', 'SUBSCRIPTION_CANCELLED',
      p_idempotency_key
    );
  end if;

  update public.payment_webhook_event
  set processed_at = clock_timestamp(), processing_result = 'succeeded'
  where id = v_event_id;

  return query select v_event_id, true, 'succeeded';
end;
$$;

revoke all on function graftvision_private.record_payment_webhook(
  uuid, uuid, text, text, jsonb, uuid
) from public, anon, authenticated;

comment on function graftvision_private.record_payment_webhook(uuid, uuid, text, text, jsonb, uuid) is
  'Idempotent provider-agnostic payment webhook ingestion. Drives trial/active/grace/suspended transitions; malformed payloads raise PAYMENT_WEBHOOK_INVALID; never unblocks owner-blocked clinics; never deletes data.';

-- ---------------------------------------------------------------------------
-- Owner access control: platform_set_clinic_access
-- ---------------------------------------------------------------------------

create function graftvision_private.platform_set_clinic_access(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_action text,
  p_reason text,
  p_plan_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sub record;
  v_plan record;
  v_rule jsonb;
  v_trial_days integer;
  v_previous text;
begin
  if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
    raise exception using errcode = '42501', message = 'CLINIC_ACCESS_IDENTITY_MISMATCH';
  end if;

  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  if p_action not in ('grant', 'suspend', 'reinstate', 'block') then
    raise exception using errcode = '22023', message = 'PLATFORM_ACCESS_ACTION_INVALID';
  end if;

  if p_reason is null or btrim(p_reason) = '' or char_length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'PLATFORM_ACCESS_REASON_REQUIRED';
  end if;

  if not exists (select 1 from public.clinic where id = p_clinic_id) then
    raise exception using errcode = '22023', message = 'CLINIC_NOT_FOUND';
  end if;

  select * into v_sub
  from public.clinic_subscription
  where clinic_id = p_clinic_id
  for update;

  if p_action = 'grant' then
    if found then
      raise exception using errcode = '22023', message = 'CLINIC_SUBSCRIPTION_EXISTS';
    end if;
    if p_plan_id is null then
      raise exception using errcode = '22023', message = 'CLINIC_ACCESS_PLAN_REQUIRED';
    end if;
    select * into v_plan from public.platform_plan where id = p_plan_id;
    if not found then
      raise exception using errcode = '22023', message = 'PLAN_NOT_FOUND';
    end if;
    if not v_plan.is_active then
      raise exception using errcode = '22023', message = 'PLAN_INACTIVE';
    end if;

    v_rule := graftvision_private.read_entitlement_rule();
    v_trial_days := (v_rule ->> 'max_trial_days')::integer;

    insert into public.clinic_subscription (
      clinic_id, plan_id, status, trial_ends_at,
      current_period_start, current_period_end
    )
    values (
      p_clinic_id, p_plan_id, 'trial',
      clock_timestamp() + make_interval(days => v_trial_days),
      clock_timestamp(),
      clock_timestamp() + make_interval(days => v_trial_days)
    );

    perform graftvision_private.record_subscription_transition_event(
      p_clinic_id, null, 'trial', 'owner_action', p_reason, null,
      p_provider_identity_id, 'user', 'subscription.access_granted', 'OWNER_GRANT', null
    );
  elsif p_action = 'suspend' then
    if not found or v_sub.status not in ('trial', 'active', 'grace') then
      raise exception using errcode = '22023', message = 'PLATFORM_ACCESS_TRANSITION_INVALID';
    end if;
    v_previous := v_sub.status;
    update public.clinic_subscription
    set status = 'suspended',
        updated_at = timezone('utc', statement_timestamp())
    where clinic_id = p_clinic_id;

    perform graftvision_private.record_subscription_transition_event(
      p_clinic_id, v_previous, 'suspended', 'owner_action', p_reason, null,
      p_provider_identity_id, 'user', 'subscription.access_suspended', 'OWNER_SUSPEND', null
    );
  elsif p_action = 'reinstate' then
    if not found or v_sub.status not in ('suspended', 'blocked') then
      raise exception using errcode = '22023', message = 'PLATFORM_ACCESS_TRANSITION_INVALID';
    end if;
    v_previous := v_sub.status;
    update public.clinic_subscription
    set status = 'active',
        grace_until = null,
        updated_at = timezone('utc', statement_timestamp())
    where clinic_id = p_clinic_id;

    perform graftvision_private.record_subscription_transition_event(
      p_clinic_id, v_previous, 'active', 'owner_action', p_reason, null,
      p_provider_identity_id, 'user', 'subscription.access_reinstated', 'OWNER_REINSTATE', null
    );
  else
    -- block: owner-only, abuse. Non-destructive like every other transition.
    if not found then
      raise exception using errcode = '22023', message = 'CLINIC_SUBSCRIPTION_NOT_FOUND';
    end if;
    if v_sub.status = 'blocked' then
      raise exception using errcode = '22023', message = 'PLATFORM_ACCESS_TRANSITION_INVALID';
    end if;
    v_previous := v_sub.status;
    update public.clinic_subscription
    set status = 'blocked',
        updated_at = timezone('utc', statement_timestamp())
    where clinic_id = p_clinic_id;

    perform graftvision_private.record_subscription_transition_event(
      p_clinic_id, v_previous, 'blocked', 'owner_action', p_reason, null,
      p_provider_identity_id, 'user', 'subscription.access_blocked', 'OWNER_BLOCK', null
    );
  end if;

  return true;
end;
$$;

revoke all on function graftvision_private.platform_set_clinic_access(
  uuid, uuid, uuid, text, text, uuid
) from public, anon, authenticated;

comment on function graftvision_private.platform_set_clinic_access(uuid, uuid, uuid, text, text, uuid) is
  'Platform-owner clinic access control: grant (trial), suspend, reinstate, block. Mandatory 1-1000 reason; every transition writes subscription_event + audit_event; no delete path.';

-- ---------------------------------------------------------------------------
-- Owner plan maintenance: platform_update_plan
-- ---------------------------------------------------------------------------

create function graftvision_private.platform_update_plan(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_plan_id uuid,
  p_name text,
  p_max_doctors integer,
  p_max_patients integer,
  p_max_storage_bytes bigint,
  p_max_consultations_per_month integer,
  p_price_minor_units bigint,
  p_currency text,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan record;
  v_action text;
begin
  if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PLAN_IDENTITY_MISMATCH';
  end if;

  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  select * into v_plan from public.platform_plan where id = p_plan_id for update;
  if not found then
    raise exception using errcode = '22023', message = 'PLAN_NOT_FOUND';
  end if;

  if p_name is null or btrim(p_name) = '' or char_length(p_name) > 120 then
    raise exception using errcode = '22023', message = 'PLAN_NAME_INVALID';
  end if;
  if p_max_doctors is null or p_max_doctors < 1
    or p_max_patients is null or p_max_patients < 1
    or p_max_storage_bytes is null or p_max_storage_bytes < 1
    or p_max_consultations_per_month is null or p_max_consultations_per_month < 1 then
    raise exception using errcode = '22023', message = 'PLAN_LIMITS_INVALID';
  end if;
  if p_price_minor_units is not null and p_price_minor_units < 0 then
    raise exception using errcode = '22023', message = 'PLAN_PRICE_INVALID';
  end if;
  if p_currency is not null and p_currency !~ '^[A-Z]{3}$' then
    raise exception using errcode = '22023', message = 'PLAN_CURRENCY_INVALID';
  end if;
  if p_is_active is null then
    raise exception using errcode = '22023', message = 'PLAN_ACTIVE_INVALID';
  end if;

  update public.platform_plan
  set name = btrim(p_name),
      max_doctors = p_max_doctors,
      max_patients = p_max_patients,
      max_storage_bytes = p_max_storage_bytes,
      max_consultations_per_month = p_max_consultations_per_month,
      price_minor_units = p_price_minor_units,
      currency = p_currency,
      is_active = p_is_active,
      updated_at = timezone('utc', statement_timestamp())
  where id = p_plan_id;

  -- Deactivating a plan blocks new assignments but never alters existing
  -- subscriptions: clinic_subscription rows keep referencing the plan.
  if v_plan.is_active and not p_is_active then
    v_action := 'plan.deactivated';
  else
    v_action := 'plan.updated';
  end if;

  insert into public.audit_event (
    audit_scope, actor_platform_user_id, actor_type, action, resource_type,
    resource_id, outcome, reason_code, source_application, metadata
  )
  values (
    'platform', p_provider_identity_id, 'user', v_action, 'platform_plan',
    p_plan_id, 'success', 'OWNER_PLAN_UPDATE', 'database',
    jsonb_build_object('operation_code', v_action)
  );

  return true;
end;
$$;

revoke all on function graftvision_private.platform_update_plan(
  uuid, uuid, uuid, text, integer, integer, bigint, integer, bigint, text, boolean
) from public, anon, authenticated;

comment on function graftvision_private.platform_update_plan(uuid, uuid, uuid, text, integer, integer, bigint, integer, bigint, text, boolean) is
  'Platform-owner plan maintenance. Deactivation blocks new assignments; existing subscriptions are never altered.';

-- ---------------------------------------------------------------------------
-- Sweeper: advance_subscription_states (owner or system/cron, idempotent)
-- ---------------------------------------------------------------------------

create function graftvision_private.advance_subscription_states(
  p_session_id uuid,
  p_provider_identity_id uuid
)
returns table (clinic_id uuid, previous_status text, new_status text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_type text;
  v_actor_id uuid;
  v_rule jsonb;
  v_grace_days integer;
  v_row record;
  v_now timestamptz := clock_timestamp();
begin
  if p_session_id is null then
    if p_provider_identity_id is not null then
      raise exception using errcode = '42501', message = 'SUBSCRIPTION_SWEEP_IDENTITY_MISMATCH';
    end if;
    v_actor_type := 'system';
    v_actor_id := null;
  else
    if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
      raise exception using errcode = '42501', message = 'SUBSCRIPTION_SWEEP_IDENTITY_MISMATCH';
    end if;
    if not graftvision_private.has_platform_owner_admin_authority(
      p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
    ) then
      raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
    end if;
    v_actor_type := 'user';
    v_actor_id := p_provider_identity_id;
  end if;

  v_rule := graftvision_private.read_entitlement_rule();
  v_grace_days := (v_rule ->> 'grace_period_days')::integer;

  for v_row in
    select s.clinic_id, s.status, s.trial_ends_at, s.grace_until
    from public.clinic_subscription s
    where (s.status = 'trial' and s.trial_ends_at is not null and s.trial_ends_at < v_now)
       or (s.status = 'grace' and s.grace_until is not null and s.grace_until < v_now)
    for update of s
  loop
    if v_row.status = 'trial' then
      update public.clinic_subscription s
      set status = 'grace',
          grace_until = v_now + make_interval(days => v_grace_days),
          updated_at = timezone('utc', statement_timestamp())
      where s.clinic_id = v_row.clinic_id;

      perform graftvision_private.record_subscription_transition_event(
        v_row.clinic_id, 'trial', 'grace', 'system',
        'Trial period ended; payment grace of ' || v_grace_days::text || ' days started.',
        null, v_actor_id, v_actor_type, 'subscription.state_advanced', 'TRIAL_EXPIRED', null
      );

      clinic_id := v_row.clinic_id;
      previous_status := 'trial';
      new_status := 'grace';
      return next;
    else
      update public.clinic_subscription s
      set status = 'suspended',
          updated_at = timezone('utc', statement_timestamp())
      where s.clinic_id = v_row.clinic_id;

      perform graftvision_private.record_subscription_transition_event(
        v_row.clinic_id, 'grace', 'suspended', 'system',
        'Grace period expired without payment; access suspended, data retained.',
        null, v_actor_id, v_actor_type, 'subscription.state_advanced', 'GRACE_EXPIRED', null
      );

      clinic_id := v_row.clinic_id;
      previous_status := 'grace';
      new_status := 'suspended';
      return next;
    end if;
  end loop;

  return;
end;
$$;

revoke all on function graftvision_private.advance_subscription_states(uuid, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.advance_subscription_states(uuid, uuid) is
  'Idempotent sweeper: expired trials enter grace, expired grace becomes suspended. Owner- or system-callable; never deletes data.';

-- ---------------------------------------------------------------------------
-- Owner read model: subscription summary (metadata only, no clinical content)
-- ---------------------------------------------------------------------------

create function graftvision_private.read_clinic_subscription_summary(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid
)
returns table (
  plan_code text,
  plan_name text,
  billing_period text,
  subscription_status text,
  trial_ends_at timestamptz,
  current_period_start timestamptz,
  current_period_end timestamptz,
  grace_until timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if graftvision_private.current_platform_user_id() is distinct from p_provider_identity_id then
    raise exception using errcode = '42501', message = 'SUBSCRIPTION_READ_IDENTITY_MISMATCH';
  end if;

  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-008'
  ) then
    raise exception using errcode = '42501', message = 'AUTH_PERMISSION_DENIED';
  end if;

  return query
  select p.code, p.name, p.billing_period, s.status,
         s.trial_ends_at, s.current_period_start, s.current_period_end, s.grace_until
  from public.clinic_subscription s
  join public.platform_plan p on p.id = s.plan_id
  where s.clinic_id = p_clinic_id;
end;
$$;

revoke all on function graftvision_private.read_clinic_subscription_summary(uuid, uuid, uuid)
  from public, anon, authenticated;

comment on function graftvision_private.read_clinic_subscription_summary(uuid, uuid, uuid) is
  'Platform-owner read model for the subscription panel: plan and period metadata only.';

-- ---------------------------------------------------------------------------
-- Wire the gate into session creation (clinic scope only)
-- ---------------------------------------------------------------------------

drop function graftvision_private.create_application_session(
  uuid, text, uuid, text, timestamptz, text, text
);

create function graftvision_private.create_application_session(
  p_platform_user_id uuid,
  p_authority_scope text,
  p_clinic_id uuid,
  p_provider_session_id text,
  p_absolute_expires_at timestamptz,
  p_device_label text,
  p_user_agent_hash text
)
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_session_id uuid;
  v_platform_version integer;
  v_clinic_version integer;
begin
  if p_authority_scope not in ('platform', 'clinic')
    or (p_authority_scope = 'platform' and p_clinic_id is not null)
    or (p_authority_scope = 'clinic' and p_clinic_id is null) then
    raise exception using errcode = '22023', message = 'INVALID_AUTHORITY_SCOPE';
  end if;

  select authorization_version into v_platform_version
  from public.platform_user
  where id = p_platform_user_id
    and status = 'active';

  if v_platform_version is null then
    raise exception using errcode = '28000', message = 'INVALID_OR_INACTIVE_PLATFORM_USER';
  end if;

  if p_authority_scope = 'platform' then
    if not exists (
      select 1
      from public.platform_user_role pur
      join public.role_definition rd on rd.role_code = pur.role_code
      where pur.platform_user_id = p_platform_user_id
        and rd.role_type = 'platform'
    ) then
      raise exception using errcode = '42501', message = 'ACTIVE_PLATFORM_ROLE_REQUIRED';
    end if;
  else
    select m.authorization_version into v_clinic_version
    from public.clinic_membership m
    join public.clinic c on c.id = m.clinic_id
    where m.platform_user_id = p_platform_user_id
      and m.clinic_id = p_clinic_id
      and m.membership_status = 'active'
      and c.status = 'active'
      and exists (
        select 1
        from public.clinic_membership_role cmr
        join public.role_definition rd on rd.role_code = cmr.role_code
        where cmr.clinic_membership_id = m.id
          and rd.role_type = 'clinic'
      );

    if v_clinic_version is null then
      raise exception using errcode = '28000', message = 'ACTIVE_CLINIC_ROLE_REQUIRED';
    end if;

    -- ENTITLEMENT-001: payment gate for clinic-scoped sessions. Suspended and
    -- blocked clinics cannot open new sessions; trial/active/grace can.
    perform graftvision_private.require_active_clinic_access(p_clinic_id);
  end if;

  insert into public.application_session (
    platform_user_id,
    authority_scope,
    clinic_id,
    provider_session_id,
    platform_authorization_version,
    clinic_authorization_version,
    absolute_expires_at,
    device_label,
    user_agent_hash
  )
  values (
    p_platform_user_id,
    p_authority_scope,
    p_clinic_id,
    p_provider_session_id::uuid,
    v_platform_version,
    v_clinic_version,
    p_absolute_expires_at,
    p_device_label,
    p_user_agent_hash
  )
  returning id into v_session_id;

  return v_session_id;
end;
$$;

revoke all on function graftvision_private.create_application_session(
  uuid, text, uuid, text, timestamptz, text, text
) from public, anon, authenticated;

comment on function graftvision_private.create_application_session(uuid, text, uuid, text, timestamptz, text, text) is
  'Application session creation. Clinic-scoped sessions additionally require subscription access (trial/active/grace); suspended/blocked clinics are denied.';
