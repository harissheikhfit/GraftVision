-- REPORT-004: private download and report sharing.
--
-- A doctor may share an approved patient_safe report with the patient
-- through an expiring, single-purpose link. The link carries no patient
-- data: it is an opaque random token whose SHA-256 is stored; the
-- plaintext token is returned exactly once at creation for the doctor to
-- hand over out of band. There is no WhatsApp or other messaging
-- automation: delivery outside the clinic is the doctor's manual act.
--
-- Eligibility (Dr Sheraz condition C1): only a report whose status is
-- currently `approved` AND whose disclosure class is `patient_safe` may
-- be shared. Internal reports can never be shared, and a share stops
-- working the moment the report is superseded or ceases to be the
-- current approved version — redeem re-checks eligibility on every
-- download. Shares pin the exact approved version they were created for.
--
-- Share policy is versioned and centrally controlled (Dr Sheraz condition
-- C2) through the clinical-rule registry introduced by APPROVAL-004:
-- every controlled share function loads the effective `report-share-v1`
-- rule payload (max link TTL, download caps, active-share caps,
-- redeem rate limit) and fails closed with REPORT_SHARE_RULE_UNAVAILABLE
-- when no effective rule version exists. No clinic-specific sharing
-- policy is hardcoded.
--
-- Rule registration note: `graftvision_private.register_clinical_rule`
-- requires a live platform-owner session, so the v1 rule cannot be seeded
-- by this migration. A platform owner registers it after deploy through
-- the registry with a payload shaped like:
--
--   {
--     "description": "Report share policy v1 (REPORT-004).",
--     "resource_types": ["report"],
--     "material_fields": ["share"],
--     "max_link_ttl_hours": 168,
--     "max_downloads_per_share": 10,
--     "max_active_shares_per_report": 5,
--     "max_redeem_attempts_per_hour": 30,
--     "recipient_label_max_length": 120
--   }
--
-- Later policy changes are new registry versions (register/retire), never
-- edits to applied migrations.
--
-- Lifecycle: create (doctor-only) -> active; downloads increment the
-- counter until max_downloads; expiry flips active -> expired on next
-- redeem; revoke (doctor-only, mandatory reason) flips the share to
-- revoked immediately. A revoked or expired link never resolves again, and the
-- token plaintext is never stored — only its SHA-256. Replay of the same
-- idempotency key returns the existing share without re-issuing a token.
--
-- Every create/download/revoke/expiry writes report_share_event rows and
-- audit_event rows (report.share_created, report.share_downloaded,
-- report.share_revoked, report.share_expired; Dr Sheraz condition C3).
-- Share creation and
-- revocation are doctor-only with verified Doctor authority; redemption
-- is patient-facing but can only ever resolve to the pinned approved
-- patient_safe version — no autonomous system judgment, no clinical
-- content authored or edited (Dr Sheraz condition C4).
--
-- Conditions from Dr Sheraz's signed clinical approval (2026-09-29):
--   (1) Only currently-approved patient_safe versions are shareable;
--       internal reports are never shareable and shares die with
--       supersession.
--   (2) Share policy lives in the versioned clinical-rule registry;
--       functions fail closed without it; no clinic-specific hardcoding.
--   (3) Share events and audit rows record every create/download/
--       revoke/expiry; shares are immutable except through the
--       controlled functions.
--   (4) Share creation and revocation are doctor-only; redemption can
--       only resolve to the pinned approved version.
--   (5) Synthetic fixtures only; no clinical-validity claims.
--
-- Task: report-004
-- graftvision:dangerous-sql-approved task=REPORT-004
-- graftvision:dangerous-sql-reason Controlled report share links with
--   verified Doctor authority on create/revoke, patient_safe + currently
--   approved eligibility re-checked on every redeem, hashed expiring
--   tokens, bounded downloads, rate-limited redemption, idempotency,
--   tenant isolation, and audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Shares are append-only; revocation and expiry never delete history.

-- ---------------------------------------------------------------------------
-- Share ledger tables.
-- ---------------------------------------------------------------------------

