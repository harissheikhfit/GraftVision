-- REPORT-005 correction, supersession and history tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(52);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'report_correction', 'report correction table exists');

select has_function(
  'graftvision_private', 'correct_report',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled report correct function exists'
);
select has_function(
  'graftvision_private', 'report_history',
  array['uuid', 'uuid', 'uuid'],
  'report history function exists'
);

select col_not_null('public', 'report_correction', 'clinic_id', 'correction is tenant bound');
select col_not_null('public', 'report_correction', 'prior_report_id', 'correction records the prior report');
select col_not_null('public', 'report_correction', 'new_report_id', 'correction records the new report');
select col_not_null('public', 'report_correction', 'reason', 'correction reason is required');

select policies_are('public', 'report_correction', array[]::name[], 'ordinary correction access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.correct_report(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%REPORT_NOT_DOCTOR_AUTHORIZED%'),
  'correct asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.correct_report(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%report_disclosure_rule()%'),
  'correct consults the versioned disclosure rule and fails closed'
);
select ok(
  (select pg_get_functiondef('graftvision_private.correct_report(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%report.corrected%'),
  'correct writes the correction audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_report_correction_immutable()'::regprocedure) like '%REPORT_CORRECTION_IMMUTABLE%'),
  'correction ledger is append-only'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.corrected')),
  'report.corrected is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('report_correction')),
  'report_correction is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_action('report.share_created')),
  'sibling REPORT-004 audit action is preserved in the catalog'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('84111111-1111-4111-8111-111111111111', 'correct-doctor@example.test'),
  ('84222222-2222-4222-8222-222222222222', 'correct-assistant@example.test'),
  ('84333333-3333-4333-8333-333333333333', 'correct-owner@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('84111111-0000-4000-8000-000000000001', 'correct-alpha', 'Correct Alpha', 'active', 'Asia/Karachi'),
  ('84111111-0000-4000-8000-000000000002', 'correct-beta', 'Correct Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('84111111-1111-4111-8111-111111111111', 'correct-doctor@example.test', 'active'),
  ('84222222-2222-4222-8222-222222222222', 'correct-assistant@example.test', 'active'),
  ('84333333-3333-4333-8333-333333333333', 'correct-owner@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('84333333-3333-4333-8333-333333333333', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('84333333-1000-4000-8000-000000000001', '84111111-0000-4000-8000-000000000001', '84111111-1111-4111-8111-111111111111', 'active'),
  ('84333333-2000-4000-8000-000000000001', '84111111-0000-4000-8000-000000000001', '84222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('84333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('84333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('84111111-0000-4000-8000-000000000003', '84111111-0000-4000-8000-000000000001', '84111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('84111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '84111111-1111-4111-8111-111111111111', 1),
  ('84111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '84111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('84111111-2222-4222-8222-222222222222', '84111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111'),
  ('84111111-2222-4222-8222-222222222224', '84111111-0000-4000-8000-000000000002', 'GV-000003', 'active', 'MANUAL_REGISTRATION', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('84111111-3333-4333-8333-333333333333', '84111111-0000-4000-8000-000000000001', '84111111-2222-4222-8222-222222222222', 'in_progress', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', 1),
  ('84111111-3333-4333-8333-333333333334', '84111111-0000-4000-8000-000000000002', '84111111-2222-4222-8222-222222222224', 'in_progress', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('84111111-0000-4000-8000-000000000001', '84111111-3333-4333-8333-333333333333', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, approval_status, requested_by_platform_user_id,
  decided_by_platform_user_id, decided_at, decision_reason, idempotency_key
) values
  ('84111111-9111-4111-8111-111111111111', '84111111-0000-4000-8000-000000000001', '84111111-2222-4222-8222-222222222222',
   'measurement_version', '84111111-9111-4111-8111-111111111101', '84111111-9111-4111-8111-111111111102',
   1, 'approved', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for correction fixture', '94111111-9111-4111-8111-111111111121'),
  ('84111111-9111-4111-8111-111111111112', '84111111-0000-4000-8000-000000000001', '84111111-2222-4222-8222-222222222222',
   'hairline_design_version', '84111111-9111-4111-8111-111111111103', '84111111-9111-4111-8111-111111111104',
   1, 'approved', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for correction fixture', '94111111-9111-4111-8111-111111111122'),
  ('84111111-9111-4111-8111-111111111115', '84111111-0000-4000-8000-000000000002', '84111111-2222-4222-8222-222222222224',
   'measurement_version', '84111111-9111-4111-8111-111111111109', '84111111-9111-4111-8111-111111111110',
   1, 'approved', '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for correction fixture', '94111111-9111-4111-8111-111111111125');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('84111111-1111-4111-8111-111111111111', 'clinic', '84111111-0000-4000-8000-000000000001', '84111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'correct-test', null) doctor_session \gset
select graftvision_private.create_application_session('84222222-2222-4222-8222-222222222222', 'clinic', '84111111-0000-4000-8000-000000000001', '84222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'correct-test', null) assistant_session \gset
select graftvision_private.create_application_session('84333333-3333-4333-8333-333333333333', 'platform', null, '84333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'correct-platform', null) platform_session \gset

-- The platform owner registers the versioned rules the correction
-- domain consults; the domain fails closed without them.
select graftvision_private.set_test_tenant_context('84333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '84333333-3333-4333-8333-333333333333', 'report-disclosure-v1',
    '{"description":"Report disclosure and status policy v1 (REPORT-001).","resource_types":["graft_plan_version","measurement_version","hairline_design_version"],"material_fields":["disclosure_class","status"],"disclosure_classes":["internal","patient_safe"],"disclosure_class_immutable":true,"status_transitions":{"draft":["approved","superseded"],"approved":["superseded"],"superseded":[]},"approval_reason_required":true,"supersede_reason_required":true,"sources_require_approved":true}'::jsonb,
    '94111111-1111-4111-8111-111111111111'
  )),
  1, 'platform owner registers report-disclosure-v1'
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '84333333-3333-4333-8333-333333333333', 'report-share-v1',
    '{"description":"Report share policy v1 (REPORT-004).","resource_types":["report"],"material_fields":["share"],"max_link_ttl_hours":72,"max_downloads_per_share":3,"max_active_shares_per_report":2,"max_redeem_attempts_per_hour":5,"recipient_label_max_length":120}'::jsonb,
    '94111111-1111-4111-8111-111111111114'
  )),
  1, 'platform owner registers report-share-v1'
);

select graftvision_private.set_test_tenant_context('84111111-1111-4111-8111-111111111111', '84111111-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Behaviour: correct-to-new-draft
-- ---------------------------------------------------------------------------

select * from graftvision_private.create_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', '84111111-3333-4333-8333-333333333333',
  'Patient summary', 'patient_safe',
  '[{"approval_id":"84111111-9111-4111-8111-111111111111"}]'::jsonb,
  '94111111-1111-4111-8111-111111111101'::uuid
) ra \gset

select * from graftvision_private.approve_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_report_id',
  'Reviewed and approved', '94111111-1111-4111-8111-111111111102'::uuid
) rapprove \gset

select is(
  (select status from public.report where id = :'ra_report_id'),
  'approved', 'report A is approved before correction'
);

select * from graftvision_private.correct_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_report_id',
  'Dosage note was wrong', '94111111-1111-4111-8111-111111111103'::uuid
) corr \gset

select is(:'corr_prior_report_id'::uuid, :'ra_report_id'::uuid, 'correction returns the prior report id');
select is(:'corr_superseded'::boolean, true, 'correction marks the prior report superseded');
select matches(:'corr_new_report_number', '^GV-RPT-[0-9]{6}$', 'new report gets a fresh report number');

select is(
  (select status from public.report where id = :'ra_report_id'),
  'superseded', 'prior report is superseded after correction'
);
select is(
  (select supersede_reason from public.report where id = :'ra_report_id'),
  'Dosage note was wrong', 'supersession carries the correction reason'
);
select is(
  (select status from public.report where id = :'corr_new_report_id'::uuid),
  'draft', 'corrected report starts as a new draft'
);
select is(
  (select version_count from public.report where id = :'corr_new_report_id'::uuid),
  1, 'corrected report starts at version 1'
);
select is(
  (select disclosure_class from public.report where id = :'corr_new_report_id'::uuid),
  'patient_safe', 'corrected report keeps the disclosure class'
);
select is(
  (select title from public.report where id = :'corr_new_report_id'::uuid),
  (select title from public.report where id = :'ra_report_id'),
  'corrected report carries the prior title forward'
);
select is(
  (select report_number from public.report where id = :'corr_new_report_id'::uuid)
    <> (select report_number from public.report where id = :'ra_report_id'),
  true, 'corrected report has a distinct report number'
);
select is(
  (select jsonb_array_length(sources_snapshot)
   from public.report_version where id = :'corr_new_version_id'::uuid),
  1, 'corrected version re-pins the approved sources'
);
select is(
  (select count(*)::integer from public.report_correction
   where prior_report_id = :'ra_report_id' and new_report_id = :'corr_new_report_id'::uuid),
  1, 'correction link is recorded'
);

-- Idempotent replay: the same key returns the same correction.
select * from graftvision_private.correct_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'ra_report_id',
  'Dosage note was wrong', '94111111-1111-4111-8111-111111111103'::uuid
) corr2 \gset

select is(:'corr2_new_report_id'::uuid, :'corr_new_report_id'::uuid, 'replay returns the same new report');
select is(
  (select count(*)::integer from public.report_correction),
  1, 'replay creates no second correction row'
);

-- A changed payload on the same key is rejected.
select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'Different reason', '94111111-1111-4111-8111-111111111103'::uuid)$sql$, :'doctor_session', :'ra_report_id'),
  '%REPORT_IDEMPOTENCY_MISMATCH%', 'correction idempotency mismatch on changed reason'
);

-- Non-approved reports cannot be corrected.
select * from graftvision_private.create_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', '84111111-3333-4333-8333-333333333333',
  'Draft note', 'internal',
  '[{"approval_id":"84111111-9111-4111-8111-111111111112"}]'::jsonb,
  '94111111-1111-4111-8111-111111111104'::uuid
) rb \gset

select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'Try draft', '94111111-1111-4111-8111-111111111105'::uuid)$sql$, :'doctor_session', :'rb_report_id'),
  '%REPORT_STATUS_TRANSITION_INVALID%', 'draft reports cannot be corrected'
);

-- Non-doctors are refused.
select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84222222-2222-4222-8222-222222222222', %L::uuid, 'Assistant try', '94111111-1111-4111-8111-111111111106'::uuid)$sql$, :'assistant_session', :'ra_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'non-doctor cannot correct a report'
);

