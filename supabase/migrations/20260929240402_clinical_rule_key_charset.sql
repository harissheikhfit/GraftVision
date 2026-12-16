-- Owner SaaS track — clinical-rule key charset repair.
--
-- The clinical_rule registry (APPROVAL-004) constrained rule_key to
-- '^[a-z0-9_.]{3,80}$' in both the table check constraint and
-- register_clinical_rule. Hyphens were therefore unregistrable.
--
-- Every rule-governed domain standardized on hyphenated keys, so without
-- this repair their pgTAP registrations raise CLINICAL_RULE_KEY_INVALID
-- and the suites fail:
--   report-disclosure-v1 (REPORT-001), report-content-checklist-v1 (REPORT-002),
--   report-pdf-v1 (REPORT-003), report-share-v1 (REPORT-004),
--   surgery-transition-v1 (SURGERY-001), support-access-v1 (SUPPORT-001),
--   entitlement-v1 (ENTITLEMENT-001).
-- PRESENT-002 worked around the restriction with 'presentation.session_limits'
-- and OBSERVE-004 with 'observe.backup_v1'; both remain valid under the
-- relaxed charset.
--
-- Decision: relax the charset to '^[a-z0-9_.-]{3,80}$' (one additive
-- migration) rather than renaming seven established keys across migrations,
-- tests, boundaries, and reviewed docs. Hyphens are syntactic; allowing them
-- does not weaken the governance properties of the registry (platform-owner
-- only registration, payload validation, idempotent versioning, audit).
--
-- Task: SUPPORT-001 (unblocks support-access-v1 and entitlement-v1 registration)
-- graftvision:dangerous-sql-approved task=SUPPORT-001
-- graftvision:dangerous-sql-reason Relax the clinical_rule key charset so the
--   hyphenated rule keys used by the report, surgery, support, and
--   entitlement domains can be registered; reproduces register_clinical_rule
--   exactly with only the key regex changed; no data touched.
-- graftvision:corrective-plan Forward-fix through an additive migration.
--   Historical migrations remain unchanged.

-- ---------------------------------------------------------------------------
-- Relax the rule_key check constraint.
-- ---------------------------------------------------------------------------

alter table public.clinical_rule
  drop constraint clinical_rule_rule_key_check;

alter table public.clinical_rule
  add constraint clinical_rule_rule_key_check
  check (rule_key ~ '^[a-z0-9_.-]{3,80}$');

-- ---------------------------------------------------------------------------
-- register_clinical_rule: identical to the APPROVAL-004 version except the
-- key charset now permits hyphens.
-- ---------------------------------------------------------------------------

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
