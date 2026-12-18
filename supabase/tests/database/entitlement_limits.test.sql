-- ENTITLEMENT-002 database tests: central limit checks and overrides.
-- Synthetic fixtures only. Every assertion runs inside this transaction and is rolled back.

begin;

create extension if not exists pgtap with schema extensions;

select plan(28);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'entitlement_override', 'entitlement override ledger exists');

select has_function(
  'graftvision_private', 'check_entitlement_limit', array['uuid', 'text', 'integer'],
  'central limit check exists'
);
select has_function(
  'graftvision_private', 'grant_entitlement_override',
  array['uuid', 'uuid', 'uuid', 'text', 'bigint', 'text', 'timestamptz'],
  'override grant exists'
);
select has_function(
  'graftvision_private', 'revoke_entitlement_override', array['uuid', 'uuid', 'uuid', 'text'],
  'override revoke exists'
);

select policies_are('public', 'entitlement_override', array[]::name[], 'ordinary override access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.check_entitlement_limit(uuid,text,integer)'::regprocedure)
    like '%ENTITLEMENT_LIMIT_EXCEEDED%'),
  'limit check raises the closed exceed vocabulary'
);
select ok(
  (select pg_get_functiondef('graftvision_private.grant_entitlement_override(uuid,uuid,uuid,text,bigint,text,timestamptz)'::regprocedure)
    like '%ENTITLEMENT_OVERRIDE_INVALID%'),
  'override grant asserts raise-only capacity'
);

-- ---------------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('72a00001-0000-4000-8000-000000000001', 'lim-clinic-a', 'Lim Clinic A', 'active'),
  ('72a00001-0000-4000-8000-000000000002', 'lim-clinic-b', 'Lim Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('72111111-1111-4111-8111-111111111111', 'lim-owner@example.test', 'active'),
  ('72222222-2222-4222-8222-222222222222', 'lim-doctor-a@example.test', 'active'),
  ('72333333-3333-4333-8333-333333333333', 'lim-doctor-b@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('72111111-1111-4111-8111-111111111111', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('72555555-0000-4000-8000-000000000001', '72a00001-0000-4000-8000-000000000001', '72222222-2222-4222-8222-222222222222', 'active'),
  ('72555555-0000-4000-8000-000000000002', '72a00001-0000-4000-8000-000000000001', '72333333-3333-4333-8333-333333333333', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('72555555-0000-4000-8000-000000000001', 'DOCTOR'),
  ('72555555-0000-4000-8000-000000000002', 'DOCTOR');

select graftvision_private.create_application_session(
  '72111111-1111-4111-8111-111111111111', 'platform', null,
  '72144444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'lim', null
) as platform_session \gset

select graftvision_private.set_test_tenant_context('72111111-1111-4111-8111-111111111111', null);

select graftvision_private.register_clinical_rule(
  :'platform_session', '72111111-1111-4111-8111-111111111111', 'entitlement-v1',
  '{"description":"Entitlement policy v1 (test).","resource_types":["clinic_subscription"],"material_fields":["grace_period_days","max_trial_days"],"grace_period_days":7,"max_trial_days":14}'::jsonb,
  '72a99999-9999-4999-8999-999999999991'
) as rule_registration \gset

-- ---------------------------------------------------------------------------
-- Fail-closed inputs
-- ---------------------------------------------------------------------------

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'no_such_limit', 1
  )$$,
  '22023', 'ENTITLEMENT_UNKNOWN_LIMIT',
  'unknown limit key is rejected'
);

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000002', 'doctors', 1
  )$$,
  '42501', 'ENTITLEMENT_SUBSCRIPTION_INACTIVE',
  'unenrolled clinic fails closed on limit checks'
);

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'doctors', 0
  )$$,
  '22023', 'ENTITLEMENT_INVALID_DELTA',
  'non-positive delta is rejected'
);

-- ---------------------------------------------------------------------------
-- Doctor limits against the starter-monthly plan (max_doctors = 2)
-- ---------------------------------------------------------------------------

select graftvision_private.platform_set_clinic_access(
  :'platform_session', '72111111-1111-4111-8111-111111111111',
  '72a00001-0000-4000-8000-000000000001', 'grant', 'Limit test clinic.',
  (select id from public.platform_plan where code = 'starter-monthly')
) as grant_a \gset

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'doctors', 1
  )$$,
  '55000', 'ENTITLEMENT_LIMIT_EXCEEDED',
  'two active doctors on a max-2 plan has no headroom'
);

-- One doctor deactivated to create the 1-of-2 baseline.
update public.clinic_membership
set membership_status = 'suspended'
where id = '72555555-0000-4000-8000-000000000002';

select lives_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'doctors', 1
  )$$,
  'one active doctor plus one requested fits the plan'
);

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'doctors', 2
  )$$,
  '55000', 'ENTITLEMENT_LIMIT_EXCEEDED',
  'exceeding the doctor limit raises'
);

-- ---------------------------------------------------------------------------
-- Overrides raise capacity only
-- ---------------------------------------------------------------------------

