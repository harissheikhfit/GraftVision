-- REPORT-003 PDF job tests: approved-version-only rendering, watermark,
-- deterministic snapshots, worker transitions, failure recovery, and audit.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(84);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'report_pdf_job', 'report pdf job table exists');
select has_table('public', 'report_pdf_job_event', 'report pdf job event table exists');
select has_function(
  'graftvision_private', 'request_report_pdf',
  array['uuid', 'uuid', 'uuid', 'uuid'],
  'controlled pdf request function exists'
);
select has_function(
  'graftvision_private', 'claim_report_pdf_job',
  array['uuid'],
  'controlled pdf claim function exists'
);
select has_function(
  'graftvision_private', 'complete_report_pdf_job',
  array['uuid', 'text', 'text', 'text', 'boolean'],
  'controlled pdf complete function exists'
);
select has_function(
  'graftvision_private', 'fail_report_pdf_job',
  array['uuid', 'text'],
  'controlled pdf fail function exists with the failure code'
);
select has_function(
  'graftvision_private', 'retry_report_pdf_job',
  array['uuid'],
  'controlled pdf retry function exists'
);
select has_function(
  'graftvision_private', 'read_report_pdf_job',
  array['uuid', 'uuid', 'uuid'],
  'controlled pdf read function exists'
);
select has_function(
  'graftvision_private', 'report_pdf_rule',
  array[]::text[],
  'pdf rule loader function exists'
);
select has_function(
  'graftvision_private', 'report_pdf_canonical_snapshot',
  array['uuid'],
  'canonical snapshot function exists'
);

select col_not_null('public', 'report_pdf_job', 'clinic_id', 'pdf jobs are tenant bound');
select col_not_null('public', 'report_pdf_job', 'watermark_lines', 'watermark lines are required');
select col_not_null('public', 'report_pdf_job', 'render_snapshot_sha256', 'snapshot sha is required');

select policies_are('public', 'report_pdf_job', array[]::name[], 'ordinary pdf job access is denied');
select policies_are('public', 'report_pdf_job_event', array[]::name[], 'ordinary pdf job event access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.request_report_pdf(uuid,uuid,uuid,uuid)'::regprocedure) like '%REPORT_NOT_DOCTOR_AUTHORIZED%'),
  'pdf request asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.request_report_pdf(uuid,uuid,uuid,uuid)'::regprocedure) like '%REPORT_PDF_RULE_UNAVAILABLE%'),
  'pdf request fails closed without the pdf rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.request_report_pdf(uuid,uuid,uuid,uuid)'::regprocedure) like '%REPORT_PDF_NOT_APPROVED%'),
  'pdf request requires an approved report'
);
select ok(
  (select pg_get_functiondef('graftvision_private.claim_report_pdf_job(uuid)'::regprocedure) like '%REPORT_PDF_WORKER_DENIED%'),
  'pdf claim requires the worker flag'
);
select ok(
  (select pg_get_functiondef('graftvision_private.complete_report_pdf_job(uuid,text,text,text,boolean)'::regprocedure) like '%REPORT_PDF_SNAPSHOT_MISMATCH%'),
  'pdf complete verifies the snapshot sha'
);
select ok(
  (select pg_get_functiondef('graftvision_private.complete_report_pdf_job(uuid,text,text,text,boolean)'::regprocedure) like '%REPORT_PDF_METADATA_NOT_SANITIZED%'),
  'pdf complete requires metadata sanitization'
);
select ok(
  (select pg_get_functiondef('graftvision_private.complete_report_pdf_job(uuid,text,text,text,boolean)'::regprocedure) like '%REPORT_PDF_ARTIFACT_INVALID%'),
  'pdf complete validates the artifact sha'
);
select ok(
  (select pg_get_functiondef('graftvision_private.fail_report_pdf_job(uuid,text)'::regprocedure) like '%REPORT_PDF_FAILURE_CODE_INVALID%'),
  'pdf fail uses the closed failure vocabulary'
);
select ok(
  (select pg_get_functiondef('graftvision_private.retry_report_pdf_job(uuid)'::regprocedure) like '%REPORT_PDF_ATTEMPTS_EXHAUSTED%'),
  'pdf retry is bounded by max attempts'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_report_pdf_job_immutable()'::regprocedure) like '%REPORT_PDF_JOB_IMMUTABLE%'),
  'pdf jobs are immutable'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_report_pdf_job_event_immutable()'::regprocedure) like '%REPORT_PDF_JOB_EVENT_IMMUTABLE%'),
  'pdf job events are immutable'
);

