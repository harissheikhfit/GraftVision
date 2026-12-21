-- ENTITLEMENT-003 database tests: usage events and aggregates.
-- Synthetic fixtures only. Every assertion runs inside this transaction and is rolled back.

begin;

create extension if not exists pgtap with schema extensions;

select plan(24);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'clinic_usage_daily', 'clinic usage daily aggregates exist');
select has_view('public', 'clinic_usage_current', 'latest usage row per clinic view exists');

select has_function(
  'graftvision_private', 'record_usage_event',
  array['uuid', 'uuid', 'uuid', 'date', 'integer', 'integer', 'integer', 'bigint'],
  'idempotent usage upsert exists'
);
select has_function(
  'graftvision_private', 'read_clinic_usage_current', array['uuid', 'uuid', 'uuid'],
  'clinic usage read path exists'
);
select has_function(
  'graftvision_private', 'read_platform_usage_overview', array['uuid', 'uuid'],
  'platform usage overview exists'
);

select policies_are('public', 'clinic_usage_daily', array[]::name[], 'ordinary usage access is denied');

-- Contract: the aggregate table carries only operational counters, never
-- patient identifiers, clinical content, or finance data.
select results_eq(
  $$select column_name from information_schema.columns
    where table_schema = 'public' and table_name = 'clinic_usage_daily'
    order by ordinal_position$$,
  $$values ('clinic_id'), ('usage_date'), ('doctor_count'), ('patient_count'),
          ('reports_generated'), ('storage_bytes')$$,
  'usage table has exactly the contracted aggregate columns'
);

select ok(
  not exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'clinic_usage_daily'
      and column_name in (
        'patient_id', 'patient_name', 'national_id', 'phone', 'email',
        'diagnosis', 'clinical_note', 'amount', 'price', 'invoice_id'
      )
  ),
  'no patient or finance columns exist on the usage table'
);

select ok(
  (select pg_get_functiondef('graftvision_private.record_usage_event(uuid,uuid,uuid,date,integer,integer,integer,bigint)'::regprocedure)
    like '%USAGE_VALUE_NEGATIVE%'),
  'usage upsert guards monotonic values'
);

