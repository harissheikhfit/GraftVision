-- REPORT-002 report builder tests: content blocks, checklist, snapshots,
-- preview, and exact Doctor approval. Synthetic fixtures only; all changes
-- are rolled back.

begin;

select plan(69);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'report_content_block', 'report content block table exists');
select has_function(
  'graftvision_private', 'add_report_content_block',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'text', 'integer', 'text', 'uuid'],
  'controlled content block add function exists'
);
select has_function(
  'graftvision_private', 'report_version_checklist',
  array['uuid'],
  'checklist evaluator function exists'
);
select has_function(
  'graftvision_private', 'read_report_builder_preview',
  array['uuid'],
  'builder preview function exists'
);
select has_function(
  'graftvision_private', 'report_checklist_rule',
  array[]::text[],
  'checklist rule loader function exists'
);

select col_not_null('public', 'report_content_block', 'clinic_id', 'content blocks are tenant bound');
select col_not_null('public', 'report_content_block', 'provenance', 'content block provenance is required');

select policies_are('public', 'report_content_block', array[]::name[], 'ordinary content block access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.add_report_content_block(uuid,uuid,uuid,text,text,text,integer,text,uuid)'::regprocedure) like '%REPORT_NOT_DOCTOR_AUTHORIZED%'),
  'block add asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.add_report_content_block(uuid,uuid,uuid,text,text,text,integer,text,uuid)'::regprocedure) like '%REPORT_CONTENT_UNSAFE%'),
  'block add rejects unsafe content'
);
select ok(
  (select pg_get_functiondef('graftvision_private.add_report_content_block(uuid,uuid,uuid,text,text,text,integer,text,uuid)'::regprocedure) like '%REPORT_PROVENANCE_KIND_MISMATCH%'),
  'block add enforces AI/doctor structural separation'
);
select ok(
  (select pg_get_functiondef('graftvision_private.add_report_content_block(uuid,uuid,uuid,text,text,text,integer,text,uuid)'::regprocedure) like '%REPORT_CHECKLIST_RULE_UNAVAILABLE%'),
  'block add fails closed without the checklist rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_report(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%REPORT_CHECKLIST_INCOMPLETE%'),
  'approval enforces the content checklist'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_report(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%REPORT_SNAPSHOT_MISSING%'),
  'approval requires pinned snapshots'
);
select ok(
  (select pg_get_functiondef('graftvision_private.add_report_content_block(uuid,uuid,uuid,text,text,text,integer,text,uuid)'::regprocedure) like '%report.content_built%'),
  'block add writes the content audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.add_report_content_block(uuid,uuid,uuid,text,text,text,integer,text,uuid)'::regprocedure) like '%report.checklist_completed%'),
  'block add writes the checklist audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.content_built')),
  'report.content_built is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.checklist_completed')),
  'report.checklist_completed is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_content_block')),
  'report_content_block is a registered audit resource type'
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
  (select graftvision_private.is_valid_audit_action('presentation.manifest_created')),
  'sibling PRESENT-001 audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('graft_plan')),
  'sibling GRAFT-001 audit resource type is preserved in the catalog'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_report(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%clinic_branding_snapshot%'),
  'create pins the branding snapshot'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_report(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%doctor_snapshot%'),
  'create pins the doctor snapshot'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_report_content_block_immutable()'::regprocedure) like '%REPORT_CONTENT_BLOCK_IMMUTABLE%'),
  'content blocks are immutable'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('84111111-1111-4111-8111-111111111111', 'builder-doctor@example.test'),
  ('84222222-2222-4222-8222-222222222222', 'builder-assistant@example.test'),
  ('84333333-3333-4333-8333-333333333333', 'builder-owner@example.test'),
  ('84444444-4444-4444-8444-444444444444', 'builder-beta-doctor@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('84111111-0000-4000-8000-000000000001', 'builder-alpha', 'Builder Alpha', 'active', 'Asia/Karachi'),
  ('84111111-0000-4000-8000-000000000002', 'builder-beta', 'Builder Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('84111111-1111-4111-8111-111111111111', 'builder-doctor@example.test', 'active'),
  ('84222222-2222-4222-8222-222222222222', 'builder-assistant@example.test', 'active'),
  ('84333333-3333-4333-8333-333333333333', 'builder-owner@example.test', 'active'),
  ('84444444-4444-4444-8444-444444444444', 'builder-beta-doctor@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('84333333-3333-4333-8333-333333333333', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('84333333-1000-4000-8000-000000000001', '84111111-0000-4000-8000-000000000001', '84111111-1111-4111-8111-111111111111', 'active'),
  ('84333333-2000-4000-8000-000000000001', '84111111-0000-4000-8000-000000000001', '84222222-2222-4222-8222-222222222222', 'active'),
  ('84333333-3000-4000-8000-000000000001', '84111111-0000-4000-8000-000000000002', '84444444-4444-4444-8444-444444444444', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('84333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('84333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT'),
  ('84333333-3000-4000-8000-000000000001', 'DOCTOR');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('84111111-0000-4000-8000-000000000003', '84111111-0000-4000-8000-000000000001', '84111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year'),
  ('84111111-0000-4000-8000-000000000004', '84111111-0000-4000-8000-000000000002', '84444444-4444-4444-8444-444444444444', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('84111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '84111111-1111-4111-8111-111111111111', 1),
  ('84111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '84111111-1111-4111-8111-111111111111', 1),
  ('84111111-0000-4000-8000-000000000002', 'SECURITY_READY', 'attested', '84444444-4444-4444-8444-444444444444', 1),
  ('84111111-0000-4000-8000-000000000002', 'PROTOCOL_TEMPLATE_READY', 'attested', '84444444-4444-4444-8444-444444444444', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('84111111-2222-4222-8222-222222222222', '84111111-0000-4000-8000-000000000001', 'GV-001001', 'active', 'MANUAL_REGISTRATION', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111'),
  ('84111111-2222-4222-8222-222222222223', '84111111-0000-4000-8000-000000000001', 'GV-001002', 'active', 'MANUAL_REGISTRATION', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111'),
  ('84111111-2222-4222-8222-222222222225', '84111111-0000-4000-8000-000000000002', 'GV-001003', 'active', 'MANUAL_REGISTRATION', '84444444-4444-4444-8444-444444444444', '84444444-4444-4444-8444-444444444444');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('84111111-3333-4333-8333-333333333333', '84111111-0000-4000-8000-000000000001', '84111111-2222-4222-8222-222222222222', 'in_progress', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', 1),
  ('84111111-3333-4333-8333-333333333334', '84111111-0000-4000-8000-000000000001', '84111111-2222-4222-8222-222222222223', 'in_progress', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', 1),
  ('84111111-3333-4333-8333-333333333335', '84111111-0000-4000-8000-000000000002', '84111111-2222-4222-8222-222222222225', 'in_progress', '84444444-4444-4444-8444-444444444444', '84444444-4444-4444-8444-444444444444', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values
  ('84111111-0000-4000-8000-000000000001', '84111111-3333-4333-8333-333333333333', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111'),
  ('84111111-0000-4000-8000-000000000002', '84111111-3333-4333-8333-333333333335', '84444444-4444-4444-8444-444444444444', '84444444-4444-4444-8444-444444444444', '84444444-4444-4444-8444-444444444444');
select set_config('graftvision.consultation_controlled', 'off', true);

-- Approval fixtures: reports reference already-approved clinical records.
select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, approval_status, requested_by_platform_user_id,
  decided_by_platform_user_id, decided_at, decision_reason, idempotency_key
) values
  ('84111111-9111-4111-8111-111111111111', '84111111-0000-4000-8000-000000000001', '84111111-2222-4222-8222-222222222222',
   'measurement_version', '84111111-9111-4111-8111-111111111101', '84111111-9111-4111-8111-111111111102',
   1, 'approved', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for builder fixture', '94111111-9111-4111-8111-111111111121'),
  ('84111111-9111-4111-8111-111111111117', '84111111-0000-4000-8000-000000000002', '84111111-2222-4222-8222-222222222225',
   'measurement_version', '84111111-9111-4111-8111-111111111107', '84111111-9111-4111-8111-111111111108',
   1, 'approved', '84444444-4444-4444-8444-444444444444', '84444444-4444-4444-8444-444444444444', clock_timestamp(),
   'Approved for builder fixture', '94111111-9111-4111-8111-111111111122'),
  ('84111111-9111-4111-8111-111111111118', '84111111-0000-4000-8000-000000000001', '84111111-2222-4222-8222-222222222223',
   'measurement_version', '84111111-9111-4111-8111-111111111109', '84111111-9111-4111-8111-111111111110',
   1, 'approved', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for builder fixture', '94111111-9111-4111-8111-111111111123');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('84111111-1111-4111-8111-111111111111', 'clinic', '84111111-0000-4000-8000-000000000001', '84111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'builder-test', null) doctor_session \gset
select graftvision_private.create_application_session('84222222-2222-4222-8222-222222222222', 'clinic', '84111111-0000-4000-8000-000000000001', '84222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'builder-test', null) assistant_session \gset
select graftvision_private.create_application_session('84333333-3333-4333-8333-333333333333', 'platform', null, '84333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'builder-platform', null) platform_session \gset
select graftvision_private.create_application_session('84444444-4444-4444-8444-444444444444', 'clinic', '84111111-0000-4000-8000-000000000002', '84444444-4444-4444-8444-444444444445', clock_timestamp() + interval '1 hour', 'builder-test', null) beta_doctor_session \gset

-- ---------------------------------------------------------------------------
-- The disclosure rule must exist before any report write; the checklist
-- rule must exist before any content-block write.
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('84333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '84333333-3333-4333-8333-333333333333', 'report-disclosure-v1',
    '{"description":"Report disclosure and status policy v1 (REPORT-001).","resource_types":["graft_plan_version","measurement_version","hairline_design_version"],"material_fields":["disclosure_class","status"],"disclosure_classes":["internal","patient_safe"],"disclosure_class_immutable":true,"status_transitions":{"draft":["approved","superseded"],"approved":["superseded"],"superseded":[]},"approval_reason_required":true,"supersede_reason_required":true,"sources_require_approved":true}'::jsonb,
    '95111111-1111-4111-8111-111111111112'
  )),
  1, 'platform owner registers report-disclosure-v1'
);

select graftvision_private.set_test_tenant_context('84111111-1111-4111-8111-111111111111', '84111111-0000-4000-8000-000000000001');

select * from graftvision_private.create_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111',
  '84111111-3333-4333-8333-333333333333', 'Alpha builder report', 'internal',
  '[{"approval_id":"84111111-9111-4111-8111-111111111111"}]'::jsonb,
  '94111111-1111-4111-8111-111111111101'::uuid
) \gset ra_

select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'summary', 'Summary', 'Body text.', 0, 'doctor_authored', '94111111-1111-4111-8111-111111111102'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_CHECKLIST_RULE_UNAVAILABLE%', 'content block writes fail closed without the registered checklist rule'
);

-- The platform owner registers report-content-checklist-v1 through the
-- clinical-rule registry; the builder consults it from here on.
select graftvision_private.set_test_tenant_context('84333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '84333333-3333-4333-8333-333333333333', 'report-content-checklist-v1',
    '{"description":"Report content checklist policy v1 (REPORT-002).","resource_types":["measurement_version"],"material_fields":["section_kind","disclosure_class","provenance"],"section_kinds":["summary","findings","measurements","plan","doctor_notes","ai_proposal"],"required_sections":{"internal":["summary","findings","measurements","plan"],"patient_safe":["summary","plan"]},"ai_proposal_section_kind":"ai_proposal"}'::jsonb,
    '95111111-1111-4111-8111-111111111111'
  )),
  1, 'platform owner registers report-content-checklist-v1'
);
select is(
  (select count(*)::integer from public.clinical_rule where rule_key = 'report-content-checklist-v1' and effective_to is null),
  1,
  'exactly one effective checklist rule version exists'
);

select graftvision_private.set_test_tenant_context('84111111-1111-4111-8111-111111111111', '84111111-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Behaviour: snapshots, blocks, checklist, separation
-- ---------------------------------------------------------------------------

select is(:'ra_is_new'::boolean, true, 'doctor can create a report for the builder');
select is(
  (select clinic_branding_snapshot ->> 'clinic_name' from public.report_version where id = :'ra_version_id'),
  'Builder Alpha',
  'the version pins the clinic branding snapshot'
);
select is(
  (select doctor_snapshot ->> 'role_code' from public.report_version where id = :'ra_version_id'),
  'DOCTOR',
  'the version pins the doctor snapshot'
);

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_version_id',
  'summary', 'Consultation summary', 'Consultation reviewed; measurements recorded.', 0,
  'doctor_authored', '94111111-1111-4111-8111-111111111110'::uuid
) \gset b1_

select is(:'b1_is_new'::boolean, true, 'doctor can add a summary block');
select is(:'b1_checklist_complete'::boolean, false, 'the checklist is incomplete with one block');

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_version_id',
  'findings', 'Clinical findings', 'Hairline recession noted at the temples.', 1,
  'doctor_authored', '94111111-1111-4111-8111-111111111111'::uuid
) \gset b2_

select is(:'b2_is_new'::boolean, true, 'doctor can add the findings block');

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_version_id',
  'measurements', 'Recorded measurements', 'Density readings within expected ranges.', 2,
  'doctor_authored', '94111111-1111-4111-8111-111111111112'::uuid
) \gset b3_

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_version_id',
  'plan', 'Treatment plan', 'FUE procedure planned; donor area assessed.', 3,
  'doctor_authored', '94111111-1111-4111-8111-111111111113'::uuid
) \gset b4_

select is(:'b4_checklist_complete'::boolean, true, 'the checklist completes when all required sections exist');
select is(
  (select count(*)::integer from public.audit_event where action = 'report.checklist_completed' and resource_id = :'ra_version_id'),
  1,
  'checklist completion is audited'
);
select is(
  (select count(*)::integer from public.audit_event where action = 'report.content_built' and metadata ->> 'report_version_id' = :'ra_version_id'),
  4,
  'every content build is audited'
);

-- AI proposal content is structurally separated: it may only appear in
-- explicitly labeled ai_proposal_reference blocks.
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_version_id',
  'ai_proposal', 'AI graft estimate (reference)', 'Proposal package P-1001 suggests a graft range for review.', 4,
  'ai_proposal_reference', '94111111-1111-4111-8111-111111111114'::uuid
) \gset bai_

select is(:'bai_is_new'::boolean, true, 'AI proposal content lives in explicitly labeled blocks');
select is(
  (select provenance from public.report_content_block where id = :'bai_block_id'),
  'ai_proposal_reference',
  'the AI block keeps its ai_proposal_reference provenance'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'ai_proposal', 'Sneaky AI title', 'Merged into doctor text.', 5, 'doctor_authored', '94111111-1111-4111-8111-111111111115'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_PROVENANCE_KIND_MISMATCH%', 'the AI section kind rejects doctor provenance'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'summary', 'Sneaky summary', 'AI text merged into a doctor section.', 5, 'ai_proposal_reference', '94111111-1111-4111-8111-111111111116'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_PROVENANCE_KIND_MISMATCH%', 'doctor sections reject AI provenance'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'diagnosis', 'Unknown section', 'Not in the rule vocabulary.', 5, 'doctor_authored', '94111111-1111-4111-8111-111111111117'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_SECTION_KIND_INVALID%', 'unknown section kinds are rejected'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'doctor_notes', '<b>Markup</b>', 'Plain body.', 5, 'doctor_authored', '94111111-1111-4111-8111-111111111118'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_CONTENT_UNSAFE%', 'markup in the title is rejected'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'doctor_notes', 'Plain title', '<script>alert(1)</script>', 5, 'doctor_authored', '94111111-1111-4111-8111-111111111119'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_CONTENT_UNSAFE%', 'script content in the body is rejected'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'doctor_notes', 'Extra notes', 'Another note at an occupied order.', 0, 'doctor_authored', '94111111-1111-4111-8111-111111111120'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_CONTENT_ORDER_CONFLICT%', 'duplicate display order is rejected'
);

-- Idempotent replay of the summary block add.
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_version_id',
  'summary', 'Consultation summary', 'Consultation reviewed; measurements recorded.', 0,
  'doctor_authored', '94111111-1111-4111-8111-111111111110'::uuid
) \gset b1r_

select is(:'b1r_is_new'::boolean, false, 'replaying a block add returns the existing block');
select is(:'b1r_block_id'::uuid, :'b1_block_id'::uuid, 'idempotency replay preserves the block identity');

-- ---------------------------------------------------------------------------
-- Behaviour: exact Doctor approval
-- ---------------------------------------------------------------------------

-- A second report with an incomplete checklist cannot be approved.
select * from graftvision_private.create_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111',
  '84111111-3333-4333-8333-333333333334', 'Alpha patient-safe summary', 'patient_safe',
  '[{"approval_id":"84111111-9111-4111-8111-111111111118"}]'::jsonb,
  '94111111-1111-4111-8111-111111111121'::uuid
) \gset rb_

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rb_version_id',
  'summary', 'Patient summary', 'Shareable summary of the consultation.', 0,
  'doctor_authored', '94111111-1111-4111-8111-111111111122'::uuid
) \gset rbb_

select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'Approving an incomplete report.', '94111111-1111-4111-8111-111111111123'::uuid)$sql$, :'doctor_session', :'rb_report_id'),
  '%REPORT_CHECKLIST_INCOMPLETE%', 'approval rejects an incomplete checklist'
);

-- A newer version starts with an empty checklist: approval cannot silently
-- land on a version the doctor did not review.
select * from graftvision_private.save_report_version(
  :'doctor_session', '84111111-1111-4111-8111-111111111111',
  :'ra_report_id', 'Alpha builder report v2',
  '[{"approval_id":"84111111-9111-4111-8111-111111111111"}]'::jsonb,
  1,
  '94111111-1111-4111-8111-111111111124'::uuid
) \gset rav2_

select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rav2_version_id',
  'summary', 'Second version summary', 'Only the summary so far.', 0,
  'doctor_authored', '94111111-1111-4111-8111-111111111126'::uuid
) \gset rav2b_

select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'Approving the reviewed version.', '94111111-1111-4111-8111-111111111125'::uuid)$sql$, :'doctor_session', :'ra_report_id'),
  '%REPORT_CHECKLIST_INCOMPLETE%', 'stale-version approval is rejected'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'doctor_notes', 'Late note', 'Added to the old version.', 5, 'doctor_authored', '94111111-1111-4111-8111-111111111127'::uuid)$sql$, :'doctor_session', :'ra_version_id'),
  '%REPORT_VERSION_NOT_CURRENT%', 'content blocks attach only to the current version'
);

