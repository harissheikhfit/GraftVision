-- SURGERY-001 surgery-day episode tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(61);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'surgery_episode', 'surgery episode table exists');
select has_table('public', 'surgery_episode_idempotency', 'surgery episode idempotency table exists');

select has_function(
  'graftvision_private', 'create_surgery_episode',
  array['uuid', 'uuid', 'uuid', 'date', 'uuid', 'uuid'],
  'controlled episode creation function exists'
);
select has_function(
  'graftvision_private', 'transition_surgery_episode',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'text', 'uuid'],
  'controlled episode transition function exists'
);
select has_function(
  'graftvision_private', 'surgery_transition_rule',
  array[]::text[],
  'versioned surgery transition rule loader exists'
);
select has_function(
  'graftvision_private', 'get_surgery_episode',
  array['uuid', 'uuid', 'uuid'],
  'controlled episode read function exists'
);

select col_not_null('public', 'surgery_episode', 'clinic_id', 'episode is tenant bound');
select col_not_null('public', 'surgery_episode', 'consultation_id', 'episode references a consultation');
select col_not_null('public', 'surgery_episode', 'episode_state', 'episode state is required');
select col_not_null('public', 'surgery_episode', 'preliminary_plan_link', 'exact plan link is required');

select policies_are('public', 'surgery_episode', array[]::name[], 'ordinary episode access is denied');
select policies_are('public', 'surgery_episode_idempotency', array[]::name[], 'ordinary episode idempotency access is denied');

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'SURGERY-PERM-001'),
  'episode write permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'SURGERY-PERM-001'),
  'Doctor holds the episode write permission'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'SURGERY-PERM-002'),
  'episode read permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'SURGERY-PERM-002'),
  'Doctor holds the episode read permission'
);

select ok(
  (select pg_get_functiondef('graftvision_private.create_surgery_episode(uuid,uuid,uuid,date,uuid,uuid)'::regprocedure) like '%SURGERY_PATIENT_NOT_ACTIVE%'),
  'creation requires an active non-archived patient'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_surgery_episode(uuid,uuid,uuid,date,uuid,uuid)'::regprocedure) like '%SURGERY_PLAN_LINK_INVALID%'),
  'creation validates the exact approved plan link'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_surgery_episode(uuid,uuid,uuid,date,uuid,uuid)'::regprocedure) like '%surgery.episode_created%'),
  'creation writes the episode audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_surgery_episode(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%SURGERY_TRANSITION_INVALID%'),
  'transition rejects illegal lifecycle moves'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_surgery_episode(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%surgery.episode_transitioned%'),
  'transition writes the episode audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_surgery_episode(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%for update%'),
  'transition locks the episode row'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_surgery_episode(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%SURGERY_TRANSITION_RULE_UNAVAILABLE%'),
  'transition fails closed without the versioned transition rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_surgery_episode(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%SURGERY_REASON_REQUIRED%'),
  'transition requires a mandatory reason for lifecycle endings'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_surgery_episode(uuid,uuid,uuid,date,uuid,uuid)'::regprocedure) like '%SURGERY_PLAN_LINEAGE_INVALID%'),
  'creation validates the approved plan consultation lineage'
);

