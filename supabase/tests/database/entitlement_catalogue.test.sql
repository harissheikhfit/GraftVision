-- ENTITLEMENT-001 database tests: plan catalogue and clinic subscription state.
-- Synthetic fixtures only. Every assertion runs inside this transaction and is rolled back.

begin;

create extension if not exists pgtap with schema extensions;

select plan(74);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'platform_plan', 'platform plan catalogue exists');
select has_table('public', 'clinic_subscription', 'clinic subscription state exists');
select has_table('public', 'subscription_event', 'subscription event history exists');
select has_table('public', 'payment_webhook_event', 'payment webhook ledger exists');

select has_function(
  'graftvision_private', 'require_active_clinic_access', array['uuid'],
  'clinic access gate exists'
);
select has_function(
  'graftvision_private', 'record_payment_webhook',
  array['uuid', 'uuid', 'text', 'text', 'jsonb', 'uuid'],
  'webhook ingestion function exists'
);
select has_function(
  'graftvision_private', 'platform_set_clinic_access',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'uuid'],
  'owner access control function exists'
);
select has_function(
  'graftvision_private', 'advance_subscription_states', array['uuid', 'uuid'],
  'subscription sweeper exists'
);
select has_function(
  'graftvision_private', 'read_entitlement_rule', array[]::text[],
  'entitlement rule reader exists'
);
select has_function(
  'graftvision_private', 'read_clinic_subscription_summary', array['uuid', 'uuid', 'uuid'],
  'subscription summary read model exists'
);
select has_function(
  'graftvision_private', 'platform_update_plan',
  array['uuid', 'uuid', 'uuid', 'text', 'integer', 'integer', 'bigint', 'integer', 'bigint', 'text', 'boolean'],
  'owner plan maintenance function exists'
);
select has_function(
  'graftvision_private', 'record_subscription_transition_event',
  array['uuid', 'text', 'text', 'text', 'text', 'uuid', 'uuid', 'text', 'text', 'text', 'uuid'],
  'shared transition writer exists'
);

select has_trigger(
  'public', 'subscription_event', 'subscription_event_prevent_mutation',
  'subscription history is immutable'
);

select policies_are('public', 'platform_plan', array[]::name[], 'ordinary plan access is denied');
select policies_are('public', 'clinic_subscription', array[]::name[], 'ordinary subscription access is denied');
select policies_are('public', 'subscription_event', array[]::name[], 'ordinary subscription event access is denied');
select policies_are('public', 'payment_webhook_event', array[]::name[], 'ordinary webhook event access is denied');

select is(
  (select count(*)::int from public.platform_plan),
  3,
  'one seeded plan per billing period'
);
select is(
  (select count(*)::int from public.platform_plan where price_minor_units is null),
  3,
  'seeded plans carry no pricing until the owner records it'
);
select results_eq(
  $$select code from public.platform_plan order by billing_period$$,
  $$values ('scale-annual'), ('starter-monthly'), ('growth-quarterly')$$,
  'seeded plan codes use codes not marketing names'
);

select ok(
  exists (select 1 from public.permission_definition where permission_id = 'ADMIN-PERM-008'),
  'ADMIN-PERM-008 permission is defined'
);
select ok(
  exists (
    select 1 from public.role_permission
    where role_code = 'PLATFORM_OWNER' and permission_id = 'ADMIN-PERM-008'
  ),
  'PLATFORM_OWNER holds the entitlement permission'
);
select ok(
  (select pg_get_functiondef('graftvision_private.is_platform_metadata_permission(text)'::regprocedure)
    like '%ADMIN-PERM-008%'),
  'ADMIN-PERM-008 is a platform metadata permission'
);

