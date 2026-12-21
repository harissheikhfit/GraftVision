-- SURGERY-002 surgery-day final assessment tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(78);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'surgery_final_assessment', 'final assessment table exists');
select has_table('public', 'surgery_final_capture', 'final capture table exists');
select has_table('public', 'surgery_final_region', 'final region table exists');
select has_table('public', 'surgery_final_measurement', 'final measurement table exists');
select has_table('public', 'surgery_final_hairline', 'final hairline table exists');
select has_table('public', 'surgery_final_allocation', 'final allocation table exists');
select has_table('public', 'surgery_plan_deviation', 'plan deviation table exists');
select has_table('public', 'surgery_final_assessment_idempotency', 'final assessment idempotency table exists');

select has_function(
  'graftvision_private', 'create_surgery_final_assessment',
  array['uuid', 'uuid', 'uuid', 'timestamptz', 'jsonb', 'uuid'],
  'controlled final assessment creation function exists'
);
select has_function(
  'graftvision_private', 'record_surgery_final_capture',
  array['uuid', 'uuid', 'uuid', 'uuid', 'text', 'integer', 'uuid'],
  'controlled final capture record function exists'
);
select has_function(
  'graftvision_private', 'record_surgery_final_region',
  array['uuid', 'uuid', 'uuid', 'text', 'jsonb', 'numeric', 'integer', 'uuid'],
  'controlled final region record function exists'
);
select has_function(
  'graftvision_private', 'record_surgery_final_measurement',
  array['uuid', 'uuid', 'uuid', 'text', 'numeric', 'text', 'integer', 'uuid'],
  'controlled final measurement record function exists'
);
select has_function(
  'graftvision_private', 'record_surgery_final_hairline',
  array['uuid', 'uuid', 'uuid', 'jsonb', 'numeric', 'integer', 'uuid'],
  'controlled final hairline record function exists'
);
select has_function(
  'graftvision_private', 'record_surgery_final_allocation',
  array['uuid', 'uuid', 'uuid', 'text', 'integer', 'integer', 'uuid'],
  'controlled final allocation record function exists'
);
select has_function(
  'graftvision_private', 'record_surgery_plan_deviation',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'jsonb', 'jsonb', 'text', 'integer', 'uuid'],
  'controlled deviation record function exists'
);
select has_function(
  'graftvision_private', 'submit_surgery_final_assessment',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'uuid'],
  'controlled final assessment submit function exists'
);
select has_function(
  'graftvision_private', 'surgery_final_assessment_rule',
  array[]::text[],
  'versioned final assessment rule loader exists'
);
select has_function(
  'graftvision_private', 'get_surgery_final_assessment',
  array['uuid', 'uuid', 'uuid'],
  'controlled final assessment read function exists'
);

select col_not_null('public', 'surgery_final_assessment', 'episode_id', 'assessment is episode bound');
select col_not_null('public', 'surgery_final_assessment', 'calibration', 'calibration is required');

select policies_are('public', 'surgery_final_assessment', array[]::name[], 'ordinary assessment access is denied');
select policies_are('public', 'surgery_plan_deviation', array[]::name[], 'ordinary deviation access is denied');

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'SURGERY-PERM-003'),
  'final assessment write permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'SURGERY-PERM-003'),
  'Doctor holds the final assessment write permission'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'SURGERY-PERM-004'),
  'final assessment read permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'SURGERY-PERM-004'),
  'Doctor holds the final assessment read permission'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('surgery_final_assessment'),
  'final assessment is a valid audit resource type'
);

