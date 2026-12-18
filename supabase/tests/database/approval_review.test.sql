-- APPROVAL-003 doctor review notifications and review queue tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(23);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'review_notification', 'review notification table exists');

select has_function(
  'graftvision_private', 'request_review_notification',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid'],
  'review notification request function exists'
);
select has_function(
  'graftvision_private', 'read_review_queue',
  array['uuid', 'uuid', 'uuid'],
  'review queue read function exists'
);

select col_not_null('public', 'review_notification', 'approval_request_id', 'notification targets an approval');
select col_not_null('public', 'review_notification', 'requested_by_platform_user_id', 'notification requester is recorded');

select policies_are('public', 'review_notification', array[]::name[], 'ordinary review notification access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.request_review_notification(uuid,uuid,uuid,uuid,uuid)'::regprocedure) like '%REVIEW_NOTIFICATION_NOT_SUBMITTED%'),
  'notification requires a submitted approval'
);
select ok(
  (select pg_get_functiondef('graftvision_private.request_review_notification(uuid,uuid,uuid,uuid,uuid)'::regprocedure) like '%approval.review_requested%'),
  'notification writes the review requested audit action'
);

-- ---------------------------------------------------------------------------
-- Behavioural fixtures: clinic, verified Doctor, assistant, other clinic
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('a1111111-0000-4000-8000-000000000001', 'approval-rv-a', 'Approval RV Clinic A', 'active'),
  ('a1111111-0000-4000-8000-000000000002', 'approval-rv-b', 'Approval RV Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('a2222222-2222-4222-8222-222222222222', 'approval-rv-doctor-a@example.test', 'active'),
  ('a3333333-3333-4333-8333-333333333333', 'approval-rv-assistant-a@example.test', 'active'),
  ('a4444444-4444-4444-8444-444444444444', 'approval-rv-doctor-b@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('a5555555-0000-4000-8000-000000000001', 'a1111111-0000-4000-8000-000000000001', 'a2222222-2222-4222-8222-222222222222', 'active'),
  ('a5555555-0000-4000-8000-000000000002', 'a1111111-0000-4000-8000-000000000001', 'a3333333-3333-4333-8333-333333333333', 'active'),
  ('a5555555-0000-4000-8000-000000000003', 'a1111111-0000-4000-8000-000000000002', 'a4444444-4444-4444-8444-444444444444', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('a5555555-0000-4000-8000-000000000001', 'DOCTOR'),
  ('a5555555-0000-4000-8000-000000000002', 'CLINICAL_ASSISTANT'),
  ('a5555555-0000-4000-8000-000000000003', 'DOCTOR');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('a1111111-0000-4000-8000-000000000003', 'a1111111-0000-4000-8000-000000000001', 'a2222222-2222-4222-8222-222222222222', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year'),
  ('a1111111-0000-4000-8000-000000000004', 'a1111111-0000-4000-8000-000000000002', 'a4444444-4444-4444-8444-444444444444', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select graftvision_private.create_application_session(
  'a2222222-2222-4222-8222-222222222222', 'clinic', 'a1111111-0000-4000-8000-000000000001',
  'a2222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'rv-doctor-a', null
) as doctor_session \gset
select graftvision_private.create_application_session(
  'a3333333-3333-4333-8333-333333333333', 'clinic', 'a1111111-0000-4000-8000-000000000001',
  'a3333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'rv-assistant-a', null
) as assistant_session \gset
select graftvision_private.create_application_session(
  'a4444444-4444-4444-8444-444444444444', 'clinic', 'a1111111-0000-4000-8000-000000000002',
  'a4444444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'rv-doctor-b', null
) as doctor_b_session \gset

-- ---------------------------------------------------------------------------
-- Notification requests: authority, exactly-once, audit
-- ---------------------------------------------------------------------------

select throws_ok(
  $$insert into public.review_notification (clinic_id, approval_request_id, requested_by_platform_user_id)
    values ('a1111111-0000-4000-8000-000000000001', gen_random_uuid(), 'a2222222-2222-4222-8222-222222222222')$$,
  '42501', 'SCAN_CONTROLLED_MUTATION_REQUIRED',
  'direct review notification writes are denied'
);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, resource_type, resource_root_id, resource_id, source_revision,
  requested_by_platform_user_id, approval_status, idempotency_key,
  decided_by_platform_user_id, decided_at
) values (
  'a6666666-6666-4666-8666-666666666666', 'a1111111-0000-4000-8000-000000000001',
  'hairline_design_version', 'a7777777-7777-4777-8777-777777777777',
  'a8888888-8888-4888-8888-888888888888', 2,
  'a2222222-2222-4222-8222-222222222222', 'submitted', 'a9999999-9999-4999-8999-999999999991',
  null, null
), (
  'a6666666-6666-4666-8666-666666666667', 'a1111111-0000-4000-8000-000000000001',
  'measurement_version', 'a7777777-7777-4777-8777-777777777778',
  'a8888888-8888-4888-8888-888888888889', 1,
  'a2222222-2222-4222-8222-222222222222', 'approved', 'a9999999-9999-4999-8999-999999999992',
  'a2222222-2222-4222-8222-222222222222', clock_timestamp()
);
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.set_test_tenant_context('a2222222-2222-4222-8222-222222222222', 'a1111111-0000-4000-8000-000000000001');

select is(
  (select already_requested from graftvision_private.request_review_notification(
    :'doctor_session', 'a2222222-2222-4222-8222-222222222222',
    'a1111111-0000-4000-8000-000000000001', 'a6666666-6666-4666-8666-666666666666',
    'a9999999-9999-4999-8999-999999999993'
  )),
  false, 'first notification request is recorded'
);

select is(
  (select requested_by_platform_user_id::text from public.review_notification
   where approval_request_id = 'a6666666-6666-4666-8666-666666666666'),
  'a2222222-2222-4222-8222-222222222222',
  'notification records the requesting doctor'
);

select is(
  (select already_requested from graftvision_private.request_review_notification(
    :'doctor_session', 'a2222222-2222-4222-8222-222222222222',
    'a1111111-0000-4000-8000-000000000001', 'a6666666-6666-4666-8666-666666666666',
    'a9999999-9999-4999-8999-999999999994'
  )),
  true, 'repeat request converges on the existing notification'
);

select is(
  (select count(*)::int from public.review_notification
   where approval_request_id = 'a6666666-6666-4666-8666-666666666666'),
  1, 'exactly one notification exists per approval'
);

select ok(
  exists(select 1 from public.audit_event
         where action = 'approval.review_requested'
           and resource_type = 'review_notification'),
  'notification request is audited'
);

select graftvision_private.set_test_tenant_context('a3333333-3333-4333-8333-333333333333', 'a1111111-0000-4000-8000-000000000001');

select throws_ok(
  $$select * from graftvision_private.request_review_notification(
    :'assistant_session', 'a3333333-3333-4333-8333-333333333333',
    'a1111111-0000-4000-8000-000000000001', 'a6666666-6666-4666-8666-666666666666',
    'a9999999-9999-4999-8999-999999999995'
  )$$,
  '42501', 'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'non-Doctor cannot request review notifications'
);

select graftvision_private.set_test_tenant_context('a4444444-4444-4444-8444-444444444444', 'a1111111-0000-4000-8000-000000000002');

select throws_ok(
  $$select * from graftvision_private.request_review_notification(
    :'doctor_b_session', 'a4444444-4444-4444-8444-444444444444',
    'a1111111-0000-4000-8000-000000000001', 'a6666666-6666-4666-8666-666666666666',
    'a9999999-9999-4999-8999-999999999996'
  )$$,
  '42501', 'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'Doctor from another clinic cannot request notifications'
);

select graftvision_private.set_test_tenant_context('a2222222-2222-4222-8222-222222222222', 'a1111111-0000-4000-8000-000000000001');

select throws_ok(
  $$select * from graftvision_private.request_review_notification(
    :'doctor_session', 'a2222222-2222-4222-8222-222222222222',
    'a1111111-0000-4000-8000-000000000001', 'a6666666-6666-4666-8666-666666666667',
    'a9999999-9999-4999-8999-999999999997'
  )$$,
  '22023', 'REVIEW_NOTIFICATION_NOT_SUBMITTED',
  'notification requires a submitted approval'
);

select throws_ok(
  $$select * from graftvision_private.request_review_notification(
    :'doctor_session', 'a2222222-2222-4222-8222-222222222222',
    'a1111111-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000000',
    'a9999999-9999-4999-8999-999999999998'
  )$$,
  '02000', 'REVIEW_NOTIFICATION_APPROVAL_NOT_FOUND',
  'notification for an unknown approval is rejected'
);

-- ---------------------------------------------------------------------------
-- Review queue: doctor-scoped, tenant-isolated
-- ---------------------------------------------------------------------------

select is(
  (select jsonb_array_length(graftvision_private.read_review_queue(
    :'doctor_session', 'a2222222-2222-4222-8222-222222222222',
    'a1111111-0000-4000-8000-000000000001'
  ))),
  1, 'queue lists the submitted approval'
);

select is(
  (select (item ->> 'notification_requested')::boolean
   from jsonb_array_elements(graftvision_private.read_review_queue(
     :'doctor_session', 'a2222222-2222-4222-8222-222222222222',
     'a1111111-0000-4000-8000-000000000001'
   )) as item),
  true, 'queue flags the requested notification'
);

select is(
  (select item ->> 'resource_type'
   from jsonb_array_elements(graftvision_private.read_review_queue(
     :'doctor_session', 'a2222222-2222-4222-8222-222222222222',
     'a1111111-0000-4000-8000-000000000001'
   )) as item),
  'hairline_design_version', 'queue exposes the resource type'
);

select graftvision_private.set_test_tenant_context('a3333333-3333-4333-8333-333333333333', 'a1111111-0000-4000-8000-000000000001');

select throws_ok(
  $$select graftvision_private.read_review_queue(
    :'assistant_session', 'a3333333-3333-4333-8333-333333333333',
    'a1111111-0000-4000-8000-000000000001'
  )$$,
  '42501', 'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'non-Doctor cannot read the review queue'
);

select graftvision_private.set_test_tenant_context('a4444444-4444-4444-8444-444444444444', 'a1111111-0000-4000-8000-000000000002');

select is(
  graftvision_private.read_review_queue(
    :'doctor_b_session', 'a4444444-4444-4444-8444-444444444444',
    'a1111111-0000-4000-8000-000000000002'
  ),
  '[]'::jsonb, 'other clinic sees an empty queue'
);

select finish();

rollback;
