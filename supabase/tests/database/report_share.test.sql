-- REPORT-004 share tests: eligibility, hashed expiring tokens, bounded
-- downloads, revoke, expiry, supersede kill-switch, rate limiting, and
-- audit. Synthetic fixtures only; all changes are rolled back.

begin;

select plan(71);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'report_share', 'report share table exists');
select has_table('public', 'report_share_event', 'report share event table exists');
select has_table('public', 'report_share_attempt', 'report share attempt table exists');
select has_function(
  'graftvision_private', 'create_report_share',
  array['uuid', 'uuid', 'uuid', 'text', 'integer', 'integer', 'text', 'uuid'],
  'controlled share create function exists'
);
select has_function(
  'graftvision_private', 'redeem_report_share',
  array['text'],
  'controlled share redeem function exists'
);
select has_function(
  'graftvision_private', 'revoke_report_share',
  array['uuid', 'uuid', 'uuid', 'text'],
  'controlled share revoke function exists'
);
select has_function(
  'graftvision_private', 'read_report_share',
  array['uuid', 'uuid', 'uuid'],
  'controlled share read function exists'
);
select has_function(
  'graftvision_private', 'report_share_rule',
  array[]::text[],
  'share rule loader function exists'
);

select col_not_null('public', 'report_share', 'token_sha256', 'share token hash is required');
select col_not_null('public', 'report_share', 'expires_at', 'share expiry is required');
select col_not_null('public', 'report_share', 'recipient_label', 'share recipient label is required');