select ok(
  (select pg_get_functiondef('graftvision_private.create_surgery_final_assessment(uuid,uuid,uuid,timestamptz,jsonb,uuid)'::regprocedure) like '%SURGERY_SHAVED_PROTOCOL_REQUIRED%'),
  'creation requires the shaved protocol attestation'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assert_surgery_final_assessment_rule()'::regprocedure) like '%SURGERY_FINAL_RULE_UNAVAILABLE%'),
  'final assessment writes fail closed without the versioned rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_surgery_final_region(uuid,uuid,uuid,text,jsonb,numeric,integer,uuid)'::regprocedure) like '%for update%'),
  'record functions lock the assessment row'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_surgery_plan_deviation(uuid,uuid,uuid,text,text,jsonb,jsonb,text,integer,uuid)'::regprocedure) like '%SURGERY_DEVIATION_REASON_REQUIRED%'),
  'deviations require a mandatory reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_surgery_final_assessment(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%SURGERY_FINAL_CAPTURE_INCOMPLETE%'),
  'submit enforces mandatory capture coverage'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_surgery_final_assessment(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%SURGERY_FINAL_DEVIATION_MISSING%'),
  'submit enforces explicit deviations'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_surgery_final_assessment(uuid,uuid,uuid,timestamptz,jsonb,uuid)'::regprocedure) like '%SURGERY_FINAL_EPISODE_STATE_INVALID%'),
  'creation requires an in_progress episode'
);

