-- REPORT-006 report security gates: internal leakage, approval bypass,
-- metadata/share lifecycle, and the PDF gate suite.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(46);

-- ---------------------------------------------------------------------------
-- Static contract checks: what a share link may ever expose
-- ---------------------------------------------------------------------------

select has_function(
  'graftvision_private', 'redeem_report_share',
  array['text'],
  'controlled share redeem function exists'
);
select has_function(
  'graftvision_private', 'request_report_pdf',
  array['uuid', 'uuid', 'uuid', 'uuid'],
  'controlled PDF request function exists'
);

-- The redeem contract is fixed: identifiers and counters only. No title,
-- no sources, no clinical content may ever cross a share link.
select is(
  (select array_agg(a.attname::text order by a.attnum)
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   join pg_type t on t.oid = p.prorettype
   join pg_class c on c.oid = t.typrelid
   join pg_attribute a on a.attrelid = c.oid
   where n.nspname = 'graftvision_private'
     and p.proname = 'redeem_report_share'
     and a.attnum > 0 and not a.attisdropped),
  array['share_id', 'report_id', 'report_version_id', 'report_number', 'version_number', 'downloads_remaining'],
  'redeem exposes identifiers and counters only, never clinical content'
);

select is(
  (select count(*)::integer from information_schema.columns
   where table_schema = 'public' and table_name = 'report_share'
     and column_name = 'token'),
  0,
  'no plaintext token column exists on the share ledger'
);