-- Reasons are mandatory and bounded.
select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, '   ', '94111111-1111-4111-8111-111111111107'::uuid)$sql$, :'doctor_session', :'ra_report_id'),
  '%REPORT_CORRECTION_REASON_REQUIRED%', 'blank correction reason is rejected'
);
select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, %L, '94111111-1111-4111-8111-111111111108'::uuid)$sql$, :'doctor_session', :'ra_report_id', repeat('x', 1001)),
  '%REPORT_CORRECTION_REASON_REQUIRED%', 'over-long correction reason is rejected'
);

-- A source revoked after approval fails the correction instead of leaking.
select * from graftvision_private.create_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', '84111111-3333-4333-8333-333333333333',
  'Second summary', 'patient_safe',
  '[{"approval_id":"84111111-9111-4111-8111-111111111112"}]'::jsonb,
  '94111111-1111-4111-8111-111111111109'::uuid
) rc \gset

select * from graftvision_private.approve_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rc_report_id',
  'Approved', '94111111-1111-4111-8111-111111111110'::uuid
) \gset

select set_config('graftvision.scan_controlled', 'on', true);
update public.approval_request
set approval_status = 'rejected'
where id = '84111111-9111-4111-8111-111111111112';
select set_config('graftvision.scan_controlled', 'off', true);

