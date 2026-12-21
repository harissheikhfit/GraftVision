-- SUPPORT-003 tests: support action choke point, immutable action log,
-- the five forbidden actions, per-grant action scoping, and the
-- post-access leadership review. Synthetic fixtures only; all changes are
-- rolled back.

begin;

select plan(32);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'support_action_log', 'support action log table exists');
select has_function(
  'graftvision_private', 'assert_support_action_allowed',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'uuid'],
  'action choke point function exists'
);
select has_function(
  'graftvision_private', 'log_support_action',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'uuid', 'text'],
  'controlled action logging function exists'
);
select has_function(
  'graftvision_private', 'get_support_grant_review',
  array['uuid', 'uuid', 'uuid'],
  'post-access review function exists'
);

select ok(
  (select pg_get_functiondef('graftvision_private.log_support_action(uuid,uuid,uuid,text,text,uuid,text)'::regprocedure) like '%SUPPORT_ACTION_FORBIDDEN%'),
  'forbidden actions are rejected at the choke point'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_support_action_log_immutable()'::regprocedure) like '%SUPPORT_ACTION_LOG_IMMUTABLE%'),
  'the action log is immutable'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.action_logged')),
  'support.action_logged is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('support_action_log')),
  'support_action_log is a registered audit resource type'
);
select policies_are('public', 'support_action_log', array[]::name[], 'ordinary action log access is denied');
select ok(
  (select pg_get_functiondef('graftvision_private.assert_support_action_allowed(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%SUPPORT_ACTION_NOT_PERMITTED%'),
  'actions outside the grant scope are denied'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('89111111-1111-4111-8111-111111111111', 'gov-owner@example.test'),
  ('89222222-2222-4222-8222-222222222222', 'gov-admin@example.test'),
  ('89333333-3333-4333-8333-333333333333', 'gov-engineer@example.test'),
  ('89444444-4444-4444-8444-444444444444', 'gov-engineer2@example.test'),
  ('89555555-5555-4555-8555-555555555555', 'gov-platform-owner@example.test'),
  ('89666666-6666-4666-8666-666666666666', 'gov-doctor@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('89111111-0000-4000-8000-000000000001', 'gov-alpha', 'Governance Alpha', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('89111111-1111-4111-8111-111111111111', 'gov-owner@example.test', 'active'),
  ('89222222-2222-4222-8222-222222222222', 'gov-admin@example.test', 'active'),
  ('89333333-3333-4333-8333-333333333333', 'gov-engineer@example.test', 'active'),
  ('89444444-4444-4444-8444-444444444444', 'gov-engineer2@example.test', 'active'),
  ('89555555-5555-4555-8555-555555555555', 'gov-platform-owner@example.test', 'active'),
  ('89666666-6666-4666-8666-666666666666', 'gov-doctor@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('89333333-3333-4333-8333-333333333333', 'PLATFORM_SUPPORT'),
  ('89444444-4444-4444-8444-444444444444', 'PLATFORM_SUPPORT'),
  ('89555555-5555-4555-8555-555555555555', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('89111111-1000-4000-8000-000000000001', '89111111-0000-4000-8000-000000000001', '89111111-1111-4111-8111-111111111111', 'active'),
  ('89111111-2000-4000-8000-000000000001', '89111111-0000-4000-8000-000000000001', '89222222-2222-4222-8222-222222222222', 'active'),
  ('89111111-3000-4000-8000-000000000001', '89111111-0000-4000-8000-000000000001', '89666666-6666-4666-8666-666666666666', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('89111111-1000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('89111111-2000-4000-8000-000000000001', 'CLINIC_ADMIN'),
  ('89111111-3000-4000-8000-000000000001', 'DOCTOR');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('89111111-0000-4000-8000-000000000002', '89111111-0000-4000-8000-000000000001', '89666666-6666-4666-8666-666666666666', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('89111111-2222-4222-8222-222222222222', '89111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '89111111-1111-4111-8111-111111111111', '89111111-1111-4111-8111-111111111111'),
  ('89111111-2222-4222-8222-222222222223', '89111111-0000-4000-8000-000000000001', 'GV-000002', 'active', 'MANUAL_REGISTRATION', '89111111-1111-4111-8111-111111111111', '89111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select graftvision_private.create_application_session('89111111-1111-4111-8111-111111111111', 'clinic', '89111111-0000-4000-8000-000000000001', '99111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) owner_session \gset
select graftvision_private.create_application_session('89222222-2222-4222-8222-222222222222', 'clinic', '89111111-0000-4000-8000-000000000001', '99222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) admin_session \gset
select graftvision_private.create_application_session('89333333-3333-4333-8333-333333333333', 'platform', null, '99333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) engineer_session \gset
select graftvision_private.create_application_session('89444444-4444-4444-8444-444444444444', 'platform', null, '99444444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) engineer2_session \gset
select graftvision_private.create_application_session('89555555-5555-4555-8555-555555555555', 'platform', null, '99555555-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) platform_session \gset
select graftvision_private.create_application_session('89666666-6666-4666-8666-666666666666', 'clinic', '89111111-0000-4000-8000-000000000001', '99666666-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) doctor_session \gset

select graftvision_private.set_test_tenant_context('89555555-5555-4555-8555-555555555555', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '89555555-5555-4555-8555-555555555555', 'support-access-v1',
    '{"description":"Support access policy v1 (SUPPORT-003).","resource_types":["support_grant"],"material_fields":["action"],"max_duration_hours":72,"max_concurrent_active_grants_per_clinic":3}'::jsonb,
    '99111111-2222-4222-8222-222222222222'
  )),
  1, 'platform owner registers support-access-v1'
);

select graftvision_private.set_test_tenant_context('89111111-1111-4111-8111-111111111111', '89111111-0000-4000-8000-000000000001');

-- A patient-scoped grant with view + diagnose, approved and activated.
select * from graftvision_private.request_support_grant(
  :'owner_session', '89111111-1111-4111-8111-111111111111',
  '89111111-0000-4000-8000-000000000001', '89333333-3333-4333-8333-333333333333',
  'patients', '89111111-2222-4222-8222-222222222222', array['view', 'diagnose'], 'Patient record review.', 24,
  '99111111-1111-4111-8111-111111111111'::uuid
) rq \gset

select * from graftvision_private.approve_support_grant(
  :'owner_session', '89111111-1111-4111-8111-111111111111', :'rq_grant_id'
) ap \gset

select graftvision_private.set_test_tenant_context('89333333-3333-4333-8333-333333333333', null);

select * from graftvision_private.activate_support_session(
  :'engineer_session', '89333333-3333-4333-8333-333333333333', :'rq_grant_id',
  '99111111-3333-4333-8333-333333333333'::uuid
) ac \gset

-- ---------------------------------------------------------------------------
-- Behaviour: choke point, forbidden actions, scoping, review
-- ---------------------------------------------------------------------------

-- A permitted action logs successfully.
select graftvision_private.log_support_action(
  :'engineer_session', '89333333-3333-4333-8333-333333333333', :'rq_grant_id',
  'view', 'patients', '89111111-2222-4222-8222-222222222222', 'Reviewed intake notes.'
) log_id \gset

select ok(:'log_id' is not null, 'a permitted action writes a log row');

select graftvision_private.log_support_action(
  :'engineer_session', '89333333-3333-4333-8333-333333333333', :'rq_grant_id',
  'diagnose', 'patients', '89111111-2222-4222-8222-222222222222', 'Ran diagnostics on the record.'
) log_id2 \gset

select ok(:'log_id2' is not null and :'log_id2' <> :'log_id', 'a second permitted action writes a new log row');

-- The five forbidden actions are rejected even though the grant is live.
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'export', 'patients', '89111111-2222-4222-8222-222222222222', 'Trying to export.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'export is forbidden for support'
);
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'clinical_approve', 'patients', '89111111-2222-4222-8222-222222222222', 'Trying to approve.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'clinical_approve is forbidden for support'
);
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'role_change', 'clinic_settings', null, 'Trying to change roles.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'role_change is forbidden for support'
);
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'share', 'patients', '89111111-2222-4222-8222-222222222222', 'Trying to share.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'share is forbidden for support'
);
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'delete', 'patients', '89111111-2222-4222-8222-222222222222', 'Trying to delete.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'delete is forbidden for support'
);

-- Allowlisted but out-of-grant actions are denied.
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'diagnose', 'reports', null, 'Wrong module scope.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_NOT_PERMITTED%', 'an action outside the grant module scope is denied'
);
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'configure', 'patients', '89111111-2222-4222-8222-222222222222', 'Not in the grant.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_NOT_PERMITTED%', 'an allowlisted action not in the grant is denied'
);
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'view', 'patients', '89111111-2222-4222-8222-222222222223', 'A different patient.')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_ACTION_NOT_PERMITTED%', 'an action on a different patient is denied'
);

-- Bypass attempts without a live grant fail.
select graftvision_private.set_test_tenant_context('89444444-4444-4444-8444-444444444444', null);

select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89444444-4444-4444-8444-444444444444', %L::uuid, 'view', 'patients', '89111111-2222-4222-8222-222222222222', 'Not my grant.')$sql$, :'engineer2_session', :'rq_grant_id'),
  '%SUPPORT_ENGINEER_MISMATCH%', 'a different engineer cannot log against the grant'
);

select graftvision_private.set_test_tenant_context('89111111-1111-4111-8111-111111111111', '89111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'owner_session', '89111111-1111-4111-8111-111111111111',
  '89111111-0000-4000-8000-000000000001', '89333333-3333-4333-8333-333333333333',
  'clinic_settings', null, array['view'], 'Never activated.', 24,
  '99111111-1111-4111-8111-111111111121'::uuid
) nq \gset

select graftvision_private.set_test_tenant_context('89333333-3333-4333-8333-333333333333', null);

select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'view', 'clinic_settings', null, 'No active session.')$sql$, :'engineer_session', :'nq_grant_id'),
  '%SUPPORT_GRANT_NOT_ACTIVE%', 'logging without an active session is denied'
);