create table public.report_share (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  report_id uuid not null,
  report_version_id uuid not null,
  report_number text not null check (report_number ~ '^GV-RPT-[0-9]{6}$'),
  version_number integer not null check (version_number > 0),
  disclosure_class text not null check (disclosure_class = 'patient_safe'),
  recipient_label text not null check (recipient_label <> '' and length(recipient_label) <= 120),
  token_sha256 text not null unique check (token_sha256 ~ '^[a-f0-9]{64}$'),
  expires_at timestamptz not null,
  max_downloads integer not null check (max_downloads between 1 and 10),
  download_count integer not null default 0 check (download_count >= 0),
  status text not null default 'active'
    check (status in ('active', 'revoked', 'expired')),
  revoked_at timestamptz,
  revoke_reason text check (revoke_reason is null or (revoke_reason <> '' and length(revoke_reason) <= 1000)),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  foreign key (clinic_id, report_id) references public.report(clinic_id, id),
  foreign key (clinic_id, report_version_id) references public.report_version(clinic_id, id),
  constraint report_share_revoke_consistency_check check (
    (status <> 'revoked' and revoked_at is null and revoke_reason is null)
    or (status = 'revoked' and revoked_at is not null and revoke_reason is not null)
  ),
  constraint report_share_expiry_future_check check (expires_at > created_at),
  constraint report_share_downloads_bounded_check check (download_count <= max_downloads)
);

create table public.report_share_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  share_id uuid not null,
  event_type text not null
    check (event_type in ('created', 'downloaded', 'revoked', 'expired')),
  download_count integer not null default 0 check (download_count >= 0),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (clinic_id, share_id) references public.report_share(clinic_id, id)
);

-- Rate-limit ledger for patient-facing redemption: one row per attempt,
-- pruned to the rule's window by the controlled redeem function. The
-- token hash alone never identifies a patient.
create table public.report_share_attempt (
  token_sha256 text not null check (token_sha256 ~ '^[a-f0-9]{64}$'),
  attempted_at timestamptz not null default clock_timestamp()
);

create index report_share_report_idx
  on public.report_share(clinic_id, report_id, status);
create index report_share_attempt_idx
  on public.report_share_attempt(token_sha256, attempted_at desc);

alter table public.report_share enable row level security;
alter table public.report_share force row level security;
alter table public.report_share_event enable row level security;
alter table public.report_share_event force row level security;
alter table public.report_share_attempt enable row level security;
alter table public.report_share_attempt force row level security;

revoke all on public.report_share from public, anon, authenticated;
revoke all on public.report_share_event from public, anon, authenticated;
revoke all on public.report_share_attempt from public, anon, authenticated;

-- Shares are append-only history: the controlled functions below set the
-- session flag around their single UPDATE (download counter, expiry,
-- revocation); every other write — including all deletes — is rejected.
create function graftvision_private.enforce_report_share_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if TG_OP = 'UPDATE'
    and current_setting('graftvision.report_share_controlled', true) = 'on' then
    return new;
  end if;
  raise exception using errcode = '22023', message = 'REPORT_SHARE_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_share_immutable()
from public, anon, authenticated;

create trigger report_share_immutable
  before update or delete on public.report_share
  for each row execute function graftvision_private.enforce_report_share_immutable();

create function graftvision_private.enforce_report_share_event_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '22023', message = 'REPORT_SHARE_EVENT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_share_event_immutable()
from public, anon, authenticated;

create trigger report_share_event_immutable
  before update or delete on public.report_share_event
  for each row execute function graftvision_private.enforce_report_share_event_immutable();

-- Attempt rows are insert-only; pruning happens through the controlled
-- redeem function under the session flag.
create function graftvision_private.enforce_report_share_attempt_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if TG_OP = 'DELETE'
    and current_setting('graftvision.report_share_controlled', true) = 'on' then
    return old;
  end if;
  raise exception using errcode = '22023', message = 'REPORT_SHARE_ATTEMPT_IMMUTABLE';
end;
$$;

revoke all on function graftvision_private.enforce_report_share_attempt_immutable()
from public, anon, authenticated;

create trigger report_share_attempt_immutable
  before update or delete on public.report_share_attempt
  for each row execute function graftvision_private.enforce_report_share_attempt_immutable();

-- Idempotency for share creation uses a new `share` request family and
-- records the resulting share id for replays. Replays never re-issue the
-- plaintext token.
alter table public.report_idempotency
  drop constraint if exists report_idempotency_request_family_check;
alter table public.report_idempotency
  add constraint report_idempotency_request_family_check
  check (request_family in ('create', 'version', 'approve', 'supersede', 'content', 'pdf', 'share'));

