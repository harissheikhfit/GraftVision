-- GraftVision migration
-- Task: SUPPORT-001
-- Purpose: Extend the audit metadata allowlist with the four follow-up keys
--   the SUPPORT-001 approve, activation, revoke, and action-log audit
--   inserts write, with strict per-key validation. Strict superset of the
--   20261014000002 validator: every previously allowed key keeps its rule.
-- Created UTC: 20261014120001
-- Category: additive function replacement, audit allowlist extension
-- Compatibility: Additive only; the audit_event table, the controlled
--   writers, and every other validator are unchanged. Audit inserts that
--   validated before still validate; inserts using the four new keys
--   below now validate when their values are well-formed.
-- Transaction and locks: Function replacement only; no table rewrite.
-- Tenant and RLS impact: None; the validator is a pure allowlist check.
-- Data impact: No rows inserted, changed, or removed.
-- Verification: Updated pgTAP
--   supabase/tests/database/support_audit_metadata.test.sql (plan(36))
--   plus Vitest coverage in
--   packages/database/src/audit/audit-event.test.ts. pgTAP execution
--   pending on Docker-capable hardware.
-- Corrective plan: Forward-fix with a later reviewed migration.
--
-- Approved scope (Haris, 2026-10-14): add EXACTLY these four keys, with
-- the value shapes verified against the SUPPORT-001 migrations:
--   - grant_id: UUID-format string (p_grant_id in the activation and
--     action-log inserts; v_grant.id is a uuid column).
--   - action: exactly 'view', 'diagnose' or 'configure' — the only values
--     assert_support_action_allowed permits (20260929240103, line 250).
--     The forbidden actions ('clinical_approve', 'role_change', 'share',
--     'export', 'delete') are rejected before logging and stay rejected
--     here too.
--   - expires_at: ISO-8601 timestamptz string as emitted by
--     jsonb_build_object on a timestamptz value (approve insert); the
--     value must match the strict shape AND cast to timestamptz, so
--     impossible dates such as month 13 are rejected.
--   - ended_activation_count: integer 0..1000000 (v_ended_count is
--     declared integer := 0 and incremented per ended activation;
--     consistent with the codebase's other bounded counts).
-- The 2048-byte cap and the rejection of every other key are unchanged.

create or replace function graftvision_private.is_valid_audit_metadata(candidate jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  metadata_key text;
  metadata_value jsonb;
begin
  if candidate is null
    or jsonb_typeof(candidate) <> 'object'
    or octet_length(convert_to(candidate::text, 'UTF8')) > 2048 then
    return false;
  end if;

  for metadata_key, metadata_value in
    select key, value from jsonb_each(candidate)
  loop
    case metadata_key
      when 'affected_count', 'current_revision', 'expected_revision', 'new_version', 'result_revision',
           'ended_activation_count' then
        if jsonb_typeof(metadata_value) <> 'number'
          or metadata_value::text !~ '^[0-9]{1,7}$'
          or metadata_value::text::bigint > 1000000 then
          return false;
        end if;
      when 'duration_hours' then
        if jsonb_typeof(metadata_value) <> 'number'
          or metadata_value::text !~ '^[0-9]{1,7}$'
          or metadata_value::text::bigint < 1
          or metadata_value::text::bigint > 1000000 then
          return false;
        end if;
      when 'changed_fields' then
        if jsonb_typeof(metadata_value) <> 'array'
          or jsonb_array_length(metadata_value) > 32
          or exists (
            select 1
            from jsonb_array_elements(metadata_value) as item(value)
            where jsonb_typeof(item.value) <> 'string'
              or item.value #>> '{}' !~ '^[a-z][a-z0-9_]{0,62}$'
          ) then
          return false;
        end if;
      when 'scan_session_id', 'asset_id', 'engineer_platform_user_id', 'grant_id' then
        if jsonb_typeof(metadata_value) <> 'string'
          or metadata_value #>> '{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
          return false;
        end if;
      when 'patient_id' then
        if jsonb_typeof(metadata_value) <> 'null'
          and (
            jsonb_typeof(metadata_value) <> 'string'
            or metadata_value #>> '{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
          ) then
          return false;
        end if;
      when 'module_scope' then
        if jsonb_typeof(metadata_value) <> 'string'
          or metadata_value #>> '{}' not in (
            'patients', 'consultations', 'scans', 'measurements',
            'graft_plans', 'reports', 'clinic_settings',
            'user_management', 'subscription_billing', 'report_metadata'
          ) then
          return false;
        end if;
      when 'action' then
        if jsonb_typeof(metadata_value) <> 'string'
          or metadata_value #>> '{}' not in ('view', 'diagnose', 'configure') then
          return false;
        end if;
      when 'expires_at' then
        if jsonb_typeof(metadata_value) <> 'string'
          or metadata_value #>> '{}' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$' then
          return false;
        end if;
        begin
          perform (metadata_value #>> '{}')::timestamptz;
        exception
          when others then
            return false;
        end;
      when 'assigned_role', 'capture_step', 'device_label', 'error_code', 'new_status',
           'operation_code', 'outcome_code', 'override_reason_code', 'policy_decision_code',
           'plan_code', 'previous_plan_code', 'previous_status', 'prior_quality_state',
           'quality_state', 'removed_role',
           'reason_code', 'route_family', 'storage_object_class', 'validator_version' then
        if jsonb_typeof(metadata_value) <> 'string'
          or metadata_value #>> '{}' !~ '^[A-Za-z][A-Za-z0-9_.:-]{0,63}$' then
          return false;
        end if;
      when 'reason' then
        if jsonb_typeof(metadata_value) <> 'string'
          or length(btrim(metadata_value #>> '{}')) = 0
          or length(metadata_value #>> '{}') > 1000 then
          return false;
        end if;
      else
        return false;
    end case;
  end loop;

  return true;
exception
  when others then
    return false;
end;
$$;

revoke all on function graftvision_private.is_valid_audit_metadata(jsonb)
  from public, anon, authenticated;