-- ---------------------------------------------------------------------------
-- Behavioural fixtures
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('82111111-0000-4000-8000-000000000001', 'final-a', 'Final Clinic A', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('82111111-1111-4111-8111-111111111111', 'final-doctor-a@example.test', 'active'),
  ('82111111-1111-4111-8111-111111111112', 'final-assistant-a@example.test', 'active'),
  ('82111111-1111-4111-8111-111111111113', 'final-owner-a@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('82111111-2222-4222-8222-222222222221', '82111111-0000-4000-8000-000000000001', '82111111-1111-4111-8111-111111111111', 'active'),
  ('82111111-2222-4222-8222-222222222222', '82111111-0000-4000-8000-000000000001', '82111111-1111-4111-8111-111111111112', 'active'),
  ('82111111-2222-4222-8222-222222222223', '82111111-0000-4000-8000-000000000001', '82111111-1111-4111-8111-111111111113', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('82111111-2222-4222-8222-222222222221', 'DOCTOR'),
  ('82111111-2222-4222-8222-222222222222', 'CLINICAL_ASSISTANT'),
  ('82111111-2222-4222-8222-222222222223', 'CLINIC_OWNER');

select graftvision_private.create_application_session(
  '82111111-1111-4111-8111-111111111111', 'clinic',
  '82111111-0000-4000-8000-000000000001',
  '82111111-4444-4444-8444-444444444441',
  clock_timestamp() + interval '1 hour', 'final-doctor-a', null
) as doctor_session \gset

select graftvision_private.create_application_session(
  '82111111-1111-4111-8111-111111111112', 'clinic',
  '82111111-0000-4000-8000-000000000001',
  '82111111-4444-4444-8444-444444444442',
  clock_timestamp() + interval '1 hour', 'final-assistant-a', null
) as assistant_session \gset

select graftvision_private.create_application_session(
  '82111111-1111-4111-8111-111111111113', 'clinic',
  '82111111-0000-4000-8000-000000000001',
  '82111111-4444-4444-8444-444444444443',
  clock_timestamp() + interval '1 hour', 'final-owner-a', null
) as owner_session \gset

select graftvision_private.set_test_tenant_context(
  '82111111-1111-4111-8111-111111111113',
  '82111111-0000-4000-8000-000000000001'
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', '82111111-1111-4111-8111-111111111111',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', '82111111-1111-4111-8111-111111111111',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-FINAL-001', null
);

select * from graftvision_private.create_patient_root(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  '82111111-5555-4555-8555-555555555551', 'active', 'MANUAL_REGISTRATION'
) \gset final_patient_

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('82111111-3333-4333-8333-333333333331', '82111111-0000-4000-8000-000000000001', :'final_patient_id', 'in_progress', '82111111-1111-4111-8111-111111111111', '82111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values
  ('82111111-0000-4000-8000-000000000001', '82111111-3333-4333-8333-333333333331', '82111111-1111-4111-8111-111111111111', '82111111-1111-4111-8111-111111111113', '82111111-1111-4111-8111-111111111113');
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.graft_plan (id, clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by) values
  ('82111111-7777-4777-8777-777777777771', '82111111-0000-4000-8000-000000000001', :'final_patient_id', '82111111-3333-4333-8333-333333333331', 'Synthetic graft plan A', '82111111-1111-4111-8111-111111111111', '82111111-1111-4111-8111-111111111111');
insert into public.graft_plan_version (id, clinic_id, patient_id, consultation_id, graft_plan_id, version_number, zones, donor, total_estimate_grafts, total_range_low_grafts, total_range_high_grafts, plan_state, created_by) values
  ('82111111-7777-4777-8777-777777777772', '82111111-0000-4000-8000-000000000001', :'final_patient_id', '82111111-3333-4333-8333-333333333331', '82111111-7777-4777-8777-777777777771', 3, '{}'::jsonb, '{}'::jsonb, 2000, 1800, 2200, 'final_candidate', '82111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, dependency_revisions, approval_status,
  requested_by_platform_user_id, decided_by_platform_user_id, decision_reason,
  decided_at, idempotency_key
) values
  ('82111111-6666-4666-8666-666666666661', '82111111-0000-4000-8000-000000000001', :'final_patient_id',
   'graft_plan_version', '82111111-7777-4777-8777-777777777771', '82111111-7777-4777-8777-777777777772',
   3, '{"region_version": 2}'::jsonb, 'approved',
   '82111111-1111-4111-8111-111111111111', '82111111-1111-4111-8111-111111111111', 'Plan reviewed against synthetic demo data.',
   clock_timestamp(), '82111111-8888-4888-8888-888888888881');
select set_config('graftvision.scan_controlled', 'off', true);

select * from graftvision_private.create_surgery_episode(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  '82111111-3333-4333-8333-333333333331', '2026-10-05'::date,
  '82111111-6666-4666-8666-666666666661', '82111111-9999-4999-8999-999999999991'
) \gset final_episode_

-- Register the episode transition rule so the episode can move to
-- in_progress (the final-assessment rule stays unregistered for now:
-- writes must fail closed).
insert into public.platform_user_role (platform_user_id, role_code) values
  ('82111111-1111-4111-8111-111111111113', 'PLATFORM_OWNER');

select graftvision_private.create_application_session(
  '82111111-1111-4111-8111-111111111113', 'platform',
  null,
  '82111111-4444-4444-8444-444444444445',
  clock_timestamp() + interval '1 hour', 'final-platform-owner', null
) as platform_session \gset

select graftvision_private.set_test_tenant_context(
  '82111111-1111-4111-8111-111111111113', null
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '82111111-1111-4111-8111-111111111113', 'surgery-transition-v1',
    '{"description":"Surgery episode transition policy v1 (SURGERY-001).","resource_types":["graft_plan_version"],"material_fields":["episode_state"],"transitions_requiring_reason":["cancelled","completed"]}'::jsonb,
    '82111111-8888-4888-8888-888888888883'
  )),
  1, 'platform owner registers surgery-transition-v1'
);

select graftvision_private.set_test_tenant_context(
  '82111111-1111-4111-8111-111111111111',
  '82111111-0000-4000-8000-000000000001'
);

select * from graftvision_private.transition_surgery_episode(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_episode_id', 1, 'in_progress', null, '82111111-9999-4999-8999-999999999992'
);

-- Surgery-day capture fixtures: a scan session with front/crown assets.
select set_config('graftvision.scan_controlled', 'on', true);
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('82111111-aaaa-4aaa-8aaa-aaaaaaaaaaa1', '82111111-0000-4000-8000-000000000001', :'final_patient_id', '82111111-3333-4333-8333-333333333331', '82111111-1111-4111-8111-111111111111', 'created', 'final-scan-token-hash-001', clock_timestamp() + interval '1 hour');
insert into public.scan_capture_asset (id, clinic_id, patient_id, consultation_id, scan_session_id, capture_step, capture_revision, object_key, mime_type, byte_size, checksum, upload_status, created_by) values
  ('82111111-bbbb-4bbb-8bbb-bbbbbbbbbbb1', '82111111-0000-4000-8000-000000000001', :'final_patient_id', '82111111-3333-4333-8333-333333333331', '82111111-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'front', 1, 'clinics/82111111-0000-4000-8000-000000000001/patients/' || :'final_patient_id' || '/consultations/82111111-3333-4333-8333-333333333331/clinical-image-original/front/82111111-bbbb-4bbb-8bbb-bbbbbbbbbbb1/v0001/original.jpeg', 'image/jpeg', 1024, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'uploaded', '82111111-1111-4111-8111-111111111111'),
  ('82111111-bbbb-4bbb-8bbb-bbbbbbbbbbb2', '82111111-0000-4000-8000-000000000001', :'final_patient_id', '82111111-3333-4333-8333-333333333331', '82111111-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'crown', 1, 'clinics/82111111-0000-4000-8000-000000000001/patients/' || :'final_patient_id' || '/consultations/82111111-3333-4333-8333-333333333331/clinical-image-original/crown/82111111-bbbb-4bbb-8bbb-bbbbbbbbbbb2/v0001/original.jpeg', 'image/jpeg', 1024, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'uploaded', '82111111-1111-4111-8111-111111111111');
select set_config('graftvision.scan_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Fail-closed: the final-assessment rule is not registered yet.
-- ---------------------------------------------------------------------------

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_final_assessment(%L::uuid,%L::uuid,%L::uuid,'2026-10-05 08:00:00+00'::timestamptz,'{"reference_type":"ruler_card","pixels_per_mm":10}'::jsonb,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_episode_id','82111111-cccc-4ccc-8ccc-ccccccccccc1'),
  '22023', 'SURGERY_FINAL_RULE_UNAVAILABLE',
  'final assessment creation fails closed without the versioned rule'
);

-- The platform owner registers the versioned final assessment rule
-- (deliberately unseeded; registered post-deploy in production).
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '82111111-1111-4111-8111-111111111113', 'surgery-final-assessment-v1',
    '{"description":"Surgery-day final assessment policy v1 (SURGERY-002).","resource_types":["surgery_final_assessment"],"material_fields":["regions","measurements","hairline","allocation"],"calibration_fields":["reference_type","pixels_per_mm"],"mandatory_capture_angles":["front","crown"],"required_deviation_domains":["regions","measurements","hairline","allocation"]}'::jsonb,
    '82111111-8888-4888-8888-888888888882'
  )),
  1, 'platform owner registers surgery-final-assessment-v1'
);

-- ---------------------------------------------------------------------------
-- Creation: shaved protocol, calibration, authority
-- ---------------------------------------------------------------------------

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_final_assessment(%L::uuid,%L::uuid,%L::uuid,null,'{"reference_type":"ruler_card","pixels_per_mm":10}'::jsonb,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_episode_id','82111111-cccc-4ccc-8ccc-ccccccccccc2'),
  '22023', 'SURGERY_SHAVED_PROTOCOL_REQUIRED',
  'creation requires the shaved protocol attestation'
);

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_final_assessment(%L::uuid,%L::uuid,%L::uuid,'2026-10-05 08:00:00+00'::timestamptz,'{"reference_type":"ruler_card"}'::jsonb,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_episode_id','82111111-cccc-4ccc-8ccc-ccccccccccc3'),
  '22023', 'SURGERY_CALIBRATION_INVALID',
  'creation rejects calibration missing rule-required fields'
);

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_final_assessment(%L::uuid,%L::uuid,%L::uuid,'2026-10-05 08:00:00+00'::timestamptz,'{"reference_type":"ruler_card","pixels_per_mm":10}'::jsonb,%L::uuid)$sql$,
    :'assistant_session','82111111-1111-4111-8111-111111111112',:'final_episode_id','82111111-cccc-4ccc-8ccc-ccccccccccc4'),
  '42501', 'SURGERY_ACCESS_DENIED',
  'assistant cannot create a final assessment'
);

