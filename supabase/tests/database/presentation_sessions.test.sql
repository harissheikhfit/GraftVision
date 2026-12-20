-- PRESENT-002 temporary presentation session tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(79);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'presentation_session', 'presentation session table exists');
select has_table('public', 'presentation_session_event', 'presentation session event table exists');
select has_table('public', 'presentation_session_idempotency', 'presentation session idempotency table exists');

select has_function(
  'graftvision_private', 'create_presentation_session',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'uuid'],
  'controlled presentation session create function exists'
);
select has_function(
  'graftvision_private', 'pair_presentation_session',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'uuid'],
  'controlled presentation session pair function exists'
);
select has_function(
  'graftvision_private', 'control_presentation_session',
  array['uuid', 'uuid', 'uuid', 'jsonb', 'uuid'],
  'controlled presentation session control function exists'
);
select has_function(
  'graftvision_private', 'acknowledge_presentation_session',
  array['uuid', 'uuid', 'uuid', 'bigint', 'uuid'],
  'controlled presentation session acknowledge function exists'
);
select has_function(
  'graftvision_private', 'expire_presentation_sessions',
  array['uuid', 'uuid'],
  'controlled presentation session expiry sweep function exists'
);
select has_function(
  'graftvision_private', 'revoke_presentation_session',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled presentation session revoke function exists'
);
select has_function(
  'graftvision_private', 'presentation_session_limits',
  '{}',
  'presentation session limits rule reader exists'
);

select col_not_null('public', 'presentation_session', 'clinic_id', 'presentation session is tenant bound');
select col_not_null('public', 'presentation_session', 'pairing_token_hash', 'pairing token hash is required');
select col_not_null('public', 'presentation_session_event', 'sequence_number', 'event sequence number is required');

