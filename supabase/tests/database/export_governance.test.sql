-- EXPORT-001 + EXPORT-002 governed export machinery. Synthetic data only.
-- Every assertion runs inside this transaction and is rolled back.
begin;

create extension if not exists pgtap with schema extensions;

select plan(71);

-- ---------------------------------------------------------------------------
-- Static contracts
-- ---------------------------------------------------------------------------

select has_table('public', 'data_export_request', 'export request table exists');
select has_table('public', 'data_export_idempotency', 'export idempotency table exists');
select has_table('public', 'data_export_job', 'export job table exists');
select has_table('public', 'data_export_job_event', 'export job event table exists');
select has_table('public', 'export_delivery_grant', 'delivery grant table exists');
select has_table('public', 'export_delivery_notification', 'delivery notification table exists');
select has_function(
  'graftvision_private', 'request_data_export',
  array['uuid', 'uuid', 'jsonb', 'text', 'uuid'],
  'controlled export request function exists'
);
select has_function(
  'graftvision_private', 'decide_data_export_request',
  array['uuid', 'uuid', 'uuid', 'text', 'text'],
  'controlled export decide function exists'
);
select has_function(
  'graftvision_private', 'claim_data_export_job',
  array['text'],
  'controlled export job claim function exists'
);
select has_function(
  'graftvision_private', 'prepare_data_export_package',
  array['text', 'uuid', 'text'],
  'controlled export package prepare function exists'
);
select has_function(
  'graftvision_private', 'issue_export_delivery_grant',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled delivery grant issue function exists'
);
select has_function(
  'graftvision_private', 'record_export_download',
  array['text', 'text'],
  'controlled download record function exists'
);
select has_function(
  'graftvision_private', 'sweep_expired_export_delivery_grants',
  array[]::text[],
  'grant expiry sweep function exists'
);
select has_function(
  'graftvision_private', 'purge_export_package',
  array['text', 'uuid'],
  'controlled package purge function exists'
);
select has_function(
  'graftvision_private', 'export_policy_rule',
  array[]::text[],
  'export policy rule loader exists'
);
select policies_are('public', 'data_export_request', array[]::name[], 'ordinary export request access is denied');
select policies_are('public', 'data_export_job', array[]::name[], 'ordinary export job access is denied');
select policies_are('public', 'export_delivery_grant', array[]::name[], 'ordinary grant access is denied');
select ok(
  (select pg_get_functiondef('graftvision_private.decide_data_export_request(uuid,uuid,uuid,text,text)'::regprocedure) like '%EXPORT_POLICY_UNDECIDED%'),
  'export approval fails closed without the export policy'
);
select ok(
  (select pg_get_functiondef('graftvision_private.prepare_data_export_package(text,uuid,text)'::regprocedure) like '%EXPORT_PACKAGE_POLICY_UNDECIDED%'),
  'package build fails closed without the export policy'
);
select ok(
  (select pg_get_functiondef('graftvision_private.purge_export_package(text,uuid)'::regprocedure) like '%EXPORT_PURGE_POLICY_UNDECIDED%'),
  'package purge fails closed without the retention policy'
);
select ok(
  graftvision_private.is_valid_audit_action('export.requested'),
  'export.requested is a registered audit action'
);
select ok(
  graftvision_private.is_valid_audit_action('export.delivery_grant_issued'),
  'export.delivery_grant_issued is a registered audit action'
);
select ok(
  graftvision_private.is_valid_audit_action('export.downloaded'),
  'export.downloaded is a registered audit action'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('data_export_request'),
  'data_export_request is a registered audit resource type'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('export_delivery_grant'),
  'export_delivery_grant is a registered audit resource type'
);

-- ---------------------------------------------------------------------------
-- Fixtures: two clinics, owner/admin/plain users, sessions, patients.
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('e1000000-0000-4000-8000-000000000001','export-alpha','Synthetic Export Alpha','active','Asia/Karachi'),
  ('e1000000-0000-4000-8000-000000000002','export-beta','Synthetic Export Beta','active','Asia/Karachi');
