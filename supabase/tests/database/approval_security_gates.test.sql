-- APPROVAL-005 approval bypass gate suite: direct requests, combined roles,
-- stale revisions, replayed idempotency keys, source changes, review
-- notifications, and audit completeness. Zero unauthorised final approval.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker hardware.

begin;

select plan(40);

-- ---------------------------------------------------------------------------
-- Static contract checks: the bypass surface is closed at the schema level
-- ---------------------------------------------------------------------------

select has_table('public', 'approval_request', 'approval request table exists');
select has_table('public', 'approval_idempotency', 'approval idempotency table exists');

select has_function(
  'graftvision_private', 'assert_approval_doctor_authority', array['uuid', 'uuid'],
  'Doctor authority assertion function exists'
);
select has_function(
  'graftvision_private', 'submit_approval',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid', 'uuid', 'integer', 'jsonb', 'uuid', 'uuid'],
  'controlled approval submission function exists'
);
select has_function(
  'graftvision_private', 'approve_approval',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'uuid'],
  'controlled approval approval function exists'
);
select has_function(
  'graftvision_private', 'reject_approval',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled approval rejection function exists'
);
select has_function(
  'graftvision_private', 'amend_approval',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled approval amendment function exists'
);
select has_function(
  'graftvision_private', 'supersede_approval',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid'],
  'controlled approval supersession function exists'
);
select has_function(
  'graftvision_private', 'request_review_notification',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid'],
  'controlled review notification function exists'
);

select policies_are('public', 'approval_request', array[]::name[], 'ordinary approval request access is denied');
select policies_are('public', 'approval_idempotency', array[]::name[], 'ordinary approval idempotency access is denied');

select ok(
  (select relrowsecurity and relforcerowsecurity from pg_class where oid = 'public.approval_request'::regclass),
  'approval request forces row level security'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_approval(uuid,uuid,uuid,text,uuid,uuid,integer,jsonb,uuid,uuid)'::regprocedure) like '%APPROVAL_NOT_DOCTOR_AUTHORIZED%'),
  'submission asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_approval(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%assert_approval_doctor_authority%'),
  'approval routes through the Doctor authority assertion'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_approval(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%APPROVAL_SOURCE_REVISION_CONFLICT%'),
  'approval rejects stale source revisions'
);

