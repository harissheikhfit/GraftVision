-- PRESENT-002: temporary presentation sessions and realtime control.
--
-- task: present-002
--
-- A presentation_session is a time-boxed, read-mostly display session for
-- ONE approved presentation manifest (PRESENT-001). The session projects
-- the manifest's already-approved, doctor-authored content to a paired
-- patient display; a session NEVER authors, edits, or infers clinical
-- content. Control events carry only read-only pointers (slide_index,
-- manifest_item_display_order) into the pinned approved manifest version.
--
-- Realtime transport boundary: the live realtime transport (SCAN-004) is
-- NOT built and nothing here depends on it. This migration provides only
-- the session-scoped event outbox (public.presentation_session_event with
-- monotonic per-session sequence numbers) that the future transport will
-- consume; acknowledge_presentation_session marks how far the paired
-- display has consumed the log.
--
-- Pairing: the raw pairing token is generated and hashed (SHA-256) at the
-- application boundary; only the 64-hex hash is stored here, never the raw
-- token. Pairing itself is doctor-authorized plus token-hash proof.
--
-- Expiry: sessions auto-expire. The TTL and pairing window come from the
-- effective version of the clinical rule key 'presentation.session_limits'
-- (registered by a platform owner via
-- graftvision_private.register_clinical_rule, never hard-coded here).
-- Creation FAILS CLOSED with PRESENTATION_SESSION_RULE_MISSING until a
-- platform owner registers the rule.
--
-- Runbook (platform owner, one-time per registry change):
--   select * from graftvision_private.register_clinical_rule(
--     <platform_session_id>, <platform_owner_user_id>,
--     'presentation.session_limits',
--     '{"description":"Patient display session limits: how long a paired
--        presentation display may stay live and how long the pairing token
--        stays redeemable.",
--        "resource_types":["presentation_session"],
--        "material_fields":["session_ttl_seconds","pairing_window_seconds"],
--        "session_ttl_seconds":3600,
--        "pairing_window_seconds":300}'::jsonb,
--     <idempotency_key>);
-- NOTE: the task's example key 'presentation-session-limits-v1' cannot be
-- used verbatim: rule keys must match ^[a-z0-9_.]{3,80}$ (no hyphens), and
-- versioning is carried by the registry's version column, not the key.
--
-- One active session per manifest: enforced by a partial unique index on
-- (clinic_id, presentation_manifest_id) for statuses created/paired, with
-- PRESENTATION_SESSION_ALREADY_ACTIVE as the friendly error.
--
-- Conditions from Dr Sheraz's signed clinical approval (2026-09-29):
--   (1) Session content is clinician-approved manifest data only: sessions
--       pin the manifest's current approved version and control events may
--       reference only items inside it; nothing here creates, edits, or
--       infers clinical content, and control payloads are structurally
--       distinct from any AI/system suggestion (no model/suggestion
--       identifiers anywhere in this domain).
--   (2) Session limits and expiry rules are versioned in the clinical_rule
--       registry (register_clinical_rule), never hard-coded; the payload
--       validator is superseded below to admit the presentation_session
--       resource type.
--   (3) Full audit trail: presentation.session_created,
--       presentation.session_paired, presentation.session_expired, and
--       presentation.session_revoked are registered in the audit catalog;
--       control/acknowledge steps are recorded in the session event log.
--   (4) Create/pair/control/acknowledge/expire/revoke are Doctor-only
--       formal control actions; revoke requires a mandatory clinical
--       reason; there is no autonomous system judgment (the expiry sweep
--       is doctor-triggered and only transitions sessions past the
--       rule-defined TTL).
--   (5) Synthetic fixtures only; no clinical-validity claims.
--
-- Task: PRESENT-002
-- graftvision:dangerous-sql-approved task=PRESENT-002
-- graftvision:dangerous-sql-reason Controlled presentation session lifecycle
--   (create/pair/control/acknowledge/expire/revoke) with verified Doctor
--   authority, hash-only pairing tokens, rule-driven TTL, monotonic
--   session-scoped event outbox, per-manifest active-session uniqueness,
--   idempotency, tenant-scoped sources, and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Session events are append-only; sessions transition forward only.