select policies_are('public', 'report_share', array[]::name[], 'ordinary share access is denied');
select policies_are('public', 'report_share_event', array[]::name[], 'ordinary share event access is denied');
select policies_are('public', 'report_share_attempt', array[]::name[], 'ordinary share attempt access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.create_report_share(uuid,uuid,uuid,text,integer,integer,text,uuid)'::regprocedure) like '%REPORT_SHARE_RULE_UNAVAILABLE%'),
  'share create fails closed without the share rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_report_share(uuid,uuid,uuid,text,integer,integer,text,uuid)'::regprocedure) like '%REPORT_SHARE_NOT_ELIGIBLE%'),
  'share create enforces patient_safe approved eligibility'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_report_share(uuid,uuid,uuid,text,integer,integer,text,uuid)'::regprocedure) like '%REPORT_SHARE_LIMIT_REACHED%'),
  'share create enforces the active-share cap'
);
select ok(
  (select pg_get_functiondef('graftvision_private.redeem_report_share(text)'::regprocedure) like '%REPORT_SHARE_SUPERSEDED%'),
  'redeem re-checks approval and kills superseded links'
);
select ok(
  (select pg_get_functiondef('graftvision_private.redeem_report_share(text)'::regprocedure) like '%REPORT_SHARE_RATE_LIMITED%'),
  'redeem is rate limited'
);
select ok(
  (select pg_get_functiondef('graftvision_private.revoke_report_share(uuid,uuid,uuid,text)'::regprocedure) like '%REPORT_SHARE_REVOKE_REASON_REQUIRED%'),
  'revoke requires a reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_report_share_immutable()'::regprocedure) like '%REPORT_SHARE_IMMUTABLE%'),
  'shares are immutable outside controlled functions'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_report_share_event_immutable()'::regprocedure) like '%REPORT_SHARE_EVENT_IMMUTABLE%'),
  'share events are immutable'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.share_created')),
  'report.share_created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.share_downloaded')),
  'report.share_downloaded is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.share_revoked')),
  'report.share_revoked is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_share')),
  'report_share is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_share_event')),
  'report_share_event is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.created')),
  'sibling report.created audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_version')),
  'sibling report_version audit resource type is preserved in the catalog'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('86111111-1111-4111-8111-111111111111', 'share-doctor@example.test'),
  ('86222222-2222-4222-8222-222222222222', 'share-assistant@example.test'),
  ('86333333-3333-4333-8333-333333333333', 'share-owner@example.test'),
  ('86444444-4444-4444-8444-444444444444', 'share-beta-doctor@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('86111111-0000-4000-8000-000000000001', 'share-alpha', 'Share Alpha', 'active', 'Asia/Karachi'),
  ('86111111-0000-4000-8000-000000000002', 'share-beta', 'Share Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('86111111-1111-4111-8111-111111111111', 'share-doctor@example.test', 'active'),
  ('86222222-2222-4222-8222-222222222222', 'share-assistant@example.test', 'active'),
  ('86333333-3333-4333-8333-333333333333', 'share-owner@example.test', 'active'),
  ('86444444-4444-4444-8444-444444444444', 'share-beta-doctor@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('86333333-3333-4333-8333-333333333333', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('86333333-1000-4000-8000-000000000001', '86111111-0000-4000-8000-000000000001', '86111111-1111-4111-8111-111111111111', 'active'),
  ('86333333-2000-4000-8000-000000000001', '86111111-0000-4000-8000-000000000001', '86222222-2222-4222-8222-222222222222', 'active'),
  ('86333333-3000-4000-8000-000000000001', '86111111-0000-4000-8000-000000000002', '86444444-4444-4444-8444-444444444444', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('86333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('86333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT'),
  ('86333333-3000-4000-8000-000000000001', 'DOCTOR');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('86111111-0000-4000-8000-000000000003', '86111111-0000-4000-8000-000000000001', '86111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year'),
  ('86111111-0000-4000-8000-000000000004', '86111111-0000-4000-8000-000000000002', '86444444-4444-4444-8444-444444444444', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('86111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '86111111-1111-4111-8111-111111111111', 1),
  ('86111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '86111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('86111111-2222-4222-8222-222222222222', '86111111-0000-4000-8000-000000000001', 'GV-003001', 'active', 'MANUAL_REGISTRATION', '86111111-1111-4111-8111-111111111111', '86111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('86111111-3333-4333-8333-333333333333', '86111111-0000-4000-8000-000000000001', '86111111-2222-4222-8222-222222222222', 'in_progress', '86111111-1111-4111-8111-111111111111', '86111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values
  ('86111111-0000-4000-8000-000000000001', '86111111-3333-4333-8333-333333333333', '86111111-1111-4111-8111-111111111111', '86111111-1111-4111-8111-111111111111', '86111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, approval_status, requested_by_platform_user_id,
  decided_by_platform_user_id, decided_at, decision_reason, idempotency_key
) values
  ('86111111-9111-4111-8111-111111111111', '86111111-0000-4000-8000-000000000001', '86111111-2222-4222-8222-222222222222',
   'measurement_version', '86111111-9111-4111-8111-111111111101', '86111111-9111-4111-8111-111111111102',
   1, 'approved', '86111111-1111-4111-8111-111111111111', '86111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for share fixture', '96111111-9111-4111-8111-111111111121');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('86111111-1111-4111-8111-111111111111', 'clinic', '86111111-0000-4000-8000-000000000001', '86111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'share-test', null) doctor_session \gset
select graftvision_private.create_application_session('86222222-2222-4222-8222-222222222222', 'clinic', '86111111-0000-4000-8000-000000000001', '86222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'share-test', null) assistant_session \gset
select graftvision_private.create_application_session('86333333-3333-4333-8333-333333333333', 'platform', null, '86333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'share-platform', null) platform_session \gset
select graftvision_private.create_application_session('86444444-4444-4444-8444-444444444444', 'clinic', '86111111-0000-4000-8000-000000000002', '86444444-4444-4444-8444-444444444445', clock_timestamp() + interval '1 hour', 'share-test', null) beta_doctor_session \gset

-- ---------------------------------------------------------------------------
-- Behaviour: fail closed, eligibility, lifecycle, rate limit
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('86333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '86333333-3333-4333-8333-333333333333', 'report-disclosure-v1',
    '{"description":"Report disclosure and status policy v1 (REPORT-001).","resource_types":["graft_plan_version","measurement_version","hairline_design_version"],"material_fields":["disclosure_class","status"],"disclosure_classes":["internal","patient_safe"],"disclosure_class_immutable":true,"status_transitions":{"draft":["approved","superseded"],"approved":["superseded"],"superseded":[]},"approval_reason_required":true,"supersede_reason_required":true,"sources_require_approved":true}'::jsonb,
    '96111111-1111-4111-8111-111111111112'
  )),
  1, 'platform owner registers report-disclosure-v1'
);

select graftvision_private.set_test_tenant_context('86111111-1111-4111-8111-111111111111', '86111111-0000-4000-8000-000000000001');

-- A patient_safe report and an internal report, both approved; plus a draft.
select * from graftvision_private.create_report(
  :'doctor_session', '86111111-1111-4111-8111-111111111111',
  '86111111-3333-4333-8333-333333333333', 'Alpha share report', 'patient_safe',
  '[{"approval_id":"86111111-9111-4111-8111-111111111111"}]'::jsonb,
  '96111111-1111-4111-8111-111111111101'::uuid
) \gset ps_

select * from graftvision_private.create_report(
  :'doctor_session', '86111111-1111-4111-8111-111111111111',
  '86111111-3333-4333-8333-333333333333', 'Alpha internal report', 'internal',
  '[{"approval_id":"86111111-9111-4111-8111-111111111111"}]'::jsonb,
  '96111111-1111-4111-8111-111111111102'::uuid
) \gset in_

select * from graftvision_private.create_report(
  :'doctor_session', '86111111-1111-4111-8111-111111111111',
  '86111111-3333-4333-8333-333333333333', 'Alpha draft report', 'patient_safe',
  '[{"approval_id":"86111111-9111-4111-8111-111111111111"}]'::jsonb,
  '96111111-1111-4111-8111-111111111103'::uuid
) \gset dr_

select * from graftvision_private.approve_report(
  :'doctor_session', '86111111-1111-4111-8111-111111111111',
  :'ps_report_id', 'Clinically reviewed and approved.', '96111111-1111-4111-8111-111111111111'::uuid
) \gset ap_

select * from graftvision_private.approve_report(
  :'doctor_session', '86111111-1111-4111-8111-111111111111',
  :'in_report_id', 'Internal review complete.', '96111111-1111-4111-8111-111111111112'::uuid
) \gset ai_

-- The share rule is not registered yet: creation fails closed.
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '86111111-1111-4111-8111-111111111111', %L::uuid, 'Patient handoff', 24, 3, '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef', '96111111-1111-4111-8111-111111111131'::uuid)$sql$, :'doctor_session', :'ps_report_id'),
  '%REPORT_SHARE_RULE_UNAVAILABLE%', 'share create fails closed without the share rule'
);

select graftvision_private.set_test_tenant_context('86333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '86333333-3333-4333-8333-333333333333', 'report-share-v1',
    '{"description":"Report share policy v1 (REPORT-004).","resource_types":["report"],"material_fields":["share"],"max_link_ttl_hours":72,"max_downloads_per_share":3,"max_active_shares_per_report":2,"max_redeem_attempts_per_hour":5,"recipient_label_max_length":120}'::jsonb,
    '96111111-1111-4111-8111-111111111114'
  )),
  1, 'platform owner registers report-share-v1'
);

select graftvision_private.set_test_tenant_context('86111111-1111-4111-8111-111111111111', '86111111-0000-4000-8000-000000000001');

-- Internal and draft reports are never shareable.
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '86111111-1111-4111-8111-111111111111', %L::uuid, 'Patient handoff', 24, 3, '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef', '96111111-1111-4111-8111-111111111132'::uuid)$sql$, :'doctor_session', :'in_report_id'),
  '%REPORT_SHARE_NOT_ELIGIBLE%', 'internal reports can never be shared'
);
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '86111111-1111-4111-8111-111111111111', %L::uuid, 'Patient handoff', 24, 3, '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef', '96111111-1111-4111-8111-111111111133'::uuid)$sql$, :'doctor_session', :'dr_report_id'),
  '%REPORT_SHARE_NOT_ELIGIBLE%', 'draft reports cannot be shared'
);

