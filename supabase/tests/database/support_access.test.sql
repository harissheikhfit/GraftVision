-- SUPPORT-001 tests: support grant request/approve/deny, idempotency,
-- no self-approve, no cross-tenant, fail-closed rule, immutability, and
-- audit. Synthetic fixtures only; all changes are rolled back.

begin;

select plan(63);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'support_grant', 'support grant table exists');
select has_table('public', 'support_grant_event', 'support grant event table exists');
select has_function(
  'graftvision_private', 'request_support_grant',
  array['uuid', 'uuid', 'uuid', 'uuid', 'text', 'uuid', 'text[]', 'text', 'integer', 'uuid'],
  'controlled grant request function exists'
);
select has_function(
  'graftvision_private', 'approve_support_grant',
  array['uuid', 'uuid', 'uuid'],
  'controlled grant approve function exists'
);
select has_function(
  'graftvision_private', 'deny_support_grant',
  array['uuid', 'uuid', 'uuid', 'text'],
  'controlled grant deny function exists'
);
select has_function(
  'graftvision_private', 'support_access_rule',
  array[]::text[],
  'grant rule loader function exists'
);
select has_function(
  'graftvision_private', 'assert_support_clinic_authority',
  array['uuid', 'uuid', 'text[]'],
  'clinic authority assertion exists'
);

select col_not_null('public', 'support_grant', 'idempotency_key', 'grant idempotency key is required');
select col_not_null('public', 'support_grant', 'payload_hash', 'grant payload hash is required');
select col_not_null('public', 'support_grant', 'reason', 'grant reason is required');