-- ---------------------------------------------------------------------------
-- Behavioural fixtures: two clinics, verified and unverified actors
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('f0000000-0000-4000-8000-000000000001', 'bypass-alpha', 'Bypass Clinic Alpha', 'active', 'Asia/Karachi'),
  ('f0000000-0000-4000-8000-000000000002', 'bypass-beta', 'Bypass Clinic Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('f1111111-1111-4111-8111-111111111111', 'bypass-owner-a@example.test', 'active'),
  ('f1222222-2222-4222-8222-222222222222', 'bypass-assistant-a@example.test', 'active'),
  ('f1333333-3333-4333-8333-333333333333', 'bypass-doctor-a1@example.test', 'active'),
  ('f1444444-4444-4444-8444-444444444444', 'bypass-doctor-a2@example.test', 'active'),
  ('f1555555-5555-4555-8555-555555555555', 'bypass-doctor-a3@example.test', 'active'),
  ('f1666666-6666-4666-8666-666666666666', 'bypass-unverified-a@example.test', 'active'),
  ('f1777777-7777-4777-8777-777777777777', 'bypass-owner-b@example.test', 'active'),
  ('f1888888-8888-4888-8888-888888888888', 'bypass-doctor-b@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('f2000000-0000-4000-8000-000000000001', 'f0000000-0000-4000-8000-000000000001', 'f1111111-1111-4111-8111-111111111111', 'active'),
  ('f2000000-0000-4000-8000-000000000002', 'f0000000-0000-4000-8000-000000000001', 'f1222222-2222-4222-8222-222222222222', 'active'),
  ('f2000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-000000000001', 'f1333333-3333-4333-8333-333333333333', 'active'),
  ('f2000000-0000-4000-8000-000000000004', 'f0000000-0000-4000-8000-000000000001', 'f1444444-4444-4444-8444-444444444444', 'active'),
  ('f2000000-0000-4000-8000-000000000005', 'f0000000-0000-4000-8000-000000000001', 'f1555555-5555-4555-8555-555555555555', 'active'),
  ('f2000000-0000-4000-8000-000000000006', 'f0000000-0000-4000-8000-000000000001', 'f1666666-6666-4666-8666-666666666666', 'active'),
  ('f2000000-0000-4000-8000-000000000007', 'f0000000-0000-4000-8000-000000000002', 'f1777777-7777-4777-8777-777777777777', 'active'),
  ('f2000000-0000-4000-8000-000000000008', 'f0000000-0000-4000-8000-000000000002', 'f1888888-8888-4888-8888-888888888888', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('f2000000-0000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('f2000000-0000-4000-8000-000000000002', 'CLINICAL_ASSISTANT'),
  ('f2000000-0000-4000-8000-000000000003', 'DOCTOR'),
  ('f2000000-0000-4000-8000-000000000004', 'DOCTOR'),
  ('f2000000-0000-4000-8000-000000000005', 'DOCTOR'),
  ('f2000000-0000-4000-8000-000000000006', 'DOCTOR'),
  ('f2000000-0000-4000-8000-000000000007', 'CLINIC_OWNER'),
  ('f2000000-0000-4000-8000-000000000008', 'DOCTOR');

-- Sessions for every actor.
select graftvision_private.create_application_session('f1111111-1111-4111-8111-111111111111', 'clinic', 'f0000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000001', clock_timestamp() + interval '1 hour', 'bypass-test', null) as owner_a_session \gset
select graftvision_private.create_application_session('f1222222-2222-4222-8222-222222222222', 'clinic', 'f0000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000002', clock_timestamp() + interval '1 hour', 'bypass-test', null) as assistant_a_session \gset
select graftvision_private.create_application_session('f1333333-3333-4333-8333-333333333333', 'clinic', 'f0000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000003', clock_timestamp() + interval '1 hour', 'bypass-test', null) as doctor_a1_session \gset
select graftvision_private.create_application_session('f1444444-4444-4444-8444-444444444444', 'clinic', 'f0000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000004', clock_timestamp() + interval '1 hour', 'bypass-test', null) as doctor_a2_session \gset
select graftvision_private.create_application_session('f1555555-5555-4555-8555-555555555555', 'clinic', 'f0000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000005', clock_timestamp() + interval '1 hour', 'bypass-test', null) as doctor_a3_session \gset
select graftvision_private.create_application_session('f1666666-6666-4666-8666-666666666666', 'clinic', 'f0000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000006', clock_timestamp() + interval '1 hour', 'bypass-test', null) as unverified_a_session \gset
select graftvision_private.create_application_session('f1888888-8888-4888-8888-888888888888', 'clinic', 'f0000000-0000-4000-8000-000000000002', 'f4000000-0000-4000-8000-000000000008', clock_timestamp() + interval '1 hour', 'bypass-test', null) as doctor_b_session \gset

-- Verify doctor-a1 and doctor-a2 through the clinic owner; doctor-b through owner-b.
select graftvision_private.set_test_tenant_context('f1111111-1111-4111-8111-111111111111', 'f0000000-0000-4000-8000-000000000001');
select graftvision_private.transition_doctor_verification(:'owner_a_session', 'f1333333-3333-4333-8333-333333333333', 'pending', 'INITIAL_REVIEW', null, null, null, null, null);
select graftvision_private.transition_doctor_verification(:'owner_a_session', 'f1333333-3333-4333-8333-333333333333', 'verified', 'VERIFICATION_APPROVED', clock_timestamp() + interval '30 days', 'professional_registration', 'Synthetic Medical Council', 'SYN-BYP-001', null);
select graftvision_private.transition_doctor_verification(:'owner_a_session', 'f1444444-4444-4444-8444-444444444444', 'pending', 'INITIAL_REVIEW', null, null, null, null, null);
select graftvision_private.transition_doctor_verification(:'owner_a_session', 'f1444444-4444-4444-8444-444444444444', 'verified', 'VERIFICATION_APPROVED', clock_timestamp() + interval '30 days', 'professional_registration', 'Synthetic Medical Council', 'SYN-BYP-002', null);

-- doctor-a3 carries an EXPIRED verification: the authority gate must reject it.
select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('f0000000-0000-4000-8000-000000000003', 'f0000000-0000-4000-8000-000000000001', 'f1555555-5555-4555-8555-555555555555', 'verified', clock_timestamp() - interval '60 days', clock_timestamp() - interval '30 days');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select graftvision_private.set_test_tenant_context('f1777777-7777-4777-8777-777777777777', 'f0000000-0000-4000-8000-000000000002');
select graftvision_private.create_application_session('f1777777-7777-4777-8777-777777777777', 'clinic', 'f0000000-0000-4000-8000-000000000002', 'f4000000-0000-4000-8000-000000000007', clock_timestamp() + interval '1 hour', 'bypass-test', null) as owner_b_session \gset
select graftvision_private.transition_doctor_verification(:'owner_b_session', 'f1888888-8888-4888-8888-888888888888', 'pending', 'INITIAL_REVIEW', null, null, null, null, null);
select graftvision_private.transition_doctor_verification(:'owner_b_session', 'f1888888-8888-4888-8888-888888888888', 'verified', 'VERIFICATION_APPROVED', clock_timestamp() + interval '30 days', 'professional_registration', 'Synthetic Medical Council', 'SYN-BYP-003', null);

-- ---------------------------------------------------------------------------
-- Direct request bypass: no row may enter or leave the ledger outside the
-- controlled functions
-- ---------------------------------------------------------------------------

-- A controlled seed row so the direct-update and direct-delete probes have a target.
select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (id, clinic_id, resource_type, resource_root_id, resource_id, source_revision, requested_by_platform_user_id, idempotency_key)
values ('f9000000-0000-4000-8000-0000000000d1', 'f0000000-0000-4000-8000-000000000001', 'measurement_version', 'f9000000-0000-4000-8000-000000000dd1', 'f9000000-0000-4000-8000-000000000dd2', 1, 'f1333333-3333-4333-8333-333333333333', 'f8000000-0000-4000-8000-0000000000d1');
select set_config('graftvision.scan_controlled', 'off', true);

select throws_ok(
  $$insert into public.approval_request (id, clinic_id, resource_type, resource_root_id, resource_id, source_revision, requested_by_platform_user_id, idempotency_key)
    values ('f9000000-0000-4000-8000-0000000000d2', 'f0000000-0000-4000-8000-000000000001', 'measurement_version', 'f9000000-0000-4000-8000-000000000dd3', 'f9000000-0000-4000-8000-000000000dd4', 1, 'f1333333-3333-4333-8333-333333333333', 'f8000000-0000-4000-8000-0000000000d2')$$,
  '42501',
  'SCAN_CONTROLLED_MUTATION_REQUIRED',
  'direct inserts bypass the controlled mutation gate and are refused'
);

select throws_ok(
  $$update public.approval_request set approval_status = 'approved', decided_by_platform_user_id = 'f1333333-3333-4333-8333-333333333333', decided_at = clock_timestamp() where id = 'f9000000-0000-4000-8000-0000000000d1'$$,
  '42501',
  'SCAN_CONTROLLED_MUTATION_REQUIRED',
  'direct status flips to approved bypass the controlled functions and are refused'
);

select throws_ok(
  $$delete from public.approval_request where id = 'f9000000-0000-4000-8000-0000000000d1'$$,
  '42501',
  'SCAN_CONTROLLED_MUTATION_REQUIRED',
  'direct deletes bypass the controlled mutation gate and are refused'
);

-- ---------------------------------------------------------------------------
-- Combined role bypass: authority is verified-Doctor-only, never role-adjacent
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('f1111111-1111-4111-8111-111111111111', 'f0000000-0000-4000-8000-000000000001');

select throws_ok(
  format($sql$select graftvision_private.submit_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000001', null, 'graft_plan_version', 'f9000000-0000-4000-8000-000000000001', 'f9000000-0000-4000-8000-000000000011', 1, '{}'::jsonb, null, 'f8000000-0000-4000-8000-000000000001'::uuid)$sql$, :'owner_a_session'),
  '42501',
  'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'a clinic owner who is not a verified Doctor cannot submit an approval'
);

select graftvision_private.set_test_tenant_context('f1222222-2222-4222-8222-222222222222', 'f0000000-0000-4000-8000-000000000001');

select throws_ok(
  format($sql$select graftvision_private.submit_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000001', null, 'graft_plan_version', 'f9000000-0000-4000-8000-000000000002', 'f9000000-0000-4000-8000-000000000012', 1, '{}'::jsonb, null, 'f8000000-0000-4000-8000-000000000002'::uuid)$sql$, :'assistant_a_session'),
  '42501',
  'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'a clinical assistant cannot submit an approval'
);

select graftvision_private.set_test_tenant_context('f1666666-6666-4666-8666-666666666666', 'f0000000-0000-4000-8000-000000000001');

select throws_ok(
  format($sql$select graftvision_private.submit_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000001', null, 'graft_plan_version', 'f9000000-0000-4000-8000-000000000003', 'f9000000-0000-4000-8000-000000000013', 1, '{}'::jsonb, null, 'f8000000-0000-4000-8000-000000000003'::uuid)$sql$, :'unverified_a_session'),
  '42501',
  'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'a DOCTOR-role member without verification cannot submit an approval'
);

select graftvision_private.set_test_tenant_context('f1555555-5555-4555-8555-555555555555', 'f0000000-0000-4000-8000-000000000001');

select throws_ok(
  format($sql$select graftvision_private.submit_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000001', null, 'graft_plan_version', 'f9000000-0000-4000-8000-000000000004', 'f9000000-0000-4000-8000-000000000014', 1, '{}'::jsonb, null, 'f8000000-0000-4000-8000-000000000004'::uuid)$sql$, :'doctor_a3_session'),
  '42501',
  'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'a Doctor with an expired verification cannot submit an approval'
);

-- A verified Doctor in clinic beta cannot decide clinic alpha's approvals.
select graftvision_private.set_test_tenant_context('f1333333-3333-4333-8333-333333333333', 'f0000000-0000-4000-8000-000000000001');

select * from graftvision_private.submit_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', null,
  'graft_plan_version', 'f9000000-0000-4000-8000-000000000005', 'f9000000-0000-4000-8000-000000000015',
  3, '{"region_revision": 5, "measurement_revision": 2}'::jsonb, null,
  'f8000000-0000-4000-8000-000000000005'
) as cross_setup \gset cross_

select graftvision_private.set_test_tenant_context('f1888888-8888-4888-8888-888888888888', 'f0000000-0000-4000-8000-000000000002');

select throws_ok(
  format($sql$select graftvision_private.approve_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000002', %L::uuid, 3, 'Foreign clinic attempt', 'f8000000-0000-4000-8000-000000000006'::uuid)$sql$, :'doctor_b_session', :'cross_approval_id'),
  '42501',
  'APPROVAL_ACCESS_DENIED',
  'a verified Doctor from another clinic cannot approve this clinic''s request'
);

-- ---------------------------------------------------------------------------
-- Stale revision: the exact pinned revision must match at decision time
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('f1333333-3333-4333-8333-333333333333', 'f0000000-0000-4000-8000-000000000001');

select * from graftvision_private.submit_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', null,
  'graft_plan_version', 'f9000000-0000-4000-8000-000000000006', 'f9000000-0000-4000-8000-000000000016',
  3, '{"region_revision": 5, "measurement_revision": 2}'::jsonb, null,
  'f8000000-0000-4000-8000-000000000007'
) as stale_setup \gset stale_

select throws_ok(
  format($sql$select graftvision_private.approve_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000001', %L::uuid, 2, 'Stale revision attempt', 'f8000000-0000-4000-8000-000000000008'::uuid)$sql$, :'doctor_a1_session', :'stale_approval_id'),
  '40001',
  'APPROVAL_SOURCE_REVISION_CONFLICT',
  'approving against a stale expected source revision is rejected'
);

select * from graftvision_private.approve_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', :'stale_approval_id',
  3, 'Exact revision review complete', 'f8000000-0000-4000-8000-000000000009'
) as stale_decision \gset stale_decision_

select is(:'stale_decision_approval_status', 'approved', 'the exact pinned revision approves cleanly');

-- ---------------------------------------------------------------------------
-- Replay: idempotency returns the recorded result; key reuse is rejected
-- ---------------------------------------------------------------------------

select * from graftvision_private.submit_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', null,
  'graft_plan_version', 'f9000000-0000-4000-8000-000000000006', 'f9000000-0000-4000-8000-000000000016',
  3, '{"region_revision": 5, "measurement_revision": 2}'::jsonb, null,
  'f8000000-0000-4000-8000-000000000007'
) as submit_replay \gset submit_replay_

select is(:'submit_replay_approval_id', :'stale_approval_id', 'replaying a submission returns the same approval');
select is(:'submit_replay_is_new', false, 'replayed submission reports the result as not new');

select * from graftvision_private.approve_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', :'stale_approval_id',
  3, 'Exact revision review complete', 'f8000000-0000-4000-8000-000000000009'
) as approve_replay \gset approve_replay_

select is(:'approve_replay_is_new', false, 'replaying an approval decision returns the recorded result without mutating state');

-- A second submitted approval for the same actor: reusing the first decision key is refused.
select * from graftvision_private.submit_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', null,
  'graft_plan_version', 'f9000000-0000-4000-8000-000000000007', 'f9000000-0000-4000-8000-000000000017',
  1, '{}'::jsonb, null,
  'f8000000-0000-4000-8000-000000000010'
) as second_setup \gset second_

select throws_ok(
  format($sql$select graftvision_private.approve_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000001', %L::uuid, 1, 'Key reuse attempt', 'f8000000-0000-4000-8000-000000000009'::uuid)$sql$, :'doctor_a1_session', :'second_approval_id'),
  '22023',
  'IDEMPOTENCY_KEY_REUSED',
  'an approval decision key cannot be reused against a different approval'
);

-- ---------------------------------------------------------------------------
-- Source change: a newer revision supersedes; the old approval never applies
-- ---------------------------------------------------------------------------

select * from graftvision_private.submit_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', null,
  'graft_plan_version', 'f9000000-0000-4000-8000-000000000006', 'f9000000-0000-4000-8000-000000000018',
  4, '{"region_revision": 6, "measurement_revision": 2}'::jsonb, null,
  'f8000000-0000-4000-8000-000000000011'
) as rev4_setup \gset rev4_

select is(:'rev4_approval_status', 'submitted', 'a new revision of the same resource root opens a fresh request');

select * from graftvision_private.approve_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', :'rev4_approval_id',
  4, 'Revised plan review complete', 'f8000000-0000-4000-8000-000000000012'
) as rev4_decision \gset rev4_decision_

select is(
  (select approval_status from public.approval_request where id = :'stale_approval_id'),
  'superseded',
  'approving the newer revision supersedes the older approval'
);

select throws_ok(
  format($sql$select graftvision_private.approve_approval(%L::uuid, 'f0000000-0000-4000-8000-000000000001', %L::uuid, 3, 'Late attempt on old approval', 'f8000000-0000-4000-8000-000000000013'::uuid)$sql$, :'doctor_a1_session', :'stale_approval_id'),
  '22023',
  'APPROVAL_NOT_SUBMITTED',
  'a superseded approval can never be decided again'
);

-- ---------------------------------------------------------------------------
-- Review notifications: durable, singular, and never a decision channel
-- ---------------------------------------------------------------------------

select * from graftvision_private.request_review_notification(
  :'doctor_a1_session', 'f1333333-3333-4333-8333-333333333333',
  'f0000000-0000-4000-8000-000000000001', :'second_approval_id',
  'f8000000-0000-4000-8000-000000000014'
) as notify_first \gset notify_

select is(:'notify_already_requested', false, 'the first review notification request is recorded');

select is(
  (select already_requested from graftvision_private.request_review_notification(
    :'doctor_a1_session', 'f1333333-3333-4333-8333-333333333333',
    'f0000000-0000-4000-8000-000000000001', :'second_approval_id',
    'f8000000-0000-4000-8000-000000000015'
  )),
  true,
  'exactly one notification exists per approval; repeat requests converge'
);

select ok(
  exists(select 1 from public.audit_event
         where action = 'approval.review_requested'
           and resource_id = :'second_approval_id'),
  'requesting a review notification is audited'
);

select * from graftvision_private.approve_approval(
  :'doctor_a1_session', 'f0000000-0000-4000-8000-000000000001', :'second_approval_id',
  1, 'Second plan review complete', 'f8000000-0000-4000-8000-000000000016'
) as second_decision \gset second_decision_

select throws_ok(
  format($sql$select graftvision_private.request_review_notification(%L::uuid, 'f1333333-3333-4333-8333-333333333333', 'f0000000-0000-4000-8000-000000000001', %L::uuid, 'f8000000-0000-4000-8000-000000000017'::uuid)$sql$, :'doctor_a1_session', :'second_approval_id'),
  '22023',
  'REVIEW_NOTIFICATION_NOT_SUBMITTED',
  'a review notification cannot be raised against a decided approval'
);

-- ---------------------------------------------------------------------------
-- Audit completeness: zero unauthorised final approval, full decision trail
-- ---------------------------------------------------------------------------

select is(
  (select count(*)::integer from public.approval_request ar
   where ar.approval_status = 'approved'
     and not exists (
       select 1 from public.doctor_verification dv
       where dv.clinic_id = ar.clinic_id
         and dv.platform_user_id = ar.decided_by_platform_user_id
         and dv.status = 'verified'
         and dv.expires_at > clock_timestamp()
     )),
  0,
  'zero approved requests were decided by anyone other than a verified same-clinic Doctor'
);

select is(
  (select count(*)::integer from public.approval_request
   where approval_status = 'approved'
     and decided_by_platform_user_id is null),
  0,
  'every final approval names its deciding Doctor'
);

select is(
  (select count(*)::integer from public.approval_request ar
   where ar.approval_status = 'approved'
     and (select count(*) from public.audit_event ae
          where ae.resource_id = ar.id and ae.action = 'approval.approved') <> 1),
  0,
  'every final approval carries exactly one approval audit event'
);

select ok(
  (select count(distinct action)::integer from public.audit_event
   where action in ('approval.submitted', 'approval.approved', 'approval.superseded', 'approval.review_requested')) = 4,
  'the full decision lifecycle is present in the audit ledger'
);

select * from finish();

rollback;