-- ---------------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('71a00001-0000-4000-8000-000000000001', 'ent-clinic-a', 'Ent Clinic A', 'active'),
  ('71a00001-0000-4000-8000-000000000002', 'ent-clinic-b', 'Ent Clinic B', 'active'),
  ('71a00001-0000-4000-8000-000000000003', 'ent-clinic-c', 'Ent Clinic C', 'active'),
  ('71a00001-0000-4000-8000-000000000004', 'ent-clinic-d', 'Ent Clinic D', 'active'),
  ('71a00001-0000-4000-8000-000000000005', 'ent-clinic-e', 'Ent Clinic E', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('71111111-1111-4111-8111-111111111111', 'ent-owner@example.test', 'active'),
  ('71222222-2222-4222-8222-222222222222', 'ent-doctor-a@example.test', 'active'),
  ('71333333-3333-4333-8333-333333333333', 'ent-doctor-b@example.test', 'active'),
  ('71444444-4444-4444-8444-444444444444', 'ent-doctor-c@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('71111111-1111-4111-8111-111111111111', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('71555555-0000-4000-8000-000000000001', '71a00001-0000-4000-8000-000000000001', '71222222-2222-4222-8222-222222222222', 'active'),
  ('71555555-0000-4000-8000-000000000002', '71a00001-0000-4000-8000-000000000002', '71333333-3333-4333-8333-333333333333', 'active'),
  ('71555555-0000-4000-8000-000000000003', '71a00001-0000-4000-8000-000000000003', '71444444-4444-4444-8444-444444444444', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('71555555-0000-4000-8000-000000000001', 'DOCTOR'),
  ('71555555-0000-4000-8000-000000000002', 'DOCTOR'),
  ('71555555-0000-4000-8000-000000000003', 'DOCTOR');

-- Unenrolled clinics are grandfathered: sessions open before any grant.
select lives_ok(
  $$select graftvision_private.create_application_session(
    '71222222-2222-4222-8222-222222222222', 'clinic', '71a00001-0000-4000-8000-000000000001',
    '71a44444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'ent', null
  )$$,
  'unenrolled clinic opens sessions (grandfathered)'
);

select graftvision_private.create_application_session(
  '71111111-1111-4111-8111-111111111111', 'platform', null,
  '71144444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'ent', null
) as platform_session \gset

select graftvision_private.set_test_tenant_context('71111111-1111-4111-8111-111111111111', null);

select lives_ok(
  $$select graftvision_private.register_clinical_rule(
    :'platform_session', '71111111-1111-4111-8111-111111111111', 'entitlement-v1',
    '{"description":"Entitlement policy v1 (test).","resource_types":["clinic_subscription"],"material_fields":["grace_period_days","max_trial_days"],"grace_period_days":7,"max_trial_days":14}'::jsonb,
    '71a99999-9999-4999-8999-999999999991'
  )$$,
  'owner registers the entitlement-v1 rule'
);

select is(
  (select (graftvision_private.read_entitlement_rule() ->> 'grace_period_days')::int),
  7,
  'entitlement rule reader returns the registered payload'
);

-- ---------------------------------------------------------------------------
-- Owner access control
-- ---------------------------------------------------------------------------

select throws_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000001', 'grant', '   ',
    (select id from public.platform_plan where code = 'starter-monthly')
  )$$,
  '22023', 'PLATFORM_ACCESS_REASON_REQUIRED',
  'grant requires a non-blank reason'
);

select throws_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000001', 'grant', 'Pilot clinic onboarding.',
    (select id from public.platform_plan where code = 'no-such-plan')
  )$$,
  '22023', 'PLAN_NOT_FOUND',
  'grant with an unknown plan fails'
);

select lives_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000001', 'grant', 'Pilot clinic onboarding.',
    (select id from public.platform_plan where code = 'starter-monthly')
  )$$,
  'owner grants trial access'
);

select is(
  (select status from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000001'),
  'trial',
  'grant starts the clinic in trial'
);

select is(
  (select count(*)::int from public.subscription_event
   where clinic_id = '71a00001-0000-4000-8000-000000000001' and new_status = 'trial'),
  1,
  'grant writes the subscription event'
);

select is(
  (select count(*)::int from public.audit_event
   where action = 'subscription.access_granted'
     and resource_id = '71a00001-0000-4000-8000-000000000001'),
  1,
  'grant writes the audit event'
);

select throws_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000001', 'grant', 'Duplicate grant.',
    (select id from public.platform_plan where code = 'starter-monthly')
  )$$,
  '22023', 'CLINIC_SUBSCRIPTION_EXISTS',
  'double grant is rejected'
);

select graftvision_private.set_test_tenant_context('71222222-2222-4222-8222-222222222222', '71a00001-0000-4000-8000-000000000001');