select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'Try revoked source', '94111111-1111-4111-8111-111111111111'::uuid)$sql$, :'doctor_session', :'rc_report_id'),
  '%REPORT_SOURCE_UNAPPROVED%', 'correction fails when a source was revoked after approval'
);
select is(
  (select status from public.report where id = :'rc_report_id'),
  'approved', 'report C stays approved after the failed correction'
);

-- Cross-clinic isolation: the doctor has no authority in clinic beta.
select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.report (id, clinic_id, patient_id, consultation_id, report_number, title,
  disclosure_class, status, version_count, created_by, updated_by)
values ('94111111-1111-4111-8111-111111111131', '84111111-0000-4000-8000-000000000002',
  '84111111-2222-4222-8222-222222222224', '84111111-3333-4333-8333-333333333334',
  'GV-RPT-009991', 'Beta report', 'internal', 'approved', 1,
  '84111111-1111-4111-8111-111111111111', '84111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84111111-1111-4111-8111-111111111111', '94111111-1111-4111-8111-111111111131'::uuid, 'Cross clinic', '94111111-1111-4111-8111-111111111113'::uuid)$sql$, :'doctor_session'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'cross-clinic correction is refused'
);

-- The correction ledger is append-only.
select throws_like(
  format($sql$update public.report_correction set reason = 'edited' where id = %L::uuid$sql$, (select id from public.report_correction limit 1)),
  '%REPORT_CORRECTION_IMMUTABLE%', 'correction rows cannot be updated'
);
select throws_like(
  format($sql$delete from public.report_correction where id = %L::uuid$sql$, (select id from public.report_correction limit 1)),
  '%REPORT_CORRECTION_IMMUTABLE%', 'correction rows cannot be deleted'
);
select throws_like(
  $sql$insert into public.report_correction (clinic_id, prior_report_id, new_report_id, reason, created_by)
   values ('84111111-0000-4000-8000-000000000001', '84111111-1111-4111-8111-111111111111', '84222222-2222-4222-8222-222222222222', 'direct', '84111111-1111-4111-8111-111111111111')$sql$,
  '%REPORT_CORRECTION_IMMUTABLE%', 'correction rows cannot be inserted directly'
);