alter table public.report_idempotency
  add column if not exists result_share_id uuid;

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + REPORT-004 entries).
-- Superset of the REPORT-003 catalog plus report.share_created,
-- report.share_downloaded, report.share_revoked, report.share_expired,
-- report_share, report_share_event. No existing function or table is
-- otherwise modified.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed',
    'ai_map.proposal_expired', 'ai_map.proposal_submitted', 'ai_map.reconstruction_expired',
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
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed',
    'reconstruction.job_created', 'reconstruction.job_failed', 'reconstruction.job_progressed',
    'reconstruction.job_retried', 'reconstruction.job_succeeded', 'reconstruction.manifest_created',
    'reconstruction.output_manifest_created', 'reconstruction.preparation_failed',
    'reconstruction.prepared_manifest_created', 'region.version_created',
    'report.approved', 'report.checklist_completed', 'report.content_built',
    'report.created', 'report.pdf_failed', 'report.pdf_requested', 'report.pdf_retried',
    'report.pdf_succeeded', 'report.share_created', 'report.share_downloaded',
    'report.share_revoked', 'report.share_expired', 'report.superseded',
    'report.version_created',
    'role.assign',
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
    'presentation_manifest_version', 'reconstruction_artifact', 'reconstruction_input_manifest',
    'reconstruction_job', 'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'report', 'report_content_block', 'report_pdf_job',
    'report_pdf_job_event', 'report_share', 'report_share_event', 'report_version', 'review_notification',
    'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Share-policy rule loader (Dr Sheraz condition 2).
-- ---------------------------------------------------------------------------

-- Loads the effective `report-share-v1` clinical-rule payload, or NULL when
-- the share rule is not registered. Every controlled share function fails
-- closed without it.
create function graftvision_private.report_share_rule()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payload jsonb;
begin
  select payload into v_payload
  from public.clinical_rule
  where rule_key = 'report-share-v1'
    and effective_to is null
  order by version desc
  limit 1;

  return v_payload;
end;
$$;

revoke all on function graftvision_private.report_share_rule()
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled share creation: doctor-only, patient_safe + approved only.
-- ---------------------------------------------------------------------------