select throws_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71222222-2222-4222-8222-222222222222',
    '71a00001-0000-4000-8000-000000000001', 'suspend', 'Doctor tries to suspend.',
    null
  )$$,
  '42501', 'AUTH_PERMISSION_DENIED',
  'clinic staff cannot change subscription access'
);

select graftvision_private.set_test_tenant_context('71111111-1111-4111-8111-111111111111', null);

select results_eq(
  $$select subscription_status, plan_code, billing_period
    from graftvision_private.read_clinic_subscription_summary(
      :'platform_session', '71111111-1111-4111-8111-111111111111',
      '71a00001-0000-4000-8000-000000000001'
    )$$,
  $$values ('trial', 'starter-monthly', 'monthly')$$,
  'owner read model exposes plan metadata only'
);

-- Trial clinics can open sessions.
select lives_ok(
  $$select graftvision_private.create_application_session(
    '71222222-2222-4222-8222-222222222222', 'clinic', '71a00001-0000-4000-8000-000000000001',
    '71a44444-4444-4444-8444-444444444445', clock_timestamp() + interval '1 hour', 'ent', null
  )$$,
  'trial clinic opens sessions'
);

-- Suspend blocks new sessions; reinstate restores them.
select lives_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000001', 'suspend', 'Payment overdue.',
    null
  )$$,
  'owner suspends the clinic'
);

select throws_ok(
  $$select graftvision_private.create_application_session(
    '71222222-2222-4222-8222-222222222222', 'clinic', '71a00001-0000-4000-8000-000000000001',
    '71a44444-4444-4444-8444-444444444446', clock_timestamp() + interval '1 hour', 'ent', null
  )$$,
  '42501', 'CLINIC_ACCESS_SUSPENDED',
  'suspended clinic cannot open sessions'
);

select lives_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000001', 'reinstate', 'Payment received.',
    null
  )$$,
  'owner reinstates the clinic'
);

select is(
  (select status from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000001'),
  'active',
  'reinstate restores active access'
);

select lives_ok(
  $$select graftvision_private.create_application_session(
    '71222222-2222-4222-8222-222222222222', 'clinic', '71a00001-0000-4000-8000-000000000001',
    '71a44444-4444-4444-8444-444444444447', clock_timestamp() + interval '1 hour', 'ent', null
  )$$,
  'reinstated clinic opens sessions again'
);

-- Block is owner-only and non-destructive.
select lives_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000002', 'grant', 'Second pilot clinic.',
    (select id from public.platform_plan where code = 'growth-quarterly')
  )$$,
  'owner grants clinic B'
);

select lives_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000002', 'block', 'Abuse investigation.',
    null
  )$$,
  'owner blocks clinic B for abuse'
);

select throws_ok(
  $$select graftvision_private.create_application_session(
    '71333333-3333-4333-8333-333333333333', 'clinic', '71a00001-0000-4000-8000-000000000002',
    '71a44444-4444-4444-8444-444444444448', clock_timestamp() + interval '1 hour', 'ent', null
  )$$,
  '42501', 'CLINIC_ACCESS_BLOCKED',
  'blocked clinic cannot open sessions'
);

select is(
  (select count(*)::int from public.clinic where id = '71a00001-0000-4000-8000-000000000002'),
  1,
  'blocked clinic row is retained, never deleted'
);

-- ---------------------------------------------------------------------------
-- Webhook ingestion
-- ---------------------------------------------------------------------------

select results_eq(
  $$select processed, result from graftvision_private.record_payment_webhook(
    null, null, 'stripe', 'evt_test_succeeded_1',
    jsonb_build_object(
      'clinic_id', '71a00001-0000-4000-8000-000000000001',
      'event_type', 'payment_succeeded',
      'period_start', (clock_timestamp())::text,
      'period_end', (clock_timestamp() + interval '30 days')::text
    ),
    '71b11111-1111-4111-8111-111111111111'
  )$$,
  $$values (true, 'succeeded')$$,
  'system caller ingests payment_succeeded'
);