-- Non-doctors cannot create shares.
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '86222222-2222-4222-8222-222222222222', %L::uuid, 'Patient handoff', 24, 3, '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef', '96111111-1111-4111-8111-111111111134'::uuid)$sql$, :'assistant_session', :'ps_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'assistants cannot create shares'
);

-- Happy path: doctor creates a share.
select * from graftvision_private.create_report_share(
  :'doctor_session', '86111111-1111-4111-8111-111111111111', :'ps_report_id',
  'Patient handoff', 24, 3,
  '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
  '96111111-1111-4111-8111-111111111135'::uuid
) \gset sh_

select ok(:'sh_is_new'::boolean, 'share creation reports is_new');
select is(
  (select token_sha256 from public.report_share where id = :'sh_share_id'::uuid),
  encode(extensions.digest('0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef', 'sha256'), 'hex'),
  'only the token hash is stored, never the plaintext'
);

-- Redemption resolves to the pinned approved version and counts down.
select * from graftvision_private.redeem_report_share(
  '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
) \gset rd1_
select is(:'rd1_downloads_remaining'::integer, 2, 'first redeem leaves two downloads');
select is(:'rd1_report_id'::uuid, :'ps_report_id'::uuid, 'redeem resolves to the shared report');

select * from graftvision_private.redeem_report_share(
  '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
) \gset rd2_
select is(:'rd2_downloads_remaining'::integer, 1, 'second redeem leaves one download');