insert into public.platform_user (id, external_identity_id, status) values
  ('e2000000-0000-4000-8000-000000000001','f9000000-0000-4000-8000-00000000e001','active'),
  ('e2000000-0000-4000-8000-000000000002','f9000000-0000-4000-8000-00000000e002','active'),
  ('e2000000-0000-4000-8000-000000000003','f9000000-0000-4000-8000-00000000e003','active'),
  ('e2000000-0000-4000-8000-000000000004','f9000000-0000-4000-8000-00000000e004','active'),
  ('e2000000-0000-4000-8000-000000000005','f9000000-0000-4000-8000-00000000e005','active');
insert into public.platform_user_role (platform_user_id, role_code) values
  ('e2000000-0000-4000-8000-000000000005','PLATFORM_OWNER');
insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('e3000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001','active'),
  ('e3000000-0000-4000-8000-000000000002','e1000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000002','active'),
  ('e3000000-0000-4000-8000-000000000003','e1000000-0000-4000-8000-000000000002','e2000000-0000-4000-8000-000000000004','active');
insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('e3000000-0000-4000-8000-000000000001','CLINIC_OWNER'),
  ('e3000000-0000-4000-8000-000000000002','CLINIC_ADMIN'),
  ('e3000000-0000-4000-8000-000000000003','CLINIC_OWNER');

select graftvision_private.create_application_session(
  'e2000000-0000-4000-8000-000000000001','clinic','e1000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000001',clock_timestamp()+interval '1 hour','export-test',null
) owner_session \gset
select graftvision_private.create_application_session(
  'e2000000-0000-4000-8000-000000000002','clinic','e1000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000002',clock_timestamp()+interval '1 hour','export-test',null
) admin_session \gset
select graftvision_private.create_application_session(
  'e2000000-0000-4000-8000-000000000003','clinic','e1000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000003',clock_timestamp()+interval '1 hour','export-test',null
) plain_session \gset
select graftvision_private.create_application_session(
  'e2000000-0000-4000-8000-000000000004','clinic','e1000000-0000-4000-8000-000000000002',
  'e4000000-0000-4000-8000-000000000004',clock_timestamp()+interval '1 hour','export-test',null
) beta_owner_session \gset
select graftvision_private.create_application_session(
  'e2000000-0000-4000-8000-000000000005','platform',null,
  'e4000000-0000-4000-8000-000000000005',clock_timestamp()+interval '1 hour','export-test',null
) platform_session \gset

select * from graftvision_private.create_patient_root(
  :'owner_session','e2000000-0000-4000-8000-000000000001',
  'e6000000-0000-4000-8000-000000000001','active','MANUAL_REGISTRATION'
) \gset patient_
select * from graftvision_private.create_patient_root(
  :'beta_owner_session','e2000000-0000-4000-8000-000000000004',
  'e6000000-0000-4000-8000-000000000002','active','MANUAL_REGISTRATION'
) \gset patient_b_

