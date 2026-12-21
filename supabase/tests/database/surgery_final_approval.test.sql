-- SURGERY-003 final surgical plan approval and patient acknowledgement tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(31);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'surgery_patient_acknowledgement', 'patient acknowledgement table exists');
select has_table('public', 'surgery_patient_acknowledgement_idempotency', 'acknowledgement idempotency table exists');

select has_function(
  'graftvision_private', 'acknowledge_surgery_plan',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'uuid'],
  'controlled acknowledgement function exists'
);
select has_function(
  'graftvision_private', 'surgery_final_plan_approved_and_acknowledged',
  array['uuid'],
  'procedure-gate predicate exists'
);
select has_function(
  'graftvision_private', 'get_surgery_patient_acknowledgement',
  array['uuid', 'uuid', 'uuid'],
  'controlled acknowledgement read function exists'
);

select col_not_null('public', 'surgery_patient_acknowledgement', 'patient_statement', 'patient statement is required');
select policies_are('public', 'surgery_patient_acknowledgement', array[]::name[], 'ordinary acknowledgement access is denied');

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'SURGERY-PERM-005'),
  'acknowledgement write permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'SURGERY-PERM-005'),
  'Doctor holds the acknowledgement write permission'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'CLINICAL_ASSISTANT' and permission_id = 'SURGERY-PERM-005'),
  'Clinical Assistant holds the acknowledgement write permission'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'SURGERY-PERM-006'),
  'acknowledgement read permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'CLINICAL_ASSISTANT' and permission_id = 'SURGERY-PERM-006'),
  'Clinical Assistant holds the acknowledgement read permission'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('surgery_patient_acknowledgement'),
  'acknowledgement is a valid audit resource type'
);