select ok(
  (select graftvision_private.is_valid_audit_action('report.pdf_requested')),
  'report.pdf_requested is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.pdf_succeeded')),
  'report.pdf_succeeded is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.pdf_failed')),
  'report.pdf_failed is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.pdf_retried')),
  'report.pdf_retried is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_pdf_job')),
  'report_pdf_job is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_pdf_job_event')),
  'report_pdf_job_event is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.created')),
  'sibling report.created audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.approved')),
  'sibling report.approved audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.content_built')),
  'sibling report.content_built audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_version')),
  'sibling report_version audit resource type is preserved in the catalog'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('85111111-1111-4111-8111-111111111111', 'pdf-doctor@example.test'),
  ('85222222-2222-4222-8222-222222222222', 'pdf-assistant@example.test'),
  ('85333333-3333-4333-8333-333333333333', 'pdf-owner@example.test'),
  ('85444444-4444-4444-8444-444444444444', 'pdf-beta-doctor@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('85111111-0000-4000-8000-000000000001', 'pdf-alpha', 'PDF Alpha', 'active', 'Asia/Karachi'),
  ('85111111-0000-4000-8000-000000000002', 'pdf-beta', 'PDF Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('85111111-1111-4111-8111-111111111111', 'pdf-doctor@example.test', 'active'),
  ('85222222-2222-4222-8222-222222222222', 'pdf-assistant@example.test', 'active'),
  ('85333333-3333-4333-8333-333333333333', 'pdf-owner@example.test', 'active'),
  ('85444444-4444-4444-8444-444444444444', 'pdf-beta-doctor@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('85333333-3333-4333-8333-333333333333', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('85333333-1000-4000-8000-000000000001', '85111111-0000-4000-8000-000000000001', '85111111-1111-4111-8111-111111111111', 'active'),
  ('85333333-2000-4000-8000-000000000001', '85111111-0000-4000-8000-000000000001', '85222222-2222-4222-8222-222222222222', 'active'),
  ('85333333-3000-4000-8000-000000000001', '85111111-0000-4000-8000-000000000002', '85444444-4444-4444-8444-444444444444', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('85333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('85333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT'),
  ('85333333-3000-4000-8000-000000000001', 'DOCTOR');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('85111111-0000-4000-8000-000000000003', '85111111-0000-4000-8000-000000000001', '85111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year'),
  ('85111111-0000-4000-8000-000000000004', '85111111-0000-4000-8000-000000000002', '85444444-4444-4444-8444-444444444444', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('85111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '85111111-1111-4111-8111-111111111111', 1),
  ('85111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '85111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('85111111-2222-4222-8222-222222222222', '85111111-0000-4000-8000-000000000001', 'GV-002001', 'active', 'MANUAL_REGISTRATION', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111'),
  ('85111111-2222-4222-8222-222222222223', '85111111-0000-4000-8000-000000000001', 'GV-002002', 'active', 'MANUAL_REGISTRATION', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('85111111-3333-4333-8333-333333333333', '85111111-0000-4000-8000-000000000001', '85111111-2222-4222-8222-222222222222', 'in_progress', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', 1),
  ('85111111-3333-4333-8333-333333333334', '85111111-0000-4000-8000-000000000001', '85111111-2222-4222-8222-222222222223', 'in_progress', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values
  ('85111111-0000-4000-8000-000000000001', '85111111-3333-4333-8333-333333333333', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111'),
  ('85111111-0000-4000-8000-000000000001', '85111111-3333-4333-8333-333333333334', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, approval_status, requested_by_platform_user_id,
  decided_by_platform_user_id, decided_at, decision_reason, idempotency_key
) values
  ('85111111-9111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001', '85111111-2222-4222-8222-222222222222',
   'measurement_version', '85111111-9111-4111-8111-111111111101', '85111111-9111-4111-8111-111111111102',
   1, 'approved', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for pdf fixture', '95111111-9111-4111-8111-111111111121'),
  ('85111111-9111-4111-8111-111111111112', '85111111-0000-4000-8000-000000000001', '85111111-2222-4222-8222-222222222223',
   'measurement_version', '85111111-9111-4111-8111-111111111103', '85111111-9111-4111-8111-111111111104',
   1, 'approved', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for pdf fixture (second patient)', '95111111-9111-4111-8111-111111111122');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('85111111-1111-4111-8111-111111111111', 'clinic', '85111111-0000-4000-8000-000000000001', '85111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'pdf-test', null) doctor_session \gset
select graftvision_private.create_application_session('85222222-2222-4222-8222-222222222222', 'clinic', '85111111-0000-4000-8000-000000000001', '85222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'pdf-test', null) assistant_session \gset
select graftvision_private.create_application_session('85333333-3333-4333-8333-333333333333', 'platform', null, '85333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'pdf-platform', null) platform_session \gset
select graftvision_private.create_application_session('85444444-4444-4444-8444-444444444444', 'clinic', '85111111-0000-4000-8000-000000000002', '85444444-4444-4444-8444-444444444445', clock_timestamp() + interval '1 hour', 'pdf-test', null) beta_doctor_session \gset

-- ---------------------------------------------------------------------------
-- Behaviour: rule registration, approved-only rendering, watermark
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('85333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-disclosure-v1',
    '{"description":"Report disclosure and status policy v1 (REPORT-001).","resource_types":["graft_plan_version","measurement_version","hairline_design_version"],"material_fields":["disclosure_class","status"],"disclosure_classes":["internal","patient_safe"],"disclosure_class_immutable":true,"status_transitions":{"draft":["approved","superseded"],"approved":["superseded"],"superseded":[]},"approval_reason_required":true,"supersede_reason_required":true,"sources_require_approved":true}'::jsonb,
    '95111111-1111-4111-8111-111111111112'
  )),
  1, 'platform owner registers report-disclosure-v1'
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-content-checklist-v1',
    '{"description":"Report content checklist policy v1 (REPORT-002).","resource_types":["measurement_version"],"material_fields":["section_kind","disclosure_class","provenance"],"section_kinds":["summary","findings","measurements","plan","doctor_notes","ai_proposal"],"required_sections":{"internal":["summary","findings","measurements","plan"],"patient_safe":["summary","plan"]},"ai_proposal_section_kind":"ai_proposal"}'::jsonb,
    '95111111-1111-4111-8111-111111111113'
  )),
  1, 'platform owner registers report-content-checklist-v1'
);

select graftvision_private.set_test_tenant_context('85111111-1111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001');

select * from graftvision_private.create_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111',
  '85111111-3333-4333-8333-333333333333', 'Alpha pdf report', 'internal',
  '[{"approval_id":"85111111-9111-4111-8111-111111111111"}]'::jsonb,
  '95111111-1111-4111-8111-111111111101'::uuid
) \gset ra_

select is(:'ra_version_number'::integer, 1, 'doctor creates an internal report');

-- The PDF rule is not registered yet: requests fail closed.
select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, '95111111-1111-4111-8111-111111111131'::uuid)$sql$, :'doctor_session', :'ra_report_id'),
  '%REPORT_PDF_RULE_UNAVAILABLE%', 'pdf request fails closed without the pdf rule'
);

select graftvision_private.set_test_tenant_context('85333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-pdf-v1',
    '{"description":"Report PDF rendering policy v1 (REPORT-003).","resource_types":["measurement_version"],"material_fields":["pdf_render"],"max_attempts":3,"watermark_required":true,"preliminary_marking":"Contains AI-assisted proposal content — provisional, not a clinical decision.","metadata_sanitization_required":true,"allowed_failure_codes":["RENDER_TIMEOUT","WORKER_ERROR","SNAPSHOT_MISMATCH","STORAGE_ERROR"]}'::jsonb,
    '95111111-1111-4111-8111-111111111114'
  )),
  1, 'platform owner registers report-pdf-v1'
);
select is(
  (select count(*)::integer from public.clinical_rule where rule_key = 'report-pdf-v1' and effective_to is null),
  1,
  'exactly one effective pdf rule version exists'
);

select graftvision_private.set_test_tenant_context('85111111-1111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001');

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_version_id',
  'summary', 'Summary', 'Consultation summary.', 0,
  'doctor_authored', '95111111-1111-4111-8111-111111111141'::uuid
) \gset
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_version_id',
  'findings', 'Findings', 'Clinical findings.', 1,
  'doctor_authored', '95111111-1111-4111-8111-111111111142'::uuid
) \gset
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_version_id',
  'measurements', 'Measurements', 'Area 42 cm2.', 2,
  'doctor_authored', '95111111-1111-4111-8111-111111111143'::uuid
) \gset
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_version_id',
  'plan', 'Plan', 'Treatment plan.', 3,
  'doctor_authored', '95111111-1111-4111-8111-111111111144'::uuid
) \gset
select is(count(*)::integer, 4, 'doctor adds the four required blocks')
  from public.report_content_block where report_version_id = :'ra_version_id'::uuid;

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_version_id',
  'ai_proposal', 'AI proposal', 'AI hairline suggestion.', 4,
  'ai_proposal_reference', '95111111-1111-4111-8111-111111111145'::uuid
) \gset
select is(count(*)::integer, 1, 'doctor adds an AI proposal block')
  from public.report_content_block
  where report_version_id = :'ra_version_id'::uuid and provenance = 'ai_proposal_reference';

select * from graftvision_private.approve_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_report_id',
  'Reviewed; content complete and safe for the record.',
  '95111111-1111-4111-8111-111111111125'::uuid
) \gset raa_
select is(:'raa_status'::text, 'approved', 'doctor approves the checklist-complete version');