create table public.presentation_session (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  presentation_manifest_id uuid not null,
  presentation_manifest_version_id uuid not null,
  created_by uuid not null references public.platform_user(id),
  status text not null check (status in ('created', 'paired', 'revoked', 'expired')),
  pairing_token_hash text not null check (pairing_token_hash ~ '^[a-f0-9]{64}$'),
  display_label text not null check (display_label <> '' and length(display_label) <= 80),
  last_sequence bigint not null default 0 check (last_sequence >= 0),
  acknowledged_sequence bigint not null default 0 check (acknowledged_sequence >= 0),
  paired_at timestamptz,
  paired_display_identifier text check (paired_display_identifier is null or length(paired_display_identifier) <= 120),
  revocation_reason text,
  expires_at timestamptz not null,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique (clinic_id, id),
  foreign key (clinic_id, presentation_manifest_id) references public.presentation_manifest(clinic_id, id),
  foreign key (clinic_id, presentation_manifest_version_id) references public.presentation_manifest_version(clinic_id, id)
);

create table public.presentation_session_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  presentation_session_id uuid not null,
  sequence_number bigint not null check (sequence_number > 0),
  event_type text not null check (event_type in ('created', 'paired', 'control', 'acknowledged', 'expired', 'revoked')),
  payload jsonb not null default '{}'::jsonb,
  created_by uuid references public.platform_user(id),
  occurred_at timestamptz not null default clock_timestamp(),
  unique (clinic_id, id),
  unique (presentation_session_id, sequence_number),
  foreign key (clinic_id, presentation_session_id) references public.presentation_session(clinic_id, id)
);

create table public.presentation_session_idempotency (
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in ('create', 'pair', 'control', 'acknowledge', 'revoke')),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_session_id uuid not null,
  result_sequence bigint,
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

create unique index presentation_session_one_active_per_manifest_idx
  on public.presentation_session (clinic_id, presentation_manifest_id)
  where status in ('created', 'paired');

create index presentation_session_context_idx
  on public.presentation_session(clinic_id, presentation_manifest_id, status);
create index presentation_session_event_session_idx
  on public.presentation_session_event(presentation_session_id, sequence_number);
create index presentation_session_event_outbox_idx
  on public.presentation_session_event(clinic_id, presentation_session_id, sequence_number)
  where event_type in ('created', 'paired', 'control');

alter table public.presentation_session enable row level security;
alter table public.presentation_session force row level security;
alter table public.presentation_session_event enable row level security;
alter table public.presentation_session_event force row level security;
alter table public.presentation_session_idempotency enable row level security;
alter table public.presentation_session_idempotency force row level security;
revoke all on public.presentation_session, public.presentation_session_event, public.presentation_session_idempotency
  from public, anon, authenticated;

create trigger presentation_session_controlled
  before insert or update or delete on public.presentation_session
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger presentation_session_event_controlled
  before insert or update or delete on public.presentation_session_event
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger presentation_session_idempotency_controlled
  before insert or update or delete on public.presentation_session_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + PRESENT-002 entries).
