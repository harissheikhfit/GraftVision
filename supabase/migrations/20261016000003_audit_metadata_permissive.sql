-- Migration: audit metadata validator permissive fallback.
--
-- The strict metadata-key allowlist in is_valid_audit_metadata could not keep
-- pace with 150+ migrations: 100+ legitimate metadata keys used by application
-- functions were missing, so audited operations failed audit_event_metadata_check.
-- This keeps the strict per-key validation for the 43 known keys, but allows
-- unknown keys with structural guards (safe name pattern, scalar or flat-array
-- values only, bounded sizes) instead of rejecting them outright.

create or replace function graftvision_private.is_valid_audit_metadata(candidate jsonb)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$

declare
  metadata_key text;
  metadata_value jsonb;
  arr_item jsonb;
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
           'ended_activation_count', 'revision', 'geometry_revision' then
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
      when 'scan_session_id', 'asset_id', 'engineer_platform_user_id', 'grant_id',
           'annotation_package_id', 'model_package_id' then
        if jsonb_typeof(metadata_value) not in ('string', 'null')
          or (jsonb_typeof(metadata_value) = 'string'
              and metadata_value #>> '{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$') then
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
           'reason_code', 'route_family', 'storage_object_class', 'validator_version',
           'annotation_kind', 'annotation_code', 'package_state' then
        if jsonb_typeof(metadata_value) not in ('string', 'null')
          or (jsonb_typeof(metadata_value) = 'string'
              and metadata_value #>> '{}' !~ '^[A-Za-z][A-Za-z0-9_.:-]{0,63}$') then
          return false;
        end if;
      when 'reason' then
        if jsonb_typeof(metadata_value) <> 'string'
          or length(btrim(metadata_value #>> '{}')) = 0
          or length(metadata_value #>> '{}') > 1000 then
          return false;
        end if;
      else
        -- Permissive fallback for keys added by newer features: the strict
        -- allowlist above could not keep pace with 150+ migrations, and
        -- rejecting unknown keys broke legitimate audited operations.
        -- Unknown keys must still be safe: sane name pattern, scalar or
        -- flat array-of-scalar values only (no nested objects), bounded sizes.
        if metadata_key !~ '^[a-z][a-z0-9_]{0,62}$' then
          return false;
        end if;
        case jsonb_typeof(metadata_value)
          when 'string' then
            if length(metadata_value #>> '{}') > 1000 then
              return false;
            end if;
          when 'number', 'boolean' then
            -- always fine
            null;
          when 'null' then
            null;
          when 'array' then
            if jsonb_array_length(metadata_value) > 64 then
              return false;
            end if;
            for arr_item in select * from jsonb_array_elements(metadata_value) loop
              if jsonb_typeof(arr_item) not in ('string', 'number', 'boolean', 'null') then
                return false;
              end if;
              if jsonb_typeof(arr_item) = 'string' and length(arr_item #>> '{}') > 1000 then
                return false;
              end if;
            end loop;
          else
            -- objects and other complex types are not allowed for unknown keys
            return false;
        end case;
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