select ok(
  (select pg_get_functiondef('graftvision_private.redeem_report_share(text)'::regprocedure) like '%REPORT_SHARE_SUPERSEDED%'),
  'redeem re-checks live eligibility and kills stale links'
);
select ok(
  (select pg_get_functiondef('graftvision_private.request_report_pdf(uuid,uuid,uuid,uuid)'::regprocedure) like '%REPORT_PDF_NOT_APPROVED%'),
  'PDF request gates on the approved status'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('85111111-1111-4111-8111-111111111111', 'gate-doctor@example.test'),
  ('85222222-2222-4222-8222-222222222222', 'gate-assistant@example.test'),
  ('85333333-3333-4333-8333-333333333333', 'gate-owner@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('85111111-0000-4000-8000-000000000001', 'gate-alpha', 'Gate Alpha', 'active', 'Asia/Karachi'),
  ('85111111-0000-4000-8000-000000000002', 'gate-beta', 'Gate Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('85111111-1111-4111-8111-111111111111', 'gate-doctor@example.test', 'active'),
  ('85222222-2222-4222-8222-222222222222', 'gate-assistant@example.test', 'active'),
  ('85333333-3333-4333-8333-333333333333', 'gate-owner@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('85333333-3333-4333-8333-333333333333', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('85333333-1000-4000-8000-000000000001', '85111111-0000-4000-8000-000000000001', '85111111-1111-4111-8111-111111111111', 'active'),
  ('85333333-2000-4000-8000-000000000001', '85111111-0000-4000-8000-000000000001', '85222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('85333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('85333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('85111111-0000-4000-8000-000000000003', '85111111-0000-4000-8000-000000000001', '85111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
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
  ('85111111-2222-4222-8222-222222222222', '85111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111'),
  ('85111111-2222-4222-8222-222222222224', '85111111-0000-4000-8000-000000000002', 'GV-000003', 'active', 'MANUAL_REGISTRATION', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('85111111-3333-4333-8333-333333333333', '85111111-0000-4000-8000-000000000001', '85111111-2222-4222-8222-222222222222', 'in_progress', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', 1),
  ('85111111-3333-4333-8333-333333333334', '85111111-0000-4000-8000-000000000002', '85111111-2222-4222-8222-222222222224', 'in_progress', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('85111111-0000-4000-8000-000000000001', '85111111-3333-4333-8333-333333333333', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111');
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
   'Approved for gate fixture', '95111111-9111-4111-8111-111111111121'),
  ('85111111-9111-4111-8111-111111111112', '85111111-0000-4000-8000-000000000001', '85111111-2222-4222-8222-222222222222',
   'hairline_design_version', '85111111-9111-4111-8111-111111111103', '85111111-9111-4111-8111-111111111104',
   1, 'approved', '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for gate fixture', '95111111-9111-4111-8111-111111111122');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('85111111-1111-4111-8111-111111111111', 'clinic', '85111111-0000-4000-8000-000000000001', '85111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'gate-test', null) doctor_session \gset
select graftvision_private.create_application_session('85222222-2222-4222-8222-222222222222', 'clinic', '85111111-0000-4000-8000-000000000001', '85222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'gate-test', null) assistant_session \gset
select graftvision_private.create_application_session('85333333-3333-4333-8333-333333333333', 'platform', null, '85333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'gate-platform', null) platform_session \gset

-- Every gate fails closed without its versioned rule.
select throws_like(
  format($sql$select graftvision_private.create_report(%L::uuid, '85111111-1111-4111-8111-111111111111', '85111111-3333-4333-8333-333333333333', 'No rule', 'internal', '[{"approval_id":"85111111-9111-4111-8111-111111111111"}]'::jsonb, '95111111-1111-4111-8111-111111111101'::uuid)$sql$, :'doctor_session'),
  '%REPORT_RULE_UNAVAILABLE%', 'report writes fail closed without the disclosure rule'
);

select graftvision_private.set_test_tenant_context('85333333-3333-4333-8333-333333333333', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-disclosure-v1',
    '{"description":"Report disclosure and status policy v1 (REPORT-001).","resource_types":["graft_plan_version","measurement_version","hairline_design_version"],"material_fields":["disclosure_class","status"],"disclosure_classes":["internal","patient_safe"],"disclosure_class_immutable":true,"status_transitions":{"draft":["approved","superseded"],"approved":["superseded"],"superseded":[]},"approval_reason_required":true,"supersede_reason_required":true,"sources_require_approved":true}'::jsonb,
    '95111111-1111-4111-8111-111111111111'
  )),
  1, 'platform owner registers report-disclosure-v1'
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-content-v1',
    '{"description":"Report content checklist policy v1 (REPORT-002).","resource_types":["measurement_version"],"material_fields":["section_kind","disclosure_class","provenance"],"section_kinds":["summary","findings","measurements","plan","doctor_notes","ai_proposal"],"required_sections":{"internal":["summary","findings","measurements","plan"],"patient_safe":["summary","plan"]},"ai_proposal_section_kind":"ai_proposal"}'::jsonb,
    '95111111-1111-4111-8111-111111111112'
  )),
  1, 'platform owner registers report-content-v1'
);

select is(
  (select payload -> 'required_sections' -> 'patient_safe'
   from public.clinical_rule
   where rule_key = 'report-content-v1' and effective_to is null),
  '["summary", "plan"]'::jsonb,
  'patient_safe reports are restricted to summary and plan sections'
);

select graftvision_private.set_test_tenant_context('85111111-1111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Fixture reports: internal approved, patient_safe approved, draft
-- ---------------------------------------------------------------------------

select * from graftvision_private.create_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', '85111111-3333-4333-8333-333333333333',
  'Internal note', 'internal',
  '[{"approval_id":"85111111-9111-4111-8111-111111111111"}]'::jsonb,
  '95111111-1111-4111-8111-111111111113'::uuid
) ri \gset
select * from graftvision_private.approve_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ri_report_id',
  'Internal approval', '95111111-1111-4111-8111-111111111114'::uuid
) \gset

select * from graftvision_private.create_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', '85111111-3333-4333-8333-333333333333',
  'Patient summary', 'patient_safe',
  '[{"approval_id":"85111111-9111-4111-8111-111111111112"}]'::jsonb,
  '95111111-1111-4111-8111-111111111115'::uuid
) rs \gset
select * from graftvision_private.approve_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'rs_report_id',
  'Patient approval', '95111111-1111-4111-8111-111111111116'::uuid
) \gset

select * from graftvision_private.create_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', '85111111-3333-4333-8333-333333333333',
  'Draft note', 'patient_safe',
  '[{"approval_id":"85111111-9111-4111-8111-111111111111"}]'::jsonb,
  '95111111-1111-4111-8111-111111111117'::uuid
) rd \gset

-- ---------------------------------------------------------------------------
-- Internal leakage gates: nothing internal may cross a share link
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'Handoff', 24, 2, '95111111-1111-4111-8111-111111111118'::uuid)$sql$, :'doctor_session', :'ri_report_id'),
  '%REPORT_SHARE_RULE_UNAVAILABLE%', 'share creation fails closed without the share rule'
);

select graftvision_private.set_test_tenant_context('85333333-3333-4333-8333-333333333333', null);
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-share-v1',
    '{"description":"Report share policy v1 (REPORT-004).","resource_types":["report"],"material_fields":["share"],"max_link_ttl_hours":72,"max_downloads_per_share":3,"max_active_shares_per_report":2,"max_redeem_attempts_per_hour":5,"recipient_label_max_length":120}'::jsonb,
    '95111111-1111-4111-8111-111111111119'
  )),
  1, 'platform owner registers report-share-v1'
);
select graftvision_private.set_test_tenant_context('85111111-1111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'Handoff', 24, 2, '95111111-1111-4111-8111-111111111120'::uuid)$sql$, :'doctor_session', :'ri_report_id'),
  '%REPORT_SHARE_NOT_ELIGIBLE%', 'approved INTERNAL reports can never be shared'
);
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc', 'Handoff', 24, 2, '95111111-1111-4111-8111-111111111121'::uuid)$sql$, :'doctor_session', :'rd_report_id'),
  '%REPORT_SHARE_NOT_ELIGIBLE%', 'draft reports can never be shared'
);