-- A rule version without the provisional marking fails closed for reports
-- carrying AI-proposal content (Dr Sheraz condition C1).
select graftvision_private.set_test_tenant_context('85333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-pdf-v1',
    '{"description":"Report PDF rendering policy v1 (REPORT-003) without the provisional marking.","resource_types":["measurement_version"],"material_fields":["pdf_render"],"max_attempts":3,"watermark_required":true,"metadata_sanitization_required":true,"allowed_failure_codes":["RENDER_TIMEOUT","WORKER_ERROR","SNAPSHOT_MISMATCH","STORAGE_ERROR"]}'::jsonb,
    '95111111-1111-4111-8111-111111111115'
  )),
  2, 'platform owner registers a pdf rule version without the provisional marking'
);

select graftvision_private.set_test_tenant_context('85111111-1111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, '95111111-1111-4111-8111-111111111136'::uuid)$sql$, :'doctor_session', :'ra_report_id'),
  '%REPORT_PDF_RULE_UNAVAILABLE%', 'pdf request fails closed without the provisional marking'
);

select graftvision_private.set_test_tenant_context('85333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-pdf-v1',
    '{"description":"Report PDF rendering policy v1 (REPORT-003).","resource_types":["measurement_version"],"material_fields":["pdf_render"],"max_attempts":3,"watermark_required":true,"preliminary_marking":"Contains AI-assisted proposal content — provisional, not a clinical decision.","metadata_sanitization_required":true,"allowed_failure_codes":["RENDER_TIMEOUT","WORKER_ERROR","SNAPSHOT_MISMATCH","STORAGE_ERROR"]}'::jsonb,
    '95111111-1111-4111-8111-111111111116'
  )),
  3, 'platform owner restores the governed pdf rule'
);

