-- REPORT-001 internal and patient-safe report/version domain tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(75);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'report', 'report table exists');
select has_table('public', 'report_version', 'report version table exists');
select has_table('public', 'report_idempotency', 'report idempotency table exists');
select has_table('public', 'clinic_report_counter', 'clinic report counter table exists');

select has_function(
  'graftvision_private', 'create_report',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'jsonb', 'uuid'],
  'controlled report create function exists'
);
select has_function(
  'graftvision_private', 'save_report_version',
  array['uuid', 'uuid', 'uuid', 'text', 'jsonb', 'integer', 'uuid'],
  'controlled report version save function exists'
);
select has_function(
  'graftvision_private', 'approve_report',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled report approve function exists'
);
select has_function(
  'graftvision_private', 'supersede_report',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled report supersede function exists'
);
select has_function(
  'graftvision_private', 'assert_report_doctor_authority',
  array['uuid', 'uuid'],
  'report Doctor authority assertion function exists'
);
select has_function(
  'graftvision_private', 'report_disclosure_rule',
  array[]::text[],
  'report disclosure rule loader function exists'
);

select col_not_null('public', 'report', 'clinic_id', 'report is tenant bound');
select col_not_null('public', 'report_version', 'sources_snapshot', 'report version sources snapshot is required');