select is(
  (select status from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000001'),
  'active',
  'payment_succeeded activates the subscription'
);

select results_eq(
  $$select processed, result from graftvision_private.record_payment_webhook(
    null, null, 'stripe', 'evt_test_succeeded_1',
    jsonb_build_object(
      'clinic_id', '71a00001-0000-4000-8000-000000000001',
      'event_type', 'payment_succeeded',
      'period_start', (clock_timestamp())::text,
      'period_end', (clock_timestamp() + interval '30 days')::text
    ),
    '71b22222-2222-4222-8222-222222222222'
  )$$,
  $$values (false, 'duplicate')$$,
  'replayed provider event is idempotent'
);

select is(
  (select count(*)::int from public.subscription_event
   where clinic_id = '71a00001-0000-4000-8000-000000000001'
     and trigger = 'webhook' and new_status = 'active'),
  1,
  'replay drives no second transition'
);

select throws_ok(
  $$select graftvision_private.record_payment_webhook(
    null, null, 'stripe', 'evt_test_malformed_1',
    jsonb_build_object('clinic_id', '71a00001-0000-4000-8000-000000000001'),
    '71b33333-3333-4333-8333-333333333333'
  )$$,
  '22023', 'PAYMENT_WEBHOOK_INVALID',
  'malformed payload fails closed'
);

select throws_ok(
  $$select graftvision_private.record_payment_webhook(
    null, null, 'stripe', 'evt_test_unknown_1',
    jsonb_build_object(
      'clinic_id', '71c00001-0000-4000-8000-000000000099',
      'event_type', 'payment_succeeded',
      'period_start', (clock_timestamp())::text,
      'period_end', (clock_timestamp() + interval '30 days')::text
    ),
    '71b44444-4444-4444-8444-444444444444'
  )$$,
  '22023', 'PAYMENT_WEBHOOK_UNKNOWN_CLINIC',
  'webhook for an unenrolled clinic is rejected'
);

select throws_ok(
  $$select graftvision_private.record_payment_webhook(
    null, null, 'stripe', 'evt_test_blocked_1',
    jsonb_build_object(
      'clinic_id', '71a00001-0000-4000-8000-000000000002',
      'event_type', 'payment_succeeded',
      'period_start', (clock_timestamp())::text,
      'period_end', (clock_timestamp() + interval '30 days')::text
    ),
    '71b55555-5555-4555-8555-555555555555'
  )$$,
  '42501', 'PAYMENT_WEBHOOK_BLOCKED_CLINIC',
  'webhooks never unblock an owner-blocked clinic'
);

-- payment_failed -> grace; subscription_cancelled -> suspended (never blocked).
select lives_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000003', 'grant', 'Third pilot clinic.',
    (select id from public.platform_plan where code = 'starter-monthly')
  )$$,
  'owner grants clinic C'
);

select lives_ok(
  $$select graftvision_private.record_payment_webhook(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    'manual', 'evt_test_failed_1',
    jsonb_build_object(
      'clinic_id', '71a00001-0000-4000-8000-000000000003',
      'event_type', 'payment_failed'
    ),
    '71b66666-6666-4666-8666-666666666666'
  )$$,
  'owner ingests payment_failed'
);