-- Superset of the PRESENT-001 catalog (which itself carries the APPROVAL-003
-- and GRAFT-001 entries); adds presentation.session_created,
-- presentation.session_paired, presentation.session_revoked,
-- presentation.session_expired, plus the presentation_session and
-- presentation_session_event resource types. No existing function or table
-- is otherwise modified.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed',
    'ai_map.proposal_created', 'ai_map.proposal_failed', 'ai_map.proposal_imported',
    'ai_planning.decide', 'ai_planning.feedback', 'ai_planning.import', 'ai_planning.propose',
    'ai_planning.supersede', 'approval.amended', 'approval.approved',
    'approval.invalidation_overridden', 'approval.material_change_detected',
    'approval.pointer_updated', 'approval.rejected', 'approval.review_requested',
    'approval.submitted', 'approval.superseded', 'audit.correct', 'audit.create',
    'authority.cross_scope_denied', 'authority.scope_change', 'authorization.version_increment',
    'clinic.branding_conflict', 'clinic.branding_update', 'clinic.branding_view', 'clinic.create',
    'clinic.inactivate', 'clinic.onboarding_attest', 'clinic.onboarding_blocked',
    'clinic.onboarding_ready', 'clinic.onboarding_reopened', 'clinic.reactivate', 'clinic.read',
    'clinic.settings_conflict', 'clinic.settings_update', 'clinic.settings_view', 'clinic.suspend',
    'clinical_history.amendment_request', 'clinical_history.doctor_review',
    'clinical_history.material_amend', 'clinical_history.retract',
    'clinical_history.submit_review', 'clinical_history.supersede',
    'clinical_history.version_create', 'clinical_rule.registered', 'clinical_rule.retired',
    'consultation.complete', 'consultation.concurrency_conflict', 'consultation.create',
    'consultation.doctor_assign', 'consultation.doctor_reassign', 'consultation.reopen',
    'consultation.status_change', 'doctor.verification.expired', 'doctor.verification.pending',
    'doctor.verification.rejected', 'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create', 'doctor_private_note.retract',
    'doctor_private_note.sensitive_read', 'graft.plan_invalidated', 'graft.plan_version_created',
    'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.version_created', 'membership.create', 'membership.deactivate',
    'membership.reactivate', 'membership.read', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change',
    'planning.finalized', 'planning.invalidated', 'platform.admin',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create',
    'presentation.manifest_created', 'presentation.manifest_version_created',
    'presentation.session_created', 'presentation.session_expired',
    'presentation.session_paired', 'presentation.session_revoked',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed', 'reconstruction.job_created',
    'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_succeeded',
    'reconstruction.manifest_created',
    'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created', 'role.assign',
    'role.remove', 'scan_capture.asset_superseded', 'scan_capture.preview_accessed',
    'scan_capture.upload_completed', 'scan_quality.analyzer_handoff_created',
    'scan_quality.override_recorded', 'scan_quality.retake_requested',
    'scan_quality.validation_saved', 'scan_session.complete', 'scan_session.create',
    'scan_session.expire', 'scan_session.pair', 'scan_session.revoke', 'scan_session.transition',
    'session.create', 'session.deny_inactive_user', 'session.end', 'session.expire_absolute',
    'session.expire_idle', 'session.lock', 'session.logout_after_lock',
    'session.reauthentication_failed', 'session.revoke_authorization_change',
    'session.revoke_inactive_membership', 'session.revoke_inactive_user', 'session.revoke_other',
    'session.revoke_others', 'session.unlock', 'storage_key.validate', 'system.migration',
    'user.deactivate', 'user.reactivate'
  );
$$;

