-- SUPPORT-002 tests: support session activation, grant revocation,
-- activation idempotency, expiry enforcement, and the banner projection.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(38);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'support_activation', 'support activation table exists');
select has_function(
  'graftvision_private', 'activate_support_session',
  array['uuid', 'uuid', 'uuid', 'uuid'],
  'controlled session activation function exists'
);
select has_function(
  'graftvision_private', 'revoke_support_grant',
  array['uuid', 'uuid', 'uuid', 'text'],
  'controlled grant revoke function exists'
);
select has_function(
  'graftvision_private', 'get_active_support_grants',
  array['uuid', 'uuid', 'uuid'],
  'active grant banner projection exists'
);

select ok(
  (select pg_get_functiondef('graftvision_private.activate_support_session(uuid,uuid,uuid,uuid)'::regprocedure) like '%SUPPORT_GRANT_EXPIRED%'),
  'expired grants can never activate'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_support_activation_immutable()'::regprocedure) like '%SUPPORT_ACTIVATION_IMMUTABLE%'),
  'activations are immutable outside controlled functions'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.session_started')),
  'support.session_started is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.session_ended')),
  'support.session_ended is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.grant_revoked')),
  'support.grant_revoked is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.grant_expired')),
  'support.grant_expired is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('support_activation')),
  'support_activation is a registered audit resource type'
);
select policies_are('public', 'support_activation', array[]::name[], 'ordinary activation access is denied');

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('88111111-1111-4111-8111-111111111111', 'act-owner@example.test'),
  ('88222222-2222-4222-8222-222222222222', 'act-admin@example.test'),
  ('88333333-3333-4333-8333-333333333333', 'act-engineer@example.test'),
  ('88444444-4444-4444-8444-444444444444', 'act-engineer2@example.test'),
  ('88555555-5555-4555-8555-555555555555', 'act-platform-owner@example.test'),
  ('88666666-6666-4666-8666-666666666666', 'act-doctor@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('88111111-0000-4000-8000-000000000001', 'act-alpha', 'Activation Alpha', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('88111111-1111-4111-8111-111111111111', 'act-owner@example.test', 'active'),
  ('88222222-2222-4222-8222-222222222222', 'act-admin@example.test', 'active'),
  ('88333333-3333-4333-8333-333333333333', 'act-engineer@example.test', 'active'),
  ('88444444-4444-4444-8444-444444444444', 'act-engineer2@example.test', 'active'),
  ('88555555-5555-4555-8555-555555555555', 'act-platform-owner@example.test', 'active'),
  ('88666666-6666-4666-8666-666666666666', 'act-doctor@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('88333333-3333-4333-8333-333333333333', 'PLATFORM_SUPPORT'),
  ('88444444-4444-4444-8444-444444444444', 'PLATFORM_SUPPORT'),
  ('88555555-5555-4555-8555-555555555555', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('88111111-1000-4000-8000-000000000001', '88111111-0000-4000-8000-000000000001', '88111111-1111-4111-8111-111111111111', 'active'),
  ('88111111-2000-4000-8000-000000000001', '88111111-0000-4000-8000-000000000001', '88222222-2222-4222-8222-222222222222', 'active'),
  ('88111111-3000-4000-8000-000000000001', '88111111-0000-4000-8000-000000000001', '88666666-6666-4666-8666-666666666666', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('88111111-1000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('88111111-2000-4000-8000-000000000001', 'CLINIC_ADMIN'),
  ('88111111-3000-4000-8000-000000000001', 'DOCTOR');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('88111111-0000-4000-8000-000000000002', '88111111-0000-4000-8000-000000000001', '88666666-6666-4666-8666-666666666666', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('88111111-2222-4222-8222-222222222222', '88111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '88111111-1111-4111-8111-111111111111', '88111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select graftvision_private.create_application_session('88111111-1111-4111-8111-111111111111', 'clinic', '88111111-0000-4000-8000-000000000001', '98111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) owner_session \gset
select graftvision_private.create_application_session('88222222-2222-4222-8222-222222222222', 'clinic', '88111111-0000-4000-8000-000000000001', '98222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) admin_session \gset
select graftvision_private.create_application_session('88333333-3333-4333-8333-333333333333', 'platform', null, '98333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) engineer_session \gset
select graftvision_private.create_application_session('88444444-4444-4444-8444-444444444444', 'platform', null, '98444444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) engineer2_session \gset
select graftvision_private.create_application_session('88555555-5555-4555-8555-555555555555', 'platform', null, '98555555-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) platform_session \gset
select graftvision_private.create_application_session('88666666-6666-4666-8666-666666666666', 'clinic', '88111111-0000-4000-8000-000000000001', '98666666-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) doctor_session \gset

-- The support rule is registered once for this suite.
select graftvision_private.set_test_tenant_context('88555555-5555-4555-8555-555555555555', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '88555555-5555-4555-8555-555555555555', 'support-access-v1',
    '{"description":"Support access policy v1 (SUPPORT-002).","resource_types":["support_grant"],"material_fields":["activation"],"max_duration_hours":72,"max_concurrent_active_grants_per_clinic":3}'::jsonb,
    '98111111-2222-4222-8222-222222222222'
  )),
  1, 'platform owner registers support-access-v1'
);

select graftvision_private.set_test_tenant_context('88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Behaviour: activation, idempotency, expiry, revocation, banner
-- ---------------------------------------------------------------------------

select * from graftvision_private.request_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111',
  '88111111-0000-4000-8000-000000000001', '88333333-3333-4333-8333-333333333333',
  'clinic_settings', null, array['view', 'diagnose'], 'Settings sync investigation.', 24,
  '98111111-1111-4111-8111-111111111111'::uuid
) rq \gset

select * from graftvision_private.approve_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111', :'rq_grant_id'
) ap \gset

select graftvision_private.set_test_tenant_context('88333333-3333-4333-8333-333333333333', null);

select * from graftvision_private.activate_support_session(
  :'engineer_session', '88333333-3333-4333-8333-333333333333', :'rq_grant_id',
  '98111111-3333-4333-8333-333333333333'::uuid
) ac \gset

select ok(:'ac_is_new', 'first activation reports is_new');

-- Natural replay: an already-open activation returns as-is, even with a
-- different idempotency key.
select * from graftvision_private.activate_support_session(
  :'engineer_session', '88333333-3333-4333-8333-333333333333', :'rq_grant_id',
  '98111111-3333-4333-8333-333333333334'::uuid
) ac2 \gset

select ok(not :'ac2_is_new', 're-activation of the open session is not new');
select is(:'ac2_activation_id', :'ac_activation_id', 're-activation returns the open activation');

-- A different named engineer cannot activate someone else's grant.
select graftvision_private.set_test_tenant_context('88444444-4444-4444-8444-444444444444', null);

select throws_like(
  format($sql$select graftvision_private.activate_support_session(%L::uuid, '88444444-4444-4444-8444-444444444444', %L::uuid, '98111111-3333-4333-8333-333333333335'::uuid)$sql$, :'engineer2_session', :'rq_grant_id'),
  '%SUPPORT_ENGINEER_MISMATCH%', 'a different engineer cannot activate the grant'
);

-- A grant that is only requested cannot activate.
select graftvision_private.set_test_tenant_context('88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111',
  '88111111-0000-4000-8000-000000000001', '88333333-3333-4333-8333-333333333333',
  'clinic_settings', null, array['view'], 'Not yet approved.', 24,
  '98111111-1111-4111-8111-111111111121'::uuid
) nq \gset

select graftvision_private.set_test_tenant_context('88333333-3333-4333-8333-333333333333', null);

select throws_like(
  format($sql$select graftvision_private.activate_support_session(%L::uuid, '88333333-3333-4333-8333-333333333333', %L::uuid, '98111111-3333-4333-8333-333333333336'::uuid)$sql$, :'engineer_session', :'nq_grant_id'),
  '%SUPPORT_GRANT_NOT_ACTIVE%', 'a requested grant cannot activate'
);

-- An expired grant can never activate.
select graftvision_private.set_test_tenant_context('88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111',
  '88111111-0000-4000-8000-000000000001', '88333333-3333-4333-8333-333333333333',
  'clinic_settings', null, array['view'], 'Expired grant case.', 24,
  '98111111-1111-4111-8111-111111111122'::uuid
) xq \gset

select * from graftvision_private.approve_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111', :'xq_grant_id'
) xap \gset

select set_config('graftvision.support_controlled', 'on', true);
update public.support_grant
set expires_at = clock_timestamp() - interval '1 minute'
where id = :'xq_grant_id';
select set_config('graftvision.support_controlled', 'off', true);

select graftvision_private.set_test_tenant_context('88333333-3333-4333-8333-333333333333', null);

select throws_like(
  format($sql$select graftvision_private.activate_support_session(%L::uuid, '88333333-3333-4333-8333-333333333333', %L::uuid, '98111111-3333-4333-8333-333333333337'::uuid)$sql$, :'engineer_session', :'xq_grant_id'),
  '%SUPPORT_GRANT_EXPIRED%', 'an expired grant can never activate'
);

-- A grant that expires with an open activation can never replay that
-- activation as live: eligibility is checked before the replay lookup.
select graftvision_private.set_test_tenant_context('88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111',
  '88111111-0000-4000-8000-000000000001', '88333333-3333-4333-8333-333333333333',
  'clinic_settings', null, array['view'], 'Expiry-with-open-session case.', 24,
  '98111111-1111-4111-8111-111111111125'::uuid
) yq \gset

select * from graftvision_private.approve_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111', :'yq_grant_id'
) yap \gset

select graftvision_private.set_test_tenant_context('88333333-3333-4333-8333-333333333333', null);

select * from graftvision_private.activate_support_session(
  :'engineer_session', '88333333-3333-4333-8333-333333333333', :'yq_grant_id',
  '98111111-3333-4333-8333-333333333340'::uuid
) yac \gset

select graftvision_private.set_test_tenant_context('88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001');

select set_config('graftvision.support_controlled', 'on', true);
update public.support_grant
set expires_at = clock_timestamp() - interval '1 minute'
where id = :'yq_grant_id';
select set_config('graftvision.support_controlled', 'off', true);

select graftvision_private.set_test_tenant_context('88333333-3333-4333-8333-333333333333', null);

select throws_like(
  format($sql$select graftvision_private.activate_support_session(%L::uuid, '88333333-3333-4333-8333-333333333333', %L::uuid, '98111111-3333-4333-8333-333333333341'::uuid)$sql$, :'engineer_session', :'yq_grant_id'),
  '%SUPPORT_GRANT_EXPIRED%', 'an expired grant with an open activation cannot replay it as live'
);

-- Revocation ends the open activation immediately.
select graftvision_private.set_test_tenant_context('88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001');

select * from graftvision_private.revoke_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111', :'rq_grant_id', 'Access no longer needed.'
) rv \gset

select ok(:'rv_is_new', 'revocation reports is_new');
select is(:'rv_status', 'revoked', 'grant is revoked');
select ok(
  (select ended_at is not null and ended_reason = 'grant_revoked' from public.support_activation where id = :'ac_activation_id'),
  'the open activation ended immediately on revoke'
);

select * from graftvision_private.revoke_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111', :'rq_grant_id', 'Access no longer needed.'
) rv2 \gset

select ok(not :'rv2_is_new', 'revocation replay is not new');

-- A revoked grant cannot activate.
select graftvision_private.set_test_tenant_context('88333333-3333-4333-8333-333333333333', null);

select throws_like(
  format($sql$select graftvision_private.activate_support_session(%L::uuid, '88333333-3333-4333-8333-333333333333', %L::uuid, '98111111-3333-4333-8333-333333333338'::uuid)$sql$, :'engineer_session', :'rq_grant_id'),
  '%SUPPORT_GRANT_NOT_ACTIVE%', 'a revoked grant cannot activate'
);

-- Revocation requires a reason; a requested grant cannot be revoked; a
-- platform owner can revoke; a doctor cannot.
select graftvision_private.set_test_tenant_context('88222222-2222-4222-8222-222222222222', '88111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'admin_session', '88222222-2222-4222-8222-222222222222',
  '88111111-0000-4000-8000-000000000001', '88444444-4444-4444-8444-444444444444',
  'clinic_settings', null, array['view'], 'Second engineer case.', 24,
  '98111111-1111-4111-8111-111111111123'::uuid
) eq \gset

select * from graftvision_private.approve_support_grant(
  :'admin_session', '88222222-2222-4222-8222-222222222222', :'eq_grant_id'
) eap \gset

select throws_like(
  format($sql$select graftvision_private.revoke_support_grant(%L::uuid, '88222222-2222-4222-8222-222222222222', %L::uuid, '  ')$sql$, :'admin_session', :'eq_grant_id'),
  '%SUPPORT_REASON_REQUIRED%', 'revocation requires a non-blank reason'
);
select throws_like(
  format($sql$select graftvision_private.revoke_support_grant(%L::uuid, '88222222-2222-4222-8222-222222222222', %L::uuid, 'Fine.')$sql$, :'admin_session', :'nq_grant_id'),
  '%SUPPORT_GRANT_NOT_REVOKABLE%', 'a requested grant cannot be revoked'
);

select graftvision_private.set_test_tenant_context('88555555-5555-4555-8555-555555555555', null);

select * from graftvision_private.revoke_support_grant(
  :'platform_session', '88555555-5555-4555-8555-555555555555', :'eq_grant_id', 'Platform safety revoke.'
) prv \gset

select is(:'prv_status', 'revoked', 'a platform owner can revoke any grant');

select graftvision_private.set_test_tenant_context('88666666-6666-4666-8666-666666666666', '88111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.revoke_support_grant(%L::uuid, '88666666-6666-4666-8666-666666666666', %L::uuid, 'No.')$sql$, :'doctor_session', :'nq_grant_id'),
  '%SUPPORT_NOT_CLINIC_AUTHORIZED%', 'a doctor cannot revoke a grant'
);

-- Banner projection: metadata only, never patient data.
select graftvision_private.set_test_tenant_context('88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111',
  '88111111-0000-4000-8000-000000000001', '88333333-3333-4333-8333-333333333333',
  'patients', '88111111-2222-4222-8222-222222222222', array['view'], 'Patient record review.', 24,
  '98111111-1111-4111-8111-111111111124'::uuid
) bq \gset

select * from graftvision_private.approve_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111', :'bq_grant_id'
) bap \gset

select count(*)::integer from graftvision_private.get_active_support_grants(
  :'owner_session', '88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001'
) banner_count \gset

select is(:'banner_count', 1, 'the banner lists exactly one active grant');

select * from graftvision_private.get_active_support_grants(
  :'owner_session', '88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001'
) banner \gset

select ok(:'banner_engineer_label' like 'Support engineer %', 'the banner carries an engineer display label');
select is(:'banner_engineer_label', 'Support engineer ' || left('88333333-3333-4333-8333-333333333333', 8), 'the engineer label is Support engineer plus the first 8 uuid chars');
select is(:'banner_module_scope', 'patients', 'the banner carries the module scope');
select is(:'banner_status', 'approved', 'the banner carries the grant status');

-- After the grant is revoked the banner is empty again.
select * from graftvision_private.revoke_support_grant(
  :'owner_session', '88111111-1111-4111-8111-111111111111', :'bq_grant_id', 'Review complete.'
) brv \gset

select is(
  (select count(*)::integer from graftvision_private.get_active_support_grants(
    :'owner_session', '88111111-1111-4111-8111-111111111111', '88111111-0000-4000-8000-000000000001'
  )),
  0, 'the banner is empty after revocation'
);

-- Audit rows were written for activation, ending, and revocation.
select ok(
  (select count(*) from public.audit_event where action = 'support.session_started' and resource_id = :'ac_activation_id') = 1,
  'activation wrote a session_started audit row'
);
select ok(
  (select count(*) from public.audit_event where action = 'support.session_ended' and resource_id = :'ac_activation_id') = 1,
  'revocation wrote a session_ended audit row'
);
select ok(
  (select count(*) from public.audit_event where action = 'support.grant_revoked' and resource_id = :'rq_grant_id') = 1,
  'revocation wrote a grant_revoked audit row'
);

select * from finish();

rollback;