select policies_are('public', 'report', array[]::name[], 'ordinary report access is denied');
select policies_are('public', 'report_version', array[]::name[], 'ordinary report version access is denied');
select policies_are('public', 'report_idempotency', array[]::name[], 'ordinary report idempotency access is denied');
select policies_are('public', 'clinic_report_counter', array[]::name[], 'ordinary report counter access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.create_report(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%REPORT_NOT_DOCTOR_AUTHORIZED%'),
  'create asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_report(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%report.created%'),
  'create writes the report audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_report(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%report.version_created%'),
  'create writes the report version audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_report(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%report.approved%'),
  'approve writes the report approval audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.supersede_report(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%report.superseded%'),
  'supersede writes the report supersession audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_report(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%REPORT_DISCLOSURE_CLASS_INVALID%'),
  'create validates the disclosure class against the clinical rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.report_disclosure_rule()'::regprocedure) like '%REPORT_RULE_UNAVAILABLE%'),
  'rule loader fails closed without an effective rule'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.created')),
  'report.created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.version_created')),
  'report.version_created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.approved')),
  'report.approved is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.superseded')),
  'report.superseded is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report')),
  'report is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_version')),
  'report_version is a registered audit resource type'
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
  (select graftvision_private.is_valid_audit_resource_type('presentation_manifest')),
  'sibling PRESENT-001 audit resource type is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('graft_plan_version')),
  'sibling GRAFT-001 audit resource type is preserved in the catalog'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_report_version(uuid,uuid,uuid,text,jsonb,integer,uuid)'::regprocedure) not like '%disclosure_class%'),
  'version saves never touch the disclosure class'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('81111111-1111-4111-8111-111111111111', 'report-doctor@example.test'),
  ('82222222-2222-4222-8222-222222222222', 'report-assistant@example.test'),
  ('83333333-3333-4333-8333-333333333333', 'report-owner@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('81111111-0000-4000-8000-000000000001', 'report-alpha', 'Report Alpha', 'active', 'Asia/Karachi'),
  ('81111111-0000-4000-8000-000000000002', 'report-beta', 'Report Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('81111111-1111-4111-8111-111111111111', 'report-doctor@example.test', 'active'),
  ('82222222-2222-4222-8222-222222222222', 'report-assistant@example.test', 'active'),
  ('83333333-3333-4333-8333-333333333333', 'report-owner@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('83333333-3333-4333-8333-333333333333', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('83333333-1000-4000-8000-000000000001', '81111111-0000-4000-8000-000000000001', '81111111-1111-4111-8111-111111111111', 'active'),
  ('83333333-2000-4000-8000-000000000001', '81111111-0000-4000-8000-000000000001', '82222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('83333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('83333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('81111111-0000-4000-8000-000000000003', '81111111-0000-4000-8000-000000000001', '81111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('81111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '81111111-1111-4111-8111-111111111111', 1),
  ('81111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '81111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('81111111-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111'),
  ('81111111-2222-4222-8222-222222222223', '81111111-0000-4000-8000-000000000001', 'GV-000002', 'active', 'MANUAL_REGISTRATION', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111'),
  ('81111111-2222-4222-8222-222222222224', '81111111-0000-4000-8000-000000000002', 'GV-000003', 'active', 'MANUAL_REGISTRATION', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('81111111-3333-4333-8333-333333333333', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', 'in_progress', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', 1),
  ('81111111-3333-4333-8333-333333333334', '81111111-0000-4000-8000-000000000002', '81111111-2222-4222-8222-222222222224', 'in_progress', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('81111111-0000-4000-8000-000000000001', '81111111-3333-4333-8333-333333333333', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

-- Approval fixtures: reports reference already-approved clinical records.
-- Inserted through the controlled scan flag; this test does not exercise
-- the approval domain itself.
select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, approval_status, requested_by_platform_user_id,
  decided_by_platform_user_id, decided_at, decision_reason, idempotency_key
) values
  ('81111111-9111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222',
   'measurement_version', '81111111-9111-4111-8111-111111111101', '81111111-9111-4111-8111-111111111102',
   1, 'approved', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for report fixture', '91111111-9111-4111-8111-111111111121'),
  ('81111111-9111-4111-8111-111111111112', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222',
   'hairline_design_version', '81111111-9111-4111-8111-111111111103', '81111111-9111-4111-8111-111111111104',
   1, 'approved', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for report fixture', '91111111-9111-4111-8111-111111111122'),
  ('81111111-9111-4111-8111-111111111113', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222',
   'graft_plan_version', '81111111-9111-4111-8111-111111111105', '81111111-9111-4111-8111-111111111106',
   2, 'approved', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for report fixture', '91111111-9111-4111-8111-111111111123'),
  ('81111111-9111-4111-8111-111111111114', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222',
   'measurement_version', '81111111-9111-4111-8111-111111111107', '81111111-9111-4111-8111-111111111108',
   1, 'submitted', '81111111-1111-4111-8111-111111111111', null, null,
   null, '91111111-9111-4111-8111-111111111124'),
  ('81111111-9111-4111-8111-111111111115', '81111111-0000-4000-8000-000000000002', '81111111-2222-4222-8222-222222222224',
   'measurement_version', '81111111-9111-4111-8111-111111111109', '81111111-9111-4111-8111-111111111110',
   1, 'approved', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for report fixture', '91111111-9111-4111-8111-111111111125'),
  ('81111111-9111-4111-8111-111111111116', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222223',
   'measurement_version', '81111111-9111-4111-8111-111111111111', '81111111-9111-4111-8111-111111111112',
   1, 'approved', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for report fixture', '91111111-9111-4111-8111-111111111126');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('81111111-1111-4111-8111-111111111111', 'clinic', '81111111-0000-4000-8000-000000000001', '81111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'report-test', null) doctor_session \gset
select graftvision_private.create_application_session('82222222-2222-4222-8222-222222222222', 'clinic', '81111111-0000-4000-8000-000000000001', '82222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'report-test', null) assistant_session \gset
select graftvision_private.create_application_session('83333333-3333-4333-8333-333333333333', 'platform', null, '83333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'report-platform', null) platform_session \gset

-- ---------------------------------------------------------------------------
-- The disclosure/status rule must exist before any report write.
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Alpha internal report', 'internal', '[{"approval_id":"81111111-9111-4111-8111-111111111111"}]'::jsonb, '91111111-1111-4111-8111-111111111101'::uuid)$sql$, :'doctor_session'),
  '%REPORT_RULE_UNAVAILABLE%', 'report writes fail closed without the registered disclosure rule'
);

-- The platform owner registers report-disclosure-v1 through the
-- clinical-rule registry; the report domain consults it from here on.
select graftvision_private.set_test_tenant_context('83333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '83333333-3333-4333-8333-333333333333', 'report-disclosure-v1',
    '{"description":"Report disclosure and status policy v1 (REPORT-001).","resource_types":["graft_plan_version","measurement_version","hairline_design_version"],"material_fields":["disclosure_class","status"],"disclosure_classes":["internal","patient_safe"],"disclosure_class_immutable":true,"status_transitions":{"draft":["approved","superseded"],"approved":["superseded"],"superseded":[]},"approval_reason_required":true,"supersede_reason_required":true,"sources_require_approved":true}'::jsonb,
    '93111111-1111-4111-8111-111111111111'
  )),
  1, 'platform owner registers report-disclosure-v1'
);
select is(
  (select count(*)::integer from public.clinical_rule where rule_key = 'report-disclosure-v1' and effective_to is null),
  1,
  'exactly one effective report disclosure rule version exists'
);

select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------

select * from graftvision_private.create_report(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  '81111111-3333-4333-8333-333333333333', 'Alpha internal report', 'internal',
  '[{"approval_id":"81111111-9111-4111-8111-111111111111"},{"approval_id":"81111111-9111-4111-8111-111111111112"}]'::jsonb,
  '91111111-1111-4111-8111-111111111111'::uuid
) \gset r1_

select is(:'r1_is_new'::boolean, true, 'doctor can create an internal report');
select is(:'r1_version_number'::integer, 1, 'the first report version is numbered 1');
select matches(:'r1_report_number'::text, '^GV-RPT-[0-9]{6}$', 'report numbers are tenant-scoped human-readable identifiers');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'r1_report_id' and action = 'report.created'),
  1,
  'report creation is audited'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'r1_version_id' and action = 'report.version_created'),
  1,
  'report version creation is audited'
);
select ok(
  (select (sources_snapshot->0->>'approval_id') = '81111111-9111-4111-8111-111111111111'
      and (sources_snapshot->0->>'resource_type') = 'measurement_version'
      and (sources_snapshot->0->>'source_revision') = '1'
      and (sources_snapshot->0->>'decided_by_platform_user_id') = '81111111-1111-4111-8111-111111111111'
      and (sources_snapshot->1->>'resource_type') = 'hairline_design_version'
   from public.report_version where id = :'r1_version_id'),
  'the sources snapshot pins the exact approved records'
);
select is(
  (select disclosure_class from public.report where id = :'r1_report_id'),
  'internal',
  'the disclosure class is stored on the report'
);

select * from graftvision_private.create_report(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  '81111111-3333-4333-8333-333333333333', 'Alpha patient-safe summary', 'patient_safe',
  '[{"approval_id":"81111111-9111-4111-8111-111111111113"}]'::jsonb,
  '91111111-1111-4111-8111-111111111112'::uuid
) \gset r2_

select is(:'r2_report_number'::text, 'GV-RPT-000002', 'report numbers increment within the clinic');

-- Idempotent replay of the identical create request.
select * from graftvision_private.create_report(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  '81111111-3333-4333-8333-333333333333', 'Alpha internal report', 'internal',
  '[{"approval_id":"81111111-9111-4111-8111-111111111111"},{"approval_id":"81111111-9111-4111-8111-111111111112"}]'::jsonb,
  '91111111-1111-4111-8111-111111111111'::uuid
) \gset r1r_

select is(:'r1r_is_new'::boolean, false, 'replaying the same idempotency key returns the existing report');
select is(:'r1r_report_id'::uuid, :'r1_report_id'::uuid, 'idempotency replay preserves the report identity');

select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Retitled internal report', 'internal', '[{"approval_id":"81111111-9111-4111-8111-111111111111"}]'::jsonb, '91111111-1111-4111-8111-111111111111'::uuid)$sql$, :'doctor_session'),
  '%REPORT_IDEMPOTENCY_MISMATCH%', 'changed replay payload is rejected'
);

-- A new immutable version supersedes the previous one.
select * from graftvision_private.save_report_version(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  :'r1_report_id', 'Alpha internal report v2',
  '[{"approval_id":"81111111-9111-4111-8111-111111111111"},{"approval_id":"81111111-9111-4111-8111-111111111112"},{"approval_id":"81111111-9111-4111-8111-111111111113"}]'::jsonb,
  1,
  '91111111-1111-4111-8111-111111111113'::uuid
) \gset r1v2_

select is(:'r1v2_version_number'::integer, 2, 'doctor can append a new report version');
select is(
  (select supersedes_version_id from public.report_version where id = :'r1v2_version_id'),
  :'r1_version_id'::uuid,
  'the new version supersedes the previous version'
);

-- Version, disclosure, source, and authority guards.
select throws_like(
  format($sql$select graftvision_private.save_report_version(%L::uuid, '81111111-1111-4111-8111-111111111111', %L::uuid, 'Stale version', '[{"approval_id":"81111111-9111-4111-8111-111111111111"}]'::jsonb, 1, '91111111-1111-4111-8111-111111111114'::uuid)$sql$, :'doctor_session', :'r1_report_id'),
  '%REPORT_REVISION_CONFLICT%', 'a stale expected version is rejected'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Secret report', 'clinic_only', '[{"approval_id":"81111111-9111-4111-8111-111111111111"}]'::jsonb, '91111111-1111-4111-8111-111111111115'::uuid)$sql$, :'doctor_session'),
  '%REPORT_DISCLOSURE_CLASS_INVALID%', 'an unknown disclosure class is rejected'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Draft with submitted source', 'internal', '[{"approval_id":"81111111-9111-4111-8111-111111111114"}]'::jsonb, '91111111-1111-4111-8111-111111111116'::uuid)$sql$, :'doctor_session'),
  '%REPORT_SOURCE_UNAPPROVED%', 'an unapproved source is rejected for internal reports'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Shareable with submitted source', 'patient_safe', '[{"approval_id":"81111111-9111-4111-8111-111111111114"}]'::jsonb, '91111111-1111-4111-8111-111111111117'::uuid)$sql$, :'doctor_session'),
  '%REPORT_SOURCE_UNAPPROVED%', 'a patient_safe report may only reference doctor-approved records'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Unknown source report', 'internal', '[{"approval_id":"81111111-9111-4111-8111-999999999999"}]'::jsonb, '91111111-1111-4111-8111-111111111118'::uuid)$sql$, :'doctor_session'),
  '%REPORT_SOURCE_UNKNOWN%', 'an unknown approval is rejected'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Foreign source report', 'internal', '[{"approval_id":"81111111-9111-4111-8111-111111111115"}]'::jsonb, '91111111-1111-4111-8111-111111111119'::uuid)$sql$, :'doctor_session'),
  '%REPORT_SOURCE_FOREIGN%', 'a foreign-clinic source is rejected'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Other patient source report', 'internal', '[{"approval_id":"81111111-9111-4111-8111-111111111116"}]'::jsonb, '91111111-1111-4111-8111-111111111120'::uuid)$sql$, :'doctor_session'),
  '%REPORT_SOURCE_FOREIGN%', 'a foreign-patient source is rejected'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Sourceless report', 'internal', '[]'::jsonb, '91111111-1111-4111-8111-111111111121'::uuid)$sql$, :'doctor_session'),
  '%REPORT_SOURCES_INVALID%', 'an empty sources snapshot is rejected'
);
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', 'Bad source report', 'internal', '[{"approval_id":"not-a-uuid"}]'::jsonb, '91111111-1111-4111-8111-111111111122'::uuid)$sql$, :'doctor_session'),
  '%REPORT_SOURCES_INVALID%', 'a malformed approval id is rejected'
);
select graftvision_private.set_test_tenant_context('82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '82222222-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', 'Assistant report', 'internal', '[{"approval_id":"81111111-9111-4111-8111-111111111111"}]'::jsonb, '91111111-1111-4111-8111-111111111123'::uuid)$sql$, :'assistant_session'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'an assistant cannot create a report'
);

-- Cross-clinic consultation is rejected: the doctor is not verified in the beta clinic.
select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333334', 'Beta report', 'internal', '[{"approval_id":"81111111-9111-4111-8111-111111111115"}]'::jsonb, '91111111-1111-4111-8111-111111111124'::uuid)$sql$, :'doctor_session'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'a cross-clinic consultation create is rejected'
);

-- Status lifecycle: draft -> approved -> superseded, doctor-only with
-- mandatory reasons.
select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '81111111-1111-4111-8111-111111111111', %L::uuid, '', '91111111-1111-4111-8111-111111111125'::uuid)$sql$, :'doctor_session', :'r1_report_id'),
  '%REPORT_REASON_REQUIRED%', 'approval requires a mandatory reason'
);
select graftvision_private.set_test_tenant_context('82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, 'Assistant approval attempt', '91111111-1111-4111-8111-111111111126'::uuid)$sql$, :'assistant_session', :'r1_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'an assistant cannot approve a report'
);
select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001');

select * from graftvision_private.approve_report(
  :'doctor_session', '81111111-1111-4111-8111-111111111111', :'r1_report_id',
  'Clinical content reviewed; safe for the record.',
  '91111111-1111-4111-8111-111111111127'::uuid
) \gset r1a_

select is(:'r1a_status'::text, 'approved', 'a doctor can approve a report with a reason');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'r1_report_id' and action = 'report.approved'),
  1,
  'report approval is audited'
);
select throws_like(
  format($sql$select graftvision_private.save_report_version(%L::uuid, '81111111-1111-4111-8111-111111111111', %L::uuid, 'Post-approval edit', '[{"approval_id":"81111111-9111-4111-8111-111111111111"}]'::jsonb, 2, '91111111-1111-4111-8111-111111111128'::uuid)$sql$, :'doctor_session', :'r1_report_id'),
  '%REPORT_NOT_DRAFT%', 'an approved report is frozen against new versions'
);
select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '81111111-1111-4111-8111-111111111111', %L::uuid, 'Second approval attempt', '91111111-1111-4111-8111-111111111129'::uuid)$sql$, :'doctor_session', :'r1_report_id'),
  '%REPORT_STATUS_TRANSITION_INVALID%', 're-approval is rejected'
);