-- ---------------------------------------------------------------------------
-- Behavioural fixtures
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('71111111-0000-4000-8000-000000000001', 'surgery-a', 'Surgery Clinic A', 'active'),
  ('71111111-0000-4000-8000-000000000002', 'surgery-b', 'Surgery Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('71111111-1111-4111-8111-111111111111', 'surgery-doctor-a@example.test', 'active'),
  ('71111111-1111-4111-8111-111111111112', 'surgery-assistant-a@example.test', 'active'),
  ('71111111-1111-4111-8111-111111111113', 'surgery-owner-a@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('71111111-2222-4222-8222-222222222221', '71111111-0000-4000-8000-000000000001', '71111111-1111-4111-8111-111111111111', 'active'),
  ('71111111-2222-4222-8222-222222222222', '71111111-0000-4000-8000-000000000001', '71111111-1111-4111-8111-111111111112', 'active'),
  ('71111111-2222-4222-8222-222222222223', '71111111-0000-4000-8000-000000000001', '71111111-1111-4111-8111-111111111113', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('71111111-2222-4222-8222-222222222221', 'DOCTOR'),
  ('71111111-2222-4222-8222-222222222222', 'CLINICAL_ASSISTANT'),
  ('71111111-2222-4222-8222-222222222223', 'CLINIC_OWNER');

select graftvision_private.create_application_session(
  '71111111-1111-4111-8111-111111111111', 'clinic',
  '71111111-0000-4000-8000-000000000001',
  '71111111-4444-4444-8444-444444444441',
  clock_timestamp() + interval '1 hour', 'surgery-doctor-a', null
) as doctor_session \gset

select graftvision_private.create_application_session(
  '71111111-1111-4111-8111-111111111112', 'clinic',
  '71111111-0000-4000-8000-000000000001',
  '71111111-4444-4444-8444-444444444442',
  clock_timestamp() + interval '1 hour', 'surgery-assistant-a', null
) as assistant_session \gset

select graftvision_private.create_application_session(
  '71111111-1111-4111-8111-111111111113', 'clinic',
  '71111111-0000-4000-8000-000000000001',
  '71111111-4444-4444-8444-444444444443',
  clock_timestamp() + interval '1 hour', 'surgery-owner-a', null
) as owner_session \gset

select graftvision_private.set_test_tenant_context(
  '71111111-1111-4111-8111-111111111113',
  '71111111-0000-4000-8000-000000000001'
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', '71111111-1111-4111-8111-111111111111',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', '71111111-1111-4111-8111-111111111111',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-SURG-001', null
);

-- Patient, consultation, and Doctor assignment.
select * from graftvision_private.create_patient_root(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-5555-4555-8555-555555555551', 'active', 'MANUAL_REGISTRATION'
) \gset surgery_patient_

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('71111111-3333-4333-8333-333333333331', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id', 'in_progress', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 1),
  ('71111111-3333-4333-8333-333333333332', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id', 'in_progress', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values
  ('71111111-0000-4000-8000-000000000001', '71111111-3333-4333-8333-333333333331', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111113', '71111111-1111-4111-8111-111111111113'),
  ('71111111-0000-4000-8000-000000000001', '71111111-3333-4333-8333-333333333332', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111113', '71111111-1111-4111-8111-111111111113');

-- Graft plan versions backing the approval fixtures: version ...7772 was
-- designed for consultation ...3331; version ...7774 for consultation ...3332.
select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.graft_plan (id, clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by) values
  ('71111111-7777-4777-8777-777777777771', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id', '71111111-3333-4333-8333-333333333331', 'Synthetic graft plan A', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');
insert into public.graft_plan_version (id, clinic_id, patient_id, consultation_id, graft_plan_id, version_number, zones, donor, total_estimate_grafts, total_range_low_grafts, total_range_high_grafts, plan_state, created_by) values
  ('71111111-7777-4777-8777-777777777772', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id', '71111111-3333-4333-8333-333333333331', '71111111-7777-4777-8777-777777777771', 3, '{}'::jsonb, '{}'::jsonb, 2000, 1800, 2200, 'final_candidate', '71111111-1111-4111-8111-111111111111'),
  ('71111111-7777-4777-8777-777777777774', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id', '71111111-3333-4333-8333-333333333332', '71111111-7777-4777-8777-777777777771', 1, '{}'::jsonb, '{}'::jsonb, 1500, 1300, 1700, 'final_candidate', '71111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

-- Approved graft-plan approval anchoring the episode's exact plan link.
select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, dependency_revisions, approval_status,
  requested_by_platform_user_id, decided_by_platform_user_id, decision_reason,
  decided_at, idempotency_key
) values
  ('71111111-6666-4666-8666-666666666661', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id',
   'graft_plan_version', '71111111-7777-4777-8777-777777777771', '71111111-7777-4777-8777-777777777772',
   3, '{"region_version": 2}'::jsonb, 'approved',
   '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 'Plan reviewed against synthetic demo data.',
   clock_timestamp(), '71111111-8888-4888-8888-888888888881'),
  ('71111111-6666-4666-8666-666666666662', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id',
   'graft_plan_version', '71111111-7777-4777-8777-777777777773', '71111111-7777-4777-8777-777777777774',
   1, '{}'::jsonb, 'submitted',
   '71111111-1111-4111-8111-111111111111', null, null,
   null, '71111111-8888-4888-8888-888888888882'),
  ('71111111-6666-4666-8666-666666666663', '71111111-0000-4000-8000-000000000001', :'surgery_patient_id',
   'graft_plan_version', '71111111-7777-4777-8777-777777777771', '71111111-7777-4777-8777-777777777774',
   1, '{}'::jsonb, 'approved',
   '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 'Plan reviewed against synthetic demo data.',
   clock_timestamp(), '71111111-8888-4888-8888-888888888884');

select graftvision_private.set_test_tenant_context(
  '71111111-1111-4111-8111-111111111111',
  '71111111-0000-4000-8000-000000000001'
);

-- ---------------------------------------------------------------------------
-- Episode creation
-- ---------------------------------------------------------------------------

select * from graftvision_private.create_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333331', '2026-10-05'::date,
  '71111111-6666-4666-8666-666666666661', '71111111-9999-4999-8999-999999999991'
) \gset episode_

select ok(:'episode_episode_id'::uuid is not null, 'Doctor can create the surgery episode');
select is(:'episode_revision'::integer, 1, 'episode starts at revision one');
select is(:'episode_is_new'::boolean, true, 'creation reports is_new');

select is(
  (select preliminary_plan_link->>'source_revision' from public.surgery_episode where id = :'episode_episode_id'),
  '3',
  'episode pins the exact approved plan revision'
);
select is(
  (select preliminary_plan_link->>'resource_id' from public.surgery_episode where id = :'episode_episode_id'),
  '71111111-7777-4777-8777-777777777772',
  'episode pins the exact approved plan version'
);
select is(
  (select episode_state from public.surgery_episode where id = :'episode_episode_id'),
  'scheduled',
  'episode starts scheduled'
);
select is(
  (select count(*) from public.audit_event where action = 'surgery.episode_created' and resource_id = :'episode_episode_id'),
  1::bigint,
  'creation writes the audit row'
);
select is(
  (select revision from public.consultation where id = '71111111-3333-4333-8333-333333333331'),
  1,
  'the original consultation is immutable under episode creation'
);

select * from graftvision_private.create_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333331', '2026-10-05'::date,
  '71111111-6666-4666-8666-666666666661', '71111111-9999-4999-8999-999999999991'
) \gset episode_replay_

select is(:'episode_replay_is_new'::boolean, false, 'replay returns is_new=false');
select is(:'episode_replay_episode_id'::uuid, :'episode_episode_id'::uuid, 'replay returns the same episode');

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_episode(%L::uuid,%L::uuid,%L::uuid,'2026-10-06'::date,%L::uuid,%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111','71111111-3333-4333-8333-333333333331',
    '71111111-6666-4666-8666-666666666661','71111111-9999-4999-8999-999999999991'),
  '23000', 'SURGERY_IDEMPOTENCY_MISMATCH',
  'key reuse with a different date is rejected'
);

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_episode(%L::uuid,%L::uuid,%L::uuid,'2026-10-05'::date,%L::uuid,%L::uuid)$sql$,
    :'assistant_session','71111111-1111-4111-8111-111111111112','71111111-3333-4333-8333-333333333332',
    '71111111-6666-4666-8666-666666666661','71111111-9999-4999-8999-999999999992'),
  '42501', 'SURGERY_ACCESS_DENIED',
  'assistant cannot create an episode'
);

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_episode(%L::uuid,%L::uuid,%L::uuid,'2026-10-05'::date,%L::uuid,%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111','71111111-3333-4333-8333-333333333332',
    '71111111-6666-4666-8666-666666666662','71111111-9999-4999-8999-999999999993'),
  '25001', 'SURGERY_PLAN_LINK_INVALID',
  'a non-approved plan cannot anchor an episode'
);

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_episode(%L::uuid,%L::uuid,%L::uuid,'2026-10-05'::date,%L::uuid,%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111','71111111-3333-4333-8333-333333333331',
    '71111111-6666-4666-8666-666666666663','71111111-9999-4999-8999-999999999990'),
  '25001', 'SURGERY_PLAN_LINEAGE_INVALID',
  'a plan designed for another consultation cannot anchor the episode'
);

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_episode(%L::uuid,%L::uuid,%L::uuid,'2026-10-05'::date,%L::uuid,%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111','71111111-3333-4333-8333-333333333331',
    '71111111-6666-4666-8666-666666666661','71111111-9999-4999-8999-999999999994'),
  '23505', 'duplicate key value violates unique constraint "surgery_episode_one_per_consultation"',
  'a second episode for the same consultation is rejected'
);

