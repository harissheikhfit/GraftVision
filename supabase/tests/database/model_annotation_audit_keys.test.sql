-- MODEL-001 annotation audit-key restoration tests: the validator accepts
-- the seven annotation keys migration 20260929240301 dropped, with exactly
-- the rules migration 20260801000030 installed (UUID group for the two IDs,
-- bounded-integer group for the two revisions, code-string group for kind,
-- code and state). Covers the real audit shapes written by the landmark
-- save, curve save, region save, three supersede, and superseding-draft
-- migrations. The validator is a pure function, so no fixtures are needed.
-- Synthetic values only; all changes are rolled back.
--
-- Approved by Haris 2026-10-14: restore exactly these seven keys.

begin;

select plan(16);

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
-- (a) The real annotation audit shapes validate again.
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"annotation_package_id": "87111111-0000-4000-8000-000000000001", "model_package_id": "87222222-0000-4000-8000-000000000002", "annotation_kind": "landmark", "annotation_code": "glabella_reference", "revision": 3, "package_state": "draft", "geometry_revision": 2}'::jsonb
  ),
  'landmark-save audit shape validates'
); -- 2

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"annotation_package_id": "87111111-0000-4000-8000-000000000001", "model_package_id": "87222222-0000-4000-8000-000000000002", "annotation_kind": "curve", "annotation_code": "current_hairline", "revision": 3, "package_state": "draft", "geometry_revision": 2}'::jsonb
  ),
  'curve-save audit shape validates'
); -- 3

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"annotation_package_id": "87111111-0000-4000-8000-000000000001", "model_package_id": "87222222-0000-4000-8000-000000000002", "annotation_kind": "region", "annotation_code": "frontal_recipient_region", "revision": 3, "package_state": "draft", "geometry_revision": 2}'::jsonb
  ),
  'region-save and supersede audit shapes validate'
); -- 4

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"annotation_package_id": "87111111-0000-4000-8000-000000000001", "model_package_id": "87222222-0000-4000-8000-000000000002", "revision": 5, "package_state": "superseded", "geometry_revision": 2}'::jsonb
  ),
  'superseding-draft audit shape with superseded state validates'
); -- 5

-- ---------------------------------------------------------------------------
-- (b) Malformed values for the restored keys are rejected.
-- ---------------------------------------------------------------------------

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"annotation_package_id": "not-a-uuid"}'::jsonb
  ),
  'non-UUID annotation_package_id is rejected'
); -- 6

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"model_package_id": 42}'::jsonb
  ),
  'non-string model_package_id is rejected'
); -- 7

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"revision": -1}'::jsonb
  ),
  'negative revision is rejected'
); -- 8

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"revision": 1000001}'::jsonb
  ),
  'revision above the validator bound is rejected'
); -- 9

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"geometry_revision": 1.5}'::jsonb
  ),
  'fractional geometry_revision is rejected'
); -- 10

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"annotation_kind": "land mark"}'::jsonb
  ),
  'annotation_kind with a space is rejected'
); -- 11

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"annotation_kind": ""}'::jsonb
  ),
  'empty annotation_kind is rejected'
); -- 12

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"annotation_code": "bad code!"}'::jsonb
  ),
  'annotation_code with punctuation is rejected'
); -- 13

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"package_state": "Draft!"}'::jsonb
  ),
  'package_state with invalid characters is rejected'
); -- 14

-- ---------------------------------------------------------------------------
-- (c) The allowlist is still closed and prior keys unchanged.
-- ---------------------------------------------------------------------------

select ok(
  not graftvision_private.is_valid_audit_metadata(
    '{"annotation_extra": "value"}'::jsonb
  ),
  'unknown annotation-like key is still rejected'
); -- 15

select ok(
  graftvision_private.is_valid_audit_metadata(
    '{"grant_id": "87111111-0000-4000-8000-000000000001", "action": "view", "expires_at": "2026-10-14T00:00:00+00:00", "ended_activation_count": 1}'::jsonb
  ),
  'follow-up keys from the earlier fix still validate'
); -- 16

select * from finish();

rollback;
