-- PRESENT-001: approved presentation manifests.
--
-- A presentation manifest is an ordered, audited allowlist of
-- already-APPROVED clinical items for one patient/consultation, suitable for
-- later patient-facing display. There is no realtime foundation here
-- (PRESENT-002 does not exist): no sockets, no live sessions, no display
-- control. Manifests never author content; they only reference clinical
-- items that a Doctor has already approved through the APPROVAL-002
-- approval_request domain.
--
-- Doctor-authored only, never system-generated: every manifest version is
-- created by a verified Doctor in the clinic. Every item in the items
-- array must resolve to an approval_request row that (a) belongs to the
-- same clinic, (b) has approval_status = 'approved', (c) carries a
-- resource_type inside the presentation allowlist, and (d) matches the
-- item's declared item_kind. Unapproved, foreign-clinic, foreign-patient,
-- unknown-approval, empty, duplicate-order, and kind-mismatched payloads
-- are rejected with explicit codes.
--
-- Consultation scoping rationale: the approval_request table has NO
-- consultation_id, so the consultation link lives on the manifest root
-- itself: one patient/consultation per manifest root, enforced by the
-- (clinic_id, consultation_id) foreign key and by copying the
-- consultation's patient_id onto every manifest/version row. Approvals
-- are validated for clinic + patient + approved status + resource_type
-- allowlist; the manifest's consultation identity is audited on every
-- version so a later reader can prove which consultation the items were
-- assembled for.
--
-- Conditions from Dr Sheraz's signed clinical approval (2026-09-29):
--   (1) Manifests contain ONLY doctor-approved items, never system
--       proposals; nothing here creates, edits, or infers clinical content.
--   (2) No clinic-specific logic is hardcoded; the item-kind allowlist is a
--       shared vocabulary also enforced by approval_request's own check
--       constraint.
--   (3) Every save writes audit_event rows; versions are immutable.
--   (4) Formal actions are Doctor-only with provider identity checks.
--   (5) Synthetic fixtures only; no clinical-validity claims.
--
-- Task: PRESENT-001
-- graftvision:dangerous-sql-approved task=PRESENT-001
-- graftvision:dangerous-sql-reason Controlled presentation manifest saves
--   with verified Doctor authority, per-item approved-clinical-item
--   validation, revision checks, idempotency, tenant-scoped sources, and
--   audit writes.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Manifest versions are immutable; a new save appends a new version.

create table public.presentation_manifest (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  manifest_label text not null check (manifest_label <> '' and length(manifest_label) <= 120),
  current_version_id uuid,
  revision integer not null default 0 check (revision >= 0),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id)
);

create table public.presentation_manifest_version (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id),
  patient_id uuid not null references public.patient(id),
  consultation_id uuid not null references public.consultation(id),
  presentation_manifest_id uuid not null,
  version_number integer not null check (version_number > 0),
  items jsonb not null
    check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) > 0),
  supersedes_version_id uuid,
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid not null references public.platform_user(id),
  unique (clinic_id, id),
  unique (presentation_manifest_id, version_number),
  foreign key (clinic_id, presentation_manifest_id) references public.presentation_manifest(clinic_id, id),
  foreign key (clinic_id, consultation_id) references public.consultation(clinic_id, id),
  foreign key (clinic_id, supersedes_version_id) references public.presentation_manifest_version(clinic_id, id)
);