select policies_are('public', 'support_grant', array[]::name[], 'ordinary grant access is denied');
select policies_are('public', 'support_grant_event', array[]::name[], 'ordinary grant event access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.request_support_grant(uuid,uuid,uuid,uuid,text,uuid,text[],text,integer,uuid)'::regprocedure) like '%SUPPORT_RULE_UNAVAILABLE%'),
  'grant request fails closed without the grant rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.request_support_grant(uuid,uuid,uuid,uuid,text,uuid,text[],text,integer,uuid)'::regprocedure) like '%SUPPORT_IDEMPOTENCY_MISMATCH%'),
  'grant request enforces idempotent replay with payload comparison'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_support_grant(uuid,uuid,uuid)'::regprocedure) like '%SUPPORT_SELF_APPROVAL_DENIED%'),
  'grant approval forbids self-approval'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_support_grant_immutable()'::regprocedure) like '%SUPPORT_GRANT_IMMUTABLE%'),
  'grants are immutable outside controlled functions'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_support_grant_event_immutable()'::regprocedure) like '%SUPPORT_GRANT_EVENT_IMMUTABLE%'),
  'grant events are immutable'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.grant_requested')),
  'support.grant_requested is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.grant_approved')),
  'support.grant_approved is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('support.grant_denied')),
  'support.grant_denied is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('support_grant')),
  'support_grant is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('support_grant_event')),
  'support_grant_event is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.share_created')),
  'sibling report.share_created audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_action('clinic.create')),
  'sibling clinic.create audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_share')),
  'sibling report_share audit resource type is preserved in the catalog'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('87111111-1111-4111-8111-111111111111', 'support-owner@example.test'),
  ('87222222-2222-4222-8222-222222222222', 'support-admin@example.test'),
  ('87333333-3333-4333-8333-333333333333', 'support-doctor@example.test'),
  ('87444444-4444-4444-8444-444444444444', 'support-engineer@example.test'),
  ('87555555-5555-4555-8555-555555555555', 'support-platform-owner@example.test'),
  ('87666666-6666-4666-8666-666666666666', 'support-beta-owner@example.test'),
  ('87777777-7777-4777-8777-777777777777', 'support-engineer2@example.test'),
  ('87888888-8888-4888-8888-888888888888', 'support-plain@example.test'),
  ('87999999-9999-4999-8999-999999999999', 'support-dual@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('87111111-0000-4000-8000-000000000001', 'support-alpha', 'Support Alpha', 'active', 'Asia/Karachi'),
  ('87111111-0000-4000-8000-000000000002', 'support-beta', 'Support Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('87111111-1111-4111-8111-111111111111', 'support-owner@example.test', 'active'),
  ('87222222-2222-4222-8222-222222222222', 'support-admin@example.test', 'active'),
  ('87333333-3333-4333-8333-333333333333', 'support-doctor@example.test', 'active'),
  ('87444444-4444-4444-8444-444444444444', 'support-engineer@example.test', 'active'),
  ('87555555-5555-4555-8555-555555555555', 'support-platform-owner@example.test', 'active'),
  ('87666666-6666-4666-8666-666666666666', 'support-beta-owner@example.test', 'active'),
  ('87777777-7777-4777-8777-777777777777', 'support-engineer2@example.test', 'active'),
  ('87888888-8888-4888-8888-888888888888', 'support-plain@example.test', 'active'),
  ('87999999-9999-4999-8999-999999999999', 'support-dual@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('87444444-4444-4444-8444-444444444444', 'PLATFORM_SUPPORT'),
  ('87777777-7777-4777-8777-777777777777', 'PLATFORM_SUPPORT'),
  ('87999999-9999-4999-8999-999999999999', 'PLATFORM_SUPPORT'),
  ('87555555-5555-4555-8555-555555555555', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('87111111-1000-4000-8000-000000000001', '87111111-0000-4000-8000-000000000001', '87111111-1111-4111-8111-111111111111', 'active'),
  ('87111111-2000-4000-8000-000000000001', '87111111-0000-4000-8000-000000000001', '87222222-2222-4222-8222-222222222222', 'active'),
  ('87111111-3000-4000-8000-000000000001', '87111111-0000-4000-8000-000000000001', '87333333-3333-4333-8333-333333333333', 'active'),
  ('87111111-4000-4000-8000-000000000001', '87111111-0000-4000-8000-000000000001', '87999999-9999-4999-8999-999999999999', 'active'),
  ('87111111-5000-4000-8000-000000000002', '87111111-0000-4000-8000-000000000002', '87666666-6666-4666-8666-666666666666', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('87111111-1000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('87111111-2000-4000-8000-000000000001', 'CLINIC_ADMIN'),
  ('87111111-3000-4000-8000-000000000001', 'DOCTOR'),
  ('87111111-4000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('87111111-5000-4000-8000-000000000002', 'CLINIC_OWNER');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('87111111-0000-4000-8000-000000000003', '87111111-0000-4000-8000-000000000001', '87333333-3333-4333-8333-333333333333', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('87111111-2222-4222-8222-222222222222', '87111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '87111111-1111-4111-8111-111111111111', '87111111-1111-4111-8111-111111111111'),
  ('87111111-2222-4222-8222-222222222223', '87111111-0000-4000-8000-000000000002', 'GV-900002', 'active', 'MANUAL_REGISTRATION', '87666666-6666-4666-8666-666666666666', '87666666-6666-4666-8666-666666666666');
select set_config('graftvision.patient_controlled', 'off', true);

select graftvision_private.create_application_session('87111111-1111-4111-8111-111111111111', 'clinic', '87111111-0000-4000-8000-000000000001', '97111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) owner_session \gset
select graftvision_private.create_application_session('87222222-2222-4222-8222-222222222222', 'clinic', '87111111-0000-4000-8000-000000000001', '97222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) admin_session \gset
select graftvision_private.create_application_session('87333333-3333-4333-8333-333333333333', 'clinic', '87111111-0000-4000-8000-000000000001', '97333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) doctor_session \gset
select graftvision_private.create_application_session('87444444-4444-4444-8444-444444444444', 'platform', null, '97444444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) engineer_session \gset
select graftvision_private.create_application_session('87555555-5555-4555-8555-555555555555', 'platform', null, '97555555-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) platform_session \gset
select graftvision_private.create_application_session('87666666-6666-4666-8666-666666666666', 'clinic', '87111111-0000-4000-8000-000000000002', '97666666-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) beta_owner_session \gset
select graftvision_private.create_application_session('87999999-9999-4999-8999-999999999999', 'clinic', '87111111-0000-4000-8000-000000000001', '97999999-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'support-test', null) dual_session \gset

-- ---------------------------------------------------------------------------
-- Behaviour: fail closed, request, replay, approval, denial
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001');

-- The support rule is not registered yet: requests fail closed.
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'clinic_settings', null, array['view'], 'Investigate settings sync.', 24, '97111111-1111-4111-8111-111111111111'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_RULE_UNAVAILABLE%', 'grant request fails closed without the support rule'
);

select graftvision_private.set_test_tenant_context('87555555-5555-4555-8555-555555555555', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '87555555-5555-4555-8555-555555555555', 'support-access-v1',
    '{"description":"Support access policy v1 (SUPPORT-001).","resource_types":["support_grant"],"material_fields":["grant"],"max_duration_hours":72,"max_concurrent_active_grants_per_clinic":3}'::jsonb,
    '97111111-2222-4222-8222-222222222222'
  )),
  1, 'platform owner registers support-access-v1'
);

select graftvision_private.set_test_tenant_context('87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001');

-- A settings-scope grant: requested, then replayed idempotently.
select * from graftvision_private.request_support_grant(
  :'owner_session', '87111111-1111-4111-8111-111111111111',
  '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444',
  'clinic_settings', null, array['view'], 'Investigate settings sync.', 24,
  '97111111-1111-4111-8111-111111111111'::uuid
) rq \gset

select ok(:'rq_is_new', 'new grant request reports is_new');
select is(:'rq_status', 'requested', 'new grant is requested');

select * from graftvision_private.request_support_grant(
  :'owner_session', '87111111-1111-4111-8111-111111111111',
  '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444',
  'clinic_settings', null, array['view'], 'Investigate settings sync.', 24,
  '97111111-1111-4111-8111-111111111111'::uuid
) rq2 \gset

select ok(not :'rq2_is_new', 'replay with the same key is not new');
select is(:'rq2_grant_id', :'rq_grant_id', 'replay returns the existing grant');

-- Same key, changed logical payload: rejected.
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'clinic_settings', null, array['view'], 'Investigate settings sync.', 48, '97111111-1111-4111-8111-111111111111'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_IDEMPOTENCY_MISMATCH%', 'changed payload on the same key is rejected'
);

-- Validation: engineer, actions, reason, duration, scope.
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87888888-8888-4888-8888-888888888888', 'clinic_settings', null, array['view'], 'Investigate settings sync.', 24, '97111111-1111-4111-8111-111111111131'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_ENGINEER_INVALID%', 'a non-support user cannot be named as engineer'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'clinic_settings', null, array['export'], 'Investigate settings sync.', 24, '97111111-1111-4111-8111-111111111132'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_ACTIONS_INVALID%', 'export can never be a permitted action'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'clinic_settings', null, array['view'], '   ', 24, '97111111-1111-4111-8111-111111111133'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_REASON_REQUIRED%', 'a blank reason is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'clinic_settings', null, array['view'], 'Investigate settings sync.', 73, '97111111-1111-4111-8111-111111111134'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_DURATION_INVALID%', 'a duration past the rule maximum is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'patients', null, array['view'], 'Review patient record.', 24, '97111111-1111-4111-8111-111111111135'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_SCOPE_INVALID%', 'a clinical scope without a patient is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'clinic_settings', '87111111-2222-4222-8222-222222222222', array['view'], 'Review patient record.', 24, '97111111-1111-4111-8111-111111111136'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_SCOPE_INVALID%', 'a non-patient scope with a patient is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'patients', '87111111-2222-4222-8222-222222222223', array['view'], 'Review patient record.', 24, '97111111-1111-4111-8111-111111111137'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_PATIENT_CLINIC_MISMATCH%', 'a patient from another clinic is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'billing', null, array['view'], 'Investigate billing.', 24, '97111111-1111-4111-8111-111111111138'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_MODULE_SCOPE_INVALID%', 'an unknown module scope is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444', 'subscription_billing', '87111111-2222-4222-8222-222222222222', array['view'], 'Billing review.', 24, '97111111-1111-4111-8111-111111111139'::uuid)$sql$, :'owner_session'),
  '%SUPPORT_SCOPE_INVALID%', 'an operational non-patient scope with a patient is rejected'
);

-- Approval by the clinic owner.
select * from graftvision_private.approve_support_grant(
  :'owner_session', '87111111-1111-4111-8111-111111111111', :'rq_grant_id'
) ap \gset

select ok(:'ap_is_new', 'approval reports is_new');
select is(:'ap_status', 'approved', 'grant is approved');
select ok(:'ap_expires_at' is not null, 'approval sets expires_at');

select * from graftvision_private.approve_support_grant(
  :'owner_session', '87111111-1111-4111-8111-111111111111', :'rq_grant_id'
) ap2 \gset

select ok(not :'ap2_is_new', 'approval replay is not new');

-- No self-approve: a clinic owner who is also the named engineer cannot
-- approve their own grant.
select graftvision_private.set_test_tenant_context('87999999-9999-4999-8999-999999999999', '87111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'dual_session', '87999999-9999-4999-8999-999999999999',
  '87111111-0000-4000-8000-000000000001', '87999999-9999-4999-8999-999999999999',
  'clinic_settings', null, array['diagnose'], 'Self-authored access.', 24,
  '97111111-1111-4111-8111-111111111141'::uuid
) dq \gset

select ok(:'dq_is_new', 'dual-role user can request naming themselves engineer');

select throws_like(
  format($sql$select graftvision_private.approve_support_grant(%L::uuid, '87999999-9999-4999-8999-999999999999', %L::uuid)$sql$, :'dual_session', :'dq_grant_id'),
  '%SUPPORT_SELF_APPROVAL_DENIED%', 'the named engineer cannot approve their own grant'
);

-- No cross-tenant: the beta clinic owner cannot approve an alpha grant.
select graftvision_private.set_test_tenant_context('87666666-6666-4666-8666-666666666666', '87111111-0000-4000-8000-000000000002');

select throws_like(
  format($sql$select graftvision_private.approve_support_grant(%L::uuid, '87666666-6666-4666-8666-666666666666', %L::uuid)$sql$, :'beta_owner_session', :'dq_grant_id'),
  '%SUPPORT_NOT_CLINIC_AUTHORIZED%', 'cross-tenant approval is denied'
);

-- Doctor authority: cannot approve a non-patient scope, can approve a
-- clinical patient scope.
select graftvision_private.set_test_tenant_context('87111111-1111-4111-8111-111111111111', '87111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'owner_session', '87111111-1111-4111-8111-111111111111',
  '87111111-0000-4000-8000-000000000001', '87444444-4444-4444-8444-444444444444',
  'patients', '87111111-2222-4222-8222-222222222222', array['view', 'diagnose'], 'Review patient record.', 24,
  '97111111-1111-4111-8111-111111111151'::uuid
) pq \gset

select graftvision_private.set_test_tenant_context('87333333-3333-4333-8333-333333333333', '87111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.approve_support_grant(%L::uuid, '87333333-3333-4333-8333-333333333333', %L::uuid)$sql$, :'doctor_session', :'dq_grant_id'),
  '%SUPPORT_NOT_CLINIC_AUTHORIZED%', 'a doctor cannot approve a non-patient scope'
);

select * from graftvision_private.approve_support_grant(
  :'doctor_session', '87333333-3333-4333-8333-333333333333', :'pq_grant_id'
) pap \gset

select is(:'pap_status', 'approved', 'a doctor can approve a clinical patient scope');

-- Denial with a mandatory reason.
select graftvision_private.set_test_tenant_context('87222222-2222-4222-8222-222222222222', '87111111-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'admin_session', '87222222-2222-4222-8222-222222222222',
  '87111111-0000-4000-8000-000000000001', '87777777-7777-4777-8777-777777777777',
  'reports', '87111111-2222-4222-8222-222222222222', array['view'], 'Review report rendering.', 24,
  '97111111-1111-4111-8111-111111111161'::uuid
) nq \gset

select throws_like(
  format($sql$select graftvision_private.deny_support_grant(%L::uuid, '87222222-2222-4222-8222-222222222222', %L::uuid, '  ')$sql$, :'admin_session', :'nq_grant_id'),
  '%SUPPORT_REASON_REQUIRED%', 'denial requires a non-blank reason'
);

select * from graftvision_private.deny_support_grant(
  :'admin_session', '87222222-2222-4222-8222-222222222222', :'nq_grant_id', 'No longer needed.'
) dn \gset

select is(:'dn_status', 'denied', 'grant is denied');

select * from graftvision_private.deny_support_grant(
  :'admin_session', '87222222-2222-4222-8222-222222222222', :'nq_grant_id', 'No longer needed.'
) dn2 \gset

select ok(not :'dn2_is_new', 'denial replay is not new');

select throws_like(
  format($sql$select graftvision_private.deny_support_grant(%L::uuid, '87222222-2222-4222-8222-222222222222', %L::uuid, 'Too late.')$sql$, :'admin_session', :'rq_grant_id'),
  '%SUPPORT_GRANT_NOT_DENIABLE%', 'an approved grant cannot be denied'
);

select throws_like(
  format($sql$select graftvision_private.approve_support_grant(%L::uuid, '87222222-2222-4222-8222-222222222222', %L::uuid)$sql$, :'admin_session', :'nq_grant_id'),
  '%SUPPORT_GRANT_NOT_APPROVABLE%', 'a denied grant cannot be approved'
);

-- Immutability: ordinary writes are rejected.
select throws_like(
  format($sql$update public.support_grant set status = 'revoked' where id = %L::uuid$sql$, :'rq_grant_id'),
  '%SUPPORT_GRANT_IMMUTABLE%', 'direct grant updates are rejected'
);
select throws_like(
  format($sql$delete from public.support_grant_event where grant_id = %L::uuid$sql$, :'rq_grant_id'),
  '%SUPPORT_GRANT_EVENT_IMMUTABLE%', 'direct grant event deletes are rejected'
);

-- Audit rows were written for the lifecycle.
select ok(
  (select count(*) from public.audit_event where action = 'support.grant_requested' and resource_id = :'rq_grant_id') = 1,
  'grant request wrote an audit row'
);
select ok(
  (select count(*) from public.audit_event where action = 'support.grant_approved' and resource_id = :'rq_grant_id') = 1,
  'grant approval wrote an audit row'
);

-- Concurrent-grant cap: the beta clinic already holds three live grants,
-- so a fourth request is rejected.
select graftvision_private.set_test_tenant_context('87666666-6666-4666-8666-666666666666', '87111111-0000-4000-8000-000000000002');

select * from graftvision_private.request_support_grant(
  :'beta_owner_session', '87666666-6666-4666-8666-666666666666',
  '87111111-0000-4000-8000-000000000002', '87444444-4444-4444-8444-444444444444',
  'clinic_settings', null, array['view'], 'Beta settings review 1.', 24,
  '97111111-1111-4111-8111-111111111171'::uuid
) bq1 \gset
select * from graftvision_private.request_support_grant(
  :'beta_owner_session', '87666666-6666-4666-8666-666666666666',
  '87111111-0000-4000-8000-000000000002', '87444444-4444-4444-8444-444444444444',
  'clinic_settings', null, array['view'], 'Beta settings review 2.', 24,
  '97111111-1111-4111-8111-111111111172'::uuid
) bq2 \gset
select * from graftvision_private.request_support_grant(
  :'beta_owner_session', '87666666-6666-4666-8666-666666666666',
  '87111111-0000-4000-8000-000000000002', '87444444-4444-4444-8444-444444444444',
  'clinic_settings', null, array['view'], 'Beta settings review 3.', 24,
  '97111111-1111-4111-8111-111111111173'::uuid
) bq3 \gset

select ok(:'bq3_is_new', 'third beta grant is within the concurrent cap');

select throws_like(
  format($sql$select graftvision_private.request_support_grant(%L::uuid, '87666666-6666-4666-8666-666666666666', '87111111-0000-4000-8000-000000000002', '87444444-4444-4444-8444-444444444444', 'clinic_settings', null, array['view'], 'Beta settings review 4.', 24, '97111111-1111-4111-8111-111111111174'::uuid)$sql$, :'beta_owner_session'),
  '%SUPPORT_GRANT_LIMIT_REACHED%', 'a fourth concurrent grant is rejected'
);

-- Replay before cap: retrying an existing key still replays the grant
-- instead of hitting the concurrent-grant cap.
select * from graftvision_private.request_support_grant(
  :'beta_owner_session', '87666666-6666-4666-8666-666666666666',
  '87111111-0000-4000-8000-000000000002', '87444444-4444-4444-8444-444444444444',
  'clinic_settings', null, array['view'], 'Beta settings review 1.', 24,
  '97111111-1111-4111-8111-111111111171'::uuid
) bqr \gset

select ok(not :'bqr_is_new', 'replay at the concurrent cap is not new');
select is(:'bqr_grant_id', :'bq1_grant_id', 'replay at the concurrent cap returns the existing grant');

select * from finish();

rollback;
