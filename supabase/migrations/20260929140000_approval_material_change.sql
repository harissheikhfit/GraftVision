-- APPROVAL-004: material-change detection, reapproval pointers, and the central
-- versioned clinical-rule registry (Dr Sheraz approval condition C2).
--
-- Tables (all tenant- or platform-scoped, forced RLS, deny-all, controlled
-- mutation only):
--   public.clinical_rule
--     Central versioned registry of clinical rules. One effective version per
--     rule_key at a time (partial unique index); registration retires the
--     previous effective version and inserts the next version number, so rule
--     history is immutable. Platform-scoped (no clinic_id): rules are
--     centrally controlled, registered only by a PLATFORM_OWNER with
--     ADMIN-PERM-004.
--   public.material_change_event
--     One row per (resource_root_id, to_version_id): the pinned rule
--     (rule_key + rule_version) evaluated, the changed field paths, and the
--     material field paths that tripped materiality. Exactly-one evaluation
--     per new version (unique constraint + ON CONFLICT guard).
--   public.invalidation_override
--     The doctor's recorded clinical override of an invalidation with a
--     mandatory clinical reason. One override per material-change event.
--     An override is evidence of the treating doctor's judgment (condition
--     C4); it never resurrects a stale approval for new content.
--   public.approval_pointer
--     Current-approved and new-draft pointers per (clinic_id, resource_type,
--     resource_root_id): the currently approved approval/version and the
--     newest draft version awaiting review. Material edits advance the draft
--     pointer; an old approval structurally cannot apply to new content
--     because approvals pin the exact version id they approved.
--   public.material_change_idempotency
--     Idempotency ledger for the controlled functions below.
--
-- Controlled functions (SECURITY DEFINER, empty search path, revoked public):
--   register_clinical_rule / retire_clinical_rule
--     Platform-owner (ADMIN-PERM-004) registry writes with idempotency.
--   evaluate_material_change
--     Verified-Doctor-in-clinic evaluation of a new version against the
--     effective rules; records a material-change event when changed fields
--     intersect a rule's material fields, always advances the draft pointer.
--   override_material_change
--     Verified-Doctor-in-clinic clinical override of an invalidation with a
--     mandatory reason (recorded, audited, never a bypass).
--   note_approval_decision
--     Advances the current-approved pointer after an approval decision; the
--     server calls this alongside APPROVAL-002 approve/reject. Additive only:
--     no APPROVAL-002 function is modified.
--
-- Read function:
--   read_material_change_state
--     Doctor-scoped read model: pointer, material-change events, overrides.
--
-- Predicate:
--   version_requires_reapproval
--     True when a material-change event exists for (root, version): the
--     version may only proceed once a fresh approval exists for it.
--
-- Audit: every registry write, material detection, override, and pointer
-- update writes a public.audit_event row. This migration also repairs the
-- audit catalog: is_valid_audit_action / is_valid_audit_resource_type are
-- replaced with strict supersets of the 20260928132200_ai_planning_proposals
-- catalog plus the HAIRLINE-001 additions plus the new APPROVAL-004 entries.
-- No existing function or table is otherwise modified.
--
-- Tenant and RLS impact: clinical_rule is platform-scoped with forced RLS and
-- no policies; the clinic tables carry clinic_id with forced RLS and no
-- ordinary access. Child rows reference (clinic_id, ...) so rows cannot
-- escape their clinic.
--
-- Data impact: new tables only; no backfill; no existing rows touched.
--
-- Verification: supabase/tests/database/approval_material_change.test.sql
-- (pgTAP); tooling/verify-approval-material-change-policy.mjs; Docker
-- execution pending on the owner MacBook.
--
-- graftvision:dangerous-sql-approved task=APPROVAL-004
-- graftvision:dangerous-sql-reason Controlled clinical-rule registry writes
--   (platform-owner only), material-change evaluations, invalidation
--   overrides with mandatory clinical reasons, and approval-pointer updates,
--   all guarded by authority checks, row locks, and idempotency keys.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Registry versions and material-change events are immutable once written;
--   overrides are additive rows, never edits; audit history is preserved.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table public.clinical_rule (
  id uuid primary key default gen_random_uuid(),
  rule_key text not null check (rule_key ~ '^[a-z0-9_.]{3,80}$'),
  version integer not null check (version > 0),
  effective_from timestamptz not null default clock_timestamp(),
  effective_to timestamptz,
  status text not null default 'active' check (status in ('active', 'retired')),
  payload jsonb not null,
  registered_by_platform_user_id uuid not null references public.platform_user(id),
  registered_at timestamptz not null default clock_timestamp(),
  constraint clinical_rule_version_unique unique (rule_key, version),
  constraint clinical_rule_effective_range_check check (
    effective_to is null or effective_to > effective_from
  ),
  constraint clinical_rule_status_effective_check check (
    (status = 'active' and effective_to is null)
    or (status = 'retired' and effective_to is not null)
  )
);

