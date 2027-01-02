-- Migration: fix idempotency lookups selecting non-existent id column.
--
-- public.material_change_idempotency has no id column (its PK is
-- actor_platform_user_id, request_family, idempotency_key), but five
-- functions selected id from it, failing with 'column "id" does not exist'.
-- The id was never used; drop it from the selects.
--
-- graftvision:dangerous-sql-approved task=APPROVAL-004
-- graftvision:dangerous-sql-reason The only UPDATEs are the clinical-rule
--   retirements inside register/retire_clinical_rule, carried forward
--   unchanged from the APPROVAL-004 material-change migration: platform-owner
--   authority check, row lock, idempotency ledger, and audit row on every
--   write. No data is backfilled or deleted by this migration.
-- graftvision:corrective-plan Forward-fix through an additive migration;
--   registry versions remain immutable once written.

create or replace function graftvision_private.register_clinical_rule(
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
  if p_rule_key is null or p_rule_key !~ '^[a-z0-9_.-]{3,80}$' then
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

  select payload_hash, result_resource_id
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

create or replace function graftvision_private.retire_clinical_rule(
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

  select payload_hash, result_resource_id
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

create or replace function graftvision_private.evaluate_material_change(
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

  select payload_hash, result_resource_id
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

create or replace function graftvision_private.override_material_change(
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

  select payload_hash, result_resource_id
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

create or replace function graftvision_private.note_approval_decision(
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

  select payload_hash into v_existing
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

revoke all on function graftvision_private.register_clinical_rule(uuid, uuid, text, jsonb, uuid)
  from public, anon, authenticated;

revoke all on function graftvision_private.retire_clinical_rule(uuid, uuid, text, uuid)
  from public, anon, authenticated;

revoke all on function graftvision_private.evaluate_material_change(
  uuid, uuid, uuid, text, uuid, uuid, uuid, integer, integer, text[], uuid
) from public, anon, authenticated;

revoke all on function graftvision_private.override_material_change(uuid, uuid, uuid, text, uuid)
  from public, anon, authenticated;

revoke all on function graftvision_private.note_approval_decision(
  uuid, uuid, uuid, text, uuid, uuid, text, uuid
) from public, anon, authenticated;

