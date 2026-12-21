-- SUPPORT-001 audit-metadata fix tests: the validator accepts all eight
-- keys the SUPPORT-001 audit inserts write — the four grant-request keys
-- (engineer_platform_user_id, module_scope, patient_id, duration_hours)
-- plus the four follow-up keys (grant_id, action, expires_at,
-- ended_activation_count) — with strict per-key rules, and still rejects
-- unknown keys and malformed values. The validator is a pure function, so
-- no fixtures are needed. Synthetic values only; all changes are rolled
-- back.
--
-- Approved by Haris 2026-10-14: follow-up keys grant_id (UUID),
-- action (exactly 'view' | 'diagnose' | 'configure'),
-- expires_at (ISO-8601 timestamptz string), ended_activation_count
-- (integer 0..1000000).

begin;

select plan(36);

-- ---------------------------------------------------------------------------
-- The validator exists with its documented signature.
-- ---------------------------------------------------------------------------

select has_function(
  'graftvision_private',
  'is_valid_audit_metadata',
  array['jsonb'],
  'audit metadata validator exists'
); -- 1

-- ---------------------------------------------------------------------------
-- (a) SUPPORT-001's real grant-request insert shapes now validate.
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"engineer_platform_user_id": "87444444-4444-4444-8444-444444444444", "module_scope": "patients", "patient_id": "87111111-0000-4000-8000-000000000001", "duration_hours": 24}'::jsonb
  ),
  'clinical-scope grant request metadata validates'
); -- 2

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"engineer_platform_user_id": "87444444-4444-4444-8444-444444444444", "module_scope": "clinic_settings", "patient_id": null, "duration_hours": 24}'::jsonb
  ),
  'operational-scope grant request metadata with null patient_id validates'
); -- 3

select ok(
  graftvision_private.is_valid_audit_metadata('{"duration_hours": 1}'::jsonb),
  'minimum duration of one hour validates'
); -- 4

select ok(
  graftvision_private.is_valid_audit_metadata('{"duration_hours": 1000000}'::jsonb),
  'validator upper bound for duration validates'
); -- 5

-- ---------------------------------------------------------------------------
-- (b) SUPPORT-001's real approve / activation / revoke / action-log
-- insert shapes now validate.
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"engineer_platform_user_id": "87444444-4444-4444-8444-444444444444", "module_scope": "patients", "patient_id": "87111111-0000-4000-8000-000000000001", "duration_hours": 24, "expires_at": "2026-10-21T00:00:00+00:00"}'::jsonb
  ),
  'approve metadata with expires_at validates'
); -- 6

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"engineer_platform_user_id": "87444444-4444-4444-8444-444444444444", "module_scope": "patients", "patient_id": "87111111-0000-4000-8000-000000000001", "duration_hours": 24, "expires_at": "2026-10-21T00:00:00.123456Z"}'::jsonb
  ),
  'approve metadata with fractional-second Zulu expires_at validates'
); -- 7

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"grant_id": "87111111-0000-4000-8000-000000000001", "module_scope": "scans", "patient_id": null}'::jsonb
  ),
  'activation metadata with grant_id validates'
); -- 8

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"reason": "Synthetic revoke reason.", "ended_activation_count": 0}'::jsonb
  ),
  'revoke metadata with zero ended_activation_count validates'
); -- 9

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"reason": "Synthetic revoke reason.", "ended_activation_count": 3}'::jsonb
  ),
  'revoke metadata with ended_activation_count validates'
); -- 10

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"grant_id": "87111111-0000-4000-8000-000000000001", "action": "view", "module_scope": "patients"}'::jsonb
  ),
  'action-log metadata with action=view validates'
); -- 11

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"grant_id": "87111111-0000-4000-8000-000000000001", "action": "diagnose", "module_scope": "patients"}'::jsonb
  ),
  'action-log metadata with action=diagnose validates'
); -- 12

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"grant_id": "87111111-0000-4000-8000-000000000001", "action": "configure", "module_scope": "clinic_settings"}'::jsonb
  ),
  'action-log metadata with action=configure validates'
); -- 13