create unique index clinical_rule_effective_unique
  on public.clinical_rule (rule_key)
  where effective_to is null;

create table public.material_change_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  resource_type text not null check (resource_type in (
    'graft_plan_version', 'measurement_version', 'hairline_design_version'
  )),
  resource_root_id uuid not null,
  from_version_id uuid not null,
  to_version_id uuid not null,
  from_revision integer not null check (from_revision > 0),
  to_revision integer not null check (to_revision > 0),
  rule_key text not null,
  rule_version integer not null check (rule_version > 0),
  changed_fields text[] not null,
  material_fields text[] not null check (cardinality(material_fields) > 0),
  evaluation_payload jsonb not null,
  detected_by_platform_user_id uuid not null references public.platform_user(id),
  detected_at timestamptz not null default clock_timestamp(),
  constraint material_change_event_versions_differ check (from_version_id <> to_version_id),
  constraint material_change_event_unique unique (resource_root_id, to_version_id)
);

create index material_change_event_root_idx
  on public.material_change_event (clinic_id, resource_type, resource_root_id, detected_at desc);

create table public.invalidation_override (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  material_change_event_id uuid not null references public.material_change_event(id),
  override_reason text not null check (
    override_reason <> '' and octet_length(convert_to(override_reason, 'UTF8')) <= 1000
  ),
  overridden_by_platform_user_id uuid not null references public.platform_user(id),
  recorded_at timestamptz not null default clock_timestamp(),
  constraint invalidation_override_event_unique unique (material_change_event_id)
);

create table public.approval_pointer (
  clinic_id uuid not null references public.clinic(id),
  resource_type text not null check (resource_type in (
    'graft_plan_version', 'measurement_version', 'hairline_design_version'
  )),
  resource_root_id uuid not null,
  current_approved_approval_id uuid references public.approval_request(id),
  current_approved_version_id uuid,
  new_draft_version_id uuid,
  new_draft_revision integer check (new_draft_revision is null or new_draft_revision > 0),
  updated_at timestamptz not null default clock_timestamp(),
  constraint approval_pointer_pk primary key (clinic_id, resource_type, resource_root_id)
);

create table public.material_change_idempotency (
  clinic_id uuid references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in (
    'register_rule', 'retire_rule', 'evaluate', 'override', 'note_decision'
  )),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_resource_id uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint material_change_idempotency_pk primary key (
    actor_platform_user_id, request_family, idempotency_key
  )
);

alter table public.clinical_rule enable row level security;
alter table public.clinical_rule force row level security;
alter table public.material_change_event enable row level security;
alter table public.material_change_event force row level security;
alter table public.invalidation_override enable row level security;
alter table public.invalidation_override force row level security;
alter table public.approval_pointer enable row level security;
alter table public.approval_pointer force row level security;
alter table public.material_change_idempotency enable row level security;
alter table public.material_change_idempotency force row level security;

revoke all on public.clinical_rule, public.material_change_event,
  public.invalidation_override, public.approval_pointer,
  public.material_change_idempotency
  from public, anon, authenticated;

create function graftvision_private.enforce_controlled_material_change_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('graftvision.material_change_controlled', true) <> 'on' then
    raise exception using errcode = '42501', message = 'MATERIAL_CHANGE_CONTROLLED_MUTATION_REQUIRED';
  end if;
  return coalesce(new, old);
end;
$$;
revoke all on function graftvision_private.enforce_controlled_material_change_mutation()
  from public, anon, authenticated;

create trigger clinical_rule_controlled
  before insert or update or delete on public.clinical_rule
  for each row execute function graftvision_private.enforce_controlled_material_change_mutation();
create trigger material_change_event_controlled
  before insert or update or delete on public.material_change_event
  for each row execute function graftvision_private.enforce_controlled_material_change_mutation();
create trigger invalidation_override_controlled
  before insert or update or delete on public.invalidation_override
  for each row execute function graftvision_private.enforce_controlled_material_change_mutation();