select * from graftvision_private.create_surgery_final_assessment(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_episode_id', '2026-10-05 08:00:00+00'::timestamptz,
  '{"reference_type":"ruler_card","pixels_per_mm":10}'::jsonb,
  '82111111-cccc-4ccc-8ccc-ccccccccccc1'
) \gset final_assessment_

select is(:'final_assessment_revision'::integer, 1, 'creation starts at revision 1');
select is(:'final_assessment_is_new'::boolean, true, 'creation reports is_new');
select is(
  (select count(*) from public.audit_event where action = 'surgery.final_assessment_created' and resource_id = :'final_assessment_assessment_id'),
  1::bigint,
  'creation writes the audit row'
);

select * from graftvision_private.create_surgery_final_assessment(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_episode_id', '2026-10-05 08:00:00+00'::timestamptz,
  '{"reference_type":"ruler_card","pixels_per_mm":10}'::jsonb,
  '82111111-cccc-4ccc-8ccc-ccccccccccc1'
) \gset final_assessment_replay_

select is(:'final_assessment_replay_is_new'::boolean, false, 'creation replay returns is_new=false');
select is(:'final_assessment_replay_revision'::integer, 1, 'creation replay returns the stored revision');

-- ---------------------------------------------------------------------------
-- Recording: manual path with revision guards (concurrency)
-- ---------------------------------------------------------------------------