-- A rogue share row smuggled past creation still cannot resolve: redeem
-- re-checks the live report row, not the share row.
select set_config('graftvision.report_share_controlled', 'on', true);
insert into public.report_share (
  clinic_id, report_id, report_version_id, report_number, version_number,
  disclosure_class, recipient_label, token_sha256, expires_at, max_downloads,
  created_by, updated_by
)
select
  r.clinic_id, r.id, r.current_version_id, r.report_number, r.version_count,
  'patient_safe', 'Rogue', 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd',
  clock_timestamp() + interval '1 hour', 3,
  '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111'
from public.report r
where r.id = :'ri_report_id';
select set_config('graftvision.report_share_controlled', 'off', true);

select throws_like(
  $sql$select graftvision_private.redeem_report_share('dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd')$sql$,
  '%REPORT_SHARE_SUPERSEDED%', 'rogue share pointing at an internal report cannot resolve'
);

-- The smuggled row is cleaned up so later lifecycle assertions start clean.
select set_config('graftvision.report_share_controlled', 'on', true);
delete from public.report_share where token_sha256 = 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd';
select set_config('graftvision.report_share_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Approval bypass gates
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '85222222-2222-4222-8222-222222222222', %L::uuid, 'Assistant approval', '95111111-1111-4111-8111-111111111122'::uuid)$sql$, :'assistant_session', :'rd_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'assistants cannot approve reports'
);
select throws_like(
  format($sql$select graftvision_private.approve_report(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, 'Double approval', '95111111-1111-4111-8111-111111111123'::uuid)$sql$, :'doctor_session', :'rs_report_id'),
  '%REPORT_STATUS_TRANSITION_INVALID%', 'approved reports cannot be approved again'
);
select throws_like(
  format($sql$select graftvision_private.save_report_version(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, 'Sneaky edit', '[{"approval_id":"85111111-9111-4111-8111-111111111111"}]'::jsonb, 2, '95111111-1111-4111-8111-111111111124'::uuid)$sql$, :'doctor_session', :'rs_report_id'),
  '%REPORT_STATUS_TRANSITION_INVALID%', 'approved reports are frozen against new versions'
);
select throws_like(
  format($sql$select graftvision_private.correct_report(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, 'Correct a draft', '95111111-1111-4111-8111-111111111125'::uuid)$sql$, :'doctor_session', :'rd_report_id'),
  '%REPORT_STATUS_TRANSITION_INVALID%', 'draft reports cannot be corrected'
);
select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '85222222-2222-4222-8222-222222222222', %L::uuid, 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee', 'Handoff', 24, 2, '95111111-1111-4111-8111-111111111126'::uuid)$sql$, :'assistant_session', :'rs_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'assistants cannot create share links'
);