select is(
  (select status from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000003'),
  'grace',
  'payment_failed moves the clinic to grace'
);

select ok(
  (select grace_until > clock_timestamp() + interval '6 days'
   from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000003'),
  'grace period follows the entitlement-v1 rule (7 days)'
);

select lives_ok(
  $$select graftvision_private.create_application_session(
    '71444444-4444-4444-8444-444444444444', 'clinic', '71a00001-0000-4000-8000-000000000003',
    '71a44444-4444-4444-8444-444444444449', clock_timestamp() + interval '1 hour', 'ent', null
  )$$,
  'grace clinics keep opening sessions during the grace window'
);

select lives_ok(
  $$select graftvision_private.record_payment_webhook(
    null, null, 'stripe', 'evt_test_cancelled_1',
    jsonb_build_object(
      'clinic_id', '71a00001-0000-4000-8000-000000000003',
      'event_type', 'subscription_cancelled'
    ),
    '71b77777-7777-4777-8777-777777777777'
  )$$,
  'system ingests subscription_cancelled'
);

select is(
  (select status from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000003'),
  'suspended',
  'cancelled subscriptions suspend access without blocking'
);

-- ---------------------------------------------------------------------------
-- Sweeper: trial expiry -> grace -> suspended
-- ---------------------------------------------------------------------------

select lives_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000004', 'grant', 'Fourth pilot clinic.',
    (select id from public.platform_plan where code = 'starter-monthly')
  )$$,
  'owner grants clinic D'
);

update public.clinic_subscription
set trial_ends_at = clock_timestamp() - interval '1 day'
where clinic_id = '71a00001-0000-4000-8000-000000000004';

select results_eq(
  $$select previous_status, new_status from graftvision_private.advance_subscription_states(null, null)$$,
  $$values ('trial', 'grace')$$,
  'sweeper moves expired trials to grace'
);

select is(
  (select status from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000004'),
  'grace',
  'clinic D is in grace after the sweep'
);

update public.clinic_subscription
set grace_until = clock_timestamp() - interval '1 hour'
where clinic_id = '71a00001-0000-4000-8000-000000000004';

select results_eq(
  $$select previous_status, new_status from graftvision_private.advance_subscription_states(null, null)$$,
  $$values ('grace', 'suspended')$$,
  'sweeper moves expired grace to suspended'
);

select results_eq(
  $$select count(*)::int from (select * from graftvision_private.advance_subscription_states(null, null)) s$$,
  $$values (0)$$,
  'sweeper is idempotent when nothing expired'
);

-- ---------------------------------------------------------------------------
-- Subscription history immutability
-- ---------------------------------------------------------------------------

select throws_ok(
  $$update public.subscription_event set reason = 'tampered'$$,
  '55000', 'SUBSCRIPTION_EVENT_IMMUTABLE',
  'subscription history cannot be updated'
);

select throws_ok(
  $$delete from public.subscription_event$$,
  '55000', 'SUBSCRIPTION_EVENT_IMMUTABLE',
  'subscription history cannot be deleted'
);

-- ---------------------------------------------------------------------------
-- Plan maintenance
-- ---------------------------------------------------------------------------

select lives_ok(
  $$select graftvision_private.platform_update_plan(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    (select id from public.platform_plan where code = 'starter-monthly'),
    'Starter', 2, 200, 10737418240, 100, 4900, 'PKR', true
  )$$,
  'owner records pricing on a plan'
);

select is(
  (select price_minor_units from public.platform_plan where code = 'starter-monthly'),
  4900::bigint,
  'pricing is stored once the owner records it'
);

select lives_ok(
  $$select graftvision_private.platform_update_plan(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    (select id from public.platform_plan where code = 'growth-quarterly'),
    'Growth', 5, 1000, 107374182400, 500, null, null, false
  )$$,
  'owner deactivates a plan'
);

select throws_ok(
  $$select graftvision_private.platform_set_clinic_access(
    :'platform_session', '71111111-1111-4111-8111-111111111111',
    '71a00001-0000-4000-8000-000000000005', 'grant', 'Grant on deactivated plan.',
    (select id from public.platform_plan where code = 'growth-quarterly')
  )$$,
  '22023', 'PLAN_INACTIVE',
  'deactivated plans block new assignments'
);

select is(
  (select status from public.clinic_subscription where clinic_id = '71a00001-0000-4000-8000-000000000002'),
  'blocked',
  'deactivation never alters existing subscriptions'
);

-- ---------------------------------------------------------------------------
-- Fail closed without the entitlement rule
-- ---------------------------------------------------------------------------

select lives_ok(
  $$select graftvision_private.retire_clinical_rule(
    :'platform_session', '71111111-1111-4111-8111-111111111111', 'entitlement-v1',
    '71a99999-9999-4999-8999-999999999992'
  )$$,
  'owner retires the entitlement rule'
);

select throws_ok(
  $$select graftvision_private.read_entitlement_rule()$$,
  '55000', 'ENTITLEMENT_RULE_UNAVAILABLE',
  'rule reader fails closed without an effective rule'
);

select throws_ok(
  $$select graftvision_private.record_payment_webhook(
    null, null, 'stripe', 'evt_test_norule_1',
    jsonb_build_object(
      'clinic_id', '71a00001-0000-4000-8000-000000000001',
      'event_type', 'payment_failed'
    ),
    '71b88888-8888-4888-8888-888888888888'
  )$$,
  '55000', 'ENTITLEMENT_RULE_UNAVAILABLE',
  'grace transitions fail closed without the rule'
);

select * from finish();

rollback;