-- Archived patient: the episode must not reopen the patient.
select * from graftvision_private.change_patient_status(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'surgery_patient_id', 1, 'archived'
) \gset archived_patient_

select throws_ok(
  format($sql$select * from graftvision_private.create_surgery_episode(%L::uuid,%L::uuid,%L::uuid,'2026-10-05'::date,%L::uuid,%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111','71111111-3333-4333-8333-333333333332',
    '71111111-6666-4666-8666-666666666661','71111111-9999-4999-8999-999999999995'),
  '25001', 'SURGERY_PATIENT_NOT_ACTIVE',
  'an archived patient cannot anchor an episode'
);

select * from graftvision_private.change_patient_status(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'surgery_patient_id', 2, 'active'
);

-- ---------------------------------------------------------------------------
-- Episode lifecycle
-- ---------------------------------------------------------------------------

-- The transition rule is not registered yet: transitions fail closed.
select throws_ok(
  format($sql$select * from graftvision_private.transition_surgery_episode(%L::uuid,%L::uuid,%L::uuid,1,'in_progress',null,%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111',:'episode_episode_id','71111111-9999-4999-8999-999999999996'),
  '22023', 'SURGERY_TRANSITION_RULE_UNAVAILABLE',
  'transition fails closed without the versioned transition rule'
);

-- The platform owner registers the versioned surgery transition rule
-- (deliberately unseeded; registered post-deploy in production).
insert into public.platform_user_role (platform_user_id, role_code) values
  ('71111111-1111-4111-8111-111111111113', 'PLATFORM_OWNER');

select graftvision_private.create_application_session(
  '71111111-1111-4111-8111-111111111113', 'platform',
  null,
  '71111111-4444-4444-8444-444444444445',
  clock_timestamp() + interval '1 hour', 'surgery-platform-owner', null
) as platform_session \gset

select graftvision_private.set_test_tenant_context(
  '71111111-1111-4111-8111-111111111113', null
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '71111111-1111-4111-8111-111111111113', 'surgery-transition-v1',
    '{"description":"Surgery episode transition policy v1 (SURGERY-001): fail-closed lifecycle transitions with mandatory reasons for cancellation and completion.","resource_types":["graft_plan_version"],"material_fields":["episode_state"],"transitions_requiring_reason":["cancelled","completed"]}'::jsonb,
    '71111111-8888-4888-8888-888888888883'
  )),
  1, 'platform owner registers surgery-transition-v1'
);

select graftvision_private.set_test_tenant_context(
  '71111111-1111-4111-8111-111111111111',
  '71111111-0000-4000-8000-000000000001'
);

select * from graftvision_private.transition_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'episode_episode_id', 1, 'in_progress', null, '71111111-9999-4999-8999-999999999996'
) \gset transition_