-- ---------------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('73a00001-0000-4000-8000-000000000001', 'usa-clinic-a', 'Usage Clinic A', 'active'),
  ('73a00001-0000-4000-8000-000000000002', 'usa-clinic-b', 'Usage Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('73111111-1111-4111-8111-111111111111', 'usa-owner@example.test', 'active'),
  ('73222222-2222-4222-8222-222222222222', 'usa-doctor-a@example.test', 'active'),
  ('73333333-3333-4333-8333-333333333333', 'usa-doctor-b@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('73111111-1111-4111-8111-111111111111', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('73555555-0000-4000-8000-000000000001', '73a00001-0000-4000-8000-000000000001', '73222222-2222-4222-8222-222222222222', 'active'),
  ('73555555-0000-4000-8000-000000000002', '73a00001-0000-4000-8000-000000000002', '73333333-3333-4333-8333-333333333333', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('73555555-0000-4000-8000-000000000001', 'DOCTOR'),
  ('73555555-0000-4000-8000-000000000002', 'DOCTOR');

select graftvision_private.create_application_session(
  '73111111-1111-4111-8111-111111111111', 'platform', null,
  '73144444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'usa', null
) as platform_session \gset

select graftvision_private.create_application_session(
  '73222222-2222-4222-8222-222222222222', 'clinic', '73a00001-0000-4000-8000-000000000001',
  '73244444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'usa', null
) as doctor_a_session \gset

select graftvision_private.create_application_session(
  '73333333-3333-4333-8333-333333333333', 'clinic', '73a00001-0000-4000-8000-000000000002',
  '73344444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'usa', null
) as doctor_b_session \gset

select graftvision_private.set_test_tenant_context('73222222-2222-4222-8222-222222222222', '73a00001-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Recording: tenant isolation, dedupe, guards
-- ---------------------------------------------------------------------------

select lives_ok(
  $$select graftvision_private.record_usage_event(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000001', current_date, 2, 40, 5, 1048576
  )$$,
  'clinic caller records its own usage'
);

select throws_ok(
  $$select graftvision_private.record_usage_event(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000002', current_date, 2, 40, 5, 1048576
  )$$,
  '42501', 'USAGE_SCOPE_DENIED',
  'clinic A cannot record clinic B usage'
);

select throws_ok(
  $$select graftvision_private.record_usage_event(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000001', current_date, -1, 40, 5, 1048576
  )$$,
  '22023', 'USAGE_VALUE_NEGATIVE',
  'negative aggregates are rejected'
);

select throws_ok(
  $$select graftvision_private.record_usage_event(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000001', current_date + 1, 2, 40, 5, 1048576
  )$$,
  '22023', 'USAGE_DATE_INVALID',
  'future usage dates are rejected'
);

-- Dedupe: same clinic + day re-record overwrites.
select lives_ok(
  $$select graftvision_private.record_usage_event(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000001', current_date, 3, 41, 6, 2097152
  )$$,
  'same-day re-record overwrites'
);

select results_eq(
  $$select doctor_count, patient_count, reports_generated, storage_bytes
    from public.clinic_usage_daily
    where clinic_id = '73a00001-0000-4000-8000-000000000001'$$,
  $$values (3, 41, 6, 2097152::bigint)$$,
  're-record replaced the counters instead of duplicating'
);

-- Earlier day keeps history; the current view shows the latest row.
select lives_ok(
  $$select graftvision_private.record_usage_event(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000001', current_date - 1, 1, 10, 1, 1024
  )$$,
  'previous day recorded'
);

select results_eq(
  $$select usage_date, doctor_count from public.clinic_usage_current
    where clinic_id = '73a00001-0000-4000-8000-000000000001'$$,
  $$values (current_date, 3)$$,
  'current view exposes the latest row per clinic'
);

select is(
  (select count(*)::int from public.audit_event
   where action = 'usage.recorded'
     and clinic_id = '73a00001-0000-4000-8000-000000000001'),
  3,
  'usage recordings are audited without patient content'
);

-- ---------------------------------------------------------------------------
-- Reads: tenant isolation and platform overview
-- ---------------------------------------------------------------------------

select lives_ok(
  $$select graftvision_private.read_clinic_usage_current(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000001'
  )$$,
  'clinic caller reads its own current usage'
);

select throws_ok(
  $$select graftvision_private.read_clinic_usage_current(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222',
    '73a00001-0000-4000-8000-000000000002'
  )$$,
  '42501', 'USAGE_SCOPE_DENIED',
  'clinic A cannot read clinic B usage'
);

select graftvision_private.set_test_tenant_context('73333333-3333-4333-8333-333333333333', '73a00001-0000-4000-8000-000000000002');

select lives_ok(
  $$select graftvision_private.record_usage_event(
    :'doctor_b_session', '73333333-3333-4333-8333-333333333333',
    '73a00001-0000-4000-8000-000000000002', current_date, 1, 5, 0, 512
  )$$,
  'clinic B records its own usage'
);

select graftvision_private.set_test_tenant_context('73111111-1111-4111-8111-111111111111', null);

select results_eq(
  $$select clinic_id, doctor_count from graftvision_private.read_platform_usage_overview(
    :'platform_session', '73111111-1111-4111-8111-111111111111'
  )$$,
  $$values
    ('73a00001-0000-4000-8000-000000000001'::uuid, 3),
    ('73a00001-0000-4000-8000-000000000002'::uuid, 1)$$,
  'platform owner reads every clinic latest row'
);

select graftvision_private.set_test_tenant_context('73222222-2222-4222-8222-222222222222', '73a00001-0000-4000-8000-000000000001');

select throws_ok(
  $$select graftvision_private.read_platform_usage_overview(
    :'doctor_a_session', '73222222-2222-4222-8222-222222222222'
  )$$,
  '42501', 'AUTH_PERMISSION_DENIED',
  'clinic callers cannot read the platform overview'
);

-- Owner can also record on behalf of a clinic.
select graftvision_private.set_test_tenant_context('73111111-1111-4111-8111-111111111111', null);

select lives_ok(
  $$select graftvision_private.record_usage_event(
    :'platform_session', '73111111-1111-4111-8111-111111111111',
    '73a00001-0000-4000-8000-000000000002', current_date, 2, 6, 1, 1024
  )$$,
  'platform owner records usage for any clinic'
);

select * from finish();

rollback;