-- Idempotent replay returns the same share without re-issuing a token.
select * from graftvision_private.create_report_share(
  :'doctor_session', '86111111-1111-4111-8111-111111111111', :'ps_report_id',
  'Patient handoff', 24, 3,
  '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
  '96111111-1111-4111-8111-111111111135'::uuid
) \gset rp_
select ok(not :'rp_is_new'::boolean, 'replay does not create a new share');
select is(:'rp_share_id'::uuid, :'sh_share_id'::uuid, 'replay returns the same share');

-- The payload hash covers the logical request only: replaying the same
-- idempotency key with a different per-attempt token hash returns the
-- existing share instead of a mismatch.
select * from graftvision_private.create_report_share(
  :'doctor_session', '86111111-1111-4111-8111-111111111111', :'ps_report_id',
  'Patient handoff', 24, 3,
  '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef',
  '96111111-1111-4111-8111-111111111135'::uuid
) \gset rp2_
select ok(not :'rp2_is_new'::boolean, 'replay with a different token hash does not create a new share');
select is(:'rp2_share_id'::uuid, :'sh_share_id'::uuid, 'replay with a different token hash returns the same share');

-- A changed logical payload on the same key still mismatches.
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '86111111-1111-4111-8111-111111111111', %L::uuid, 'Different recipient', 24, 3, '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef', '96111111-1111-4111-8111-111111111135'::uuid)$sql$, :'doctor_session', :'ps_report_id'),
  '%REPORT_SHARE_IDEMPOTENCY_MISMATCH%', 'replay with a different recipient label mismatches'
);

-- Third redeem exhausts the share.
select * from graftvision_private.redeem_report_share(
  '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
) \gset rd3_
select is(:'rd3_downloads_remaining'::integer, 0, 'third redeem exhausts downloads');
select throws_like(
  $sql$select graftvision_private.redeem_report_share('0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef')$sql$,
  '%REPORT_SHARE_DOWNLOADS_EXHAUSTED%', 'redeem beyond max downloads is rejected'
);