select * from graftvision_private.supersede_report(
  :'doctor_session', '81111111-1111-4111-8111-111111111111', :'r1_report_id',
  'Superseded by a corrected report.',
  '91111111-1111-4111-8111-111111111130'::uuid
) \gset r1s_

select is(:'r1s_status'::text, 'superseded', 'a doctor can supersede an approved report');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'r1_report_id' and action = 'report.superseded'),
  1,
  'report supersession is audited'
);
select throws_like(
  format($sql$select graftvision_private.supersede_report(%L::uuid, '81111111-1111-4111-8111-111111111111', %L::uuid, 'Second supersession attempt', '91111111-1111-4111-8111-111111111131'::uuid)$sql$, :'doctor_session', :'r1_report_id'),
  '%REPORT_STATUS_TRANSITION_INVALID%', 're-supersession is rejected'
);
select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '81111111-1111-4111-8111-111111111111', %L::uuid, 'Late approval attempt', '91111111-1111-4111-8111-111111111132'::uuid)$sql$, :'doctor_session', :'r1_report_id'),
  '%REPORT_STATUS_TRANSITION_INVALID%', 'a superseded report cannot be approved'
);

-- A draft may be superseded directly (abandoned draft path).
select * from graftvision_private.supersede_report(
  :'doctor_session', '81111111-1111-4111-8111-111111111111', :'r2_report_id',
  'Draft abandoned before approval.',
  '91111111-1111-4111-8111-111111111133'::uuid
) \gset r2s_

select is(:'r2s_status'::text, 'superseded', 'a doctor can supersede a draft report directly');

-- The disclosure class can never change: an internal report can never
-- become patient_safe (or the reverse).
select set_config('graftvision.consultation_controlled', 'on', true);
select throws_ok(
  format($sql$update public.report set disclosure_class = 'patient_safe' where id = %L::uuid$sql$, :'r1_report_id'),
  '22023', 'REPORT_DISCLOSURE_CLASS_IMMUTABLE',
  'an internal report can never become patient_safe'
);
select throws_ok(
  format($sql$update public.report_version set title = 'Tampered' where id = %L::uuid$sql$, :'r1_version_id'),
  '22023', 'REPORT_VERSION_IMMUTABLE',
  'report versions are immutable'
);
select set_config('graftvision.consultation_controlled', 'off', true);

select is(
  (select disclosure_class from public.report where id = :'r1_report_id'),
  'internal',
  'the internal report is still internal after every lifecycle step'
);

select * from finish();

rollback;