select ok(
  (select pg_get_functiondef('graftvision_private.acknowledge_surgery_plan(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%SURGERY_ACK_REQUIRES_APPROVED_PLAN%'),
  'acknowledgement requires an approved plan'
);
select ok(
  (select pg_get_functiondef('graftvision_private.acknowledge_surgery_plan(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%SURGERY_ACK_STALE_ASSESSMENT%'),
  'acknowledgement rejects a stale approved revision'
);
select ok(
  (select pg_get_functiondef('graftvision_private.acknowledge_surgery_plan(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%SURGERY_ACK_STATEMENT_REQUIRED%'),
  'acknowledgement requires the patient statement'
);

-- ---------------------------------------------------------------------------
-- Behavioural fixtures: full chain to a submitted final assessment
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('83111111-0000-4000-8000-000000000001', 'ack-a', 'Ack Clinic A', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('83111111-1111-4111-8111-111111111111', 'ack-doctor-a@example.test', 'active'),
  ('83111111-1111-4111-8111-111111111112', 'ack-assistant-a@example.test', 'active'),
  ('83111111-1111-4111-8111-111111111113', 'ack-owner-a@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('83111111-2222-4222-8222-222222222221', '83111111-0000-4000-8000-000000000001', '83111111-1111-4111-8111-111111111111', 'active'),
  ('83111111-2222-4222-8222-222222222222', '83111111-0000-4000-8000-000000000001', '83111111-1111-4111-8111-111111111112', 'active'),
  ('83111111-2222-4222-8222-222222222223', '83111111-0000-4000-8000-000000000001', '83111111-1111-4111-8111-111111111113', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('83111111-2222-4222-8222-222222222221', 'DOCTOR'),
  ('83111111-2222-4222-8222-222222222222', 'CLINICAL_ASSISTANT'),
  ('83111111-2222-4222-8222-222222222223', 'CLINIC_OWNER');

select graftvision_private.create_application_session(
  '83111111-1111-4111-8111-111111111111', 'clinic',
  '83111111-0000-4000-8000-000000000001',
  '83111111-4444-4444-8444-444444444441',
  clock_timestamp() + interval '1 hour', 'ack-doctor-a', null
) as doctor_session \gset

select graftvision_private.create_application_session(
  '83111111-1111-4111-8111-111111111112', 'clinic',
  '83111111-0000-4000-8000-000000000001',
  '83111111-4444-4444-8444-444444444442',
  clock_timestamp() + interval '1 hour', 'ack-assistant-a', null
) as assistant_session \gset

select graftvision_private.create_application_session(
  '83111111-1111-4111-8111-111111111113', 'clinic',
  '83111111-0000-4000-8000-000000000001',
  '83111111-4444-4444-8444-444444444443',
  clock_timestamp() + interval '1 hour', 'ack-owner-a', null
) as owner_session \gset

select graftvision_private.set_test_tenant_context(
  '83111111-1111-4111-8111-111111111113',
  '83111111-0000-4000-8000-000000000001'
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', '83111111-1111-4111-8111-111111111111',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', '83111111-1111-4111-8111-111111111111',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-ACK-001', null
);

select * from graftvision_private.create_patient_root(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  '83111111-5555-4555-8555-555555555551', 'active', 'MANUAL_REGISTRATION'
) \gset ack_patient_

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('83111111-3333-4333-8333-333333333331', '83111111-0000-4000-8000-000000000001', :'ack_patient_id', 'in_progress', '83111111-1111-4111-8111-111111111111', '83111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values
  ('83111111-0000-4000-8000-000000000001', '83111111-3333-4333-8333-333333333331', '83111111-1111-4111-8111-111111111111', '83111111-1111-4111-8111-111111111113', '83111111-1111-4111-8111-111111111113');
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.graft_plan (id, clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by) values
  ('83111111-7777-4777-8777-777777777771', '83111111-0000-4000-8000-000000000001', :'ack_patient_id', '83111111-3333-4333-8333-333333333331', 'Synthetic graft plan A', '83111111-1111-4111-8111-111111111111', '83111111-1111-4111-8111-111111111111');
insert into public.graft_plan_version (id, clinic_id, patient_id, consultation_id, graft_plan_id, version_number, zones, donor, total_estimate_grafts, total_range_low_grafts, total_range_high_grafts, plan_state, created_by) values
  ('83111111-7777-4777-8777-777777777772', '83111111-0000-4000-8000-000000000001', :'ack_patient_id', '83111111-3333-4333-8333-333333333331', '83111111-7777-4777-8777-777777777771', 3, '{}'::jsonb, '{}'::jsonb, 2000, 1800, 2200, 'final_candidate', '83111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, dependency_revisions, approval_status,
  requested_by_platform_user_id, decided_by_platform_user_id, decision_reason,
  decided_at, idempotency_key
) values
  ('83111111-6666-4666-8666-666666666661', '83111111-0000-4000-8000-000000000001', :'ack_patient_id',
   'graft_plan_version', '83111111-7777-4777-8777-777777777771', '83111111-7777-4777-8777-777777777772',
   3, '{"region_version": 2}'::jsonb, 'approved',
   '83111111-1111-4111-8111-111111111111', '83111111-1111-4111-8111-111111111111', 'Plan reviewed against synthetic demo data.',
   clock_timestamp(), '83111111-8888-4888-8888-888888888881');
select set_config('graftvision.scan_controlled', 'off', true);

select * from graftvision_private.create_surgery_episode(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  '83111111-3333-4333-8333-333333333331', '2026-10-05'::date,
  '83111111-6666-4666-8666-666666666661', '83111111-9999-4999-8999-999999999991'
) \gset ack_episode_

insert into public.platform_user_role (platform_user_id, role_code) values
  ('83111111-1111-4111-8111-111111111113', 'PLATFORM_OWNER');

select graftvision_private.create_application_session(
  '83111111-1111-4111-8111-111111111113', 'platform',
  null,
  '83111111-4444-4444-8444-444444444445',
  clock_timestamp() + interval '1 hour', 'ack-platform-owner', null
) as platform_session \gset

select graftvision_private.set_test_tenant_context(
  '83111111-1111-4111-8111-111111111113', null
);

select graftvision_private.register_clinical_rule(
  :'platform_session', '83111111-1111-4111-8111-111111111113', 'surgery-transition-v1',
  '{"description":"Surgery episode transition policy v1 (SURGERY-001).","resource_types":["graft_plan_version"],"material_fields":["episode_state"],"transitions_requiring_reason":["cancelled","completed"]}'::jsonb,
  '83111111-8888-4888-8888-888888888883'
);

select graftvision_private.register_clinical_rule(
  :'platform_session', '83111111-1111-4111-8111-111111111113', 'surgery-final-assessment-v1',
  '{"description":"Surgery-day final assessment policy v1 (SURGERY-002).","resource_types":["surgery_final_assessment"],"material_fields":["regions","measurements","hairline","allocation"],"calibration_fields":["reference_type","pixels_per_mm"],"mandatory_capture_angles":["front","crown"],"required_deviation_domains":["regions","measurements","hairline","allocation"]}'::jsonb,
  '83111111-8888-4888-8888-888888888882'
);

select graftvision_private.set_test_tenant_context(
  '83111111-1111-4111-8111-111111111111',
  '83111111-0000-4000-8000-000000000001'
);

select * from graftvision_private.transition_surgery_episode(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_episode_id', 1, 'in_progress', null, '83111111-9999-4999-8999-999999999992'
);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('83111111-aaaa-4aaa-8aaa-aaaaaaaaaaa1', '83111111-0000-4000-8000-000000000001', :'ack_patient_id', '83111111-3333-4333-8333-333333333331', '83111111-1111-4111-8111-111111111111', 'created', 'ack-scan-token-hash-001', clock_timestamp() + interval '1 hour');
insert into public.scan_capture_asset (id, clinic_id, patient_id, consultation_id, scan_session_id, capture_step, capture_revision, object_key, mime_type, byte_size, checksum, upload_status, created_by) values
  ('83111111-bbbb-4bbb-8bbb-bbbbbbbbbbb1', '83111111-0000-4000-8000-000000000001', :'ack_patient_id', '83111111-3333-4333-8333-333333333331', '83111111-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'front', 1, 'clinics/83111111-0000-4000-8000-000000000001/patients/' || :'ack_patient_id' || '/consultations/83111111-3333-4333-8333-333333333331/clinical-image-original/front/83111111-bbbb-4bbb-8bbb-bbbbbbbbbbb1/v0001/original.jpeg', 'image/jpeg', 1024, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'uploaded', '83111111-1111-4111-8111-111111111111'),
  ('83111111-bbbb-4bbb-8bbb-bbbbbbbbbbb2', '83111111-0000-4000-8000-000000000001', :'ack_patient_id', '83111111-3333-4333-8333-333333333331', '83111111-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'crown', 1, 'clinics/83111111-0000-4000-8000-000000000001/patients/' || :'ack_patient_id' || '/consultations/83111111-3333-4333-8333-333333333331/clinical-image-original/crown/83111111-bbbb-4bbb-8bbb-bbbbbbbbbbb2/v0001/original.jpeg', 'image/jpeg', 1024, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'uploaded', '83111111-1111-4111-8111-111111111111');
select set_config('graftvision.scan_controlled', 'off', true);

-- A complete draft final assessment, submitted (ends at revision 12).
select * from graftvision_private.create_surgery_final_assessment(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_episode_id', '2026-10-05 08:00:00+00'::timestamptz,
  '{"reference_type":"ruler_card","pixels_per_mm":10}'::jsonb,
  '83111111-cccc-4ccc-8ccc-ccccccccccc1'
) \gset ack_assessment_

select * from graftvision_private.record_surgery_final_region(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 'frontal',
  '{"points":[[10,20],[30,40]]}'::jsonb, 4200.5, 1,
  '83111111-cccc-4ccc-8ccc-ccccccccccc5'
);

select * from graftvision_private.record_surgery_final_capture(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', '83111111-bbbb-4bbb-8bbb-bbbbbbbbbbb1', 'front', 2,
  '83111111-cccc-4ccc-8ccc-ccccccccccc8'
);

select * from graftvision_private.record_surgery_final_measurement(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 'scalp_laxity_mm', 8.5, 'mm', 3,
  '83111111-cccc-4ccc-8ccc-ccccccccccc9'
);

select * from graftvision_private.record_surgery_final_hairline(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', '{"midline":[100,200]}'::jsonb, 72.0, 4,
  '83111111-cccc-4ccc-8ccc-cccccccccc10'
);

select * from graftvision_private.record_surgery_final_allocation(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 'frontal', 1200, 5,
  '83111111-cccc-4ccc-8ccc-cccccccccc12'
);

select * from graftvision_private.record_surgery_final_capture(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', '83111111-bbbb-4bbb-8bbb-bbbbbbbbbbb2', 'crown', 6,
  '83111111-cccc-4ccc-8ccc-cccccccccc15'
);

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 'regions', 'frontal.area_mm2',
  '{"area_mm2":4000}'::jsonb, '{"area_mm2":4200.5}'::jsonb, 'Synthetic demo data.', 7,
  '83111111-cccc-4ccc-8ccc-cccccccccc17'
);

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 'measurements', 'scalp_laxity_mm',
  '{"value":8.0}'::jsonb, '{"value":8.5}'::jsonb, 'Synthetic demo data.', 8,
  '83111111-cccc-4ccc-8ccc-cccccccccc18'
);

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 'hairline', 'midline_height_mm',
  '{"midline_height_mm":70.0}'::jsonb, '{"midline_height_mm":72.0}'::jsonb, 'Synthetic demo data.', 9,
  '83111111-cccc-4ccc-8ccc-cccccccccc19'
);

select * from graftvision_private.record_surgery_plan_deviation(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 'allocation', 'frontal.grafts_final',
  '{"grafts":1100}'::jsonb, '{"grafts":1200}'::jsonb, 'Synthetic demo data.', 10,
  '83111111-cccc-4ccc-8ccc-cccccccccc20'
);

select * from graftvision_private.submit_surgery_final_assessment(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id', 11,
  'Surgery-day final values confirmed against synthetic demo data.',
  '83111111-cccc-4ccc-8ccc-cccccccccc21'
);

-- ---------------------------------------------------------------------------
-- Final plan approval (APPROVAL domain) and patient acknowledgement
-- ---------------------------------------------------------------------------

-- The doctor submits the final surgical plan for approval, pinning the
-- exact submitted assessment revision.
select * from graftvision_private.submit_approval(
  :'doctor_session', '83111111-0000-4000-8000-000000000001', :'ack_patient_id',
  'surgery_final_assessment', :'ack_assessment_assessment_id', :'ack_assessment_assessment_id',
  12, '{}'::jsonb, null, '83111111-dddd-4ddd-8ddd-ddddddddddd1'
) \gset ack_approval1_

select is(:'ack_approval1_approval_status', 'submitted', 'final plan approval request submitted');

-- The procedure-gate predicate is false before approval + acknowledgement.
select is(
  graftvision_private.surgery_final_plan_approved_and_acknowledged(:'ack_assessment_assessment_id'),
  false,
  'procedure gate is closed before approval and acknowledgement'
);

-- No acknowledgement while the plan is merely submitted.
select throws_ok(
  format($sql$select * from graftvision_private.acknowledge_surgery_plan(%L::uuid,%L::uuid,%L::uuid,'in_person','I have reviewed the final surgical plan with my doctor.',%L::uuid)$sql$,
    :'assistant_session','83111111-1111-4111-8111-111111111112',:'ack_approval1_approval_id','83111111-eeee-4eee-8eee-eeeeeeeeeee1'),
  '22023', 'SURGERY_ACK_REQUIRES_APPROVED_PLAN',
  'acknowledgement before doctor approval is rejected'
);

-- The approval decision is doctor-only.
select throws_ok(
  format($sql$select * from graftvision_private.approve_approval(%L::uuid,'83111111-0000-4000-8000-000000000001'::uuid,%L::uuid,12,'Reviewed against synthetic demo data.',%L::uuid)$sql$,
    :'assistant_session',:'ack_approval1_approval_id','83111111-dddd-4ddd-8ddd-ddddddddddd2'),
  '42501', 'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'non-Doctor cannot approve the final surgical plan'
);

-- Stale expected revision is rejected.
select throws_ok(
  format($sql$select * from graftvision_private.approve_approval(%L::uuid,'83111111-0000-4000-8000-000000000001'::uuid,%L::uuid,11,'Reviewed against synthetic demo data.',%L::uuid)$sql$,
    :'doctor_session',:'ack_approval1_approval_id','83111111-dddd-4ddd-8ddd-ddddddddddd3'),
  '40001', 'APPROVAL_SOURCE_REVISION_CONFLICT',
  'stale approval revision is rejected'
);

-- Exact doctor approval.
select * from graftvision_private.approve_approval(
  :'doctor_session', '83111111-0000-4000-8000-000000000001', :'ack_approval1_approval_id',
  12, 'Reviewed against synthetic demo data.', '83111111-dddd-4ddd-8ddd-ddddddddddd4'
) \gset ack_approve1_

select is(:'ack_approve1_approval_status', 'approved', 'doctor approves the exact final plan');

-- The clinical assistant witnesses the patient and records the
-- acknowledgement.
select * from graftvision_private.acknowledge_surgery_plan(
  :'assistant_session', '83111111-1111-4111-8111-111111111112', :'ack_approval1_approval_id',
  'in_person', 'I have reviewed the final surgical plan with my doctor and I consent to proceed; synthetic demo statement.',
  '83111111-eeee-4eee-8eee-eeeeeeeeeee1'
) \gset ack_recorded_

select is(:'ack_recorded_is_new'::boolean, true, 'acknowledgement reports is_new');
select is(
  (select count(*) from public.audit_event where action = 'surgery.patient_acknowledged' and resource_id = :'ack_assessment_assessment_id'),
  1::bigint,
  'acknowledgement writes the audit row'
);

-- The procedure gate opens only now.
select is(
  graftvision_private.surgery_final_plan_approved_and_acknowledged(:'ack_assessment_assessment_id'),
  true,
  'procedure gate opens after exact approval and acknowledgement'
);

select * from graftvision_private.acknowledge_surgery_plan(
  :'assistant_session', '83111111-1111-4111-8111-111111111112', :'ack_approval1_approval_id',
  'in_person', 'I have reviewed the final surgical plan with my doctor and I consent to proceed; synthetic demo statement.',
  '83111111-eeee-4eee-8eee-eeeeeeeeeee1'
) \gset ack_replay_

select is(:'ack_replay_is_new'::boolean, false, 'acknowledgement replay returns is_new=false');

-- A second acknowledgement of the same assessment is rejected (the first
-- approval is still the current approved one at this point).
select throws_ok(
  format($sql$select * from graftvision_private.acknowledge_surgery_plan(%L::uuid,%L::uuid,%L::uuid,'video_call','I have reviewed the final surgical plan with my doctor.',%L::uuid)$sql$,
    :'assistant_session','83111111-1111-4111-8111-111111111112',:'ack_approval1_approval_id','83111111-eeee-4eee-8eee-eeeeeeeeeee2'),
  '23000', 'SURGERY_ACK_ALREADY_RECORDED',
  'a second acknowledgement of the same assessment is rejected'
);

select * from graftvision_private.get_surgery_patient_acknowledgement(
  :'doctor_session', '83111111-1111-4111-8111-111111111111',
  :'ack_assessment_assessment_id'
) \gset ack_read_

select is(:'ack_read_acknowledgement_method', 'in_person', 'read shows the acknowledgement method');

-- A second approval pinning a stale assessment revision.
select * from graftvision_private.submit_approval(
  :'doctor_session', '83111111-0000-4000-8000-000000000001', :'ack_patient_id',
  'surgery_final_assessment', :'ack_assessment_assessment_id', :'ack_assessment_assessment_id',
  99, '{}'::jsonb, null, '83111111-dddd-4ddd-8ddd-ddddddddddd5'
) \gset ack_approval2_

select * from graftvision_private.approve_approval(
  :'doctor_session', '83111111-0000-4000-8000-000000000001', :'ack_approval2_approval_id',
  99, 'Reviewed against synthetic demo data.', '83111111-dddd-4ddd-8ddd-ddddddddddd6'
) \gset ack_approve2_

select is(:'ack_approve2_approval_status', 'approved', 'second approval with a stale revision is approved by the doctor');

-- A missing patient statement is rejected (checked before approval state).
select throws_ok(
  format($sql$select * from graftvision_private.acknowledge_surgery_plan(%L::uuid,%L::uuid,%L::uuid,'in_person',null,%L::uuid)$sql$,
    :'assistant_session','83111111-1111-4111-8111-111111111112',:'ack_approval2_approval_id','83111111-eeee-4eee-8eee-eeeeeeeeeee3'),
  '22023', 'SURGERY_ACK_STATEMENT_REQUIRED',
  'acknowledgement without a patient statement is rejected'
);

-- The stale approval cannot back an acknowledgement.
select throws_ok(
  format($sql$select * from graftvision_private.acknowledge_surgery_plan(%L::uuid,%L::uuid,%L::uuid,'in_person','I have reviewed the final surgical plan with my doctor.',%L::uuid)$sql$,
    :'assistant_session','83111111-1111-4111-8111-111111111112',:'ack_approval2_approval_id','83111111-eeee-4eee-8eee-eeeeeeeeeee4'),
  '40001', 'SURGERY_ACK_STALE_ASSESSMENT',
  'acknowledgement of a stale approved revision is rejected'
);

select * from finish();

rollback;
