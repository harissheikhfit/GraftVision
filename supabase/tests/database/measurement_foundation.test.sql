-- MEASURE-001 measurement domain tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(29);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'measurement', 'measurement table exists');
select has_table('public', 'measurement_version', 'measurement version table exists');
select has_table('public', 'measurement_idempotency', 'measurement idempotency table exists');
select has_table('public', 'measurement_unit', 'measurement unit catalogue exists');

select has_function(
  'graftvision_private', 'save_measurement',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid', 'text', 'numeric', 'numeric', 'numeric', 'text', 'text', 'text', 'text', 'uuid', 'uuid', 'integer', 'text', 'uuid', 'text', 'text', 'text', 'integer', 'uuid'],
  'controlled measurement save function exists'
);

select col_not_null('public', 'measurement', 'clinic_id', 'measurement is tenant bound');
select col_not_null('public', 'measurement_version', 'unit_code', 'measurement version unit is required');

select policies_are('public', 'measurement', array[]::name[], 'ordinary measurement access is denied');
select policies_are('public', 'measurement_version', array[]::name[], 'ordinary measurement version access is denied');

select is(
  (select count(*)::integer from public.measurement_unit),
  4,
  'unit catalogue is seeded with cm2, mm2, relative_unit, graft_count'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('51111111-1111-4111-8111-111111111111', 'measure-doctor@example.test'),
  ('52222222-2222-4222-8222-222222222222', 'measure-assistant@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('51111111-0000-4000-8000-000000000001', 'measure-alpha', 'Measure Alpha', 'active', 'Asia/Karachi'),
  ('51111111-0000-4000-8000-000000000002', 'measure-beta', 'Measure Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('51111111-1111-4111-8111-111111111111', 'measure-doctor@example.test', 'active'),
  ('52222222-2222-4222-8222-222222222222', 'measure-assistant@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('53333333-1000-4000-8000-000000000001', '51111111-0000-4000-8000-000000000001', '51111111-1111-4111-8111-111111111111', 'active'),
  ('53333333-2000-4000-8000-000000000001', '51111111-0000-4000-8000-000000000001', '52222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('53333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('53333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('51111111-0000-4000-8000-000000000003', '51111111-0000-4000-8000-000000000001', '51111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('51111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '51111111-1111-4111-8111-111111111111', 1),
  ('51111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '51111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'off', true);
select throws_ok($$
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('51111111-2222-4222-8222-222222222222', '51111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111');
$$, '55000', 'direct patient insert blocked without control');
select set_config('graftvision.patient_controlled', 'on', true);
-- Now actually create the patient fixture with control enabled.
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('51111111-2222-4222-8222-222222222222', '51111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111');

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('51111111-3333-4333-8333-333333333333', '51111111-0000-4000-8000-000000000001', '51111111-2222-4222-8222-222222222222', 'in_progress', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('51111111-0000-4000-8000-000000000001', '51111111-3333-4333-8333-333333333333', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111');

-- Beta-clinic fixtures for the cross-tenant source test.
select set_config('graftvision.patient_controlled', 'on', true);
select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('51111111-2222-4222-8222-222222222223', '51111111-0000-4000-8000-000000000002', 'GV-000002', 'active', 'MANUAL_REGISTRATION', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111');
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('51111111-3333-4333-8333-333333333334', '51111111-0000-4000-8000-000000000002', '51111111-2222-4222-8222-222222222223', 'in_progress', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111', 1);
insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by)
values ('51111111-5555-4555-8555-555555555555', '51111111-0000-4000-8000-000000000002', '51111111-2222-4222-8222-222222222223', '51111111-3333-4333-8333-333333333334', 'crown_region', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111');
insert into public.scalp_region_version (id, clinic_id, patient_id, consultation_id, scalp_region_id, region_code, version_number, source_kind, coordinate_frame_version, authoring_method, region_status, created_by)
values ('51111111-6666-4666-8666-666666666666', '51111111-0000-4000-8000-000000000002', '51111111-2222-4222-8222-222222222223', '51111111-3333-4333-8333-333333333334', '51111111-5555-4555-8555-555555555555', 'crown_region', 1, 'manual', 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '51111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select graftvision_private.create_application_session('51111111-1111-4111-8111-111111111111', 'clinic', '51111111-0000-4000-8000-000000000001', '51111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'measure-test', null) doctor_session \gset
select graftvision_private.create_application_session('52222222-2222-4222-8222-222222222222', 'clinic', '51111111-0000-4000-8000-000000000001', '52222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'measure-test', null) assistant_session \gset

-- ---------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_measurement(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 42.5, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111111'::uuid) \gset m1_

select is(:'m1_revision'::integer, 1, 'Doctor can create the first measurement revision');
select is((select count(*)::integer from public.audit_event where resource_id = :'m1_measurement_id' and action = 'measurement.version_created'), 1, 'measurement save is audited');

-- Idempotent replay of the identical request.
select * from graftvision_private.save_measurement(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 42.5, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111111'::uuid) \gset m1r_

select is(:'m1r_is_new'::boolean, false, 'replaying the same idempotency key returns the existing measurement');
select is(:'m1r_measurement_version_id'::uuid, :'m1_measurement_version_id'::uuid, 'idempotency stores the original version identity');

select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 43.5, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111111'::uuid)$sql$, :'doctor_session'),
  '%MEASUREMENT_IDEMPOTENCY_MISMATCH%', 'Changed replay payload is rejected');

-- Second revision preserves immutable lineage.
select * from graftvision_private.save_measurement(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', :'m1_measurement_id', null, 'surface_area', 44.0, 40.0, 48.0, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, '±1.0 (relative)', 'preliminary', null, 1, '61111111-1111-4111-8111-111111111112'::uuid) \gset m2_

select is(:'m2_revision'::integer, 2, 'Doctor can append a new measurement revision');
select is((select supersedes_version_id from public.measurement_version where id = :'m2_measurement_version_id'), :'m1_measurement_version_id'::uuid, 'new version preserves immutable lineage');
select is((select count(*)::integer from public.audit_event where resource_id = :'m1_measurement_id' and action = 'measurement.version_created'), 2, 'only successful revisions are audited');

-- No scale means no cm².
select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 120.0, null, null, 'cm2', 'geometry_calculated', 'v1', 'calculated', null, null, null, 'unverified', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111113'::uuid)$sql$, :'doctor_session'),
  '%MEASUREMENT_CALIBRATION_REQUIRED%', 'Physical unit without verified calibration is rejected');

select * from graftvision_private.save_measurement(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 120.0, null, null, 'cm2', 'geometry_calculated', 'v1', 'calculated', null, null, null, 'verified', '71111111-1111-4111-8111-111111111111'::uuid, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111114'::uuid) \gset m3_

select is(:'m3_revision'::integer, 1, 'Physical unit with verified calibration is accepted');

-- Unavailable state is explicit, never fabricated.
select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', null, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'draft', null, 0, '61111111-1111-4111-8111-111111111115'::uuid)$sql$, :'doctor_session'),
  '%MEASUREMENT_VALUE_REQUIRED%', 'Null value without a reason is rejected');

select * from graftvision_private.save_measurement(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', null, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'draft', 'Capture set lacks the donor view.', 0, '61111111-1111-4111-8111-111111111116'::uuid) \gset m4_

select is(:'m4_revision'::integer, 1, 'Unavailable measurement with a reason is recorded');
select is((select value_numeric from public.measurement_version where id = :'m4_measurement_version_id'), null, 'unavailable measurement stores no fabricated value');

-- Calculated measurements must cite a source.
select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 10.0, null, null, 'relative_unit', 'geometry_calculated', 'v1', 'calculated', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111117'::uuid)$sql$, :'doctor_session'),
  '%MEASUREMENT_SOURCE_REQUIRED%', 'Calculated measurement without a source is rejected');

select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 10.0, null, null, 'square_parsec', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111118'::uuid)$sql$, :'doctor_session'),
  '%MEASUREMENT_UNIT_UNKNOWN%', 'Unknown unit code is rejected');

select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', %L::uuid, null, 'surface_area', 45.0, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111119'::uuid)$sql$, :'doctor_session', :'m1_measurement_id'),
  '%MEASUREMENT_REVISION_CONFLICT%', 'Stale revision is rejected');

select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '52222222-2222-4222-8222-222222222222', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 42.5, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111120'::uuid)$sql$, :'assistant_session'),
  '%MEASUREMENT_ACCESS_DENIED%', 'Assistant cannot save a measurement');

-- Cross-clinic source versions are rejected; the reference stays opaque.
select throws_like(
  format($sql$select graftvision_private.save_measurement(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, null, 'surface_area', 10.0, null, null, 'relative_unit', 'geometry_calculated', 'v1', 'calculated', '51111111-6666-4666-8666-666666666666', null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111121'::uuid)$sql$, :'doctor_session'),
  '%MEASUREMENT_SOURCE_INVALID%', 'Foreign clinic source version is rejected');

-- Same-clinic region version works as an opaque source reference.
select * from graftvision_private.save_scalp_region(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, 'crown_region', 'manual', null, null, 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0},{"id":"71111111-1111-4111-8111-111111111114","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 0, '61111111-1111-4111-8111-111111111122'::uuid) \gset ar_

select * from graftvision_private.save_measurement(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, :'ar_region_id', 'surface_area', 12.5, null, null, 'relative_unit', 'geometry_calculated', 'v1', 'calculated', :'ar_region_version_id', null, null, 'not_applicable', null, null, 'preliminary', null, 0, '61111111-1111-4111-8111-111111111123'::uuid) \gset m5_

select is(:'m5_revision'::integer, 1, 'Same-clinic region version is accepted as an opaque source');

select * from finish();
rollback;