create function graftvision_private.create_report_share(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_report_id uuid,
  p_recipient_label text,
  p_expires_in_hours integer,
  p_max_downloads integer,
  p_token_sha256 text,
  p_idempotency_key uuid
) returns table (
  share_id uuid,
  is_new boolean,
  expires_at timestamptz,
  max_downloads integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_rule jsonb;
  v_report public.report%rowtype;
  v_version public.report_version%rowtype;
  v_existing public.report_idempotency%rowtype;
  v_share_id uuid;
  v_expires_at timestamptz;
  v_payload_hash text;
  v_max_ttl integer;
  v_max_dl integer;
  v_max_active integer;
  v_label_max integer;
  v_active_count integer;
  v_request_id uuid := gen_random_uuid();
begin
  select * into strict v_report
  from public.report
  where id = p_report_id
  for update;

  select platform_user_id into strict v_actor
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_report.clinic_id);

  if v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  -- Fail closed without the versioned share policy (Dr Sheraz C2).
  v_rule := graftvision_private.report_share_rule();
  if v_rule is null then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_RULE_UNAVAILABLE';
  end if;
  v_max_ttl := coalesce((v_rule ->> 'max_link_ttl_hours')::integer, 0);
  v_max_dl := coalesce((v_rule ->> 'max_downloads_per_share')::integer, 0);
  v_max_active := coalesce((v_rule ->> 'max_active_shares_per_report')::integer, 0);
  v_label_max := coalesce((v_rule ->> 'recipient_label_max_length')::integer, 0);
  if v_max_ttl <= 0 or v_max_dl <= 0 or v_max_active <= 0 or v_label_max <= 0 then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_RULE_UNAVAILABLE';
  end if;

  if p_recipient_label is null or p_recipient_label = ''
    or length(p_recipient_label) > v_label_max
    or p_recipient_label ~ '[[:cntrl:]]' then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_RECIPIENT_INVALID';
  end if;
  if p_expires_in_hours is null or p_expires_in_hours < 1 or p_expires_in_hours > v_max_ttl then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_EXPIRY_INVALID';
  end if;
  if p_max_downloads is null or p_max_downloads < 1 or p_max_downloads > v_max_dl then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_DOWNLOADS_INVALID';
  end if;
  if p_token_sha256 is null or p_token_sha256 !~ '^[a-f0-9]{64}$' then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_TOKEN_INVALID';
  end if;

  -- Idempotent replay: the same key returns the existing share without
  -- re-issuing a token.
  select * into v_existing
  from public.report_idempotency
  where clinic_id = v_report.clinic_id
    and actor_platform_user_id = v_actor
    and request_family = 'share'
    and idempotency_key = p_idempotency_key;
  if found then
    v_payload_hash := encode(
      extensions.digest(
        p_report_id::text || '|' || p_recipient_label || '|'
          || p_expires_in_hours::text || '|' || p_max_downloads::text,
        'sha256'),
      'hex');
    if v_existing.payload_hash <> v_payload_hash then
      raise exception using errcode = '22023', message = 'REPORT_SHARE_IDEMPOTENCY_MISMATCH';
    end if;
    select s.id, s.expires_at, s.max_downloads into v_share_id, v_expires_at, v_max_dl
    from public.report_share s
    where s.clinic_id = v_report.clinic_id and s.id = v_existing.result_share_id;
    if not found then
      raise exception using errcode = '22023', message = 'REPORT_SHARE_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_share_id, false, v_expires_at, v_max_dl;
    return;
  end if;

  -- Eligibility: currently approved AND patient_safe (Dr Sheraz C1). An
  -- internal, draft, or superseded report can never be shared.
  if v_report.status <> 'approved' or v_report.disclosure_class <> 'patient_safe' then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_NOT_ELIGIBLE';
  end if;
  select * into strict v_version
  from public.report_version
  where id = v_report.current_version_id;

  select count(*)::integer into v_active_count
  from public.report_share
  where clinic_id = v_report.clinic_id
    and report_id = p_report_id
    and status = 'active';
  if v_active_count >= v_max_active then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_LIMIT_REACHED';
  end if;

  v_expires_at := clock_timestamp() + make_interval(hours => p_expires_in_hours);

  insert into public.report_share (
    clinic_id, report_id, report_version_id, report_number, version_number,
    disclosure_class, recipient_label, token_sha256, expires_at, max_downloads,
    created_by, updated_by
  ) values (
    v_report.clinic_id, p_report_id, v_version.id, v_report.report_number,
    v_version.version_number, 'patient_safe', p_recipient_label, p_token_sha256,
    v_expires_at, p_max_downloads, v_actor, v_actor
  ) returning id into v_share_id;

  insert into public.report_share_event (clinic_id, share_id, event_type, download_count)
  values (v_report.clinic_id, v_share_id, 'created', 0);

  v_payload_hash := encode(
    extensions.digest(
      p_report_id::text || '|' || p_recipient_label || '|'
        || p_expires_in_hours::text || '|' || p_max_downloads::text,
      'sha256'),
    'hex');
  insert into public.report_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_report_id, result_version_id, result_version_number,
    result_share_id
  ) values (
    v_report.clinic_id, v_actor, 'share', p_idempotency_key,
    v_payload_hash, p_report_id, v_version.id, v_version.version_number,
    v_share_id
  );

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_report.clinic_id, v_actor, 'user',
    'report.share_created', 'report_share', v_share_id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'report_id', p_report_id,
      'report_number', v_report.report_number,
      'version_number', v_version.version_number,
      'recipient_label', p_recipient_label
    )
  );

  return query select v_share_id, true, v_expires_at, p_max_downloads;
end;
$$;

revoke all on function graftvision_private.create_report_share(uuid, uuid, uuid, text, integer, integer, text, uuid)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled redemption: patient-facing, eligibility re-checked every time.
-- ---------------------------------------------------------------------------