-- ---------------------------------------------------------------------------
-- Behaviour: history timeline
-- ---------------------------------------------------------------------------

-- A share on report D exercises delivery-history preservation.
select * from graftvision_private.create_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', '84111111-3333-4333-8333-333333333333',
  'Shared summary', 'patient_safe',
  '[{"approval_id":"84111111-9111-4111-8111-111111111111"}]'::jsonb,
  '94111111-1111-4111-8111-111111111114'::uuid
) rd \gset

select * from graftvision_private.approve_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rd_report_id',
  'Approved for sharing', '94111111-1111-4111-8111-111111111115'::uuid
) \gset

select * from graftvision_private.create_report_share(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rd_report_id',
  'Patient handoff', 24, 2,
  'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  '94111111-1111-4111-8111-111111111116'::uuid
) sh \gset

select * from graftvision_private.correct_report(
  :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rd_report_id',
  'Clarify graft counts', '94111111-1111-4111-8111-111111111117'::uuid
) corrd \gset

select is(
  (select count(*)::integer from graftvision_private.report_history(
    :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rd_report_id')),
  6, 'history covers create/approve/share/supersede/create/correct across the chain'
);

select is(
  (select array_agg(event_type order by event_at, report_number, event_type)
   from graftvision_private.report_history(
     :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rd_report_id')),
  array['report.created', 'report.approved', 'report.share_created', 'report.superseded', 'report.created', 'report.corrected']::text[],
  'history events are ordered and typed'
);

select is(
  (select count(*)::integer from graftvision_private.report_history(
    :'doctor_session', '84111111-1111-4111-8111-111111111111', :'corrd_new_report_id'::uuid)),
  6, 'history from the new draft shows the full chain including the superseded prior'
);

select ok(
  (select bool_and(detail like '%Clarify graft counts%')
   from graftvision_private.report_history(
     :'doctor_session', '84111111-1111-4111-8111-111111111111', :'rd_report_id')
   where event_type = 'report.superseded'),
  'superseded history entries carry the correction reason'
);

-- Shares of the superseded report no longer resolve: links obey policy.
select throws_like(
  format($sql$select graftvision_private.redeem_report_share('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')$sql$),
  '%REPORT_SHARE_SUPERSEDED%', 'share link of a corrected report stops resolving'
);

select throws_like(
  format($sql$select graftvision_private.report_history(%L::uuid, '84111111-1111-4111-8111-111111111111', '94111111-1111-4111-8111-111111111199'::uuid)$sql$, :'doctor_session'),
  '%no rows%', 'history of an unknown report is refused'
);
select throws_like(
  format($sql$select graftvision_private.report_history(%L::uuid, '84222222-2222-4222-8222-222222222222', %L::uuid)$sql$, :'assistant_session', :'rd_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'history is doctor-only'
);

-- The provider identity is bound to the session: a doctor session with a
-- mismatched provider identity is refused.
select throws_like(
  format($sql$select graftvision_private.report_history(%L::uuid, '84222222-2222-4222-8222-222222222222', %L::uuid)$sql$, :'doctor_session', :'rd_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'history rejects a mismatched provider identity'
);

-- Fail closed without the disclosure rule: retire it, then correct.
select graftvision_private.set_test_tenant_context('84333333-3333-4333-8333-333333333333', null);
select graftvision_private.retire_clinical_rule(
  :'platform_session', '84333333-3333-4333-8333-333333333333', 'report-disclosure-v1',
  '94111111-1111-4111-8111-111111111198'::uuid
);
select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '84111111-1111-4111-8111-111111111111', %L::uuid, 'Rule retired probe', '94111111-1111-4111-8111-111111111199'::uuid)$sql$, :'doctor_session', :'rc_report_id'),
  '%REPORT_RULE_UNAVAILABLE%', 'correction fails closed without the disclosure rule'
);

select * from finish();

rollback;