-- ---------------------------------------------------------------------------
-- (c) Malformed values for the four follow-up keys are rejected.
-- ---------------------------------------------------------------------------

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"grant_id": "not-a-uuid"}'::jsonb
  ),
  'non-UUID grant_id is rejected'
); -- 14

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"grant_id": 42}'::jsonb
  ),
  'non-string grant_id is rejected'
); -- 15

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"expires_at": "not-a-timestamp"}'::jsonb
  ),
  'non-timestamp expires_at is rejected'
); -- 16

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"expires_at": "2026-13-99T99:99:99Z"}'::jsonb
  ),
  'impossible-date expires_at is rejected'
); -- 17

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"expires_at": 42}'::jsonb
  ),
  'non-string expires_at is rejected'
); -- 18

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"action": "delete"}'::jsonb
  ),
  'forbidden action=delete is rejected'
); -- 19

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"action": "clinical_approve"}'::jsonb
  ),
  'forbidden action=clinical_approve is rejected'
); -- 20

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"action": ""}'::jsonb
  ),
  'empty action is rejected'
); -- 21

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"action": 42}'::jsonb
  ),
  'non-string action is rejected'
); -- 22

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"ended_activation_count": -1}'::jsonb
  ),
  'negative ended_activation_count is rejected'
); -- 23

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"ended_activation_count": 1.5}'::jsonb
  ),
  'fractional ended_activation_count is rejected'
); -- 24

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"ended_activation_count": 1000001}'::jsonb
  ),
  'ended_activation_count above the validator bound is rejected'
); -- 25

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"ended_activation_count": "3"}'::jsonb
  ),
  'string ended_activation_count is rejected'
); -- 26

-- ---------------------------------------------------------------------------
-- (d) Malformed values for the four grant-request keys are rejected.
-- ---------------------------------------------------------------------------

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"engineer_platform_user_id": "not-a-uuid"}'::jsonb
  ),
  'non-UUID engineer_platform_user_id is rejected'
); -- 27

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"module_scope": "admin"}'::jsonb
  ),
  'module_scope outside the grant vocabulary is rejected'
); -- 28

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"patient_id": "not-a-uuid"}'::jsonb
  ),
  'non-UUID patient_id is rejected'
); -- 29

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"duration_hours": 0}'::jsonb
  ),
  'zero duration_hours is rejected'
); -- 30

-- ---------------------------------------------------------------------------
-- (e) Unknown/arbitrary keys are STILL rejected: no widening beyond the
-- eight approved keys.
-- ---------------------------------------------------------------------------

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"arbitrary": "value"}'::jsonb
  ),
  'arbitrary unknown key is still rejected'
); -- 31

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"patient_name": "Synthetic Person"}'::jsonb
  ),
  'sensitive-looking key is still rejected'
); -- 32

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"action": "export"}'::jsonb
  ),
  'forbidden action=export stays rejected'
); -- 33

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"expires_at": "tomorrow"}'::jsonb
  ),
  'relative-date expires_at is rejected'
); -- 34

-- ---------------------------------------------------------------------------
-- (f) Pre-existing keys and the size cap are unchanged.
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"affected_count": 1, "reason": "Synthetic reason.", "scan_session_id": "87111111-0000-4000-8000-000000000001", "plan_code": "monthly", "result_revision": 3}'::jsonb
  ),
  'previously allowlisted keys still validate'
); -- 35

select ok(
  not graftvision_private.is_valid_audit_metadata(
    jsonb_build_object(
      'changed_fields',
      to_jsonb(array(
        select 'field_' || generate_series || '_' || repeat('x', 54)
        from generate_series(1, 32)
      ))
    )
  ),
  'oversized metadata is still rejected'
); -- 36

select * from finish();

rollback;