select is(:'transition_revision'::integer, 2, 'scheduled -> in_progress bumps the revision');
select is(:'transition_is_new'::boolean, true, 'transition reports is_new');
select is(
  (select count(*) from public.audit_event where action = 'surgery.episode_transitioned' and resource_id = :'episode_episode_id'),
  1::bigint,
  'transition writes the audit row'
);

select * from graftvision_private.transition_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'episode_episode_id', 1, 'in_progress', null, '71111111-9999-4999-8999-999999999996'
) \gset transition_replay_

select is(:'transition_replay_is_new'::boolean, false, 'transition replay returns is_new=false');
select is(:'transition_replay_revision'::integer, 2, 'transition replay returns the stored revision');

select * from graftvision_private.transition_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'episode_episode_id', 2, 'completed', 'Surgery completed; synthetic demo data.',
  '71111111-9999-4999-8999-999999999997'
);

select is(
  (select episode_state from public.surgery_episode where id = :'episode_episode_id'),
  'completed',
  'in_progress -> completed is allowed'
);

select throws_ok(
  format($sql$select * from graftvision_private.transition_surgery_episode(%L::uuid,%L::uuid,%L::uuid,3,'cancelled','Late cancellation note.',%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111',:'episode_episode_id','71111111-9999-4999-8999-999999999998'),
  '25001', 'SURGERY_TRANSITION_INVALID',
  'a completed episode is terminal'
);

select throws_ok(
  format($sql$select * from graftvision_private.transition_surgery_episode(%L::uuid,%L::uuid,%L::uuid,2,'completed','Late completion note.',%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111',:'episode_episode_id','71111111-9999-4999-8999-999999999999'),
  '40001', 'SURGERY_REVISION_CONFLICT',
  'a stale revision is rejected'
);

select throws_ok(
  format($sql$select * from graftvision_private.transition_surgery_episode(%L::uuid,%L::uuid,%L::uuid,3,'cancelled','Assistant note.',%L::uuid)$sql$,
    :'assistant_session','71111111-1111-4111-8111-111111111112',:'episode_episode_id','71111111-aaaa-4aaa-8aaa-aaaaaaaaaaa1'),
  '42501', 'SURGERY_ACCESS_DENIED',
  'assistant cannot transition an episode'
);

-- Illegal skip on a fresh episode: scheduled -> completed.
select * from graftvision_private.create_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333332', '2026-10-06'::date,
  '71111111-6666-4666-8666-666666666661', '71111111-aaaa-4aaa-8aaa-aaaaaaaaaaa2'
) \gset episode_two_

select throws_ok(
  format($sql$select * from graftvision_private.transition_surgery_episode(%L::uuid,%L::uuid,%L::uuid,1,'completed','Skipped ahead note.',%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111',:'episode_two_episode_id','71111111-aaaa-4aaa-8aaa-aaaaaaaaaaa3'),
  '25001', 'SURGERY_TRANSITION_INVALID',
  'scheduled -> completed skips a lifecycle step and is rejected'
);

-- Mandatory reasons for lifecycle endings (repo pattern).
select throws_ok(
  format($sql$select * from graftvision_private.transition_surgery_episode(%L::uuid,%L::uuid,%L::uuid,1,'cancelled',null,%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111',:'episode_two_episode_id','71111111-aaaa-4aaa-8aaa-aaaaaaaaaaa4'),
  '22023', 'SURGERY_REASON_REQUIRED',
  'cancellation without a reason is rejected'
);

select throws_ok(
  format($sql$select * from graftvision_private.transition_surgery_episode(%L::uuid,%L::uuid,%L::uuid,1,'cancelled','   ',%L::uuid)$sql$,
    :'doctor_session','71111111-1111-4111-8111-111111111111',:'episode_two_episode_id','71111111-aaaa-4aaa-8aaa-aaaaaaaaaaa5'),
  '22023', 'SURGERY_REASON_REQUIRED',
  'cancellation with a blank reason is rejected'
);

select * from graftvision_private.transition_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'episode_two_episode_id', 1, 'cancelled', 'Patient requested postponement; synthetic demo data.',
  '71111111-aaaa-4aaa-8aaa-aaaaaaaaaaa6'
) \gset cancel_

select is(:'cancel_revision'::integer, 2, 'cancellation with a reason advances the revision');
select is(
  (select episode_state from public.surgery_episode where id = :'episode_two_episode_id'),
  'cancelled',
  'the episode is cancelled'
);
select is(
  (select metadata->>'reason' from public.audit_event where action = 'surgery.episode_transitioned' and resource_id = :'episode_two_episode_id' order by created_at desc limit 1),
  'Patient requested postponement; synthetic demo data.',
  'the cancellation reason is audited'
);

-- Read path exposes the preserved consultation reference and the plan link.
select * from graftvision_private.get_surgery_episode(
  :'doctor_session', '71111111-1111-4111-8111-111111111111', :'episode_episode_id'
) \gset episode_read_

select is(:'episode_read_consultation_id'::uuid, '71111111-3333-4333-8333-333333333331'::uuid, 'read exposes the consultation reference');
select is(:'episode_read_episode_state'::text, 'completed', 'read exposes the lifecycle state');

select throws_ok(
  format($sql$select * from graftvision_private.get_surgery_episode(%L::uuid,%L::uuid,%L::uuid)$sql$,
    :'assistant_session','71111111-1111-4111-8111-111111111112',:'episode_episode_id'),
  '42501', 'SURGERY_ACCESS_DENIED',
  'assistant cannot read the episode'
);

rollback;
