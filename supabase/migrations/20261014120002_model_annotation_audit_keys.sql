-- GraftVision migration
-- Task: MODEL-001
-- Purpose: Restore the seven MODEL-001 annotation audit-metadata keys that
--   migration 20260929240301 dropped when it rebuilt the validator from an
--   older baseline. Strict superset of the 20261014120001 validator: every
--   key allowed there keeps its rule; the seven keys below regain exactly
--   the rules migration 20260801000030 installed for them (UUID group for
--   the two IDs, bounded-integer group for the two revisions, code-string
--   group for kind/code/state). Without this restoration, the audit_event
--   CHECK constraint rejects the metadata written by the landmark save,
--   curve save, region save, three supersede, and superseding-draft
--   annotation migrations in a fully-migrated database.
-- Created UTC: 20261014120002
-- Category: additive function replacement, audit allowlist restoration
-- Compatibility: Additive only; the audit_event table, the controlled
--   writers, and every other validator are unchanged. Audit inserts that
--   validated before still validate.
-- Transaction and locks: Function replacement only; no table rewrite.
-- Tenant and RLS impact: None; the validator is a pure allowlist check.
-- Data impact: No rows inserted, changed, or removed.
-- Verification: New pgTAP
--   supabase/tests/database/model_annotation_audit_keys.test.sql
--   (plan(16)) plus Vitest coverage in
--   packages/database/src/audit/audit-event.test.ts. pgTAP execution
--   pending on Docker-capable hardware.
-- Corrective plan: Forward-fix with a later reviewed migration.
--
-- Approved scope (Haris, 2026-10-14): restore EXACTLY these seven keys
-- with their ORIGINAL rules (verified against 20260801000030, which
-- added them to the UUID / bounded-integer / code-string groups):
--   - annotation_package_id, model_package_id: UUID-format strings.
--   - revision, geometry_revision: integers 0..1000000 (same bound as the
--     other revision counters; package_revision and geometry_revision
--     are non-negative integers in the annotation tables).
--   - annotation_kind ('landmark' | 'curve' | 'region'),
--     annotation_code ('glabella_reference', 'current_hairline',
--     'frontal_recipient_region', …), package_state ('draft' |
--     'superseded'): code-strings per the original rule — all values the
--     annotation writers emit match ^[A-Za-z][A-Za-z0-9_.:-]{0,63}$.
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
           'reason_code', 'route_family', 'storage_object_class', 'validator_version',
           'annotation_kind', 'annotation_code', 'package_state' then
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