-- Unknown tokens are rejected.
select throws_like(
  $sql$select graftvision_private.redeem_report_share('ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'unknown tokens are rejected'
);

-- Rate limit: five attempts per token per hour.
select throws_like(
  $sql$select graftvision_private.redeem_report_share('eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'rate probe attempt 1'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'rate probe attempt 2'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'rate probe attempt 3'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'rate probe attempt 4'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'rate probe attempt 5'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee')$sql$,
  '%REPORT_SHARE_RATE_LIMITED%', 'sixth attempt within the hour is rate limited'
);

-- Revocation: reason required, doctor-only, kills the link.
select throws_like(
  format($sql$select graftvision_private.revoke_report_share(%L::uuid, '86111111-1111-4111-8111-111111111111', %L::uuid, '')$sql$, :'doctor_session', :'sh_share_id'),
  '%REPORT_SHARE_REVOKE_REASON_REQUIRED%', 'revoke without a reason is rejected'
);
select throws_like(
  format($sql$select graftvision_private.revoke_report_share(%L::uuid, '86222222-2222-4222-8222-222222222222', %L::uuid, 'No longer needed')$sql$, :'assistant_session', :'sh_share_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'assistants cannot revoke shares'
);
select * from graftvision_private.revoke_report_share(
  :'doctor_session', '86111111-1111-4111-8111-111111111111', :'sh_share_id',
  'Patient requested link removal.'
) \gset rv_
select ok(:'rv_is_new'::boolean, 'revocation reports is_new');
select is(:'rv_status', 'revoked', 'share is revoked');
select throws_like(
  $sql$select graftvision_private.redeem_report_share('0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef')$sql$,
  '%REPORT_SHARE_REVOKED%', 'revoked links never resolve again'
);

-- Expiry: force the clock past the link, then redeem.
select * from graftvision_private.create_report_share(
  :'doctor_session', '86111111-1111-4111-8111-111111111111', :'ps_report_id',
  'Second handoff', 24, 3,
  'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  '96111111-1111-4111-8111-111111111136'::uuid
) \gset ex_
select set_config('graftvision.report_share_controlled', 'on', true);
update public.report_share set expires_at = clock_timestamp() - interval '1 minute'
where id = :'ex_share_id'::uuid;
select set_config('graftvision.report_share_controlled', 'off', true);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')$sql$,
  '%REPORT_SHARE_EXPIRED%', 'expired links never resolve again'
);
select is(
  (select status from public.report_share where id = :'ex_share_id'::uuid),
  'expired', 'expiry flips the share to expired'
);
select ok(
  (select count(*)::integer from public.audit_event
    where action = 'report.share_expired' and resource_id = :'ex_share_id'::uuid) >= 1,
  'share expiry is audited'
);

-- Active-share cap: two per report in the test rule.
select * from graftvision_private.create_report_share(
  :'doctor_session', '86111111-1111-4111-8111-111111111111', :'ps_report_id',
  'Third handoff', 24, 3,
  'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  '96111111-1111-4111-8111-111111111137'::uuid
) \gset cap_
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '86111111-1111-4111-8111-111111111111', %L::uuid, 'Fourth handoff', 24, 3, 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc', '96111111-1111-4111-8111-111111111138'::uuid)$sql$, :'doctor_session', :'ps_report_id'),
  '%REPORT_SHARE_LIMIT_REACHED%', 'active share cap is enforced'
);

-- Supersession kills live links.
select * from graftvision_private.create_report_share(
  :'doctor_session', '86111111-1111-4111-8111-111111111111', :'ps_report_id',
  'Supersede probe', 24, 3,
  'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd',
  '96111111-1111-4111-8111-111111111139'::uuid
) \gset sp_
select * from graftvision_private.supersede_report(
  :'doctor_session', '86111111-1111-4111-8111-111111111111',
  :'ps_report_id', 'Corrected measurements issued.', '96111111-1111-4111-8111-111111111141'::uuid
) \gset su_
select throws_like(
  $sql$select graftvision_private.redeem_report_share('dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd')$sql$,
  '%REPORT_SHARE_SUPERSEDED%', 'supersession kills live share links'
);
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '86111111-1111-4111-8111-111111111111', %L::uuid, 'After supersede', 24, 3, 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd', '96111111-1111-4111-8111-111111111142'::uuid)$sql$, :'doctor_session', :'ps_report_id'),
  '%REPORT_SHARE_NOT_ELIGIBLE%', 'superseded reports cannot be shared'
);

-- Foreign-clinic isolation: beta doctors cannot read or revoke alpha shares.
select throws_like(
  format($sql$select graftvision_private.read_report_share(%L::uuid, '86444444-4444-4444-8444-444444444444', %L::uuid)$sql$, :'beta_doctor_session', :'sp_share_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'foreign clinic doctors cannot read shares'
);
select throws_like(
  format($sql$select graftvision_private.revoke_report_share(%L::uuid, '86444444-4444-4444-8444-444444444444', %L::uuid, 'Foreign revoke')$sql$, :'beta_doctor_session', :'sp_share_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'foreign clinic doctors cannot revoke shares'
);

-- Audit trail records the lifecycle.
select ok(
  (select count(*)::integer from public.audit_event
    where action = 'report.share_created' and resource_id = :'sh_share_id'::uuid) >= 1,
  'share creation is audited'
);
select ok(
  (select count(*)::integer from public.audit_event
    where action = 'report.share_downloaded' and resource_id = :'sh_share_id'::uuid) >= 1,
  'share downloads are audited'
);
select ok(
  (select count(*)::integer from public.audit_event
    where action = 'report.share_revoked' and resource_id = :'sh_share_id'::uuid) >= 1,
  'share revocation is audited'
);
select is(
  (select count(*)::integer from public.report_share_event where share_id = :'sh_share_id'::uuid),
  5, 'share events record created, three downloads, and revocation'
);

select * from finish();
rollback;