create table public.presentation_manifest_idempotency (
  clinic_id uuid not null references public.clinic(id),
  actor_platform_user_id uuid not null references public.platform_user(id),
  request_family text not null check (request_family in ('save')),
  idempotency_key uuid not null,
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  result_resource_id uuid not null,
  result_version_id uuid not null,
  result_revision integer not null check (result_revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

create index presentation_manifest_context_idx
  on public.presentation_manifest(clinic_id, patient_id, consultation_id);
create index presentation_manifest_version_context_idx
  on public.presentation_manifest_version(clinic_id, consultation_id, presentation_manifest_id, version_number desc);

alter table public.presentation_manifest enable row level security;
alter table public.presentation_manifest force row level security;
alter table public.presentation_manifest_version enable row level security;
alter table public.presentation_manifest_version force row level security;
alter table public.presentation_manifest_idempotency enable row level security;
alter table public.presentation_manifest_idempotency force row level security;
revoke all on public.presentation_manifest, public.presentation_manifest_version, public.presentation_manifest_idempotency
  from public, anon, authenticated;

create trigger presentation_manifest_controlled
  before insert or update or delete on public.presentation_manifest
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger presentation_manifest_version_controlled
  before insert or update or delete on public.presentation_manifest_version
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();
create trigger presentation_manifest_idempotency_controlled
  before insert or update or delete on public.presentation_manifest_idempotency
  for each row execute function graftvision_private.enforce_controlled_consultation_mutation();

-- ---------------------------------------------------------------------------
-- Audit catalog (superset + PRESENT-001 entries).
-- Superset of the APPROVAL-003 catalog plus the sibling GRAFT-001 entries
-- (graft.plan_version_created, graft.plan_invalidated, graft_plan,
-- graft_plan_version) and presentation.manifest_created,
-- presentation.manifest_version_created, presentation_manifest,
-- presentation_manifest_version. No existing function or table is otherwise
-- modified.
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
    'graft_plan', 'graft_plan_version', 'hairline_design', 'hairline_design_version',
    'invalidation_override', 'material_change_event', 'measurement', 'measurement_version',
    'model_annotation_package', 'patient', 'patient_privacy_acknowledgement', 'platform_user',
    'platform_user_role', 'preliminary_assessment', 'presentation_manifest',
    'presentation_manifest_version', 'reconstruction_artifact', 'reconstruction_input_manifest',
    'reconstruction_job', 'reconstruction_output_manifest', 'reconstruction_prepared_asset',
    'reconstruction_prepared_manifest', 'review_notification', 'scan_analyzer_handoff',
    'scan_capture_asset', 'scan_capture_quality_result', 'scan_session', 'storage_object_key',
    'system'
  );
$$;

revoke all on function graftvision_private.is_valid_audit_action(text), graftvision_private.is_valid_audit_resource_type(text)
from public, anon, authenticated;

-- Verified same-clinic Doctor authority for the presentation manifest domain.
create function graftvision_private.assert_presentation_doctor_authority(
  p_session_id uuid,
  p_clinic_id uuid
)
returns table (platform_user_id uuid, clinic_membership_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := graftvision_private.current_platform_user_id();
begin
  if v_actor_id is null then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  return query
  select u.id, m.id
  from public.application_session s
  join public.platform_user u on u.id = s.platform_user_id
  join public.clinic c on c.id = s.clinic_id
  join public.clinic_membership m
    on m.platform_user_id = u.id
    and m.clinic_id = s.clinic_id
  join public.clinic_membership_role cmr
    on cmr.clinic_membership_id = m.id
    and cmr.role_code = 'DOCTOR'
  join public.doctor_verification dv
    on dv.clinic_id = m.clinic_id
    and dv.platform_user_id = m.platform_user_id
  where s.id = p_session_id
    and s.platform_user_id = v_actor_id
    and s.authority_scope = 'clinic'
    and s.clinic_id = p_clinic_id
    and u.status = 'active'
    and c.status = 'active'
    and m.membership_status = 'active'
    and dv.status = 'verified'
    and dv.expires_at > clock_timestamp();

  if not found then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;
end;
$$;

revoke all on function graftvision_private.assert_presentation_doctor_authority(uuid, uuid)
from public, anon, authenticated;

-- Item vocabulary for presentation manifests. A manifest item references one
-- already-approved clinical approval; the kind must match the approval's own
-- resource_type, which is additionally constrained by approval_request's
-- check constraint to this exact vocabulary.
create function graftvision_private.presentation_item_kind_valid(p_kind text)
returns boolean
language plpgsql immutable set search_path = '' as $$
begin
  return p_kind in (
    'graft_plan_version', 'measurement_version', 'hairline_design_version', 'report_version'
  );
end;
$$;

revoke all on function graftvision_private.presentation_item_kind_valid(text)
from public, anon, authenticated;

-- Controlled save: creates the manifest root on first save and appends a
-- new immutable, ordered version on every save. Every item is validated
-- against the approval_request domain before anything is written.
create function graftvision_private.save_presentation_manifest(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_consultation_id uuid,
  p_manifest_id uuid,
  p_manifest_label text,
  p_items jsonb,
  p_expected_revision integer,
  p_idempotency_key uuid
) returns table (manifest_id uuid, version_id uuid, revision integer, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_consultation public.consultation%rowtype;
  v_manifest public.presentation_manifest%rowtype;
  v_version_id uuid;
  v_revision integer;
  v_existing public.presentation_manifest_idempotency%rowtype;
  v_hash text;
  v_item jsonb;
  v_item_kind text;
  v_approval_id text;
  v_label text;
  v_order integer;
  v_approval public.approval_request%rowtype;
  v_orders integer[] := '{}';
begin
  select * into strict v_consultation
  from public.consultation
  where id = p_consultation_id;

  select platform_user_id into strict v_context
  from graftvision_private.assert_presentation_doctor_authority(p_session_id, v_consultation.clinic_id);

  if v_context.platform_user_id <> p_provider_identity_id then
    raise exception using errcode = '42501', message = 'PRESENTATION_NOT_DOCTOR_AUTHORIZED';
  end if;

  if p_manifest_label is null or p_manifest_label = '' or length(p_manifest_label) > 120 then
    raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
  end if;

  for v_item in select jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;
    if not (v_item ?& array['item_kind', 'approval_id', 'label', 'display_order']) then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;
    if (select count(*) from jsonb_object_keys(v_item)) <> 4 then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;

    v_item_kind := v_item ->> 'item_kind';
    if not graftvision_private.presentation_item_kind_valid(v_item_kind) then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;

    v_approval_id := v_item ->> 'approval_id';
    begin
      perform v_approval_id::uuid;
    exception when others then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end;

    v_label := v_item ->> 'label';
    if v_label is null or v_label = '' or length(v_label) > 160 then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;

    begin
      v_order := (v_item ->> 'display_order')::integer;
    exception when others then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end;
    if v_order is null or v_order < 0 then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;
    if v_order = any(v_orders) then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;
    v_orders := v_orders || v_order;

    -- Every item must resolve to an already-approved clinical approval in
    -- the same clinic (and the same patient when the approval carries a
    -- patient_id); the declared kind must match the approval's resource_type.
    select * into v_approval
    from public.approval_request
    where id = v_approval_id::uuid
    for update;
    if not found then
      raise exception using errcode = '02000', message = 'PRESENTATION_APPROVAL_UNKNOWN';
    end if;
    if v_approval.clinic_id <> v_consultation.clinic_id then
      raise exception using errcode = '42501', message = 'PRESENTATION_ITEM_FOREIGN';
    end if;
    if v_approval.patient_id is not null and v_approval.patient_id <> v_consultation.patient_id then
      raise exception using errcode = '42501', message = 'PRESENTATION_ITEM_FOREIGN';
    end if;
    if v_approval.approval_status <> 'approved' then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEM_UNAPPROVED';
    end if;
    if v_approval.resource_type <> v_item_kind then
      raise exception using errcode = '22023', message = 'PRESENTATION_ITEMS_INVALID';
    end if;
  end loop;

  v_hash := encode(extensions.digest(concat_ws(':',
    coalesce(p_manifest_id::text, 'new'), p_consultation_id::text, p_manifest_label,
    p_items::text, p_expected_revision::text), 'sha256'), 'hex');

  select * into v_existing
  from public.presentation_manifest_idempotency
  where clinic_id = v_consultation.clinic_id
    and actor_platform_user_id = v_context.platform_user_id
    and request_family = 'save'
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.payload_hash <> v_hash then
      raise exception using errcode = '40001', message = 'PRESENTATION_IDEMPOTENCY_MISMATCH';
    end if;
    return query select v_existing.result_resource_id, v_existing.result_version_id, v_existing.result_revision, false;
    return;
  end if;

  perform set_config('graftvision.consultation_controlled', 'on', true);
  if p_manifest_id is null then
    if p_expected_revision <> 0 then
      raise exception using errcode = '40001', message = 'PRESENTATION_REVISION_CONFLICT';
    end if;
    insert into public.presentation_manifest (
      clinic_id, patient_id, consultation_id, manifest_label, created_by, updated_by
    )
    values (
      v_consultation.clinic_id, v_consultation.patient_id, p_consultation_id,
      p_manifest_label, v_context.platform_user_id, v_context.platform_user_id
    )
    returning * into v_manifest;
    v_revision := 1;

    insert into public.audit_event (
      audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
      resource_type, resource_id, outcome, request_id, source_application, metadata
    )
    values (
      'clinic', v_consultation.clinic_id, v_context.platform_user_id, 'user',
      'presentation.manifest_created', 'presentation_manifest', v_manifest.id, 'success',
      p_idempotency_key, 'web',
      jsonb_build_object(
        'consultation_id', p_consultation_id,
        'item_count', jsonb_array_length(p_items),
        'approved_items_only', true
      )
    );
  else
    select * into strict v_manifest
    from public.presentation_manifest
    where id = p_manifest_id
    for update;
    if v_manifest.clinic_id <> v_consultation.clinic_id or v_manifest.consultation_id <> p_consultation_id then
      raise exception using errcode = '42501', message = 'PRESENTATION_ITEM_FOREIGN';
    end if;
    if v_manifest.revision <> p_expected_revision then
      raise exception using errcode = '40001', message = 'PRESENTATION_REVISION_CONFLICT';
    end if;
    v_revision := v_manifest.revision + 1;
  end if;

  insert into public.presentation_manifest_version (
    clinic_id, patient_id, consultation_id, presentation_manifest_id, version_number,
    items, supersedes_version_id, created_by
  )
  values (
    v_consultation.clinic_id, v_consultation.patient_id, p_consultation_id,
    v_manifest.id, v_revision,
    p_items, v_manifest.current_version_id, v_context.platform_user_id
  )
  returning id into v_version_id;

  update public.presentation_manifest
  set current_version_id = v_version_id, revision = v_revision,
      updated_at = clock_timestamp(), updated_by = v_context.platform_user_id
  where id = v_manifest.id;

  insert into public.audit_event (
    audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
    resource_type, resource_id, outcome, request_id, source_application, metadata
  )
  values (
    'clinic', v_consultation.clinic_id, v_context.platform_user_id, 'user',
    'presentation.manifest_version_created', 'presentation_manifest_version', v_version_id,
    'success', p_idempotency_key, 'web',
    jsonb_build_object(
      'manifest_id', v_manifest.id,
      'consultation_id', p_consultation_id,
      'version_number', v_revision,
      'item_count', jsonb_array_length(p_items),
      'approved_items_only', true
    )
  );

  insert into public.presentation_manifest_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    payload_hash, result_resource_id, result_version_id, result_revision
  )
  values (
    v_consultation.clinic_id, v_context.platform_user_id, 'save', p_idempotency_key,
    v_hash, v_manifest.id, v_version_id, v_revision
  );

  return query select v_manifest.id, v_version_id, v_revision, true;
end;
$$;

revoke all on function graftvision_private.save_presentation_manifest(uuid, uuid, uuid, uuid, text, jsonb, integer, uuid)
from public, anon, authenticated;