create function graftvision_private.redeem_report_share(
  p_token_sha256 text
) returns table (
  share_id uuid,
  report_id uuid,
  report_version_id uuid,
  report_number text,
  version_number integer,
  downloads_remaining integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_share public.report_share%rowtype;
  v_rule jsonb;
  v_report public.report%rowtype;
  v_max_attempts integer;
  v_attempts integer;
  v_window_start timestamptz;
  v_transitioned integer;
  v_request_id uuid := gen_random_uuid();
begin
  if p_token_sha256 is null or p_token_sha256 !~ '^[a-f0-9]{64}$' then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_TOKEN_INVALID';
  end if;

  -- Rate limit: bounded redemption attempts per token per hour (Dr Sheraz
  -- C2: the bound comes from the versioned rule).
  v_rule := graftvision_private.report_share_rule();
  if v_rule is null then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_RULE_UNAVAILABLE';
  end if;
  v_max_attempts := coalesce((v_rule ->> 'max_redeem_attempts_per_hour')::integer, 0);
  if v_max_attempts <= 0 then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_RULE_UNAVAILABLE';
  end if;
  v_window_start := clock_timestamp() - interval '1 hour';
  perform set_config('graftvision.report_share_controlled', 'on', true);
  delete from public.report_share_attempt
  where attempted_at < v_window_start;
  perform set_config('graftvision.report_share_controlled', 'off', true);
  select count(*)::integer into v_attempts
  from public.report_share_attempt
  where token_sha256 = p_token_sha256 and attempted_at >= v_window_start;
  insert into public.report_share_attempt (token_sha256) values (p_token_sha256);
  if v_attempts >= v_max_attempts then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_RATE_LIMITED';
  end if;

  -- Row lock: concurrent redeems of the same share (and concurrent
  -- revocation) serialize here, so the checks below cannot be bypassed
  -- between read and write.
  select * into v_share
  from public.report_share
  where token_sha256 = p_token_sha256
  for update;
  if not found then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_NOT_FOUND';
  end if;
  if v_share.status = 'revoked' then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_REVOKED';
  end if;

  -- Expiry flips the share to expired on next use; it never resolves again.
  -- The transition is conditional so concurrent redeems cannot record
  -- duplicate expiry events.
  if v_share.status = 'active' and v_share.expires_at < clock_timestamp() then
    perform set_config('graftvision.report_share_controlled', 'on', true);
    update public.report_share
    set status = 'expired', updated_at = clock_timestamp(), updated_by = v_share.created_by
    where id = v_share.id and status = 'active';
    get diagnostics v_transitioned = row_count;
    if v_transitioned > 0 then
      insert into public.report_share_event (clinic_id, share_id, event_type, download_count)
      values (v_share.clinic_id, v_share.id, 'expired', v_share.download_count);
    end if;
    perform set_config('graftvision.report_share_controlled', 'off', true);
    if v_transitioned > 0 then
      insert into public.audit_event(
        audit_scope, clinic_id, actor_platform_user_id, actor_type, actor_role_snapshot,
        action, resource_type, resource_id, outcome, request_id, source_application, metadata
      ) values (
        'clinic', v_share.clinic_id, null, 'external', 'share_recipient',
        'report.share_expired', 'report_share', v_share.id, 'success',
        v_request_id, 'database',
        jsonb_build_object(
          'report_id', v_share.report_id,
          'report_number', v_share.report_number,
          'version_number', v_share.version_number
        )
      );
    end if;
    raise exception using errcode = '22023', message = 'REPORT_SHARE_EXPIRED';
  end if;
  if v_share.status = 'expired' then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_EXPIRED';
  end if;

  -- The report must still be approved, patient_safe, and the share's
  -- version must still be the current version: supersession kills the
  -- link (Dr Sheraz C1).
  select * into v_report
  from public.report
  where clinic_id = v_share.clinic_id and id = v_share.report_id
  for update;
  if not found
    or v_report.status <> 'approved'
    or v_report.disclosure_class <> 'patient_safe'
    or v_report.current_version_id <> v_share.report_version_id then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_SUPERSEDED';
  end if;

  -- Atomically consume one download: the conditional update closes
  -- the check-then-increment race, so concurrent redeems can never push
  -- download_count past max_downloads.
  perform set_config('graftvision.report_share_controlled', 'on', true);
  update public.report_share
  set download_count = download_count + 1,
      updated_at = clock_timestamp(),
      updated_by = v_share.created_by
  where id = v_share.id and download_count < max_downloads
  returning * into v_share;
  if not found then
    perform set_config('graftvision.report_share_controlled', 'off', true);
    raise exception using errcode = '22023', message = 'REPORT_SHARE_DOWNLOADS_EXHAUSTED';
  end if;
  insert into public.report_share_event (clinic_id, share_id, event_type, download_count)
  values (v_share.clinic_id, v_share.id, 'downloaded', v_share.download_count);
  perform set_config('graftvision.report_share_controlled', 'off', true);

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type, actor_role_snapshot,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_share.clinic_id, null, 'external', 'share_recipient',
    'report.share_downloaded', 'report_share', v_share.id, 'success',
    v_request_id, 'database',
    jsonb_build_object(
      'report_id', v_share.report_id,
      'report_number', v_share.report_number,
      'version_number', v_share.version_number,
      'download_count', v_share.download_count
    )
  );

  return query select
    v_share.id, v_share.report_id, v_share.report_version_id,
    v_share.report_number, v_share.version_number,
    (v_share.max_downloads - v_share.download_count);