select graftvision_private.set_test_tenant_context('85111111-1111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001');

-- A second report stays a draft: PDFs never render from it.
select * from graftvision_private.create_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111',
  '85111111-3333-4333-8333-333333333334', 'Draft pdf report', 'internal',
  '[{"approval_id":"85111111-9111-4111-8111-111111111112"}]'::jsonb,
  '95111111-1111-4111-8111-111111111102'::uuid
) \gset rd_

select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, '95111111-1111-4111-8111-111111111132'::uuid)$sql$, :'doctor_session', :'rd_report_id'),
  '%REPORT_PDF_NOT_APPROVED%', 'pdf request rejects a draft report'
);

-- ---------------------------------------------------------------------------
-- Behaviour: request, watermark, snapshot, idempotency
-- ---------------------------------------------------------------------------

select * from graftvision_private.request_report_pdf(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_report_id',
  '95111111-1111-4111-8111-111111111133'::uuid
) \gset rq_
select is(:'rq_is_new'::boolean, true, 'doctor requests a PDF for the approved report');
select is(:'rq_status'::text, 'queued', 'the request returns queued status');

select ok(
  :'rq_watermark_lines'::text[] @> array['GraftVision report ' || (select report_number from public.report where id = :'ra_report_id'::uuid) || ' · version 1'],
  'the watermark carries the report number and version'
);
select ok(
  (select :'rq_watermark_lines'::text[] @> array['Approved by verified Doctor 85111111-1111-4111-8111-111111111111 · ' || to_char(approved_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')] from public.report where id = :'ra_report_id'::uuid),
  'the watermark carries the approving doctor identity'
);
select ok(
  :'rq_watermark_lines'::text[] @> array['Disclosure: INTERNAL — clinic use only'],
  'the watermark carries the INTERNAL disclosure line'
);
select ok(
  :'rq_watermark_lines'::text[] @> array['Contains AI-assisted proposal content — provisional, not a clinical decision.'],
  'the watermark carries the provisional AI marking'
);

select is(
  :'rq_render_snapshot_sha256',
  (select encode(extensions.digest(graftvision_private.report_pdf_canonical_snapshot(:'ra_version_id'::uuid), 'sha256'), 'hex')),
  'the render snapshot sha matches the canonical recomputation'
);

select * from graftvision_private.request_report_pdf(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_report_id',
  '95111111-1111-4111-8111-111111111133'::uuid
) \gset rq2_
select is(:'rq2_is_new'::boolean, false, 'idempotent replay returns the existing job');
select is(:'rq2_job_id'::uuid, :'rq_job_id'::uuid, 'idempotent replay preserves the job identity');

select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, '95111111-1111-4111-8111-111111111133'::uuid)$sql$, :'doctor_session', :'rd_report_id'),
  '%REPORT_PDF_IDEMPOTENCY_MISMATCH%', 'idempotency mismatch is rejected'
);