-- Cross-clinic isolation on the share path.
select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.report (id, clinic_id, patient_id, consultation_id, report_number, title,
  disclosure_class, status, version_count, created_by, updated_by)
values ('95111111-1111-4111-8111-111111111131', '85111111-0000-4000-8000-000000000002',
  '85111111-2222-4222-8222-222222222224', '85111111-3333-4333-8333-333333333334',
  'GV-RPT-009991', 'Beta report', 'patient_safe', 'approved', 1,
  '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select throws_like(
  format($sql$select graftvision_private.create_report_share(%L::uuid, '85111111-1111-4111-8111-111111111111', '95111111-1111-4111-8111-111111111131'::uuid, 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff', 'Handoff', 24, 2, '95111111-1111-4111-8111-111111111127'::uuid)$sql$, :'doctor_session'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'cross-clinic share creation is refused'
);

-- ---------------------------------------------------------------------------
-- Share lifecycle and metadata gates
-- ---------------------------------------------------------------------------

select * from graftvision_private.create_report_share(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'rs_report_id',
  'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  'Patient handoff', 24, 3, '95111111-1111-4111-8111-111111111128'::uuid
) sh \gset

select is(:'sh_is_new'::boolean, true, 'first share creation issues a link');
select is(
  (select token_sha256 ~ '^[a-f0-9]{64}$' from public.report_share where id = :'sh_share_id'::uuid),
  true, 'only the token hash is stored, never the plaintext'
);

-- Idempotent replay re-issues nothing.
select * from graftvision_private.create_report_share(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'rs_report_id',
  'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  'Patient handoff', 24, 3, '95111111-1111-4111-8111-111111111128'::uuid
) sh2 \gset
select is(:'sh2_is_new'::boolean, false, 'share replay re-issues no token');
select is(:'sh2_share_id'::uuid, :'sh_share_id'::uuid, 'share replay returns the same link');

-- Download consumes the bounded allowance.
select * from graftvision_private.redeem_report_share('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa') r1 \gset
select is(:'r1_downloads_remaining'::integer, 2, 'first download leaves two remaining');

-- Share audit metadata carries no recipient label and no content.
select ok(
  not (select bool_or(metadata ? 'recipient_label') from public.audit_event where action = 'report.share_created'),
  'share creation audit carries no recipient label'
);
select ok(
  not (select bool_or(metadata ? 'recipient_label') from public.audit_event where action = 'report.share_downloaded'),
  'share download audit carries no recipient label'
);

-- The share event ledger is append-only.
select throws_like(
  format($sql$update public.report_share_event set download_count = 99 where share_id = %L::uuid$sql$, :'sh_share_id'),
  '%REPORT_SHARE_EVENT_IMMUTABLE%', 'share events cannot be rewritten'
);

-- Revocation ends the link permanently.
select * from graftvision_private.revoke_report_share(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'sh_share_id',
  'Patient requested removal', '95111111-1111-4111-8111-111111111129'::uuid
) \gset
select throws_like(
  $sql$select graftvision_private.redeem_report_share('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')$sql$,
  '%REPORT_SHARE_REVOKED%', 'revoked links never resolve again'
);

-- Expiry ends the link permanently: insert a row whose whole window is in
-- the past (expires_at > created_at still holds), so redeem flips it.
select set_config('graftvision.report_share_controlled', 'on', true);
insert into public.report_share (
  clinic_id, report_id, report_version_id, report_number, version_number,
  disclosure_class, recipient_label, token_sha256, expires_at, max_downloads,
  created_by, updated_by, created_at, updated_at
)
select
  r.clinic_id, r.id, r.current_version_id, r.report_number, r.version_count,
  'patient_safe', 'Second handoff', 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  clock_timestamp() - interval '1 minute', 3,
  '85111111-1111-4111-8111-111111111111', '85111111-1111-4111-8111-111111111111',
  clock_timestamp() - interval '2 hours', clock_timestamp() - interval '2 hours'
from public.report r
where r.id = :'rs_report_id';
select set_config('graftvision.report_share_controlled', 'off', true);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb')$sql$,
  '%REPORT_SHARE_EXPIRED%', 'expired links never resolve again'
);
select is(
  (select status from public.report_share where token_sha256 = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
  'expired', 'expiry transition is persisted on the share row'
);

-- Brute-force redemption is rate-limited per token.
select throws_like(
  $sql$select graftvision_private.redeem_report_share('cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'unknown token attempt 1'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'unknown token attempt 2'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'unknown token attempt 3'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'unknown token attempt 4'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc')$sql$,
  '%REPORT_SHARE_NOT_FOUND%', 'unknown token attempt 5'
);
select throws_like(
  $sql$select graftvision_private.redeem_report_share('cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc')$sql$,
  '%REPORT_SHARE_RATE_LIMITED%', 'unknown token attempt 6 is rate-limited'
);

-- Supersession kills live links (correction path): a fresh active link
-- on the still-approved report must stop resolving after correction.
select * from graftvision_private.create_report_share(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'rs_report_id',
  'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',
  'Third handoff', 24, 3, '95111111-1111-4111-8111-111111111137'::uuid
) sh4 \gset
select is(:'sh4_is_new'::boolean, true, 'active link exists before correction');

select * from graftvision_private.correct_report(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'rs_report_id',
  'Gate correction', '95111111-1111-4111-8111-111111111131'::uuid
) \gset
select throws_like(
  $sql$select graftvision_private.redeem_report_share('eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee')$sql$,
  '%REPORT_SHARE_SUPERSEDED%', 'supersession kills live share links'
);

-- History stays doctor-only.
select throws_like(
  format($sql$select graftvision_private.report_history(%L::uuid, '85222222-2222-4222-8222-222222222222', %L::uuid)$sql$, :'assistant_session', :'rs_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'report history is doctor-only'
);

-- ---------------------------------------------------------------------------
-- PDF gate suite
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, '95111111-1111-4111-8111-111111111132'::uuid)$sql$, :'doctor_session', :'rs_report_id'),
  '%REPORT_PDF_RULE_UNAVAILABLE%', 'PDF requests fail closed without the render rule'
);