end;
$$;

revoke all on function graftvision_private.redeem_report_share(text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Controlled revocation: doctor-only with a mandatory reason.
-- ---------------------------------------------------------------------------

create function graftvision_private.revoke_report_share(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_share_id uuid,
  p_reason text
) returns table (
  share_id uuid,
  is_new boolean,
  status text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_rule jsonb;
  v_share public.report_share%rowtype;
  v_request_id uuid := gen_random_uuid();
begin
  select * into v_share
  from public.report_share
  where id = p_share_id
  for update;

  if not found then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_NOT_FOUND';
  end if;

  select platform_user_id into strict v_actor
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_share.clinic_id);

  if v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  -- Fail closed without the versioned share policy (Dr Sheraz C2).
  v_rule := graftvision_private.report_share_rule();
  if v_rule is null
    or coalesce((v_rule ->> 'max_link_ttl_hours')::integer, 0) <= 0 then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_RULE_UNAVAILABLE';
  end if;

  if p_reason is null or btrim(p_reason) = '' or length(p_reason) > 1000 then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_REVOKE_REASON_REQUIRED';
  end if;

  if v_share.status = 'revoked' then
    return query select v_share.id, false, v_share.status;
    return;
  end if;

  perform set_config('graftvision.report_share_controlled', 'on', true);
  update public.report_share
  set status = 'revoked',
      revoked_at = clock_timestamp(),
      revoke_reason = p_reason,
      updated_at = clock_timestamp(),
      updated_by = v_actor
  where id = v_share.id;
  insert into public.report_share_event (clinic_id, share_id, event_type, download_count)
  values (v_share.clinic_id, v_share.id, 'revoked', v_share.download_count);
  perform set_config('graftvision.report_share_controlled', 'off', true);

  insert into public.audit_event(
    audit_scope, clinic_id, actor_platform_user_id, actor_type,
    action, resource_type, resource_id, outcome, request_id, source_application, metadata
  ) values (
    'clinic', v_share.clinic_id, v_actor, 'user',
    'report.share_revoked', 'report_share', v_share.id, 'success',
    v_request_id, 'database',
    jsonb_build_object('report_id', v_share.report_id, 'reason', p_reason)
  );

  return query select v_share.id, true, 'revoked'::text;
end;
$$;

revoke all on function graftvision_private.revoke_report_share(uuid, uuid, uuid, text)
from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Doctor read projection: share state without the token.
-- ---------------------------------------------------------------------------

create function graftvision_private.read_report_share(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_share_id uuid
) returns table (
  share_id uuid,
  report_id uuid,
  report_number text,
  version_number integer,
  disclosure_class text,
  recipient_label text,
  status text,
  expires_at timestamptz,
  max_downloads integer,
  download_count integer,
  revoked_at timestamptz,
  revoke_reason text
)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_share public.report_share%rowtype;
begin
  select * into v_share
  from public.report_share
  where id = p_share_id;

  if not found then
    raise exception using errcode = '22023', message = 'REPORT_SHARE_NOT_FOUND';
  end if;

  select platform_user_id into strict v_actor
  from graftvision_private.assert_report_doctor_authority(p_session_id, v_share.clinic_id);

  if v_actor <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'REPORT_NOT_DOCTOR_AUTHORIZED';
  end if;

  -- The token plaintext is never returned: it was issued once at creation.
  return query select
    v_share.id, v_share.report_id, v_share.report_number, v_share.version_number,
    v_share.disclosure_class, v_share.recipient_label, v_share.status,
    v_share.expires_at, v_share.max_downloads, v_share.download_count,
    v_share.revoked_at, v_share.revoke_reason;
end;
$$;

revoke all on function graftvision_private.read_report_share(uuid, uuid, uuid)
from public, anon, authenticated;