select throws_ok(
  $$select graftvision_private.grant_entitlement_override(
    :'platform_session', '72111111-1111-4111-8111-111111111111',
    '72a00001-0000-4000-8000-000000000001', 'doctors', 1,
    'Trying to lower the limit.', clock_timestamp() + interval '30 days'
  )$$,
  '22023', 'ENTITLEMENT_OVERRIDE_INVALID',
  'override below the plan limit is rejected'
);

select throws_ok(
  $$select graftvision_private.grant_entitlement_override(
    :'platform_session', '72111111-1111-4111-8111-111111111111',
    '72a00001-0000-4000-8000-000000000001', 'doctors', 4,
    '   ', clock_timestamp() + interval '30 days'
  )$$,
  '22023', 'ENTITLEMENT_OVERRIDE_REASON_REQUIRED',
  'override requires a reason'
);

select graftvision_private.grant_entitlement_override(
  :'platform_session', '72111111-1111-4111-8111-111111111111',
  '72a00001-0000-4000-8000-000000000001', 'doctors', 4,
  'Locum cover for Q4.', clock_timestamp() + interval '30 days'
) as override_id \gset

select lives_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'doctors', 2
  )$$,
  'active override raises the effective limit'
);

select is(
  (select count(*)::int from public.audit_event
   where action = 'entitlement.override_granted' and resource_id = :'override_id'::uuid),
  1,
  'override grant is audited'
);

select lives_ok(
  $$select graftvision_private.revoke_entitlement_override(
    :'platform_session', '72111111-1111-4111-8111-111111111111',
    :'override_id', 'Locum cover ended.'
  )$$,
  'owner revokes the override'
);

select throws_ok(
  $$select graftvision_private.revoke_entitlement_override(
    :'platform_session', '72111111-1111-4111-8111-111111111111',
    :'override_id', 'Revoke again.'
  )$$,
  '22023', 'ENTITLEMENT_OVERRIDE_ALREADY_REVOKED',
  'double revoke is rejected'
);

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'doctors', 2
  )$$,
  '55000', 'ENTITLEMENT_LIMIT_EXCEEDED',
  'revoked override no longer raises the limit'
);

select graftvision_private.set_test_tenant_context('72222222-2222-4222-8222-222222222222', '72a00001-0000-4000-8000-000000000001');

select throws_ok(
  $$select graftvision_private.grant_entitlement_override(
    :'platform_session', '72222222-2222-4222-8222-222222222222',
    '72a00001-0000-4000-8000-000000000001', 'doctors', 9,
    'Doctor tries self-serve.', clock_timestamp() + interval '30 days'
  )$$,
  '42501', 'AUTH_PERMISSION_DENIED',
  'clinic staff cannot grant overrides'
);

select graftvision_private.set_test_tenant_context('72111111-1111-4111-8111-111111111111', null);

-- ---------------------------------------------------------------------------
-- Patient, consultation, and storage limits
-- ---------------------------------------------------------------------------

insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('72666666-0000-4000-8000-000000000001', '72a00001-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '72222222-2222-4222-8222-222222222222', '72222222-2222-4222-8222-222222222222');

select lives_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'patients', 199
  )$$,
  'patient headroom check passes'
);

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'patients', 200
  )$$,
  '55000', 'ENTITLEMENT_LIMIT_EXCEEDED',
  'patient limit is enforced (1 active + 200 > 200)'
);

insert into public.consultation (id, clinic_id, patient_id, created_by, updated_by)
values
  ('72777777-0000-4000-8000-000000000001', '72a00001-0000-4000-8000-000000000001', '72666666-0000-4000-8000-000000000001', '72222222-2222-4222-8222-222222222222', '72222222-2222-4222-8222-222222222222'),
  ('72777777-0000-4000-8000-000000000002', '72a00001-0000-4000-8000-000000000001', '72666666-0000-4000-8000-000000000001', '72222222-2222-4222-8222-222222222222', '72222222-2222-4222-8222-222222222222');

select lives_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'consultations_monthly', 98
  )$$,
  'consultation headroom check passes (2 this month + 98 = 100)'
);

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'consultations_monthly', 99
  )$$,
  '55000', 'ENTITLEMENT_LIMIT_EXCEEDED',
  'monthly consultation limit is enforced'
);

insert into public.clinic_usage_daily (clinic_id, usage_date, doctor_count, patient_count, reports_generated, storage_bytes)
values ('72a00001-0000-4000-8000-000000000001', (timezone('utc', statement_timestamp()))::date, 1, 1, 0, 10737418230);

select lives_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'storage_bytes', 10
  )$$,
  'storage headroom check passes at the boundary'
);

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'storage_bytes', 11
  )$$,
  '55000', 'ENTITLEMENT_LIMIT_EXCEEDED',
  'storage byte limit is enforced'
);

-- Suspended subscriptions fail the limit check.
select graftvision_private.platform_set_clinic_access(
  :'platform_session', '72111111-1111-4111-8111-111111111111',
  '72a00001-0000-4000-8000-000000000001', 'suspend', 'Suspend for limit test.', null
) as suspend_a \gset

select throws_ok(
  $$select graftvision_private.check_entitlement_limit(
    '72a00001-0000-4000-8000-000000000001', 'doctors', 1
  )$$,
  '42501', 'ENTITLEMENT_SUBSCRIPTION_INACTIVE',
  'suspended subscription fails limit checks'
);

select * from finish();

rollback;