select graftvision_private.set_test_tenant_context('e1000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Behaviour: request, idempotency, scope validation, authority.
-- ---------------------------------------------------------------------------

select * from graftvision_private.request_data_export(
  :'owner_session','e2000000-0000-4000-8000-000000000001',
  ('{"scope_items":[{"domain":"patient","patient_id":"'||:'patient_id'||'"}]}')::jsonb,
  'Patient requested their records.','e7000000-0000-4000-8000-000000000001'
) rq \gset
select ok(:'rq_is_new', 'new export request reports is_new');
select is(:'rq_status', 'requested', 'new export request is requested');
select is(
  (select count(*) from public.audit_event where action='export.requested' and resource_id=:'rq_request_id'),
  1::bigint, 'request writes export.requested audit'
);

select * from graftvision_private.request_data_export(
  :'owner_session','e2000000-0000-4000-8000-000000000001',
  ('{"scope_items":[{"domain":"patient","patient_id":"'||:'patient_id'||'"}]}')::jsonb,
  'Patient requested their records.','e7000000-0000-4000-8000-000000000001'
) rq2 \gset
select ok(not :'rq2_is_new', 'replay with the same key is not new');
select is(:'rq2_request_id', :'rq_request_id', 'replay returns the existing request');

select throws_like(
  format($sql$select graftvision_private.request_data_export(%L::uuid,'e2000000-0000-4000-8000-000000000001','{"scope_items":[]}'::jsonb,'Other reason.','e7000000-0000-4000-8000-000000000001'::uuid)$sql$, :'owner_session'),
  '%EXPORT_IDEMPOTENCY_MISMATCH%', 'reused key with a different payload is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_data_export(%L::uuid,'e2000000-0000-4000-8000-000000000001','{"scope_items":[]}'::jsonb,'Reason.','e7000000-0000-4000-8000-000000000011'::uuid)$sql$, :'owner_session'),
  '%EXPORT_SCOPE_INVALID%', 'an empty scope is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_data_export(%L::uuid,'e2000000-0000-4000-8000-000000000001','{"scope_items":[{"domain":"nope"}]}'::jsonb,'Reason.','e7000000-0000-4000-8000-000000000012'::uuid)$sql$, :'owner_session'),
  '%EXPORT_SCOPE_INVALID%', 'an unknown scope domain is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_data_export(%L::uuid,'e2000000-0000-4000-8000-000000000001',('{"scope_items":[{"domain":"patient","patient_id":"'||:'patient_b_id'||'"}]}')::jsonb,'Reason.','e7000000-0000-4000-8000-000000000013'::uuid)$sql$, :'owner_session'),
  '%EXPORT_SCOPE_FOREIGN%', 'a patient from another clinic is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_data_export(%L::uuid,'e2000000-0000-4000-8000-000000000003',('{"scope_items":[{"domain":"patient","patient_id":"'||:'patient_id'||'"}]}')::jsonb,'Reason.','e7000000-0000-4000-8000-000000000014'::uuid)$sql$, :'plain_session'),
  '%EXPORT_NOT_CLINIC_AUTHORIZED%', 'a user without a clinic role cannot request'
);
select throws_like(
  format($sql$select graftvision_private.decide_data_export_request(%L::uuid,'e2000000-0000-4000-8000-000000000004',%L::uuid,'approve','x')$sql$, :'beta_owner_session', :'rq_request_id'),
  '%EXPORT_REQUEST_NOT_FOUND%', 'a foreign clinic cannot decide the request'
);

-- ---------------------------------------------------------------------------
-- Fail closed: approval and self-approval without the export policy.
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.decide_data_export_request(%L::uuid,'e2000000-0000-4000-8000-000000000002',%L::uuid,'approve','Scope reviewed.')$sql$, :'admin_session', :'rq_request_id'),
  '%EXPORT_POLICY_UNDECIDED%', 'approval fails closed without the export policy'
);
select throws_like(
  format($sql$select graftvision_private.decide_data_export_request(%L::uuid,'e2000000-0000-4000-8000-000000000001',%L::uuid,'approve','Self approve.')$sql$, :'owner_session', :'rq_request_id'),
  '%EXPORT_SEPARATION_VIOLATED%', 'the requester can never approve their own request'
);

-- ---------------------------------------------------------------------------
-- The synthetic policy is registered: approval, job, package, delivery.
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('e2000000-0000-4000-8000-000000000005', null);
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session','e2000000-0000-4000-8000-000000000005','export-policy-v1',
    '{"description":"Synthetic export policy for pgTAP only.","delivery_grant_ttl_hours":48}'::jsonb,
    'e7000000-0000-4000-8000-000000000021'
  )),
  1, 'platform owner registers export-policy-v1'
);
select graftvision_private.set_test_tenant_context('e1000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000002');