-- Build version 2 to checklist completion, then approve: the approval
-- records the exact version number. (Version 2 already carries the summary
-- block added above; findings, measurements, and plan complete it.)
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rav2_version_id',
  'findings', 'Clinical findings v2', 'Revised findings.', 1,
  'doctor_authored', '94111111-1111-4111-8111-111111111130'::uuid
) b \gset
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rav2_version_id',
  'measurements', 'Recorded measurements v2', 'Revised measurements.', 2,
  'doctor_authored', '94111111-1111-4111-8111-111111111131'::uuid
) b \gset
select * from graftvision_private.add_report_content_block(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rav2_version_id',
  'plan', 'Treatment plan v2', 'Revised treatment plan.', 3,
  'doctor_authored', '94111111-1111-4111-8111-111111111132'::uuid
) \gset

select * from graftvision_private.approve_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_report_id',
  'Version 2 reviewed; content complete and safe for the record.',
  '94111111-1111-4111-8111-111111111134'::uuid
) \gset raa_

select is(:'raa_status'::text, 'approved', 'a doctor can approve a checklist-complete version');
select is(:'raa_version_number'::integer, 2, 'approval records the exact version number');
select is(
  (select metadata ->> 'version_number' from public.audit_event where resource_id = :'ra_report_id' and action = 'report.approved'),
  '2',
  'the approval audit pins the exact version number'
);
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'doctor_notes', 'Post-approval note', 'The report is frozen.', 4, 'doctor_authored', '94111111-1111-4111-8111-111111111135'::uuid)$sql$, :'doctor_session', :'rav2_version_id'),
  '%REPORT_NOT_DRAFT%', 'content blocks cannot be added to a frozen report'
);