select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85222222-2222-4222-8222-222222222222', %L::uuid, '95111111-1111-4111-8111-111111111134'::uuid)$sql$, :'assistant_session', :'ra_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'an assistant cannot request a PDF'
);

select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85444444-4444-4444-8444-444444444444', %L::uuid, '95111111-1111-4111-8111-111111111135'::uuid)$sql$, :'beta_doctor_session', :'ra_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'a cross-clinic request is rejected'
);

-- ---------------------------------------------------------------------------
-- Behaviour: worker transitions, failure recovery
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.claim_report_pdf_job(%L::uuid)$sql$, :'rq_job_id'),
  '%REPORT_PDF_WORKER_DENIED%', 'claim without the worker flag is denied'
);

select set_config('graftvision.report_pdf_worker', 'on', true);

select * from graftvision_private.claim_report_pdf_job(:'rq_job_id'::uuid) \gset cl_
select is(:'cl_attempt_count'::integer, 1, 'the worker claims the job');
select ok(:'cl_watermark_lines'::text[] = :'rq_watermark_lines'::text[], 'claim returns the watermark');
select ok(
  (select encode(extensions.digest(graftvision_private.report_pdf_canonical_snapshot(:'ra_version_id'::uuid), 'sha256'), 'hex') = :'cl_render_snapshot_sha256'),
  'claim returns the snapshot sha'
);

select throws_like(
  format($sql$select graftvision_private.complete_report_pdf_job(%L::uuid, %L, %L, 'pdf/alpha.pdf', true)$sql$,
    :'rq_job_id', '0' || repeat('0', 63), repeat('a', 64)),
  '%REPORT_PDF_SNAPSHOT_MISMATCH%', 'complete rejects a snapshot mismatch'
);
select throws_like(
  format($sql$select graftvision_private.complete_report_pdf_job(%L::uuid, %L, %L, 'pdf/alpha.pdf', false)$sql$,
    :'rq_job_id', :'cl_render_snapshot_sha256', repeat('b', 64)),
  '%REPORT_PDF_METADATA_NOT_SANITIZED%', 'complete requires metadata sanitization'
);
select throws_like(
  format($sql$select graftvision_private.complete_report_pdf_job(%L::uuid, %L, 'not-a-sha', 'pdf/alpha.pdf', true)$sql$,
    :'rq_job_id', :'cl_render_snapshot_sha256'),
  '%REPORT_PDF_ARTIFACT_INVALID%', 'complete rejects a malformed artifact sha'
);

select * from graftvision_private.complete_report_pdf_job(
  :'rq_job_id'::uuid, :'cl_render_snapshot_sha256', repeat('c', 64), 'pdf/alpha-v1.pdf', true
) \gset cp_
select is(:'cp_status'::text, 'succeeded', 'the worker completes the render');
select is(
  (select artifact_sha256 from public.report_pdf_job where id = :'rq_job_id'::uuid),
  repeat('c', 64),
  'completion records the artifact sha'
);