-- Missing-grant bypass attempts fail closed.
select throws_like(
  format($sql$select graftvision_private.assert_support_action_allowed(%L::uuid, '89333333-3333-4333-8333-333333333333', '99111111-1111-4111-9111-111111111199'::uuid, 'view', 'patients', '89111111-2222-4222-8222-222222222222')$sql$, :'engineer_session'),
  '%SUPPORT_GRANT_NOT_FOUND%', 'the choke point fails closed on a missing grant'
);
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', '99111111-1111-4111-9111-111111111199'::uuid, 'view', 'patients', '89111111-2222-4222-8222-222222222222', 'No such grant.')$sql$, :'engineer_session'),
  '%SUPPORT_GRANT_NOT_FOUND%', 'action logging fails closed on a missing grant'
);

-- A log entry requires a summary of what was done.
select throws_like(
  format($sql$select graftvision_private.log_support_action(%L::uuid, '89333333-3333-4333-8333-333333333333', %L::uuid, 'view', 'patients', '89111111-2222-4222-8222-222222222222', '   ')$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_SUMMARY_REQUIRED%', 'a blank action summary is rejected'
);

-- The log is immutable.
select throws_like(
  format($sql$update public.support_action_log set summary = 'edited' where id = %L::uuid$sql$, :'log_id'),
  '%SUPPORT_ACTION_LOG_IMMUTABLE%', 'direct action log updates are rejected'
);

-- Audit and review.
select ok(
  (select count(*) from public.audit_event where action = 'support.action_logged' and resource_id = :'log_id') = 1,
  'logging wrote a support.action_logged audit row'
);

select graftvision_private.set_test_tenant_context('89111111-1111-4111-8111-111111111111', '89111111-0000-4000-8000-000000000001');

select count(*)::integer from graftvision_private.get_support_grant_review(
  :'owner_session', '89111111-1111-4111-8111-111111111111', :'rq_grant_id'
) review_count \gset

select is(:'review_count', 5, 'the review carries the full grant history');

select is(
  (select array(select distinct entry_kind from graftvision_private.get_support_grant_review(
    :'owner_session', '89111111-1111-4111-8111-111111111111', :'rq_grant_id'
  ) order by 1)),
  array['action_logged', 'approved', 'requested', 'session_started'],
  'the review covers request, approval, session, and actions'
);

select graftvision_private.set_test_tenant_context('89666666-6666-4666-8666-666666666666', '89111111-0000-4000-8000-000000000001');

select is(
  (select count(*)::integer from graftvision_private.get_support_grant_review(
    :'doctor_session', '89666666-6666-4666-8666-666666666666', :'rq_grant_id'
  )),
  5, 'a doctor can review the patient-scoped grant'
);

select graftvision_private.set_test_tenant_context('89444444-4444-4444-8444-444444444444', null);

select throws_like(
  format($sql$select graftvision_private.get_support_grant_review(%L::uuid, '89444444-4444-4444-8444-444444444444', %L::uuid)$sql$, :'engineer2_session', :'rq_grant_id'),
  '%SUPPORT_NOT_CLINIC_AUTHORIZED%', 'a support engineer cannot run the review'
);

select * from finish();

rollback;