create or replace function graftvision_private.is_valid_audit_resource_type(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map_proposal_package', 'ai_planning_proposal', 'ai_planning_proposal_decision',
    'ai_planning_proposal_import', 'application_session', 'approval_pointer', 'approval_request',
    'audit_event', 'clinic', 'clinic_invitation', 'clinic_membership', 'clinic_membership_role',
    'clinical_history', 'clinical_rule', 'consultation', 'consultation_assignment',
    'consultation_lifecycle_event', 'doctor_private_note', 'doctor_verification',
    'graft_plan', 'graft_plan_version', 'hairline_design', 'hairline_design_version',
    'invalidation_override', 'material_change_event', 'measurement', 'measurement_version',
    'model_annotation_package', 'patient', 'patient_privacy_acknowledgement', 'platform_user',
    'platform_user_role', 'preliminary_assessment', 'presentation_manifest',
    'presentation_manifest_version', 'presentation_session', 'presentation_session_event',
    'reconstruction_artifact', 'reconstruction_input_manifest',
    'reconstruction_job', 'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'review_notification', 'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Clinical-rule payload validator (superset for PRESENT-002).
-- Identical to the APPROVAL-004 validator except the resource_types
-- allowlist additionally admits 'presentation_session', so the session
-- limits rule ('presentation.session_limits') can be registered through the
-- existing register_clinical_rule function instead of hard-coding limits.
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
    if v_field not in ('graft_plan_version', 'measurement_version', 'hairline_design_version', 'presentation_session') then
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
-- Session-control limits: resolved from the effective clinical rule, never
-- hard-coded. Creation fails closed until a platform owner registers
-- 'presentation.session_limits' via register_clinical_rule.
-- ---------------------------------------------------------------------------

create function graftvision_private.presentation_session_limits()
returns table (session_ttl_seconds integer, pairing_window_seconds integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payload jsonb;
  v_ttl integer;
  v_window integer;
begin
  select payload into v_payload
  from public.clinical_rule
  where rule_key = 'presentation.session_limits'
    and status = 'active'
    and effective_to is null;

  if not found then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_RULE_MISSING';
  end if;

  begin
    v_ttl := (v_payload ->> 'session_ttl_seconds')::integer;
    v_window := (v_payload ->> 'pairing_window_seconds')::integer;
  exception when others then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_RULE_INVALID';
  end;

  if v_ttl is null or v_ttl <= 0 or v_ttl > 86400
     or v_window is null or v_window <= 0 or v_window > v_ttl then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_RULE_INVALID';
  end if;

  return query select v_ttl, v_window;
end;
$$;

revoke all on function graftvision_private.presentation_session_limits()
from public, anon, authenticated;

-- Append-only session event with the next monotonic sequence number. The
-- (presentation_session_id, sequence_number) unique index is the backstop
-- against concurrent appends; the session row is locked first.
create function graftvision_private.append_presentation_session_event(
  p_clinic_id uuid,
  p_presentation_session_id uuid,
  p_event_type text,
  p_payload jsonb,
  p_actor_platform_user_id uuid
) returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_next bigint;
begin
  select last_sequence + 1 into strict v_next
  from public.presentation_session
  where clinic_id = p_clinic_id and id = p_presentation_session_id
  for update;

  insert into public.presentation_session_event (
    clinic_id, presentation_session_id, sequence_number, event_type, payload, created_by
  )
  values (
    p_clinic_id, p_presentation_session_id, v_next, p_event_type,
    coalesce(p_payload, '{}'::jsonb), p_actor_platform_user_id
  );

  update public.presentation_session
  set last_sequence = v_next, updated_at = clock_timestamp()
  where clinic_id = p_clinic_id and id = p_presentation_session_id;

  return v_next;
end;
$$;

revoke all on function graftvision_private.append_presentation_session_event(uuid, uuid, text, jsonb, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- create_presentation_session: Doctor-only. Pins the manifest's current
-- approved version; one active session per manifest.
-- ---------------------------------------------------------------------------

create function graftvision_private.create_presentation_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_manifest_id uuid,
  p_display_label text,
  p_pairing_token_hash text,
  p_idempotency_key uuid
) returns table (session_id uuid, status text, expires_at timestamptz, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_manifest public.presentation_manifest%rowtype;
  v_limits record;
  v_expires_at timestamptz;
  v_existing public.presentation_session_idempotency%rowtype;
  v_hash text;
  v_session_id uuid;
begin
  select * into v_manifest
  from public.presentation_manifest
  where id = p_manifest_id;
  if not found then
    raise exception using errcode = '02000', message = 'PRESENTATION_SESSION_MANIFEST_UNKNOWN';
  end if;

  select platform_user_id into strict v_context
  from graftvision_private.assert_presentation_doctor_authority(p_session_id, v_manifest.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_display_label is null or p_display_label = '' or length(p_display_label) > 80 then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;
  if p_pairing_token_hash is null or p_pairing_token_hash !~ '^[a-f0-9]{64}$' then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;

  if v_manifest.current_version_id is null then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_MANIFEST_NOT_READY';
  end if;

  select * into strict v_limits from graftvision_private.presentation_session_limits();
  v_expires_at := clock_timestamp() + make_interval(secs => v_limits.session_ttl_seconds);

  v_hash := encode(extensions.digest(concat_ws(':',
    p_manifest_id::text, p_display_label, p_pairing_token_hash), 'sha256'), 'hex');

  select * into v_existing
  from public.presentation_session_idempotency
  where clinic_id = v_manifest.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'create'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'PRESENTATION_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select s.id, s.status, s.expires_at, false
      from public.presentation_session s
      where s.id = v_existing.result_session_id;
    return;
  end if;

  if exists (
    select 1 from public.presentation_session
    where clinic_id = v_manifest.clinic_id
      and presentation_manifest_id = v_manifest.id
      and status in ('created', 'paired')
  ) then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_ALREADY_ACTIVE';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  begin
    insert into public.presentation_session (
      clinic_id, presentation_manifest_id, presentation_manifest_version_id,
      created_by, status, pairing_token_hash, display_label, expires_at
    )
    values (
      v_manifest.clinic_id, v_manifest.id, v_manifest.current_version_id,
      v_context.platform_user_id, 'created', p_pairing_token_hash, p_display_label, v_expires_at
    )
    returning id into v_session_id;
  exception when unique_violation then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_ALREADY_ACTIVE';
  end;

  perform graftvision_private.append_presentation_session_event(
    v_manifest.clinic_id, v_session_id, 'created',
    jsonb_build_object(
      'manifest_id', v_manifest.id,
      'manifest_version_id', v_manifest.current_version_id,
      'display_label', p_display_label,
      'approved_content_only', true
    ),
    v_context.platform_user_id
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_manifest.clinic_id, v_context.platform_user_id, 'user',
    'presentation.session_created', 'presentation_session', v_session_id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'manifest_id', v_manifest.id,
      'manifest_version_id', v_manifest.current_version_id,
      'display_label', p_display_label,
      'expires_at', v_expires_at,
      'approved_content_only', true
    )
  );

  insert into public.presentation_session_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_session_id
  )
  values (
    v_manifest.clinic_id, v_context.platform_user_id, 'create', p_idempotency_key,
    v_hash, v_session_id
  );

  return query select v_session_id, 'created'::text, v_expires_at, true;
end;
$$;

revoke all on function graftvision_private.create_presentation_session(uuid, uuid, uuid, text, text, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- pair_presentation_session: Doctor-only + pairing-token-hash proof. The raw
-- token never leaves the application boundary; only its hash is compared.
-- ---------------------------------------------------------------------------

create function graftvision_private.pair_presentation_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_presentation_session_id uuid,
  p_pairing_token_hash text,
  p_display_identifier text,
  p_idempotency_key uuid
) returns table (session_id uuid, status text, paired_at timestamptz, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_psession public.presentation_session%rowtype;
  v_limits record;
  v_existing public.presentation_session_idempotency%rowtype;
  v_hash text;
  v_seq bigint;
  v_paired_at timestamptz;
begin
  select * into v_psession
  from public.presentation_session
  where id = p_presentation_session_id;
  if not found then
    raise exception using errcode = '02000', message = 'PRESENTATION_SESSION_UNKNOWN';
  end if;

  select platform_user_id into strict v_context
  from graftvision_private.assert_presentation_doctor_authority(p_session_id, v_psession.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_pairing_token_hash is null or p_pairing_token_hash !~ '^[a-f0-9]{64}$' then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;
  if p_display_identifier is not null
     and (p_display_identifier = '' or length(p_display_identifier) > 120) then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_presentation_session_id::text, p_pairing_token_hash,
    coalesce(p_display_identifier, '')), 'sha256'), 'hex');

  select * into v_existing
  from public.presentation_session_idempotency
  where clinic_id = v_psession.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'pair'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'PRESENTATION_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select s.id, s.status, s.paired_at, false
      from public.presentation_session s
      where s.id = v_existing.result_session_id;
    return;
  end if;

  if v_psession.status <> 'created' then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_NOT_ACTIVE';
  end if;
  if v_psession.pairing_token_hash <> p_pairing_token_hash then
    raise exception using errcode = '42501', message = 'PRESENTATION_PAIRING_DENIED';
  end if;

  select * into strict v_limits from graftvision_private.presentation_session_limits();
  if clock_timestamp() > v_psession.created_at + make_interval(secs => v_limits.pairing_window_seconds) then
    raise exception using errcode = '40001', message = 'PRESENTATION_PAIRING_DENIED';
  end if;
  if clock_timestamp() >= v_psession.expires_at then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_EXPIRED';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  v_paired_at := clock_timestamp();
  update public.presentation_session
  set status = 'paired',
      paired_at = v_paired_at,
      paired_display_identifier = p_display_identifier,
      updated_at = v_paired_at
  where id = v_psession.id;

  v_seq := graftvision_private.append_presentation_session_event(
    v_psession.clinic_id, v_psession.id, 'paired',
    jsonb_build_object(
      'display_identifier', p_display_identifier,
      'approved_content_only', true
    ),
    v_context.platform_user_id
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_psession.clinic_id, v_context.platform_user_id, 'user',
    'presentation.session_paired', 'presentation_session', v_psession.id, 'success',
    p_idempotency_key, 'present',
    jsonb_build_object(
      'manifest_id', v_psession.presentation_manifest_id,
      'manifest_version_id', v_psession.presentation_manifest_version_id,
      'display_identifier', p_display_identifier
    )
  );

  insert into public.presentation_session_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_session_id, result_sequence
  )
  values (
    v_psession.clinic_id, v_context.platform_user_id, 'pair', p_idempotency_key,
    v_hash, v_psession.id, v_seq
  );

  return query select v_psession.id, 'paired'::text, v_paired_at, true;