select * from graftvision_private.record_surgery_final_region(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'frontal',
  '{"points":[[10,20],[30,40]]}'::jsonb, 4200.5, 1,
  '82111111-cccc-4ccc-8ccc-ccccccccccc5'
) \gset final_region_

select is(:'final_region_revision'::integer, 2, 'recording a region bumps the revision');
select is(:'final_region_is_new'::boolean, true, 'new region reports is_new=true');
select is(
  (select count(*) from public.audit_event where action = 'surgery.final_region_recorded' and resource_id = :'final_assessment_assessment_id'),
  1::bigint,
  'region record writes the audit row'
);

select * from graftvision_private.record_surgery_final_region(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'frontal',
  '{"points":[[10,20],[30,40]]}'::jsonb, 4200.5, 1,
  '82111111-cccc-4ccc-8ccc-ccccccccccc5'
) \gset final_region_replay_

select is(:'final_region_replay_is_new'::boolean, false, 'region replay returns is_new=false');
select is(:'final_region_replay_revision'::integer, 2, 'region replay returns the stored revision');

select throws_ok(
  format($sql$select * from graftvision_private.record_surgery_final_region(%L::uuid,%L::uuid,%L::uuid,'frontal','{"points":[[10,20]]}'::jsonb,4100,1,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_assessment_assessment_id','82111111-cccc-4ccc-8ccc-ccccccccccc6'),
  '40001', 'SURGERY_REVISION_CONFLICT',
  'a stale revision is rejected'
);

select throws_ok(
  format($sql$select * from graftvision_private.record_surgery_final_capture(%L::uuid,%L::uuid,%L::uuid,%L::uuid,'front',2,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_assessment_assessment_id','82111111-dddd-4ddd-8ddd-ddddddddddd1','82111111-cccc-4ccc-8ccc-ccccccccccc7'),
  '02000', 'SURGERY_CAPTURE_ASSET_NOT_FOUND',
  'an unknown capture asset is rejected'
);

select * from graftvision_private.record_surgery_final_capture(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', '82111111-bbbb-4bbb-8bbb-bbbbbbbbbbb1', 'front', 2,
  '82111111-cccc-4ccc-8ccc-ccccccccccc8'
) \gset final_capture_

select is(:'final_capture_revision'::integer, 3, 'recording a capture bumps the revision');
select is(
  (select count(*) from public.audit_event where action = 'surgery.final_capture_recorded' and resource_id = :'final_assessment_assessment_id'),
  1::bigint,
  'capture record writes the audit row'
);

select * from graftvision_private.record_surgery_final_measurement(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'scalp_laxity_mm', 8.5, 'mm', 3,
  '82111111-cccc-4ccc-8ccc-ccccccccccc9'
) \gset final_measurement_

select is(:'final_measurement_revision'::integer, 4, 'recording a measurement bumps the revision');

select * from graftvision_private.record_surgery_final_hairline(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', '{"midline":[100,200],"temples":[[80,180],[120,180]]}'::jsonb, 72.0, 4,
  '82111111-cccc-4ccc-8ccc-cccccccccc10'
) \gset final_hairline_

select is(:'final_hairline_revision'::integer, 5, 'recording the hairline bumps the revision');

select throws_ok(
  format($sql$select * from graftvision_private.record_surgery_final_allocation(%L::uuid,%L::uuid,%L::uuid,'crown',800,5,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_assessment_assessment_id','82111111-cccc-4ccc-8ccc-cccccccccc11'),
  '02000', 'SURGERY_FINAL_REGION_UNKNOWN',
  'allocation to an unrecorded region is rejected'
);

select * from graftvision_private.record_surgery_final_allocation(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'frontal', 1200, 5,
  '82111111-cccc-4ccc-8ccc-cccccccccc12'
) \gset final_allocation_

select is(:'final_allocation_revision'::integer, 6, 'recording the allocation bumps the revision');

-- ---------------------------------------------------------------------------
-- Deviations: explicit, with mandatory reasons
-- ---------------------------------------------------------------------------

select throws_ok(
  format($sql$select * from graftvision_private.record_surgery_plan_deviation(%L::uuid,%L::uuid,%L::uuid,'regions','frontal.area_mm2','{"area_mm2":4000}'::jsonb,'{"area_mm2":4200.5}'::jsonb,null,6,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_assessment_assessment_id','82111111-cccc-4ccc-8ccc-cccccccccc13'),
  '22023', 'SURGERY_DEVIATION_REASON_REQUIRED',
  'a deviation without a reason is rejected'
);

-- Submit is blocked: the crown capture is not covered yet.
select throws_ok(
  format($sql$select * from graftvision_private.submit_surgery_final_assessment(%L::uuid,%L::uuid,%L::uuid,6,'Surgery-day final values confirmed against synthetic demo data.',%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_assessment_assessment_id','82111111-cccc-4ccc-8ccc-cccccccccc14'),
  '22023', 'SURGERY_FINAL_CAPTURE_INCOMPLETE',
  'submit fails while a mandatory capture angle is uncovered'
);

select * from graftvision_private.record_surgery_final_capture(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', '82111111-bbbb-4bbb-8bbb-bbbbbbbbbbb2', 'crown', 6,
  '82111111-cccc-4ccc-8ccc-cccccccccc15'
) \gset final_capture_crown_

select is(:'final_capture_crown_revision'::integer, 7, 'recording the crown capture bumps the revision');

-- Submit is still blocked: no explicit deviations recorded yet.
select throws_ok(
  format($sql$select * from graftvision_private.submit_surgery_final_assessment(%L::uuid,%L::uuid,%L::uuid,7,'Surgery-day final values confirmed against synthetic demo data.',%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_assessment_assessment_id','82111111-cccc-4ccc-8ccc-cccccccccc16'),
  '22023', 'SURGERY_FINAL_DEVIATION_MISSING',
  'submit fails while required deviation domains are unrecorded'
);

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'regions', 'frontal.area_mm2',
  '{"area_mm2":4000}'::jsonb, '{"area_mm2":4200.5}'::jsonb,
  'Shaved scalp measured 5% larger than the preliminary estimate; synthetic demo data.', 7,
  '82111111-cccc-4ccc-8ccc-cccccccccc17'
) \gset final_deviation_regions_

select ok(:'final_deviation_regions_deviation_id' is not null, 'regions deviation recorded');

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'measurements', 'scalp_laxity_mm',
  '{"value":8.0}'::jsonb, '{"value":8.5}'::jsonb,
  'No change: within measurement tolerance; synthetic demo data.', 8,
  '82111111-cccc-4ccc-8ccc-cccccccccc18'
) \gset final_deviation_measurements_

select ok(:'final_deviation_measurements_deviation_id' is not null, 'measurements deviation recorded');

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'hairline', 'midline_height_mm',
  '{"midline_height_mm":70.0}'::jsonb, '{"midline_height_mm":72.0}'::jsonb,
  'Raised 2mm per patient preference discussion; synthetic demo data.', 9,
  '82111111-cccc-4ccc-8ccc-cccccccccc19'
) \gset final_deviation_hairline_

select ok(:'final_deviation_hairline_deviation_id' is not null, 'hairline deviation recorded');

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 'allocation', 'frontal.grafts_final',
  '{"grafts":1100}'::jsonb, '{"grafts":1200}'::jsonb,
  'Extra 100 grafts for density; synthetic demo data.', 10,
  '82111111-cccc-4ccc-8ccc-cccccccccc20'
) \gset final_deviation_allocation_

select ok(:'final_deviation_allocation_deviation_id' is not null, 'allocation deviation recorded');

-- ---------------------------------------------------------------------------
-- Submit: completeness + explicit deviations + mandatory reason
-- ---------------------------------------------------------------------------

select * from graftvision_private.submit_surgery_final_assessment(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 11,
  'Surgery-day final values confirmed against synthetic demo data.',
  '82111111-cccc-4ccc-8ccc-cccccccccc21'
) \gset final_submit_

select is(:'final_submit_revision'::integer, 12, 'submit bumps the revision');
select is(
  (select assessment_state from public.surgery_final_assessment where id = :'final_assessment_assessment_id'),
  'submitted',
  'submit flips the assessment to submitted'
);
select is(
  (select count(*) from public.audit_event where action = 'surgery.final_assessment_submitted' and resource_id = :'final_assessment_assessment_id'),
  1::bigint,
  'submit writes the audit row'
);

select * from graftvision_private.submit_surgery_final_assessment(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id', 11,
  'Surgery-day final values confirmed against synthetic demo data.',
  '82111111-cccc-4ccc-8ccc-cccccccccc21'
) \gset final_submit_replay_

select is(:'final_submit_replay_is_new'::boolean, false, 'submit replay returns is_new=false');
select is(:'final_submit_replay_revision'::integer, 12, 'submit replay returns the stored revision');

select throws_ok(
  format($sql$select * from graftvision_private.record_surgery_final_region(%L::uuid,%L::uuid,%L::uuid,'crown','{"points":[[1,2]]}'::jsonb,900,12,%L::uuid)$sql$,
    :'doctor_session','82111111-1111-4111-8111-111111111111',:'final_assessment_assessment_id','82111111-cccc-4ccc-8ccc-cccccccccc22'),
  '25001', 'SURGERY_FINAL_ASSESSMENT_NOT_DRAFT',
  'writes to a submitted assessment are rejected'
);

-- ---------------------------------------------------------------------------
-- Read: care-team view
-- ---------------------------------------------------------------------------

select * from graftvision_private.get_surgery_final_assessment(
  :'doctor_session', '82111111-1111-4111-8111-111111111111',
  :'final_assessment_assessment_id'
) \gset final_read_

select is(:'final_read_assessment_state', 'submitted', 'read shows the submitted state');
select is(:'final_read_capture_count'::bigint, 2::bigint, 'read shows two final captures');
select is(:'final_read_deviation_count'::bigint, 4::bigint, 'read shows four explicit deviations');
select is(:'final_read_revision'::integer, 12, 'read shows the current revision');

select throws_ok(
  format($sql$select * from graftvision_private.get_surgery_final_assessment(%L::uuid,%L::uuid,%L::uuid)$sql$,
    :'assistant_session','82111111-1111-4111-8111-111111111112',:'final_assessment_assessment_id'),
  '42501', 'SURGERY_ACCESS_DENIED',
  'assistant cannot read the final assessment'
);

select is(
  (select count(*) from public.audit_event where action = 'surgery.final_capture_recorded' and resource_id = :'final_assessment_assessment_id'),
  2::bigint,
  'two capture audit rows exist'
);

select * from finish();

rollback;