select * from graftvision_private.decide_data_export_request(
  :'admin_session','e2000000-0000-4000-8000-000000000002',:'rq_request_id',
  'approve','Scope reviewed against the synthetic policy.'
) appr \gset
select is(:'appr_status', 'approved', 'approval succeeds with the policy registered');
select is(
  (select count(*) from public.data_export_job where data_export_request_id=:'rq_request_id' and status='queued'),
  1::bigint, 'approval creates a queued job'
);

select * from graftvision_private.claim_data_export_job('export-worker-1') cl \gset
select is(
  :'cl_job_id'::text,
  (select id::text from public.data_export_job where data_export_request_id=:'rq_request_id'),
  'the worker claims the queued job'
);
select is(
  (select status from public.data_export_job where id=:'cl_job_id'),
  'claimed', 'claimed job is claimed'
);
select graftvision_private.progress_data_export_job('export-worker-1',:'cl_job_id','{"step":"collect"}'::jsonb);
select ok(
  (select heartbeat_at is not null from public.data_export_job where id=:'cl_job_id'),
  'progress records a heartbeat'
);
select graftvision_private.prepare_data_export_package('export-worker-1',:'cl_job_id','private/exports/e/package.zip');
select is(
  (select status from public.data_export_job where id=:'cl_job_id'),
  'ready', 'prepared job is ready'
);
select is(
  (select package_storage_key from public.data_export_job where id=:'cl_job_id'),
  'private/exports/e/package.zip', 'package storage key is recorded'
);

select * from graftvision_private.issue_export_delivery_grant(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'cl_job_id',
  'Records Officer','e7000000-0000-4000-8000-000000000031'
) gr \gset
select ok(:'gr_is_new', 'new grant reports is_new');
select ok(:'gr_token' is not null, 'grant token is revealed once');
select ok(:'gr_expires_at'::timestamptz > clock_timestamp(), 'grant expiry is in the future');
select is(
  (select count(*) from public.export_delivery_notification where export_delivery_grant_id=:'gr_grant_id'),
  1::bigint, 'issuance records the named notification'
);

select * from graftvision_private.issue_export_delivery_grant(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'cl_job_id',
  'Records Officer','e7000000-0000-4000-8000-000000000031'
) gr2 \gset
select ok(not :'gr2_is_new', 'grant replay does not create a second grant');
select is(
  (select count(*) from public.export_delivery_grant where data_export_job_id=:'cl_job_id'),
  1::bigint, 'grant replay returns the existing grant'
);

select throws_like(
  $sql$select graftvision_private.record_export_download('nope','ctx')$sql$,
  '%INVALID_EXPORT_GRANT_TOKEN%', 'a malformed token hash is rejected'
);
select throws_like(
  $sql$select graftvision_private.record_export_download('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa','ctx')$sql$,
  '%EXPORT_GRANT_NOT_FOUND%', 'an unknown token hash is rejected'
);
select encode(extensions.digest(:'gr_token','sha256'),'hex') AS token_hash \gset
select * from graftvision_private.record_export_download(:'token_hash','records-office') dl \gset
select is(:'dl_download_count'::integer, 1, 'first download is counted');
select is(
  (select count(*) from public.audit_event where action='export.downloaded' and resource_id=:'gr_grant_id'),
  1::bigint, 'download writes export.downloaded audit'
);

select graftvision_private.revoke_export_delivery_grant(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'gr_grant_id','Recipient left the clinic.'
);
select is(
  (select status from public.export_delivery_grant where id=:'gr_grant_id'),
  'revoked', 'revocation marks the grant revoked'
);
select throws_like(
  format($sql$select graftvision_private.record_export_download(%L,'ctx')$sql$, :'token_hash'),
  '%EXPORT_GRANT_REVOKED%', 'a revoked grant refuses downloads'
);

-- ---------------------------------------------------------------------------
-- Package purge: requested, then policy-gated, then blocked by live grants.
-- ---------------------------------------------------------------------------