-- Blocks are immutable history.
select set_config('graftvision.consultation_controlled', 'on', true);
select throws_ok(
  format($sql$update public.report_content_block set title = 'Tampered' where id = %L::uuid$sql$, :'b1_block_id'),
  '22023', 'REPORT_CONTENT_BLOCK_IMMUTABLE',
  'content blocks are immutable'
);
select set_config('graftvision.consultation_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Behaviour: sanitized preview projection
-- ---------------------------------------------------------------------------

select graftvision_private.read_report_builder_preview(:'ra_report_id') preview \gset

select is(
  (:'preview'::jsonb ->> 'version_number'),
  '2',
  'the preview projects the current version'
);
select is(
  (:'preview'::jsonb -> 'blocks' -> 0 ->> 'section_kind'),
  'summary',
  'the preview projects blocks in display order'
);
select is(
  (:'preview'::jsonb -> 'blocks' -> 3 ->> 'section_kind'),
  'plan',
  'the preview projects the last block in display order'
);
select is(
  (:'preview'::jsonb -> 'checklist' ->> 'complete'),
  'true',
  'the preview reports the checklist status'
);
select is(
  (:'preview'::jsonb -> 'clinic_branding_snapshot' ->> 'clinic_name'),
  'Builder Alpha',
  'the preview carries the pinned branding snapshot'
);
select is(
  (:'preview'::jsonb -> 'doctor_snapshot' ->> 'role_code'),
  'DOCTOR',
  'the preview carries the pinned doctor snapshot'
);
select is(
  (select count(*)::integer from public.report_content_block
   where title like '%<%' or title like '%>%' or body like '%<%' or body like '%>%'),
  0,
  'no stored block text contains markup'
);
select is(
  (select graftvision_private.read_report_builder_preview('84111111-0000-4000-9000-000000000099')),
  null,
  'the preview returns null for an unknown report'
);

-- Later branding changes never rewrite history.
select set_config('graftvision.clinic_branding_controlled', 'on', true);
update public.clinic_branding
set clinic_name = 'Builder Alpha Renamed', branding_revision = 2
where clinic_id = '84111111-0000-4000-8000-000000000001';
select set_config('graftvision.clinic_branding_controlled', 'off', true);

select is(
  (select clinic_branding_snapshot ->> 'clinic_name' from public.report_version where id = :'rav2_version_id'),
  'Builder Alpha',
  'later branding changes never rewrite history'
);

-- ---------------------------------------------------------------------------
-- Behaviour: cross-tenant isolation
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('84444444-4444-4444-8444-444444444444', '84111111-0000-4000-8000-000000000002');

select * from graftvision_private.create_report(
  :'beta_doctor_session', '84444444-4444-4444-8444-444444444444',
  '84111111-3333-4333-8333-333333333335', 'Beta builder report', 'internal',
  '[{"approval_id":"84111111-9111-4111-8111-111111111117"}]'::jsonb,
  '94111111-1111-4111-8111-111111111140'::uuid
) \gset rbeta_

select graftvision_private.set_test_tenant_context('84111111-1111-4111-8111-111111111111', '84111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'summary', 'Foreign block', 'A block in another clinic.', 0, 'doctor_authored', '94111111-1111-4111-8111-111111111141'::uuid)$sql$, :'doctor_session', :'rbeta_version_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'a cross-clinic block add is rejected'
);
select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'Foreign approval attempt.', '94111111-1111-4111-8111-111111111142'::uuid)$sql$, :'doctor_session', :'rbeta_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'a cross-clinic approval is rejected'
);

-- An assistant can neither build nor approve.
select graftvision_private.set_test_tenant_context('84222222-2222-4222-8222-222222222222', '84111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.add_report_content_block(%L::uuid, '84222222-2222-4222-8222-222222222222', %L::uuid, 'doctor_notes', 'Assistant note', 'An assistant cannot build.', 0, 'doctor_authored', '94111111-1111-4111-8111-111111111143'::uuid)$sql$, :'assistant_session', :'rb_version_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'an assistant cannot add a content block'
);

select * from finish();

rollback;