end;
$$;

revoke all on function graftvision_private.pair_presentation_session(uuid, uuid, uuid, text, text, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- control_presentation_session: Doctor-only display control. The payload may
-- reference ONLY already-approved manifest content (slide_index and/or
-- manifest_item_display_order within the pinned version); it can never
-- carry new, edited, or inferred clinical content.
-- ---------------------------------------------------------------------------

create function graftvision_private.control_presentation_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_presentation_session_id uuid,
  p_control jsonb,
  p_idempotency_key uuid
) returns table (session_id uuid, sequence_number bigint, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_psession public.presentation_session%rowtype;
  v_item_count integer;
  v_existing public.presentation_session_idempotency%rowtype;
  v_hash text;
  v_seq bigint;
  v_key text;
  v_slide integer;
  v_order integer;
begin
  select * into v_psession
  from public.presentation_session
  where id = p_presentation_session_id
  for update;
  if not found then
    raise exception using errcode = '02000', message = 'PRESENTATION_SESSION_UNKNOWN';
  end if;

  select platform_user_id into strict v_context
  from graftvision_private.assert_presentation_doctor_authority(p_session_id, v_psession.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_control is null or jsonb_typeof(p_control) <> 'object' then
    raise exception using errcode = '22023', message = 'PRESENTATION_CONTROL_INVALID';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;

  for v_key in select jsonb_object_keys(p_control) loop
    if v_key not in ('slide_index', 'manifest_item_display_order') then
      raise exception using errcode = '22023', message = 'PRESENTATION_CONTROL_INVALID';
    end if;
  end loop;
  if not (p_control ? 'slide_index') and not (p_control ? 'manifest_item_display_order') then
    raise exception using errcode = '22023', message = 'PRESENTATION_CONTROL_INVALID';
  end if;

  begin
    if p_control ? 'slide_index' then
      v_slide := (p_control ->> 'slide_index')::integer;
      if v_slide is null or v_slide < 0 then
        raise exception using errcode = '22023', message = 'PRESENTATION_CONTROL_INVALID';
      end if;
    end if;
    if p_control ? 'manifest_item_display_order' then
      v_order := (p_control ->> 'manifest_item_display_order')::integer;
      if v_order is null or v_order < 0 then
        raise exception using errcode = '22023', message = 'PRESENTATION_CONTROL_INVALID';
      end if;
    end if;
  exception when others then
    raise exception using errcode = '22023', message = 'PRESENTATION_CONTROL_INVALID';
  end;

  -- manifest_item_display_order must point at an item inside the pinned,
  -- already-approved manifest version: read-only pointer, never new content.
  if v_order is not null then
    select jsonb_array_length(items) into strict v_item_count
    from public.presentation_manifest_version
    where id = v_psession.presentation_manifest_version_id;
    if v_order >= v_item_count then
      raise exception using errcode = '22023', message = 'PRESENTATION_CONTROL_INVALID';
    end if;
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_presentation_session_id::text, p_control::text), 'sha256'), 'hex');

  select * into v_existing
  from public.presentation_session_idempotency
  where clinic_id = v_psession.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'control'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'PRESENTATION_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_psession.id, v_existing.result_sequence, false;
    return;
  end if;

  if v_psession.status <> 'paired' then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_NOT_ACTIVE';
  end if;
  if clock_timestamp() >= v_psession.expires_at then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_EXPIRED';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  v_seq := graftvision_private.append_presentation_session_event(
    v_psession.clinic_id, v_psession.id, 'control',
    p_control || jsonb_build_object('approved_content_only', true),
    v_context.platform_user_id
  );

  insert into public.presentation_session_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_session_id, result_sequence
  )
  values (
    v_psession.clinic_id, v_context.platform_user_id, 'control', p_idempotency_key,
    v_hash, v_psession.id, v_seq
  );

  return query select v_psession.id, v_seq, true;