select graftvision_private.request_export_package_purge(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'cl_job_id','Grant expired; retention window elapsed.'
);
select is(
  (select package_purge_status from public.data_export_job where id=:'cl_job_id'),
  'requested', 'purge request is recorded'
);
select throws_like(
  format($sql$select graftvision_private.purge_export_package('export-worker-1',%L::uuid)$sql$, :'cl_job_id'),
  '%EXPORT_PURGE_POLICY_UNDECIDED%', 'purge refuses without the retention policy'
);
select * from graftvision_private.issue_export_delivery_grant(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'cl_job_id',
  'Second Officer','e7000000-0000-4000-8000-000000000032'
) grb \gset
select throws_like(
  format($sql$select graftvision_private.purge_export_package('export-worker-1',%L::uuid)$sql$, :'cl_job_id'),
  '%EXPORT_GRANTS_STILL_ACTIVE%', 'purge refuses while a grant is active'
);
select graftvision_private.revoke_export_delivery_grant(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'grb_grant_id','Cleanup.'
);

-- ---------------------------------------------------------------------------
-- Job fail / retry / cancel lifecycle; request cancel; denial; sweep.
-- ---------------------------------------------------------------------------

select * from graftvision_private.request_data_export(
  :'owner_session','e2000000-0000-4000-8000-000000000001',
  ('{"scope_items":[{"domain":"patient","patient_id":"'||:'patient_id'||'"}]}')::jsonb,
  'Second request.','e7000000-0000-4000-8000-000000000041'
) rq3 \gset
select * from graftvision_private.decide_data_export_request(
  :'admin_session','e2000000-0000-4000-8000-000000000002',:'rq3_request_id','approve','Approved.'
) \gset
select * from graftvision_private.claim_data_export_job('export-worker-2') cl2 \gset
select graftvision_private.fail_data_export_job('export-worker-2',:'cl2_job_id','PACKAGE_BUILD_FAILED','zip exploded');
select is(
  (select status from public.data_export_job where id=:'cl2_job_id'),
  'failed', 'failed job is failed'
);
select is(
  (select attempt_count from public.data_export_job where id=:'cl2_job_id'),
  1, 'failure counts the attempt'
);
select graftvision_private.retry_data_export_job('export-worker-2',:'cl2_job_id');
select is(
  (select status from public.data_export_job where id=:'cl2_job_id'),
  'queued', 'retry requeues the job'
);
select * from graftvision_private.claim_data_export_job('export-worker-2') cl3 \gset
select graftvision_private.cancel_data_export_job(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'cl3_job_id','Superseded.'
);
select is(
  (select status from public.data_export_job where id=:'cl3_job_id'),
  'cancelled', 'cancelled job is cancelled'
);

select * from graftvision_private.cancel_data_export_request(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'rq3_request_id','No longer needed.'
) cx \gset
select is(:'cx_status', 'cancelled', 'approved request cancels');
select throws_like(
  format($sql$select graftvision_private.cancel_data_export_request(%L::uuid,'e2000000-0000-4000-8000-000000000001',%L::uuid,'Again.')$sql$, :'owner_session', :'cx_request_id'),
  '%EXPORT_REQUEST_NOT_CANCELLABLE%', 'a cancelled request cannot cancel again'
);

select * from graftvision_private.request_data_export(
  :'admin_session','e2000000-0000-4000-8000-000000000002',
  ('{"scope_items":[{"domain":"patient","patient_id":"'||:'patient_id'||'"}]}')::jsonb,
  'Fourth request.','e7000000-0000-4000-8000-000000000051'
) rq4 \gset
select * from graftvision_private.decide_data_export_request(
  :'owner_session','e2000000-0000-4000-8000-000000000001',:'rq4_request_id','deny','Scope too broad.'
) dn \gset
select is(:'dn_status', 'denied', 'denial succeeds');
select is(
  (select count(*) from public.data_export_job where data_export_request_id=:'rq4_request_id'),
  0::bigint, 'denial creates no job'
);

select is(
  graftvision_private.sweep_expired_export_delivery_grants(),
  0, 'sweep expires nothing when no grant is due'
);

rollback;