select is(
  (select status from public.report where id = :'ra_report_id'::uuid),
  'approved',
  'the report stays approved after completion'
);
select is(
  (select current_version_id from public.report where id = :'ra_report_id'::uuid),
  :'ra_version_id'::uuid,
  'the report version is unchanged after completion'
);

select * from graftvision_private.read_report_pdf_job(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'rq_job_id'::uuid
) \gset rd1_
select is(:'rd1_status'::text, 'succeeded', 'the read projects the succeeded job');
select is(:'rd1_retry_eligible'::boolean, false, 'the read projects no retry eligibility after success');
select is(:'rd1_report_superseded'::boolean, false, 'the read projects the report as current');

-- A second job exercises the failure path.
select * from graftvision_private.request_report_pdf(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_report_id',
  '95111111-1111-4111-8111-111111111136'::uuid
) \gset rq3_
select * from graftvision_private.claim_report_pdf_job(:'rq3_job_id'::uuid) \gset discard1_

select throws_like(
  format($sql$select graftvision_private.fail_report_pdf_job(%L::uuid, 'BOGUS_CODE')$sql$, :'rq3_job_id'),
  '%REPORT_PDF_FAILURE_CODE_INVALID%', 'fail rejects an unknown failure code'
);

select * from graftvision_private.fail_report_pdf_job(:'rq3_job_id'::uuid, 'WORKER_ERROR') \gset fl_
select is(:'fl_status'::text, 'failed', 'the worker fails the second job');
select is(:'fl_retry_eligible'::boolean, true, 'the failed job is retry eligible');

select * from graftvision_private.retry_report_pdf_job(:'rq3_job_id'::uuid) \gset rt_
select is(:'rt_status'::text, 'queued', 'retry re-queues the failed job');

select * from graftvision_private.claim_report_pdf_job(:'rq3_job_id'::uuid) \gset discard2_
select * from graftvision_private.fail_report_pdf_job(:'rq3_job_id'::uuid, 'RENDER_TIMEOUT') \gset discard3_
select * from graftvision_private.retry_report_pdf_job(:'rq3_job_id'::uuid) \gset discard4_
select * from graftvision_private.claim_report_pdf_job(:'rq3_job_id'::uuid) \gset discard5_
select * from graftvision_private.fail_report_pdf_job(:'rq3_job_id'::uuid, 'STORAGE_ERROR') \gset fl3_
select is(:'fl3_retry_eligible'::boolean, false, 'the job is not retry eligible after max attempts');

select throws_like(
  format($sql$select graftvision_private.retry_report_pdf_job(%L::uuid)$sql$, :'rq3_job_id'),
  '%REPORT_PDF_ATTEMPTS_EXHAUSTED%', 'retry is denied once attempts are exhausted'
);

select is(
  (select count(*)::integer from public.report_pdf_job_event where job_id = :'rq_job_id'::uuid and event_type in ('requested', 'claimed', 'succeeded')),
  3,
  'job events record the success lifecycle'
);
select is(
  (select count(*)::integer from public.report_pdf_job_event where job_id = :'rq3_job_id'::uuid and event_type in ('requested', 'claimed', 'failed', 'retried')),
  7,
  'job events record the failure and retry lifecycle'
);
select ok(
  (select count(*)::integer from public.audit_event where action = 'report.pdf_requested' and resource_id = :'rq_job_id'::uuid) = 1,
  'the pdf request is audited'
);

select throws_like(
  format($sql$update public.report_pdf_job set status = 'queued' where id = %L::uuid$sql$, :'rq_job_id'),
  '%REPORT_PDF_JOB_IMMUTABLE%', 'direct job updates are rejected'
);

-- Superseding the report marks the earlier render as superseded on read.
select * from graftvision_private.supersede_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ra_report_id',
  'Superseded for the pdf supersede read test.',
  '95111111-1111-4111-8111-111111111137'::uuid
) \gset
select * from graftvision_private.read_report_pdf_job(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'rq_job_id'::uuid
) \gset rd2_
select is(:'rd2_report_superseded', true, 'superseding the report marks the job read as superseded');

select set_config('graftvision.report_pdf_worker', 'off', true);

rollback;