select graftvision_private.set_test_tenant_context('85333333-3333-4333-8333-333333333333', null);
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '85333333-3333-4333-8333-333333333333', 'report-pdf-v1',
    '{"description":"Report PDF rendering policy v1 (REPORT-003).","resource_types":["measurement_version"],"material_fields":["pdf_render"],"max_attempts":3,"watermark_required":true,"preliminary_marking":"Contains AI-assisted proposal content — provisional, not a clinical decision.","metadata_sanitization_required":true,"allowed_failure_codes":["RENDER_TIMEOUT","WORKER_ERROR","SNAPSHOT_MISMATCH","STORAGE_ERROR"]}'::jsonb,
    '95111111-1111-4111-8111-111111111133'
  )),
  1, 'platform owner registers report-pdf-v1'
);
select graftvision_private.set_test_tenant_context('85111111-1111-4111-8111-111111111111', '85111111-0000-4000-8000-000000000001');

select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85111111-1111-4111-8111-111111111111', %L::uuid, '95111111-1111-4111-8111-111111111134'::uuid)$sql$, :'doctor_session', :'rd_report_id'),
  '%REPORT_PDF_NOT_APPROVED%', 'draft reports can never render a PDF'
);
select throws_like(
  format($sql$select graftvision_private.request_report_pdf(%L::uuid, '85222222-2222-4222-8222-222222222222', %L::uuid, '95111111-1111-4111-8111-111111111135'::uuid)$sql$, :'assistant_session', :'rs_report_id'),
  '%REPORT_NOT_DOCTOR_AUTHORIZED%', 'assistants cannot request PDF renders'
);

-- Internal reports render only with the INTERNAL watermark, for the
-- doctor's eyes: the watermark keeps the disclosure class visible.
select * from graftvision_private.request_report_pdf(
  :'doctor_session', '85111111-1111-4111-8111-111111111111', :'ri_report_id',
  '95111111-1111-4111-8111-111111111136'::uuid
) pdf \gset
select ok(
  :'pdf_watermark_lines'::text like '%INTERNAL — clinic use only%',
  'internal PDF renders carry the INTERNAL watermark'
);

select * from finish();

rollback;
