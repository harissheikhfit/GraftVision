-- MEASURE-002 measurement review lifecycle tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(34);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'measurement_review_idempotency', 'review idempotency table exists');
select has_function(
  'graftvision_private', 'submit_measurement_for_review',
  array['uuid', 'uuid', 'uuid', 'integer', 'uuid'],
  'controlled submit function exists'
);
select has_function(
  'graftvision_private', 'invalidate_measurement_candidates',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid', 'text', 'uuid'],
  'controlled invalidate function exists'
);
select has_function(
  'graftvision_private', 'get_measurement_review_list',
  array['uuid', 'uuid', 'uuid'],
  'review list function exists'
);
select has_column('public', 'measurement_version', 'stale_reason', 'stale_reason column exists');
select col_not_null('public', 'measurement_review_idempotency', 'payload_hash', 'review idempotency hash is required');
select policies_are('public', 'measurement_review_idempotency', array[]::name[], 'ordinary review idempotency access is denied');
select is(
  graftvision_private.is_valid_audit_action('measurement.submitted'), true,
  'measurement.submitted is a valid audit action'
);
select is(
  graftvision_private.is_valid_audit_action('measurement.candidates_invalidated'), true,
  'measurement.candidates_invalidated is a valid audit action'
);
select ok(
  (select pg_get_constraintdef(oid) like '%final_candidate%'
   from pg_constraint where conname = 'measurement_version_measurement_status_check'),
  'final_candidate is in the measurement status domain'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('61111111-1111-4111-8111-111111111111', 'review-doctor@example.test'),
  ('62222222-2222-4222-8222-222222222222', 'review-assistant@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('61111111-0000-4000-8000-000000000001', 'review-alpha', 'Review Alpha', 'active', 'Asia/Karachi'),
  ('61111111-0000-4000-8000-000000000002', 'review-beta', 'Review Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('61111111-1111-4111-8111-111111111111', 'review-doctor@example.test', 'active'),
  ('62222222-2222-4222-8222-222222222222', 'review-assistant@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('63333333-1000-4000-8000-000000000001', '61111111-0000-4000-8000-000000000001', '61111111-1111-4111-8111-111111111111', 'active'),
  ('63333333-2000-4000-8000-000000000001', '61111111-0000-4000-8000-000000000001', '62222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('63333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('63333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('61111111-0000-4000-8000-000000000003', '61111111-0000-4000-8000-000000000001', '61111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('61111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '61111111-1111-4111-8111-111111111111', 1),
  ('61111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '61111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'off', true);
select throws_ok($$
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('61111111-2222-4222-8222-222222222222', '61111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111');
$$, '55000', 'direct patient insert blocked without control');
select set_config('graftvision.patient_controlled', 'on', true);
-- Now actually create the patient fixture with control enabled.
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('61111111-2222-4222-8222-222222222222', '61111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111');

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('61111111-3333-4333-8333-333333333333', '61111111-0000-4000-8000-000000000001', '61111111-2222-4222-8222-222222222222', 'in_progress', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('61111111-0000-4000-8000-000000000001', '61111111-3333-4333-8333-333333333333', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111');

-- Beta-clinic fixtures for the cross-tenant source test.
select set_config('graftvision.patient_controlled', 'on', true);
select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('61111111-2222-4222-8222-222222222223', '61111111-0000-4000-8000-000000000002', 'GV-000002', 'active', 'MANUAL_REGISTRATION', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111');
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('61111111-3333-4333-8333-333333333334', '61111111-0000-4000-8000-000000000002', '61111111-2222-4222-8222-222222222223', 'in_progress', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111', 1);
insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by)
values ('61111111-5555-4555-8555-555555555555', '61111111-0000-4000-8000-000000000002', '61111111-2222-4222-8222-222222222223', '61111111-3333-4333-8333-333333333334', 'crown_region', '61111111-1111-4111-8111-111111111111', '61111111-1111-4111-8111-111111111111');
insert into public.scalp_region_version (id, clinic_id, patient_id, consultation_id, scalp_region_id, region_code, version_number, source_kind, coordinate_frame_version, authoring_method, region_status, created_by)
values ('61111111-6666-4666-8666-666666666666', '61111111-0000-4000-8000-000000000002', '61111111-2222-4222-8222-222222222223', '61111111-3333-4333-8333-333333333334', '61111111-5555-4555-8555-555555555555', 'crown_region', 1, 'manual', 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '61111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select graftvision_private.create_application_session('61111111-1111-4111-8111-111111111111', 'clinic', '61111111-0000-4000-8000-000000000001', '61111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'review-test', null) doctor_session \gset
select graftvision_private.create_application_session('62222222-2222-4222-8222-222222222222', 'clinic', '61111111-0000-4000-8000-000000000001', '62222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'review-test', null) assistant_session \gset

select graftvision_private.set_test_tenant_context(
  '61111111-1111-4111-8111-111111111111',
  '61111111-0000-4000-8000-000000000001'
);

-- ---------------------------------------------------------------------------
-- Submit: preliminary -> final_candidate
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_measurement(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', null, null, 'surface_area', 42.5, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '62111111-1111-4111-8111-111111111111'::uuid) \gset m1_
select is(:m1_revision, 1, 'M1 saved at revision 1');

select * from graftvision_private.submit_measurement_for_review(:'doctor_session', '61111111-1111-4111-8111-111111111111', :'m1_measurement_id', 1, '63111111-1111-4111-8111-111111111111'::uuid) \gset s1_
select is(:s1_is_new, true, 'submit creates the final candidate');
select is(:s1_revision, 2, 'submit bumps the revision to 2');
select is(
  (select measurement_status from public.measurement_version where id = :'s1_measurement_version_id'),
  'final_candidate',
  'current version is final_candidate'
);
select is(
  (select count(*)::integer from public.audit_event where action = 'measurement.submitted' and resource_id = :'m1_measurement_id'),
  1,
  'submit writes the audit row'
);

-- Idempotent replay with the same key returns the stored result.
select * from graftvision_private.submit_measurement_for_review(:'doctor_session', '61111111-1111-4111-8111-111111111111', :'m1_measurement_id', 1, '63111111-1111-4111-8111-111111111111'::uuid) \gset s1r_
select is(:s1r_is_new, false, 'submit replay returns is_new=false');
select is(:s1r_measurement_version_id, :'s1_measurement_version_id', 'submit replay returns the same version');

-- Same key with a different logical payload is rejected.
select * from graftvision_private.save_measurement(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', null, null, 'surface_area', 10.0, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '62111111-2222-4222-8222-222222222222'::uuid) \gset m1b_
select throws_ok(
  format($sql$select graftvision_private.submit_measurement_for_review(%L::uuid, '61111111-1111-4111-8111-111111111111', :'m1b_measurement_id', 1, '63111111-1111-4111-8111-111111111111'::uuid)$sql$, :'doctor_session'),
  '40001', 'MEASUREMENT_IDEMPOTENCY_MISMATCH',
  'submit key reuse with a different measurement is rejected'
);

-- A draft version cannot be submitted.
select * from graftvision_private.save_measurement(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', null, null, 'surface_area', 5.0, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'draft', null, 0, '62111111-3333-4333-8333-333333333333'::uuid) \gset m1d_
select throws_ok(
  format($sql$select graftvision_private.submit_measurement_for_review(%L::uuid, '61111111-1111-4111-8111-111111111111', :'m1d_measurement_id', 1, '63111111-3333-4333-8333-333333333333'::uuid)$sql$, :'doctor_session'),
  '22023', 'MEASUREMENT_STATUS_INVALID',
  'a draft measurement cannot be submitted'
);

-- A non-Doctor cannot submit.
select throws_ok(
  format($sql$select graftvision_private.submit_measurement_for_review(%L::uuid, '62222222-2222-4222-8222-222222222222', :'m1b_measurement_id', 1, '63111111-4444-4444-8444-444444444444'::uuid)$sql$, :'assistant_session'),
  '42501', 'MEASUREMENT_ACCESS_DENIED',
  'assistant submit is denied'
);

-- ---------------------------------------------------------------------------
-- Invalidate: source measurement version superseded
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_measurement(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', null, null, 'surface_area', 42.5, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 0, '62111111-4444-4444-8444-444444444444'::uuid) \gset m2_
select id as m2_v1 from public.measurement_version where measurement_id = :'m2_measurement_id' and version_number = 1 \gset

select * from graftvision_private.save_measurement(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', null, null, 'graft_estimate', 1700, 1500, 1900, 'graft_count', 'area_times_density_v1', null, 'calculated', null, :'m2_v1', null, 'not_applicable', null, null, 'preliminary', null, 0, '62111111-5555-4555-8555-555555555555'::uuid) \gset m3_
select * from graftvision_private.submit_measurement_for_review(:'doctor_session', '61111111-1111-4111-8111-111111111111', :'m3_measurement_id', 1, '63111111-5555-4555-8555-555555555555'::uuid) \gset s3_
select is(:s3_is_new, true, 'calculated measurement submits as final candidate');

-- The source measurement advances; the old source version is now superseded.
select * from graftvision_private.save_measurement(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', :'m2_measurement_id', null, 'surface_area', 44.0, null, null, 'relative_unit', 'manual_entry', null, 'manual', null, null, null, 'not_applicable', null, null, 'preliminary', null, 1, '62111111-6666-4666-8666-666666666666'::uuid) \gset m2b_

select * from graftvision_private.invalidate_measurement_candidates(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', 'measurement_version', :'m2_v1', 'source measurement superseded', '64111111-1111-4111-8111-111111111111'::uuid) \gset inv1_
select is(:inv1_invalidated_count, 1, 'one dependent candidate is marked stale');
select is(:inv1_is_new, true, 'invalidate reports is_new=true');
select is(
  (select stale_reason from public.measurement_version where id = :'s3_measurement_version_id'),
  'source measurement superseded',
  'stale reason is recorded on the candidate'
);

-- A stale candidate cannot be submitted.
select throws_ok(
  format($sql$select graftvision_private.submit_measurement_for_review(%L::uuid, '61111111-1111-4111-8111-111111111111', :'m3_measurement_id', 2, '63111111-6666-4666-8666-666666666666'::uuid)$sql$, :'doctor_session'),
  '22023', 'MEASUREMENT_STATUS_INVALID',
  'a stale candidate cannot be submitted'
);

-- Idempotent replay of the invalidation.
select * from graftvision_private.invalidate_measurement_candidates(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', 'measurement_version', :'m2_v1', 'source measurement superseded', '64111111-1111-4111-8111-111111111111'::uuid) \gset inv1r_
select is(:inv1r_is_new, false, 'invalidate replay returns is_new=false');
select is(:inv1r_invalidated_count, 1, 'invalidate replay returns the stored count');

-- A source version that is still current can never invalidate: fail closed.
select id as m2_v2 from public.measurement_version where measurement_id = :'m2_measurement_id' and version_number = 2 \gset
select throws_ok(
  format($sql$select graftvision_private.invalidate_measurement_candidates(%L::uuid, '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', 'measurement_version', %L::uuid, 'stale test', '64111111-2222-4222-8222-222222222222'::uuid)$sql$, :'doctor_session', :'m2_v2'),
  '22023', 'MEASUREMENT_SOURCE_NOT_SUPERSEDED',
  'a current source version fails closed'
);

-- ---------------------------------------------------------------------------
-- Invalidate: source region version superseded
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_scalp_region(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', null, 'crown_region', 'manual', null, null, 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '[{"id": "65111111-1111-4111-8111-111111111111", "order_index": 0, "x": "0.0", "y": "0.0", "z": "0.0"}, {"id": "65111111-2222-4222-8222-222222222222", "order_index": 1, "x": "1.0", "y": "0.0", "z": "0.0"}, {"id": "65111111-3333-4333-8333-333333333333", "order_index": 2, "x": "1.0", "y": "1.0", "z": "0.0"}, {"id": "65111111-4444-4444-8444-444444444444", "order_index": 3, "x": "0.0", "y": "1.0", "z": "0.0"}]'::jsonb, 0, '65111111-1111-4111-8111-111111111111'::uuid) \gset rg1_

select * from graftvision_private.save_measurement(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', null, null, 'surface_area', 30.0, null, null, 'relative_unit', 'manual_entry', null, 'calculated', :'rg1_region_version_id', null, null, 'not_applicable', null, null, 'preliminary', null, 0, '62111111-7777-4777-8777-777777777777'::uuid) \gset m4_
select * from graftvision_private.submit_measurement_for_review(:'doctor_session', '61111111-1111-4111-8111-111111111111', :'m4_measurement_id', 1, '63111111-7777-4777-8777-777777777777'::uuid) \gset s4_

select * from graftvision_private.save_scalp_region(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', :'rg1_region_id', 'crown_region', 'manual', null, null, 'graftvision-manual-relative-v1', 'doctor_corrected', 'draft', '[{"id": "65111111-1111-4111-8111-111111111111", "order_index": 0, "x": "0.0", "y": "0.0", "z": "0.0"}, {"id": "65111111-2222-4222-8222-222222222222", "order_index": 1, "x": "1.0", "y": "0.0", "z": "0.0"}, {"id": "65111111-3333-4333-8333-333333333333", "order_index": 2, "x": "1.0", "y": "1.0", "z": "0.0"}, {"id": "65111111-4444-4444-8444-444444444444", "order_index": 3, "x": "0.0", "y": "1.0", "z": "0.0"}]'::jsonb, 1, '65111111-2222-4222-8222-222222222222'::uuid) \gset rg2_

select * from graftvision_private.invalidate_measurement_candidates(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', 'region_version', :'rg1_region_version_id', 'source region superseded', '64111111-3333-4333-8333-333333333333'::uuid) \gset inv2_
select is(:inv2_invalidated_count, 1, 'region source change marks the dependent candidate stale');

-- A foreign-clinic source version fails closed.
select throws_ok(
  format($sql$select graftvision_private.invalidate_measurement_candidates(%L::uuid, '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333', 'region_version', '61111111-6666-4666-8666-666666666666'::uuid, 'cross tenant', '64111111-4444-4444-8444-444444444444'::uuid)$sql$, :'doctor_session'),
  '22023', 'MEASUREMENT_SOURCE_NOT_SUPERSEDED',
  'a foreign source version fails closed'
);

-- ---------------------------------------------------------------------------
-- Review list: source labels
-- ---------------------------------------------------------------------------

select is(
  (select count(*)::integer from graftvision_private.get_measurement_review_list(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333')),
  10,
  'review list returns every version'
);
select ok(
  exists(select 1 from graftvision_private.get_measurement_review_list(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333') where source_label = 'Manual entry'),
  'manual source label is present'
);
select ok(
  exists(select 1 from graftvision_private.get_measurement_review_list(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333') where source_label like 'Calculated from region crown_region v%'),
  'region source label names the region and version'
);
select ok(
  exists(select 1 from graftvision_private.get_measurement_review_list(:'doctor_session', '61111111-1111-4111-8111-111111111111', '61111111-3333-4333-8333-333333333333') where stale_reason = 'source measurement superseded'),
  'stale reason is visible in the review list'
);

rollback;