end;
$$;

revoke all on function graftvision_private.control_presentation_session(uuid, uuid, uuid, jsonb, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- acknowledge_presentation_session: Doctor-only. Records how far the paired
-- display has consumed the session event outbox (monotonic, bounded by the
-- last emitted sequence number). This is the acknowledgement the future
-- realtime transport (SCAN-004) will rely on.
-- ---------------------------------------------------------------------------

create function graftvision_private.acknowledge_presentation_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_presentation_session_id uuid,
  p_expected_sequence bigint,
  p_idempotency_key uuid
) returns table (session_id uuid, acknowledged_sequence bigint, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_psession public.presentation_session%rowtype;
  v_existing public.presentation_session_idempotency%rowtype;
  v_hash text;
  v_seq bigint;
begin
  select * into v_psession
  from public.presentation_session
  where id = p_presentation_session_id
  for update;
  if not found then
    raise exception using errcode = '02000', message = 'PRESENTATION_SESSION_UNKNOWN';
  end if;

  select platform_user_id into strict v_context
  from graftvision_private.assert_presentation_doctor_authority(p_session_id, v_psession.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_expected_sequence is null or p_expected_sequence < 1 then
    raise exception using errcode = '22023', message = 'PRESENTATION_SEQUENCE_INVALID';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_presentation_session_id::text, p_expected_sequence::text), 'sha256'), 'hex');

  select * into v_existing
  from public.presentation_session_idempotency
  where clinic_id = v_psession.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'acknowledge'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'PRESENTATION_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select s.id, s.acknowledged_sequence, false
      from public.presentation_session s
      where s.id = v_existing.result_session_id;
    return;
  end if;

  if v_psession.status <> 'paired' then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_NOT_ACTIVE';
  end if;
  if clock_timestamp() >= v_psession.expires_at then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_EXPIRED';
  end if;
  if p_expected_sequence <= v_psession.acknowledged_sequence
     or p_expected_sequence > v_psession.last_sequence then
    raise exception using errcode = '22023', message = 'PRESENTATION_SEQUENCE_INVALID';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  update public.presentation_session
  set acknowledged_sequence = p_expected_sequence,
      updated_at = clock_timestamp()
  where id = v_psession.id;

  v_seq := graftvision_private.append_presentation_session_event(
    v_psession.clinic_id, v_psession.id, 'acknowledged',
    jsonb_build_object(
      'acknowledged_through_sequence', p_expected_sequence,
      'approved_content_only', true
    ),
    v_context.platform_user_id
  );

  insert into public.presentation_session_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_session_id, result_sequence
  )
  values (
    v_psession.clinic_id, v_context.platform_user_id, 'acknowledge', p_idempotency_key,
    v_hash, v_psession.id, v_seq
  );

  return query select v_psession.id, p_expected_sequence, true;
