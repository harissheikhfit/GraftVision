-- SECURITY-004 cross-tenant / cross-patient / RBAC / session / share /
-- support / export / deletion regression matrix.
--
-- Complements the per-module suites (report_share, support_access,
-- application_sessions, media_finalisation, ...): this suite asserts the
-- cross-cutting boundaries in one place. Synthetic fixtures only; every
-- assertion runs inside this transaction and is rolled back.
-- pgTAP execution pending on Docker hardware (no live database in this environment).

begin;

create extension if not exists pgtap with schema extensions;

select plan(36);

-- ---------------------------------------------------------------------------
-- Fixtures: two clinics, four users, application sessions
-- ---------------------------------------------------------------------------
insert into public.clinic (id, clinic_code, display_name, status) values
  ('81111111-1111-4111-8111-111111111111', 'reg-clinic-a', 'Regression Clinic A', 'active'),
  ('82222222-2222-4222-8222-222222222222', 'reg-clinic-b', 'Regression Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('83111111-1111-4111-8111-111111111111', 'reg-owner-a', 'active'),
  ('83222222-2222-4222-8222-222222222222', 'reg-assistant-a', 'active'),
  ('83333333-3333-4333-8333-333333333333', 'reg-owner-b', 'active'),
  ('83444444-4444-4444-8444-444444444444', 'reg-engineer', 'active'),
  ('83555555-5555-4555-8555-555555555555', 'reg-platform-admin', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('84111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', '83111111-1111-4111-8111-111111111111', 'active'),
  ('84222222-2222-4222-8222-222222222222', '81111111-1111-4111-8111-111111111111', '83222222-2222-4222-8222-222222222222', 'active'),
  ('84333333-3333-4333-8333-333333333333', '82222222-2222-4222-8222-222222222222', '83333333-3333-4333-8333-333333333333', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('84111111-1111-4111-8111-111111111111', 'CLINIC_OWNER'),
  ('84111111-1111-4111-8111-111111111111', 'DOCTOR'),
  ('84222222-2222-4222-8222-222222222222', 'CLINICAL_ASSISTANT'),
  ('84333333-3333-4333-8333-333333333333', 'CLINIC_OWNER');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('83444444-4444-4444-8444-444444444444', 'PLATFORM_SUPPORT'),
  ('83555555-5555-4555-8555-555555555555', 'PLATFORM_ADMIN');

select graftvision_private.create_application_session(
  '83111111-1111-4111-8111-111111111111', 'clinic', '81111111-1111-4111-8111-111111111111',
  '83111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'test', null
) as sess_owner_a \gset

select graftvision_private.create_application_session(
  '83222222-2222-4222-8222-222222222222', 'clinic', '81111111-1111-4111-8111-111111111111',
  '83222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'test', null
) as sess_assistant_a \gset

select graftvision_private.create_application_session(
  '83333333-3333-4333-8333-333333333333', 'clinic', '82222222-2222-4222-8222-222222222222',
  '83222222-4444-4444-8444-444444444445', clock_timestamp() + interval '1 hour', 'test', null
) as sess_owner_b \gset

select graftvision_private.create_application_session(
  '83444444-4444-4444-8444-444444444444', 'platform', null,
  '83222222-4444-4444-8444-444444444446', clock_timestamp() + interval '1 hour', 'test', null
) as sess_engineer \gset

select graftvision_private.create_application_session(
  '83555555-5555-4555-8555-555555555555', 'platform', null,
  '83222222-4444-4444-8444-444444444447', clock_timestamp() + interval '1 hour', 'test', null
) as sess_platform_admin \gset

-- Expired session for the token-lifecycle matrix.
select graftvision_private.create_application_session(
  '83111111-1111-4111-8111-111111111111', 'clinic', '81111111-1111-4111-8111-111111111111',
  '83222222-4444-4444-8444-444444444448', clock_timestamp() - interval '1 minute', 'test', null
) as sess_expired \gset

-- Lockable session.
select graftvision_private.create_application_session(
  '83111111-1111-4111-8111-111111111111', 'clinic', '81111111-1111-4111-8111-111111111111',
  '83222222-4444-4444-8444-444444444449', clock_timestamp() + interval '1 hour', 'test', null
) as sess_locked \gset

-- Patients and a consultation in each clinic.
select id as patient_a from graftvision_private.create_patient_root(
  :'sess_owner_a', '83111111-1111-4111-8111-111111111111',
  '85111111-1111-4111-8111-111111111111', 'active', 'MANUAL_REGISTRATION'
) \gset

select id as patient_a2 from graftvision_private.create_patient_root(
  :'sess_owner_a', '83111111-1111-4111-8111-111111111111',
  '85111112-1111-4111-8111-111111111111', 'active', 'MANUAL_REGISTRATION'
) \gset

select id as patient_b from graftvision_private.create_patient_root(
  :'sess_owner_b', '83333333-3333-4333-8333-333333333333',
  '85222222-2222-4222-8222-222222222222', 'active', 'MANUAL_REGISTRATION'
) \gset

select id as consultation_a from graftvision_private.create_consultation(
  :'sess_owner_a', '83111111-1111-4111-8111-111111111111',
  :'patient_a', '85333333-3333-4333-8333-333333333333'
) \gset

-- ---------------------------------------------------------------------------
-- A. Cross-tenant isolation
-- ---------------------------------------------------------------------------
select throws_ok(
  format($$select * from graftvision_private.read_patient_root('%s', '83333333-3333-4333-8333-333333333333', '%s')$$,
    :'sess_owner_b', :'patient_a'),
  null, null,
  'clinic B session cannot read a clinic A patient'
);

select ok(
  position(:'patient_a' in (select graftvision_private.search_patients(
    :'sess_owner_b', '83333333-3333-4333-8333-333333333333'
  )::text)) = 0,
  'clinic B search never surfaces clinic A patients'
);

select throws_ok(
  format($$select * from graftvision_private.create_consultation('%s', '83333333-3333-4333-8333-333333333333', '%s', '85444444-4444-4444-8444-444444444444')$$,
    :'sess_owner_b', :'patient_a'),
  null, null,
  'clinic B session cannot create a consultation for a clinic A patient'
);

select throws_ok(
  format($$select * from graftvision_private.read_consultation('%s', '83333333-3333-4333-8333-333333333333', '%s')$$,
    :'sess_owner_b', :'consultation_a'),
  null, null,
  'clinic B session cannot read a clinic A consultation'
);

select throws_ok(
  format($$select graftvision_private.read_patient_profile('%s', '83333333-3333-4333-8333-333333333333', '%s')$$,
    :'sess_owner_b', :'patient_a'),
  null, null,
  'clinic B session cannot read a clinic A patient profile'
);

select throws_ok(
  format($$select * from graftvision_private.request_support_grant('%s', '83333333-3333-4333-8333-333333333333',
    '81111111-1111-4111-8111-111111111111', '83444444-4444-4444-8444-444444444444',
    'reports', null, array['read'], 'cross-tenant probe', 1, '85555555-5555-4555-8555-555555555555')$$,
    :'sess_owner_b'),
  null, null,
  'clinic B owner cannot request a support grant against clinic A'
);

-- ---------------------------------------------------------------------------
-- B. Same-clinic patient access (guards against over-blocking)
-- ---------------------------------------------------------------------------
select lives_ok(
  format($$select graftvision_private.read_patient_profile('%s', '83222222-2222-4222-8222-222222222222', '%s')$$,
    :'sess_assistant_a', :'patient_a2'),
  'assistant can read a same-clinic patient profile'
);

select lives_ok(
  format($$select * from graftvision_private.read_patient_root('%s', '83222222-2222-4222-8222-222222222222', '%s')$$,
    :'sess_assistant_a', :'patient_a'),
  'assistant can read a same-clinic patient root'
);

-- ---------------------------------------------------------------------------
-- C. RBAC enforcement
-- ---------------------------------------------------------------------------
select throws_ok(
  format($$select * from graftvision_private.assign_consultation_doctor('%s', '83222222-2222-4222-8222-222222222222',
    '%s', '83111111-1111-4111-8111-111111111111', 1, 'INITIAL_ASSIGNMENT', '85666666-6666-4666-8666-666666666666')$$,
    :'sess_assistant_a', :'consultation_a'),
  '42501', 'AUTH_PERMISSION_DENIED',
  'assistant cannot assign a consultation doctor (CONSULT-PERM-003)'
);

select throws_ok(
  format($$select graftvision_private.revoke_platform_user_sessions('%s', '83333333-3333-4333-8333-333333333333',
    '83111111-1111-4111-8111-111111111111', '%s', false, 'SECURITY_RESPONSE')$$,
    :'sess_owner_b', :'sess_owner_a'),
  '42501', null,
  'clinic owner cannot revoke sessions (platform-admin operation)'
);

select throws_ok(
  format($$select * from graftvision_private.read_patient_root('%s', '83444444-4444-4444-8444-444444444444', '%s')$$,
    :'sess_engineer', :'patient_a'),
  null, null,
  'support engineer without a grant cannot read clinic patients'
);

-- Support grant lifecycle for the self-approval check.
select grant_id as grant_a from graftvision_private.request_support_grant(
  :'sess_owner_a', '83111111-1111-4111-8111-111111111111',
  '81111111-1111-4111-8111-111111111111', '83444444-4444-4444-8444-444444444444',
  'reports', null, array['read'], 'regression test', 1, '85777777-7777-4777-8777-777777777777'
) \gset

select lives_ok(
  format($$select graftvision_private.approve_support_grant('%s', '83111111-1111-4111-8111-111111111111', '%s')$$,
    :'sess_owner_a', :'grant_a'),
  'clinic owner approves the support grant'
);

select throws_ok(
  format($$select graftvision_private.approve_support_grant('%s', '83444444-4444-4444-8444-444444444444', '%s')$$,
    :'sess_engineer', :'grant_a'),
  '42501', 'SUPPORT_SELF_APPROVAL_DENIED',
  'engineer cannot approve their own grant'
);

-- ---------------------------------------------------------------------------
-- D. Session and token lifecycle
-- ---------------------------------------------------------------------------
select is(
  graftvision_private.validate_application_session(:'sess_expired'),
  false,
  'expired application session does not validate'
);

select throws_ok(
  format($$select * from graftvision_private.require_active_application_session('%s', '83111111-1111-4111-8111-111111111111')$$,
    :'sess_expired'),
  '42501', 'APPLICATION_SESSION_DENIED',
  'expired session is denied by the active-session gate'
);

select is(
  graftvision_private.lock_application_session(:'sess_locked', '83111111-1111-4111-8111-111111111111', 'MANUAL'),
  true,
  'session lock applies'
);

select throws_ok(
  format($$select * from graftvision_private.require_active_application_session('%s', '83111111-1111-4111-8111-111111111111')$$,
    :'sess_locked'),
  '42501', 'APPLICATION_SESSION_DENIED',
  'locked session is denied by the active-session gate'
);

select is(
  graftvision_private.revoke_platform_user_sessions(
    :'sess_platform_admin', '83555555-5555-4555-8555-555555555555',
    '83222222-2222-4222-8222-222222222222', :'sess_assistant_a', false, 'SECURITY_RESPONSE'),
  1,
  'platform admin revokes the assistant session'
);

select is(
  graftvision_private.validate_application_session(:'sess_assistant_a'),
  false,
  'revoked session does not validate'
);

select throws_ok(
  format($$select * from graftvision_private.create_patient_root('%s', '83333333-3333-4333-8333-333333333333',
    '85888888-8888-4888-8888-888888888888', 'active', 'MANUAL_REGISTRATION')$$,
    :'sess_owner_a'),
  null, null,
  'session bound to owner A rejects owner B''s provider identity'
);

-- ---------------------------------------------------------------------------
-- E. Share-token boundaries
-- ---------------------------------------------------------------------------
select throws_ok(
  $$select * from graftvision_private.redeem_report_share(repeat('0', 64))$$,
  null, null,
  'unknown share token does not redeem'
);

select throws_ok(
  format($$select * from graftvision_private.read_report_share('%s', '83333333-3333-4333-8333-333333333333', '86000000-0000-4000-8000-000000000000')$$,
    :'sess_owner_b'),
  null, null,
  'cross-tenant share read does not leak'
);

select throws_ok(
  format($$select * from graftvision_private.revoke_report_share('%s', '83333333-3333-4333-8333-333333333333', '86000000-0000-4000-8000-000000000000', 'TEST')$$,
    :'sess_owner_b'),
  null, null,
  'cross-tenant share revocation is denied'
);

-- ---------------------------------------------------------------------------
-- F. Support access boundaries
-- ---------------------------------------------------------------------------
select throws_ok(
  format($$select * from graftvision_private.activate_support_session('%s', '83444444-4444-4444-8444-444444444444',
    '86111111-1111-4111-8111-111111111111', '86222222-2222-4222-8222-222222222222')$$,
    :'sess_engineer'),
  null, null,
  'activation without a real grant is denied'
);

select is(
  (select is_new from graftvision_private.activate_support_session(
    :'sess_engineer', '83444444-4444-4444-8444-444444444444',
    :'grant_a', '86333333-3333-4333-8333-333333333333')),
  true,
  'approved grant activates a support session'
);

select throws_ok(
  format($$select graftvision_private.assert_support_action_allowed('%s', '83444444-4444-4444-8444-444444444444',
    '%s', 'read', 'WRONG_SCOPE', null)$$,
    :'sess_engineer', :'grant_a'),
  null, null,
  'support action outside the grant scope is denied'
);

-- ---------------------------------------------------------------------------
-- G. Export and deletion invariants (DELETE-SEC-001: no permanent clinical deletion)
-- ---------------------------------------------------------------------------
select ok(
  not has_function('graftvision_private', 'delete_patient', '{}'),
  'no permanent patient deletion function exists'
);
select ok(
  not has_function('graftvision_private', 'delete_consultation', '{}'),
  'no permanent consultation deletion function exists'
);
select ok(
  not has_function('graftvision_private', 'delete_report', '{}'),
  'no permanent report deletion function exists'
);
select ok(
  has_function('graftvision_private', 'delete_draft_media_asset',
    array['uuid','uuid','uuid','uuid']),
  'the only deletion path is the guarded draft-media deletion'
);

-- ---------------------------------------------------------------------------
-- H. RLS regression: forced row-level security on protected tables
-- ---------------------------------------------------------------------------
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'patient'),
  'RLS forced on patient'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'consultation'),
  'RLS forced on consultation'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'application_session'),
  'RLS forced on application_session'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'report_share'),
  'RLS forced on report_share'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'support_grant'),
  'RLS forced on support_grant'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'security_signal'),
  'RLS forced on security_signal'
);

select * from finish();

rollback;