select policies_are('public', 'presentation_session', array[]::name[], 'ordinary presentation session access is denied');
select policies_are('public', 'presentation_session_event', array[]::name[], 'ordinary presentation session event access is denied');
select policies_are('public', 'presentation_session_idempotency', array[]::name[], 'ordinary presentation session idempotency access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.create_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PRESENTATION_NOT_DOCTOR_AUTHORIZED%'),
  'create asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%presentation.session_created%'),
  'create writes the session audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.pair_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%presentation.session_paired%'),
  'pair writes the session paired audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.revoke_presentation_session(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%presentation.session_revoked%'),
  'revoke writes the session revoked audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.expire_presentation_sessions(uuid,uuid)'::regprocedure) like '%presentation.session_expired%'),
  'expiry sweep writes the session expired audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('presentation.session_created')),
  'presentation.session_created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('presentation.session_paired')),
  'presentation.session_paired is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('presentation.session_revoked')),
  'presentation.session_revoked is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('presentation.session_expired')),
  'presentation.session_expired is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('presentation_session')),
  'presentation_session is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('presentation_session_event')),
  'presentation_session_event is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_action('presentation.manifest_created')),
  'sibling PRESENT-001 audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_action('graft.plan_version_created')),
  'sibling GRAFT-001 audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('presentation_manifest_version')),
  'sibling PRESENT-001 audit resource type is preserved in the catalog'
);
select ok(
  (select graftvision_private.validate_clinical_rule_payload(
    '{"description":"Session limits","resource_types":["presentation_session"],"material_fields":["session_ttl_seconds"]}'::jsonb)),
  'clinical rule validator admits the presentation_session resource type'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PRESENTATION_SESSION_RULE_MISSING%'),
  'create fails closed without an effective session limits rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.revoke_presentation_session(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%PRESENTATION_REVOKE_REASON_REQUIRED%'),
  'revoke requires a mandatory reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PRESENTATION_SESSION_ALREADY_ACTIVE%'),
  'create enforces one active session per manifest'
);
select ok(
  (select pg_get_functiondef('graftvision_private.control_presentation_session(uuid,uuid,uuid,jsonb,uuid)'::regprocedure) like '%PRESENTATION_CONTROL_INVALID%'),
  'control validates the read-only control payload'
);
select ok(
  (select pg_get_functiondef('graftvision_private.acknowledge_presentation_session(uuid,uuid,uuid,bigint,uuid)'::regprocedure) like '%PRESENTATION_SEQUENCE_INVALID%'),
  'acknowledge validates monotonic sequence progress'
);
select ok(
  (select pg_get_functiondef('graftvision_private.pair_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PRESENTATION_PAIRING_DENIED%'),
  'pair rejects token replay and window violations'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PRESENTATION_SESSION_MANIFEST_UNKNOWN%'),
  'create rejects an unknown manifest'
);
select ok(
  (select pg_get_functiondef('graftvision_private.pair_presentation_session(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PRESENTATION_SESSION_UNKNOWN%'),
  'pair rejects an unknown session'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('81111111-1111-4111-8111-111111111111', 'session-owner@example.test'),
  ('82222222-2222-4222-8222-222222222222', 'session-doctor@example.test'),
  ('83333333-3333-4333-8333-333333333333', 'session-assistant@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('81111111-0000-4000-8000-000000000001', 'session-alpha', 'Session Alpha', 'active', 'Asia/Karachi'),
  ('81111111-0000-4000-8000-000000000002', 'session-beta', 'Session Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('81111111-1111-4111-8111-111111111111', 'session-owner@example.test', 'active'),
  ('82222222-2222-4222-8222-222222222222', 'session-doctor@example.test', 'active'),
  ('83333333-3333-4333-8333-333333333333', 'session-assistant@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('81111111-1111-4111-8111-111111111111', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('83333333-1000-4000-8000-000000000001', '81111111-0000-4000-8000-000000000001', '82222222-2222-4222-8222-222222222222', 'active'),
  ('83333333-2000-4000-8000-000000000001', '81111111-0000-4000-8000-000000000001', '83333333-3333-4333-8333-333333333333', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('83333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('83333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('81111111-0000-4000-8000-000000000003', '81111111-0000-4000-8000-000000000001', '82222222-2222-4222-8222-222222222222', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('81111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '82222222-2222-4222-8222-222222222222', 1),
  ('81111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '82222222-2222-4222-8222-222222222222', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('81111111-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '82222222-2222-4222-8222-222222222222', '82222222-2222-4222-8222-222222222222'),
  ('81111111-2222-4222-8222-222222222223', '81111111-0000-4000-8000-000000000001', 'GV-900002', 'active', 'MANUAL_REGISTRATION', '82222222-2222-4222-8222-222222222222', '82222222-2222-4222-8222-222222222222');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('81111111-3333-4333-8333-333333333333', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', 'in_progress', '82222222-2222-4222-8222-222222222222', '82222222-2222-4222-8222-222222222222', 1),
  ('81111111-3333-4333-8333-333333333334', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222223', 'in_progress', '82222222-2222-4222-8222-222222222222', '82222222-2222-4222-8222-222222222222', 1);
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, approval_status, requested_by_platform_user_id,
  decided_by_platform_user_id, decided_at, decision_reason, idempotency_key
) values
  ('81111111-9111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222',
   'hairline_design_version', '81111111-9111-4111-8111-111111111101', '81111111-9111-4111-8111-111111111102',
   1, 'approved', '82222222-2222-4222-8222-222222222222', '82222222-2222-4222-8222-222222222222', clock_timestamp(),
   'Approved for session fixture', '91111111-9111-4111-8111-111111111121'),
  ('81111111-9111-4111-8111-111111111112', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222',
   'measurement_version', '81111111-9111-4111-8111-111111111103', '81111111-9111-4111-8111-111111111104',
   1, 'approved', '82222222-2222-4222-8222-222222222222', '82222222-2222-4222-8222-222222222222', clock_timestamp(),
   'Approved for session fixture', '91111111-9111-4111-8111-111111111122'),
  ('81111111-9111-4111-8111-111111111113', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222223',
   'measurement_version', '81111111-9111-4111-8111-111111111105', '81111111-9111-4111-8111-111111111106',
   1, 'approved', '82222222-2222-4222-8222-222222222222', '82222222-2222-4222-8222-222222222222', clock_timestamp(),
   'Approved for session fixture', '91111111-9111-4111-8111-111111111123');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('81111111-1111-4111-8111-111111111111', 'platform', null, '81111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'session-test', null) platform_session \gset
select graftvision_private.create_application_session('82222222-2222-4222-8222-222222222222', 'clinic', '81111111-0000-4000-8000-000000000001', '82222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'session-test', null) doctor_session \gset
select graftvision_private.create_application_session('83333333-3333-4333-8333-333333333333', 'clinic', '81111111-0000-4000-8000-000000000001', '83333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'session-test', null) assistant_session \gset

-- Platform owner registers the session limits rule through the existing
-- clinical-rule registry (condition C2 of Dr Sheraz's approval).
select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', null);
select * from graftvision_private.register_clinical_rule(
  :'platform_session', '81111111-1111-4111-8111-111111111111', 'presentation.session_limits',
  '{"description":"Patient display session limits: how long a paired presentation display may stay live and how long the pairing token stays redeemable.","resource_types":["presentation_session"],"material_fields":["session_ttl_seconds","pairing_window_seconds"],"session_ttl_seconds":3600,"pairing_window_seconds":300}'::jsonb,
  '91111111-1111-4111-8111-111111111131'::uuid
) \gset rule_

select is(:'rule_version'::integer, 1, 'platform owner registers the session limits rule version 1');

-- The Doctor acts in the alpha clinic for every session operation below.
select graftvision_private.set_test_tenant_context('82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001');

select * from graftvision_private.save_presentation_manifest(
  :'doctor_session', '82222222-2222-4222-8222-222222222222',
  '81111111-3333-4333-8333-333333333333', null, 'Session manifest one',
  '[{"item_kind":"hairline_design_version","approval_id":"81111111-9111-4111-8111-111111111111","label":"Approved hairline v1","display_order":0},{"item_kind":"measurement_version","approval_id":"81111111-9111-4111-8111-111111111112","label":"Approved measurement v1","display_order":1}]'::jsonb,
  0,
  '91111111-1111-4111-8111-111111111111'::uuid
) \gset m1_

select * from graftvision_private.save_presentation_manifest(
  :'doctor_session', '82222222-2222-4222-8222-222222222222',
  '81111111-3333-4333-8333-333333333334', null, 'Session manifest two',
  '[{"item_kind":"measurement_version","approval_id":"81111111-9111-4111-8111-111111111113","label":"Approved measurement v2","display_order":0}]'::jsonb,
  0,
  '91111111-1111-4111-8111-111111111112'::uuid
) \gset m2_

-- ---------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------

select * from graftvision_private.create_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'m1_manifest_id',
  'Room 3 display', repeat('a1', 32), '91222222-2222-4222-8222-222222222222'::uuid
) \gset s1_

select is(:'s1_status', 'created', 'doctor can create a session for an approved manifest');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'s1_session_id' and action = 'presentation.session_created'),
  1,
  'session creation is audited'
);
select is(
  (select sequence_number from public.presentation_session_event where presentation_session_id = :'s1_session_id' and event_type = 'created'),
  1::bigint,
  'creation appends the first outbox event with sequence 1'
);
select ok(
  (select extract(epoch from (expires_at - created_at)) between 3599 and 3601
   from public.presentation_session where id = :'s1_session_id'),
  'session TTL comes from the registered clinical rule, never hard-coded'
);
select ok(
  (select pairing_token_hash ~ '^[a-f0-9]{64}$'
   from public.presentation_session where id = :'s1_session_id'),
  'only the pairing token hash is stored, never the raw token'
);

select * from graftvision_private.create_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'m1_manifest_id',
  'Room 3 display', repeat('a1', 32), '91222222-2222-4222-8222-222222222222'::uuid
) \gset s1r_

select is(:'s1r_is_new'::boolean, false, 'replaying the create idempotency key returns the existing session');
select is(:'s1r_session_id'::uuid, :'s1_session_id'::uuid, 'create idempotency replay preserves the session identity');

select throws_like(
  format($sql$select graftvision_private.create_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, 'Room 3 display', repeat('a1', 32), '91222222-2222-4222-8222-222222222223'::uuid)$sql$, :'doctor_session', :'m1_manifest_id'),
  '%PRESENTATION_SESSION_ALREADY_ACTIVE%', 'a second active session for the same manifest is rejected'
);

-- Creation fails closed when no effective session limits rule exists.
savepoint rule_missing_sp;
select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', null);
select * from graftvision_private.retire_clinical_rule(:'platform_session', '81111111-1111-4111-8111-111111111111', 'presentation.session_limits', '91111111-1111-4111-8111-111111111132'::uuid);
select graftvision_private.set_test_tenant_context('82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.create_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, 'Room 3 display', repeat('a1', 32), '91222222-2222-4222-8222-222222222224'::uuid)$sql$, :'doctor_session', :'m1_manifest_id'),
  '%PRESENTATION_SESSION_RULE_MISSING%', 'creation fails closed without an effective session limits rule'
);
rollback to savepoint rule_missing_sp;
select graftvision_private.set_test_tenant_context('82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001');

select graftvision_private.set_test_tenant_context('83333333-3333-4333-8333-333333333333', '81111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.create_presentation_session(%L::uuid, '83333333-3333-4333-8333-333333333333', %L::uuid, 'Room 3 display', repeat('a1', 32), '91222222-2222-4222-8222-222222222225'::uuid)$sql$, :'assistant_session', :'m1_manifest_id'),
  '%PRESENTATION_NOT_DOCTOR_AUTHORIZED%', 'assistant cannot create a presentation session'
);
select graftvision_private.set_test_tenant_context('82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.create_presentation_session(%L::uuid, '83333333-3333-4333-8333-333333333333', %L::uuid, 'Room 3 display', repeat('a1', 32), '91222222-2222-4222-8222-222222222226'::uuid)$sql$, :'doctor_session', :'m1_manifest_id'),
  '%PRESENTATION_NOT_DOCTOR_AUTHORIZED%', 'provider identity mismatch is rejected'
);

select throws_like(
  format($sql$select graftvision_private.create_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000099999'::uuid, 'Room 3 display', repeat('a1', 32), '91222222-2222-4222-8222-222222222227'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_SESSION_MANIFEST_UNKNOWN%',
  'unknown manifest is rejected'
);

-- Pairing: token replay with the wrong hash is denied.
select throws_like(
  format($sql$select graftvision_private.pair_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, repeat('b2', 32), null, '91333333-3333-4333-8333-333333333333'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_PAIRING_DENIED%', 'pairing with a replayed wrong token hash is denied'
);

select * from graftvision_private.pair_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'s1_session_id',
  repeat('a1', 32), 'display-alpha-01', '91333333-3333-4333-8333-333333333334'::uuid
) \gset p1_

select is(:'p1_status', 'paired', 'display pairs with the correct token hash');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'s1_session_id' and action = 'presentation.session_paired'),
  1,
  'pairing is audited'
);

select * from graftvision_private.pair_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'s1_session_id',
  repeat('a1', 32), 'display-alpha-01', '91333333-3333-4333-8333-333333333334'::uuid
) \gset p1r_

select is(:'p1r_is_new'::boolean, false, 'replaying the pair idempotency key returns the existing pairing');

-- Control: read-only pointers into the pinned approved manifest version.
select * from graftvision_private.control_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'s1_session_id',
  '{"slide_index":1,"manifest_item_display_order":0}'::jsonb, '91444444-4444-4444-8444-444444444444'::uuid
) \gset c1_

select is(:'c1_sequence_number'::bigint, 3::bigint, 'control appends the next monotonic sequence number');
select ok(
  (select payload->>'slide_index' = '1' and (payload->>'approved_content_only') = 'true'
   from public.presentation_session_event
   where presentation_session_id = :'s1_session_id' and sequence_number = 3),
  'control payload is preserved in the outbox event'
);

select throws_like(
  format($sql$select graftvision_private.control_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, '{"slide_index":2,"suggested_line":"ai guess"}'::jsonb, '91444444-4444-4444-8444-444444444445'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_CONTROL_INVALID%', 'control payload with unknown keys is rejected'
);
select throws_like(
  format($sql$select graftvision_private.control_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, '{"manifest_item_display_order":7}'::jsonb, '91444444-4444-4444-8444-444444444446'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_CONTROL_INVALID%', 'control pointer outside the approved manifest is rejected'
);

select * from graftvision_private.control_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'s1_session_id',
  '{"slide_index":1,"manifest_item_display_order":0}'::jsonb, '91444444-4444-4444-8444-444444444444'::uuid
) \gset c1r_

select is(:'c1r_is_new'::boolean, false, 'replaying the control idempotency key returns the existing event');
select is(:'c1r_sequence_number'::bigint, 3::bigint, 'control replay preserves the original sequence number');

-- Acknowledge: monotonic, bounded consumption progress for the outbox.
select * from graftvision_private.acknowledge_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'s1_session_id',
  3::bigint, '91555555-5555-4555-8555-555555555555'::uuid
) \gset a1_

select is(:'a1_acknowledged_sequence'::bigint, 3::bigint, 'display acknowledges consumption through sequence 3');

select throws_like(
  format($sql$select graftvision_private.acknowledge_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, 2::bigint, '91555555-5555-4555-8555-555555555556'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_SEQUENCE_INVALID%', 'stale acknowledgement is rejected'
);
select throws_like(
  format($sql$select graftvision_private.acknowledge_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, 99::bigint, '91555555-5555-4555-8555-555555555557'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_SEQUENCE_INVALID%', 'acknowledgement beyond the last sequence is rejected'
);

select ok(
  (select count(*) = max(sequence_number)
   from public.presentation_session_event where presentation_session_id = :'s1_session_id'),
  'session event sequence numbers stay dense and monotonic'
);

-- Cross-session token replay: session one's token cannot pair session two.
select * from graftvision_private.create_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'m2_manifest_id',
  'Room 4 display', repeat('d4', 32), '91222222-2222-4222-8222-222222222228'::uuid
) \gset s2_

select is(:'s2_status', 'created', 'a second manifest gets its own session');

select throws_like(
  format($sql$select graftvision_private.pair_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, repeat('a1', 32), null, '91333333-3333-4333-8333-333333333335'::uuid)$sql$, :'doctor_session', :'s2_session_id'),
  '%PRESENTATION_PAIRING_DENIED%', 'one session token cannot pair another session'
);
select throws_like(
  format($sql$select graftvision_private.control_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, '{"slide_index":0}'::jsonb, '91444444-4444-4444-8444-444444444447'::uuid)$sql$, :'doctor_session', :'s2_session_id'),
  '%PRESENTATION_SESSION_NOT_ACTIVE%', 'control on an unpaired session is rejected'
);

-- Expired sessions refuse new control; the TTL is rule-driven.
select set_config('graftvision.consultation_controlled', 'on', true);
update public.presentation_session set expires_at = clock_timestamp() - interval '1 minute' where id = :'s1_session_id';
select set_config('graftvision.consultation_controlled', 'off', true);
select throws_like(
  format($sql$select graftvision_private.control_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, '{"slide_index":2}'::jsonb, '91444444-4444-4444-8444-444444444448'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_SESSION_EXPIRED%', 'control on a TTL-expired session is rejected'
);
select set_config('graftvision.consultation_controlled', 'on', true);
update public.presentation_session set expires_at = clock_timestamp() + interval '1 hour' where id = :'s1_session_id';
select set_config('graftvision.consultation_controlled', 'off', true);

-- Revocation: mandatory reason, immediate, terminal, audited.
select throws_like(
  format($sql$select graftvision_private.revoke_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, '', '91666666-6666-4666-8666-666666666666'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_REVOKE_REASON_REQUIRED%', 'revocation without a reason is rejected'
);

select * from graftvision_private.revoke_presentation_session(
  :'doctor_session', '82222222-2222-4222-8222-222222222222', :'s1_session_id',
  'Display no longer needed for the consultation', '91666666-6666-4666-8666-666666666667'::uuid
) \gset r1_

select is(:'r1_status', 'revoked', 'doctor can revoke the session with a mandatory reason');
select is(
  (select metadata->>'reason' from public.audit_event where resource_id = :'s1_session_id' and action = 'presentation.session_revoked'),
  'Display no longer needed for the consultation',
  'revocation records the mandatory reason in the audit trail'
);

select throws_like(
  format($sql$select graftvision_private.control_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, '{"slide_index":3}'::jsonb, '91444444-4444-4444-8444-444444444449'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_SESSION_NOT_ACTIVE%', 'control on a revoked session is rejected'
);
select throws_like(
  format($sql$select graftvision_private.pair_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, repeat('a1', 32), null, '91333333-3333-4333-8333-333333333336'::uuid)$sql$, :'doctor_session', :'s1_session_id'),
  '%PRESENTATION_SESSION_NOT_ACTIVE%', 'pairing a revoked session is rejected'
);

-- Expiry sweep: doctor-triggered, rule-driven, per-session audited.
select set_config('graftvision.consultation_controlled', 'on', true);
update public.presentation_session set expires_at = clock_timestamp() - interval '1 minute' where id = :'s2_session_id';
select set_config('graftvision.consultation_controlled', 'off', true);

select expired_count from graftvision_private.expire_presentation_sessions(:'doctor_session', '82222222-2222-4222-8222-222222222222') \gset exp_

select is(:'exp_expired_count'::integer, 1, 'expiry sweep transitions the due session');
select is(
  (select status from public.presentation_session where id = :'s2_session_id'),
  'expired',
  'swept session reaches the expired terminal status'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'s2_session_id' and action = 'presentation.session_expired'),
  1,
  'session expiry is audited'
);
select throws_like(
  format($sql$select graftvision_private.pair_presentation_session(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, repeat('d4', 32), null, '91333333-3333-4333-8333-333333333337'::uuid)$sql$, :'doctor_session', :'s2_session_id'),
  '%PRESENTATION_SESSION_NOT_ACTIVE%', 'pairing an expired session is rejected'
);

select * from finish();

rollback;