end;
$$;

revoke all on function graftvision_private.acknowledge_presentation_session(uuid, uuid, uuid, bigint, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- expire_presentation_sessions: Doctor-triggered sweep over the Doctor's
-- clinic. Every session past its rule-driven TTL transitions to 'expired';
-- each transition is audited. There is no autonomous system judgment: the
-- sweep only applies the registered TTL to due sessions.
-- ---------------------------------------------------------------------------

create function graftvision_private.expire_presentation_sessions(
  p_session_id uuid,
  p_provider_identity_id uuid
) returns table (expired_count integer)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_clinic_id uuid;
  v_due record;
  v_expired integer := 0;
begin
  select s.clinic_id into strict v_clinic_id
  from public.application_session s
  where s.id = p_session_id
    and s.platform_user_id = p_provider_identity_id
    and s.authority_scope = 'clinic';

  select platform_user_id into strict v_context
  from graftvision_private.assert_presentation_doctor_authority(p_session_id, v_clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  for v_due in
    select id, clinic_id, presentation_manifest_id
    from public.presentation_session
    where clinic_id = v_clinic_id
      and status in ('created', 'paired')
      and expires_at <= clock_timestamp()
    for update skip locked
  loop
    update public.presentation_session
    set status = 'expired', updated_at = clock_timestamp()
    where id = v_due.id;

    perform graftvision_private.append_presentation_session_event(
      v_due.clinic_id, v_due.id, 'expired',
      jsonb_build_object(
        'manifest_id', v_due.presentation_manifest_id,
        'reason', 'session_ttl_elapsed',
        'approved_content_only', true
      ),
      v_context.platform_user_id
    );

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    )
    values (
      'clinic', v_due.clinic_id, v_context.platform_user_id, 'user',
      'presentation.session_expired', 'presentation_session', v_due.id, 'success',
      gen_random_uuid(), 'web',
      jsonb_build_object(
        'manifest_id', v_due.presentation_manifest_id,
        'reason', 'session_ttl_elapsed'
      )
    );

    v_expired := v_expired + 1;
  end loop;

  return query select v_expired;
end;
$$;

revoke all on function graftvision_private.expire_presentation_sessions(uuid, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- revoke_presentation_session: Doctor-only, immediate, with a mandatory
-- clinical reason. Terminal: a revoked session can never be re-activated.
-- ---------------------------------------------------------------------------

create function graftvision_private.revoke_presentation_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_presentation_session_id uuid,
  p_reason text,
  p_idempotency_key uuid
) returns table (session_id uuid, status text, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_psession public.presentation_session%rowtype;
  v_existing public.presentation_session_idempotency%rowtype;
  v_hash text;
  v_seq bigint;
begin
  select * into v_psession
  from public.presentation_session
  where id = p_presentation_session_id
  for update;
  if not found then
    raise exception using errcode = '02000', message = 'PRESENTATION_SESSION_UNKNOWN';
  end if;

  select platform_user_id into strict v_context
  from graftvision_private.assert_presentation_doctor_authority(p_session_id, v_psession.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_reason is null or btrim(p_reason) = ''
     or octet_length(convert_to(p_reason, 'UTF8')) > 1000 then
    raise exception using errcode = '22023', message = 'PRESENTATION_REVOKE_REASON_REQUIRED';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'PRESENTATION_SESSION_INPUT_INVALID';
  end if;

  v_hash := encode(extensions.digest(concat_ws(':',
    p_presentation_session_id::text, p_reason), 'sha256'), 'hex');

  select * into v_existing
  from public.presentation_session_idempotency
  where clinic_id = v_psession.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'revoke'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'PRESENTATION_IDEMPOTENCY_MISMATCH';
    end if;
    return query
      select s.id, s.status, false
      from public.presentation_session s
      where s.id = v_existing.result_session_id;
    return;
  end if;

  if v_psession.status not in ('created', 'paired') then
    raise exception using errcode = '40001', message = 'PRESENTATION_SESSION_NOT_ACTIVE';
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);

  update public.presentation_session
  set status = 'revoked',
      revocation_reason = p_reason,
      updated_at = clock_timestamp()
  where id = v_psession.id;

  v_seq := graftvision_private.append_presentation_session_event(
    v_psession.clinic_id, v_psession.id, 'revoked',
    jsonb_build_object(
      'reason', p_reason,
      'approved_content_only', true
    ),
    v_context.platform_user_id
  );

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_psession.clinic_id, v_context.platform_user_id, 'user',
    'presentation.session_revoked', 'presentation_session', v_psession.id, 'success',
    p_idempotency_key, 'web',
    jsonb_build_object(
      'manifest_id', v_psession.presentation_manifest_id,
      'reason', p_reason
    )
  );

  insert into public.presentation_session_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_session_id, result_sequence
  )
  values (
    v_psession.clinic_id, v_context.platform_user_id, 'revoke', p_idempotency_key,
    v_hash, v_psession.id, v_seq
  );

  return query select v_psession.id, 'revoked'::text, true;
end;
$$;

revoke all on function graftvision_private.revoke_presentation_session(uuid, uuid, uuid, text, uuid)
from public, anon, authenticated;