create trigger approval_pointer_controlled
  before insert or update or delete on public.approval_pointer
  for each row execute function graftvision_private.enforce_controlled_material_change_mutation();
create trigger material_change_idempotency_controlled
  before insert or update or delete on public.material_change_idempotency
  for each row execute function graftvision_private.enforce_controlled_material_change_mutation();

-- ---------------------------------------------------------------------------
-- Audit catalog (superset repair + APPROVAL-004 entries).
-- Superset of the 20260928132200_ai_planning_proposals catalog, the
-- HAIRLINE-001 additions, and the new APPROVAL-004 actions/resources.
-- ---------------------------------------------------------------------------

create or replace function graftvision_private.is_valid_audit_action(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'ai_map.annotation_accepted', 'ai_map.annotation_rejected', 'ai_map.proposal_completed',
    'ai_map.proposal_created', 'ai_map.proposal_failed', 'ai_map.proposal_imported',
    'ai_planning.decide', 'ai_planning.feedback', 'ai_planning.import', 'ai_planning.propose',
    'ai_planning.supersede', 'approval.amended', 'approval.approved',
    'approval.invalidation_overridden', 'approval.material_change_detected',
    'approval.pointer_updated', 'approval.rejected', 'approval.submitted', 'approval.superseded',
    'audit.correct', 'audit.create', 'authority.cross_scope_denied', 'authority.scope_change',
    'authorization.version_increment', 'clinic.branding_conflict', 'clinic.branding_update',
    'clinic.branding_view', 'clinic.create', 'clinic.inactivate', 'clinic.onboarding_attest',
    'clinic.onboarding_blocked', 'clinic.onboarding_ready', 'clinic.onboarding_reopened',
    'clinic.reactivate', 'clinic.read', 'clinic.settings_conflict', 'clinic.settings_update',
    'clinic.settings_view', 'clinic.suspend', 'clinical_history.amendment_request',
    'clinical_history.doctor_review', 'clinical_history.material_amend',
    'clinical_history.retract', 'clinical_history.submit_review', 'clinical_history.supersede',
    'clinical_history.version_create', 'clinical_rule.registered', 'clinical_rule.retired',
    'consultation.complete', 'consultation.concurrency_conflict', 'consultation.create',
    'consultation.doctor_assign', 'consultation.doctor_reassign', 'consultation.reopen',
    'consultation.status_change', 'doctor.verification.expired', 'doctor.verification.pending',
    'doctor.verification.rejected', 'doctor.verification.revoked', 'doctor.verification.verified',
    'doctor_private_note.amend', 'doctor_private_note.create', 'doctor_private_note.retract',
    'doctor_private_note.sensitive_read', 'hairline.version_created', 'hairline.version_undone',
    'invitation.accept', 'invitation.create', 'invitation.resend', 'invitation.revoke',
    'measurement.version_created', 'membership.create', 'membership.deactivate',
    'membership.reactivate', 'membership.read', 'membership.role_assign', 'membership.role_remove',
    'membership.suspend', 'patient.archive', 'patient.create', 'patient.duplicate_override',
    'patient.duplicate_warning', 'patient.privacy_acknowledge', 'patient.privacy_withdraw',
    'patient.registration_create', 'patient.restore', 'patient.status_change',
    'planning.finalized', 'planning.invalidated', 'platform.admin',
    'preliminary_assessment.doctor_review', 'preliminary_assessment.retract',
    'preliminary_assessment.supersede', 'preliminary_assessment.version_create',
    'reconstruction.artifact_recorded', 'reconstruction.asset_normalized',
    'reconstruction.execution_failed', 'reconstruction.execution_started',
    'reconstruction.execution_succeeded', 'reconstruction.input_accessed',
    'reconstruction.job_cancelled', 'reconstruction.job_claimed', 'reconstruction.job_created',
    'reconstruction.job_failed', 'reconstruction.job_progressed', 'reconstruction.job_retried',
    'reconstruction.job_succeeded', 'reconstruction.manifest_created',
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
    'hairline_design', 'hairline_design_version', 'invalidation_override', 'material_change_event',
    'measurement', 'measurement_version', 'model_annotation_package', 'patient',
    'patient_privacy_acknowledgement', 'platform_user', 'platform_user_role',
    'preliminary_assessment', 'reconstruction_artifact', 'reconstruction_input_manifest',
    'reconstruction_job', 'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'scan_analyzer_handoff', 'scan_capture_asset',
    'scan_capture_quality_result', 'scan_session', 'storage_object_key', 'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Clinical-rule payload validation
-- ---------------------------------------------------------------------------

create function graftvision_private.validate_clinical_rule_payload(p_payload jsonb)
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
    if v_field not in ('graft_plan_version', 'measurement_version', 'hairline_design_version') then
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
-- register_clinical_rule: platform-owner clinical governance writes
-- ---------------------------------------------------------------------------

create function graftvision_private.register_clinical_rule(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_rule_key text,
  p_payload jsonb,
  p_idempotency_key uuid
)
returns table (rule_id uuid, rule_key text, version integer, effective boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := graftvision_private.current_platform_user_id();
  v_existing record;
  v_next_version integer;
  v_new_id uuid;
  v_hash text;
begin
  if v_actor_id is null or v_actor_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'CLINICAL_RULE_IDENTITY_MISMATCH';
  end if;
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'CLINICAL_RULE_NOT_AUTHORIZED';
  end if;
  if p_rule_key is null or p_rule_key !~ '^[a-z0-9_.]{3,80}$' then
    raise exception using errcode = '22023', message = 'CLINICAL_RULE_KEY_INVALID';
  end if;
  if not graftvision_private.validate_clinical_rule_payload(p_payload) then
    raise exception using errcode = '22023', message = 'CLINICAL_RULE_PAYLOAD_INVALID';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  v_hash := encode(extensions.digest(
    concat_ws(':', p_rule_key, p_payload::text), 'sha256'), 'hex');

  perform set_config('graftvision.material_change_controlled', 'on', true);

  select id, payload_hash, result_resource_id
    into v_existing
    from public.material_change_idempotency
    where actor_platform_user_id = p_provider_identity_id
      and request_family = 'register_rule'
      and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query
      select r.id, r.rule_key, r.version, (r.effective_to is null)
      from public.clinical_rule r
      where r.id = v_existing.result_resource_id;
    return;
  end if;

  select r.version into v_next_version
    from public.clinical_rule r
    where r.rule_key = p_rule_key and r.effective_to is null
    order by r.version desc
    for update;

  if found then
    update public.clinical_rule
    set effective_to = clock_timestamp(), status = 'retired'
    where clinical_rule.rule_key = p_rule_key and clinical_rule.effective_to is null;
    v_next_version := v_next_version + 1;
  else
    v_next_version := 1;
  end if;

  insert into public.clinical_rule (
    rule_key, version, status, payload, registered_by_platform_user_id
  )
  values (p_rule_key, v_next_version, 'active', p_payload, p_provider_identity_id)
  returning id into v_new_id;

  insert into public.audit_event (
    audit_scope, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'platform', p_provider_identity_id, 'user', 'clinical_rule.registered',
    'clinical_rule', v_new_id, 'success', p_idempotency_key, 'database',
    jsonb_build_object('rule_key', p_rule_key, 'version', v_next_version)
  );

  insert into public.material_change_idempotency (
    actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id
  )
  values (
    p_provider_identity_id, 'register_rule', p_idempotency_key, v_hash, v_new_id
  );

  return query select v_new_id, p_rule_key, v_next_version, true;
end;
$$;
revoke all on function graftvision_private.register_clinical_rule(uuid, uuid, text, jsonb, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- retire_clinical_rule: platform-owner retirement of the effective version
-- ---------------------------------------------------------------------------

create function graftvision_private.retire_clinical_rule(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_rule_key text,
  p_idempotency_key uuid
)
returns table (rule_id uuid, rule_key text, version integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := graftvision_private.current_platform_user_id();
  v_existing record;
  v_row record;
  v_hash text;
begin
  if v_actor_id is null or v_actor_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'CLINICAL_RULE_IDENTITY_MISMATCH';
  end if;
  if not graftvision_private.has_platform_owner_admin_authority(
    p_session_id, p_provider_identity_id, 'ADMIN-PERM-004'
  ) then
    raise exception using errcode = '42501', message = 'CLINICAL_RULE_NOT_AUTHORIZED';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  v_hash := encode(extensions.digest(
    concat_ws(':', p_rule_key, 'retire'), 'sha256'), 'hex');

  perform set_config('graftvision.material_change_controlled', 'on', true);

  select id, payload_hash, result_resource_id
    into v_existing
    from public.material_change_idempotency
    where actor_platform_user_id = p_provider_identity_id
      and request_family = 'retire_rule'
      and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query
      select r.id, r.rule_key, r.version
      from public.clinical_rule r
      where r.id = v_existing.result_resource_id;
    return;
  end if;

  select r.id, r.rule_key, r.version into v_row
    from public.clinical_rule r
    where r.rule_key = p_rule_key and r.effective_to is null
    for update;
  if not found then
    raise exception using errcode = '02000', message = 'CLINICAL_RULE_NOT_FOUND';
  end if;

  update public.clinical_rule
  set effective_to = clock_timestamp(), status = 'retired'
  where id = v_row.id;

  insert into public.audit_event (
    audit_scope, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'platform', p_provider_identity_id, 'user', 'clinical_rule.retired',
    'clinical_rule', v_row.id, 'success', p_idempotency_key, 'database',
    jsonb_build_object('rule_key', p_rule_key, 'version', v_row.version)
  );

  insert into public.material_change_idempotency (
    actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id
  )
  values (
    p_provider_identity_id, 'retire_rule', p_idempotency_key, v_hash, v_row.id
  );

  return query select v_row.id, v_row.rule_key, v_row.version;
end;
$$;
revoke all on function graftvision_private.retire_clinical_rule(uuid, uuid, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- evaluate_material_change: Doctor-gated materiality evaluation
-- ---------------------------------------------------------------------------

create function graftvision_private.evaluate_material_change(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_resource_type text,
  p_resource_root_id uuid,
  p_from_version_id uuid,
  p_to_version_id uuid,
  p_from_revision integer,
  p_to_revision integer,
  p_changed_fields text[],
  p_idempotency_key uuid
)
returns table (
  event_id uuid,
  material boolean,
  material_fields text[],
  rule_key text,
  rule_version integer
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_context record;
  v_existing record;
  v_rule record;
  v_material_fields text[] := '{}';
  v_rule_fields text[];
  v_field text;
  v_rule_key text := null;
  v_rule_version integer := null;
  v_event_id uuid := null;
  v_sorted_fields text[];
  v_hash text;
begin
  select * into v_context
    from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);
  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'APPROVAL_IDENTITY_MISMATCH';
  end if;

  if p_resource_type not in ('graft_plan_version', 'measurement_version', 'hairline_design_version') then
    raise exception using errcode = '22023', message = 'MATERIAL_CHANGE_RESOURCE_INVALID';
  end if;
  if p_resource_root_id is null or p_from_version_id is null or p_to_version_id is null
     or p_from_version_id = p_to_version_id then
    raise exception using errcode = '22023', message = 'MATERIAL_CHANGE_VERSIONS_INVALID';
  end if;
  if p_from_revision is null or p_from_revision < 1
     or p_to_revision is null or p_to_revision < 1 then
    raise exception using errcode = '22023', message = 'MATERIAL_CHANGE_REVISIONS_INVALID';
  end if;
  if p_changed_fields is null or cardinality(p_changed_fields) = 0
     or cardinality(p_changed_fields) > 50 then
    raise exception using errcode = '22023', message = 'MATERIAL_CHANGE_FIELDS_INVALID';
  end if;
  foreach v_field in array p_changed_fields loop
    if length(btrim(v_field)) = 0 or octet_length(convert_to(v_field, 'UTF8')) > 120 then
      raise exception using errcode = '22023', message = 'MATERIAL_CHANGE_FIELDS_INVALID';
    end if;
  end loop;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  select array_agg(f order by f) into v_sorted_fields
    from unnest(p_changed_fields) as f;
  v_hash := encode(extensions.digest(
    concat_ws(':', p_resource_root_id::text, p_to_version_id::text,
              array_to_string(v_sorted_fields, ',')), 'sha256'), 'hex');

  perform set_config('graftvision.material_change_controlled', 'on', true);

  select id, payload_hash, result_resource_id
    into v_existing
    from public.material_change_idempotency
    where actor_platform_user_id = p_provider_identity_id
      and request_family = 'evaluate'
      and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    -- Replay: material evaluations stored the event id; non-material
    -- evaluations stored the version id, which matches no event row.
    return query
      select e.id, e.id is not null, coalesce(e.material_fields, '{}'),
             e.rule_key, e.rule_version
      from (select 1) as one
      left join public.material_change_event e
        on e.id = v_existing.result_resource_id;
    return;
  end if;

  -- Evaluate against every effective rule that governs this resource type.
  for v_rule in
    select r.rule_key, r.version, r.payload
      from public.clinical_rule r
      where r.effective_to is null
        and (r.payload -> 'resource_types') ? p_resource_type
      order by r.rule_key
  loop
    select array_agg(f) into v_rule_fields
      from jsonb_array_elements_text(v_rule.payload -> 'material_fields') as f;
    foreach v_field in array v_rule_fields loop
      if v_field = any (p_changed_fields) and not (v_field = any (v_material_fields)) then
        v_material_fields := v_material_fields || v_field;
      end if;
    end loop;
    if cardinality(v_material_fields) > 0 and v_rule_key is null then
      v_rule_key := v_rule.rule_key;
      v_rule_version := v_rule.version;
    end if;
  end loop;

  if cardinality(v_material_fields) > 0 then
    -- Exactly-one evaluation per new version: concurrent callers converge on
    -- the first committed event.
    insert into public.material_change_event (
      clinic_id, resource_type, resource_root_id, from_version_id, to_version_id,
      from_revision, to_revision, rule_key, rule_version, changed_fields,
      material_fields, evaluation_payload, detected_by_platform_user_id
    )
    values (
      p_clinic_id, p_resource_type, p_resource_root_id, p_from_version_id, p_to_version_id,
      p_from_revision, p_to_revision, v_rule_key, v_rule_version, p_changed_fields,
      v_material_fields,
      jsonb_build_object(
        'resource_type', p_resource_type,
        'from_revision', p_from_revision,
        'to_revision', p_to_revision
      ),
      p_provider_identity_id
    )
    on conflict (resource_root_id, to_version_id) do nothing
    returning id into v_event_id;

    if v_event_id is null then
      select e.id, e.material_fields, e.rule_key, e.rule_version
        into v_event_id, v_material_fields, v_rule_key, v_rule_version
        from public.material_change_event e
        where e.resource_root_id = p_resource_root_id and e.to_version_id = p_to_version_id;
    else
      insert into public.audit_event (
        audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
        resource_type, resource_id, outcome, request_id, source_application, metadata
      )
      values (
        'clinic', p_clinic_id, p_provider_identity_id, 'user',
        'approval.material_change_detected', 'material_change_event', v_event_id,
        'success', p_idempotency_key, 'database',
        jsonb_build_object(
          'resource_type', p_resource_type,
          'resource_root_id', p_resource_root_id,
          'to_version_id', p_to_version_id,
          'rule_key', v_rule_key,
          'rule_version', v_rule_version,
          'material_fields', v_material_fields
        )
      );
    end if;
  end if;

  -- The draft pointer always advances to the newest version, material or not,
  -- so the review queue never shows a stale draft.
  insert into public.approval_pointer (
    clinic_id, resource_type, resource_root_id, new_draft_version_id, new_draft_revision
  )
  values (p_clinic_id, p_resource_type, p_resource_root_id, p_to_version_id, p_to_revision)
  on conflict (clinic_id, resource_type, resource_root_id) do update
  set new_draft_version_id = excluded.new_draft_version_id,
      new_draft_revision = excluded.new_draft_revision,
      updated_at = clock_timestamp();

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', p_clinic_id, p_provider_identity_id, 'user',
    'approval.pointer_updated', 'approval_pointer', p_resource_root_id,
    'success', p_idempotency_key, 'database',
    jsonb_build_object(
      'resource_type', p_resource_type,
      'new_draft_version_id', p_to_version_id,
      'material', cardinality(v_material_fields) > 0
    )
  );

  insert into public.material_change_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id
  )
  values (
    p_clinic_id, p_provider_identity_id, 'evaluate', p_idempotency_key, v_hash,
    coalesce(v_event_id, p_to_version_id)
  );

  return query select v_event_id, cardinality(v_material_fields) > 0,
    v_material_fields, v_rule_key, v_rule_version;
end;
$$;
revoke all on function graftvision_private.evaluate_material_change(
  uuid, uuid, uuid, text, uuid, uuid, uuid, integer, integer, text[], uuid
) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- override_material_change: recorded clinical override of an invalidation
-- ---------------------------------------------------------------------------

create function graftvision_private.override_material_change(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_material_change_event_id uuid,
  p_clinical_reason text,
  p_idempotency_key uuid
)
returns table (override_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_context record;
  v_event record;
  v_existing record;
  v_override_id uuid := null;
  v_reason text;
  v_hash text;
begin
  select * into v_event
    from public.material_change_event
    where id = p_material_change_event_id
    for update;
  if not found then
    raise exception using errcode = '02000', message = 'MATERIAL_CHANGE_EVENT_NOT_FOUND';
  end if;

  select * into v_context
    from graftvision_private.assert_approval_doctor_authority(p_session_id, v_event.clinic_id);
  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'APPROVAL_IDENTITY_MISMATCH';
  end if;

  v_reason := btrim(p_clinical_reason);
  if v_reason is null or v_reason = ''
     or octet_length(convert_to(v_reason, 'UTF8')) > 1000 then
    raise exception using errcode = '22023', message = 'INVALIDATION_OVERRIDE_REASON_REQUIRED';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  v_hash := encode(extensions.digest(
    concat_ws(':', p_material_change_event_id::text, v_reason), 'sha256'), 'hex');

  perform set_config('graftvision.material_change_controlled', 'on', true);

  select id, payload_hash, result_resource_id
    into v_existing
    from public.material_change_idempotency
    where actor_platform_user_id = p_provider_identity_id
      and request_family = 'override'
      and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select v_existing.result_resource_id;
    return;
  end if;

  -- One override per event; concurrent callers converge on the first row.
  insert into public.invalidation_override (
    clinic_id, material_change_event_id, override_reason, overridden_by_platform_user_id
  )
  values (
    v_event.clinic_id, p_material_change_event_id, v_reason, p_provider_identity_id
  )
  on conflict (material_change_event_id) do nothing
  returning id into v_override_id;

  if v_override_id is null then
    select id into v_override_id
      from public.invalidation_override
      where material_change_event_id = p_material_change_event_id;
  else
    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    )
    values (
      'clinic', v_event.clinic_id, p_provider_identity_id, 'user',
      'approval.invalidation_overridden', 'invalidation_override', v_override_id,
      'success', p_idempotency_key, 'database',
      jsonb_build_object(
        'material_change_event_id', p_material_change_event_id,
        'rule_key', v_event.rule_key,
        'rule_version', v_event.rule_version,
        'material_fields', v_event.material_fields,
        'clinical_reason', v_reason
      )
    );
  end if;

  insert into public.material_change_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id
  )
  values (
    v_event.clinic_id, p_provider_identity_id, 'override', p_idempotency_key,
    v_hash, v_override_id
  );

  return query select v_override_id;
end;
$$;
revoke all on function graftvision_private.override_material_change(uuid, uuid, uuid, text, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- note_approval_decision: advance the current-approved pointer after a decision
-- ---------------------------------------------------------------------------

create function graftvision_private.note_approval_decision(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_resource_type text,
  p_resource_root_id uuid,
  p_approval_id uuid,
  p_decision text,
  p_idempotency_key uuid
)
returns table (pointer_updated boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_context record;
  v_approval record;
  v_existing record;
  v_hash text;
  v_updated boolean := false;
begin
  select * into v_context
    from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);
  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'APPROVAL_IDENTITY_MISMATCH';
  end if;

  if p_resource_type not in ('graft_plan_version', 'measurement_version', 'hairline_design_version') then
    raise exception using errcode = '22023', message = 'MATERIAL_CHANGE_RESOURCE_INVALID';
  end if;
  if p_decision not in ('approved', 'rejected') then
    raise exception using errcode = '22023', message = 'APPROVAL_DECISION_INVALID';
  end if;
  if p_idempotency_key is null then
    raise exception using errcode = '22023', message = 'IDEMPOTENCY_KEY_REQUIRED';
  end if;

  v_hash := encode(extensions.digest(
    concat_ws(':', p_approval_id::text, p_decision), 'sha256'), 'hex');

  perform set_config('graftvision.material_change_controlled', 'on', true);

  select id, payload_hash into v_existing
    from public.material_change_idempotency
    where actor_platform_user_id = p_provider_identity_id
      and request_family = 'note_decision'
      and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '23505', message = 'IDEMPOTENCY_KEY_REUSED';
    end if;
    return query select true;
    return;
  end if;

  select id, clinic_id, resource_type, resource_root_id, resource_id, approval_status
    into v_approval
    from public.approval_request
    where id = p_approval_id
    for update;
  if not found then
    raise exception using errcode = '02000', message = 'APPROVAL_NOT_FOUND';
  end if;
  if v_approval.clinic_id <> p_clinic_id
     or v_approval.resource_type <> p_resource_type
     or v_approval.resource_root_id <> p_resource_root_id then
    raise exception using errcode = '22023', message = 'APPROVAL_POINTER_MISMATCH';
  end if;
  if (p_decision = 'approved' and v_approval.approval_status <> 'approved')
     or (p_decision = 'rejected' and v_approval.approval_status <> 'rejected') then
    raise exception using errcode = '22023', message = 'APPROVAL_DECISION_MISMATCH';
  end if;

  if p_decision = 'approved' then
    insert into public.approval_pointer (
      clinic_id, resource_type, resource_root_id,
      current_approved_approval_id, current_approved_version_id
    )
    values (p_clinic_id, p_resource_type, p_resource_root_id, p_approval_id, v_approval.resource_id)
    on conflict (clinic_id, resource_type, resource_root_id) do update
    set current_approved_approval_id = excluded.current_approved_approval_id,
        current_approved_version_id = excluded.current_approved_version_id,
        -- The reviewed draft is no longer pending once its approval lands.
        new_draft_version_id = case
          when public.approval_pointer.new_draft_version_id = excluded.current_approved_version_id
          then null else public.approval_pointer.new_draft_version_id end,
        new_draft_revision = case
          when public.approval_pointer.new_draft_version_id = excluded.current_approved_version_id
          then null else public.approval_pointer.new_draft_revision end,
        updated_at = clock_timestamp();
    v_updated := true;
  end if;

  if v_updated then
    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    )
    values (
      'clinic', p_clinic_id, p_provider_identity_id, 'user',
      'approval.pointer_updated', 'approval_pointer', p_resource_root_id,
      'success', p_idempotency_key, 'database',
      jsonb_build_object(
        'resource_type', p_resource_type,
        'decision', p_decision,
        'approval_id', p_approval_id,
        'approved_version_id', v_approval.resource_id
      )
    );
  end if;

  insert into public.material_change_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id
  )
  values (
    p_clinic_id, p_provider_identity_id, 'note_decision', p_idempotency_key,
    v_hash, p_approval_id
  );

  return query select v_updated;
end;
$$;
revoke all on function graftvision_private.note_approval_decision(
  uuid, uuid, uuid, text, uuid, uuid, text, uuid
) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- version_requires_reapproval: predicate for server/UI gating
-- ---------------------------------------------------------------------------

create function graftvision_private.version_requires_reapproval(
  p_resource_root_id uuid,
  p_version_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.material_change_event e
    where e.resource_root_id = p_resource_root_id
      and e.to_version_id = p_version_id
  );
$$;
revoke all on function graftvision_private.version_requires_reapproval(uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- read_material_change_state: Doctor-scoped read model
-- ---------------------------------------------------------------------------

create function graftvision_private.read_material_change_state(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_clinic_id uuid,
  p_resource_type text,
  p_resource_root_id uuid
)
returns table (
  pointer jsonb,
  material_change_events jsonb,
  invalidation_overrides jsonb
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_context record;
  v_actor_id uuid := graftvision_private.current_platform_user_id();
begin
  if v_actor_id is null or v_actor_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'MATERIAL_CHANGE_READ_IDENTITY_MISMATCH';
  end if;
  select * into v_context
    from graftvision_private.assert_approval_doctor_authority(p_session_id, p_clinic_id);

  if p_resource_type not in ('graft_plan_version', 'measurement_version', 'hairline_design_version') then
    raise exception using errcode = '22023', message = 'MATERIAL_CHANGE_RESOURCE_INVALID';
  end if;

  return query
  select
    (select to_jsonb(p)
     from public.approval_pointer p
     where p.clinic_id = p_clinic_id
       and p.resource_type = p_resource_type
       and p.resource_root_id = p_resource_root_id),
    coalesce((
      select jsonb_agg(to_jsonb(e) order by e.detected_at)
      from public.material_change_event e
      where e.clinic_id = p_clinic_id
        and e.resource_type = p_resource_type
        and e.resource_root_id = p_resource_root_id
    ), '[]'::jsonb),
    coalesce((
      select jsonb_agg(to_jsonb(o) order by o.recorded_at)
      from public.invalidation_override o
      join public.material_change_event e on e.id = o.material_change_event_id
      where e.clinic_id = p_clinic_id
        and e.resource_type = p_resource_type
        and e.resource_root_id = p_resource_root_id
    ), '[]'::jsonb);
end;
$$;
revoke all on function graftvision_private.read_material_change_state(uuid, uuid, uuid, text, uuid)
  from public, anon, authenticated;
