-- APPROVAL-002 reusable approval domain tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(55);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'approval_request', 'approval request table exists');
select has_table('public', 'approval_idempotency', 'approval idempotency table exists');

select has_function(
  'graftvision_private', 'assert_approval_doctor_authority', array['uuid', 'uuid'],
  'Doctor authority assertion function exists'
);
select has_function(
  'graftvision_private', 'submit_approval',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid', 'uuid', 'integer', 'jsonb', 'uuid', 'uuid'],
  'controlled approval submission function exists'
);
select has_function(
  'graftvision_private', 'approve_approval',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'uuid'],
  'controlled approval approval function exists'
);
select has_function(
  'graftvision_private', 'reject_approval',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled approval rejection function exists'
);
select has_function(
  'graftvision_private', 'amend_approval',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'controlled approval amendment function exists'
);
select has_function(
  'graftvision_private', 'supersede_approval',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid'],
  'controlled approval supersession function exists'
);

select col_not_null('public', 'approval_request', 'clinic_id', 'approval request is tenant bound');
select col_not_null('public', 'approval_request', 'resource_type', 'approval resource type is required');
select col_not_null('public', 'approval_request', 'source_revision', 'approval source revision is required');
select col_not_null('public', 'approval_request', 'approval_status', 'approval status is required');
select col_not_null('public', 'approval_idempotency', 'payload_hash', 'approval idempotency payload is required');

select policies_are('public', 'approval_request', array[]::name[], 'ordinary approval request access is denied');
select policies_are('public', 'approval_idempotency', array[]::name[], 'ordinary approval idempotency access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.submit_approval(uuid,uuid,uuid,text,uuid,uuid,integer,jsonb,uuid,uuid)'::regprocedure) like '%APPROVAL_NOT_DOCTOR_AUTHORIZED%'),
  'submission asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_approval(uuid,uuid,uuid,text,uuid,uuid,integer,jsonb,uuid,uuid)'::regprocedure) like '%IDEMPOTENCY_KEY_REUSED%'),
  'submission rejects reused idempotency keys'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_approval(uuid,uuid,uuid,text,uuid,uuid,integer,jsonb,uuid,uuid)'::regprocedure) like '%approval.submitted%'),
  'submission writes the approval audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_approval(uuid,uuid,uuid,text,uuid,uuid,integer,jsonb,uuid,uuid)'::regprocedure) like '%request_family = ''submit''%'),
  'submission uses a separate idempotency family'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_approval(uuid,uuid,uuid,text,uuid,uuid,integer,jsonb,uuid,uuid)'::regprocedure) like '%APPROVAL_DEPENDENCY_REVISIONS_INVALID%'),
  'submission validates dependency revision pins'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_approval(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%APPROVAL_SOURCE_REVISION_CONFLICT%'),
  'approval rejects stale source revisions'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_approval(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%APPROVAL_NOT_SUBMITTED%'),
  'approval requires submitted state'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_approval(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%approval.approved%'),
  'approval writes the approval audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_approval(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%for update%'),
  'approval locks the approval row'
);
select ok(
  (select pg_get_functiondef('graftvision_private.approve_approval(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%set_config(''graftvision.scan_controlled'', ''on'', true)%'),
  'approval uses controlled mutation context'
);
select ok(
  (select pg_get_functiondef('graftvision_private.supersede_approval(uuid,uuid,uuid,uuid,uuid)'::regprocedure) like '%APPROVAL_SUPERSEDE_MISMATCH%'),
  'supersession rejects mismatched replacement approvals'
);
select ok(
  (select pg_get_functiondef('graftvision_private.reject_approval(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%APPROVAL_REASON_REQUIRED%'),
  'rejection requires a decision reason'
);

-- ---------------------------------------------------------------------------
-- Behavioural fixtures: two clinics, verified Doctors, one non-Doctor
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('e2000000-0000-4000-8000-000000000001', 'approval-a', 'Approval Clinic A', 'active'),
  ('e2000000-0000-4000-8000-000000000002', 'approval-b', 'Approval Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('e1000000-0000-4000-8000-000000000001', 'approval-owner-a@example.test', 'active'),
  ('e1000000-0000-4000-8000-000000000002', 'approval-admin-a@example.test', 'active'),
  ('e1000000-0000-4000-8000-000000000003', 'approval-doctor-a@example.test', 'active'),
  ('e1000000-0000-4000-8000-000000000004', 'approval-doctor-a2@example.test', 'active'),
  ('e1000000-0000-4000-8000-000000000005', 'approval-owner-b@example.test', 'active'),
  ('e1000000-0000-4000-8000-000000000006', 'approval-doctor-b@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('e3000000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001', 'active'),
  ('e3000000-0000-4000-8000-000000000002', 'e2000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000002', 'active'),
  ('e3000000-0000-4000-8000-000000000003', 'e2000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000003', 'active'),
  ('e3000000-0000-4000-8000-000000000004', 'e2000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000004', 'active'),
  ('e3000000-0000-4000-8000-000000000005', 'e2000000-0000-4000-8000-000000000002', 'e1000000-0000-4000-8000-000000000005', 'active'),
  ('e3000000-0000-4000-8000-000000000006', 'e2000000-0000-4000-8000-000000000002', 'e1000000-0000-4000-8000-000000000006', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('e3000000-0000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('e3000000-0000-4000-8000-000000000002', 'CLINIC_ADMIN'),
  ('e3000000-0000-4000-8000-000000000003', 'DOCTOR'),
  ('e3000000-0000-4000-8000-000000000004', 'DOCTOR'),
  ('e3000000-0000-4000-8000-000000000005', 'CLINIC_OWNER'),
  ('e3000000-0000-4000-8000-000000000006', 'DOCTOR');

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000001', 'clinic',
  'e2000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000001',
  clock_timestamp() + interval '1 hour', 'approval-owner-a', null
) as owner_session \gset

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000002', 'clinic',
  'e2000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000002',
  clock_timestamp() + interval '1 hour', 'approval-admin-a', null
) as admin_session \gset

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000003', 'clinic',
  'e2000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000003',
  clock_timestamp() + interval '1 hour', 'approval-doctor-a', null
) as doctor_session \gset

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000004', 'clinic',
  'e2000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000004',
  clock_timestamp() + interval '1 hour', 'approval-doctor-a2', null
) as doctor2_session \gset

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000005', 'clinic',
  'e2000000-0000-4000-8000-000000000002',
  'e4000000-0000-4000-8000-000000000005',
  clock_timestamp() + interval '1 hour', 'approval-owner-b', null
) as owner_b_session \gset

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000006', 'clinic',
  'e2000000-0000-4000-8000-000000000002',
  'e4000000-0000-4000-8000-000000000006',
  clock_timestamp() + interval '1 hour', 'approval-doctor-b', null
) as doctor_b_session \gset

-- Verify the three Doctors through their clinic owners.
select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001'
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', 'e1000000-0000-4000-8000-000000000003',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', 'e1000000-0000-4000-8000-000000000003',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-APPR-001', null
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', 'e1000000-0000-4000-8000-000000000004',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', 'e1000000-0000-4000-8000-000000000004',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-APPR-002', null
);

select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000005',
  'e2000000-0000-4000-8000-000000000002'
);

select graftvision_private.transition_doctor_verification(
  :'owner_b_session', 'e1000000-0000-4000-8000-000000000006',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_b_session', 'e1000000-0000-4000-8000-000000000006',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-APPR-003', null
);

-- ---------------------------------------------------------------------------
-- Submit, idempotency, and concurrency
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000003',
  'e2000000-0000-4000-8000-000000000001'
);

select * from graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'graft_plan_version',
  'e9000000-0000-4000-8000-000000000001',
  'e9000000-0000-4000-8000-000000000002',
  3,
  '{"region_revision": 5, "measurement_revision": 2}'::jsonb,
  null,
  'e8000000-0000-4000-8000-000000000001'
) as submission \gset approval_

select is(
  :'approval_approval_status', 'submitted',
  'submit creates a submitted approval request'
);

select is(
  (select source_revision from public.approval_request where id = :'approval_approval_id'),
  3,
  'submit pins the exact source revision'
);

select is(
  (select dependency_revisions from public.approval_request where id = :'approval_approval_id'),
  '{"region_revision": 5, "measurement_revision": 2}'::jsonb,
  'submit pins the exact dependency revisions'
);

select * from graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'graft_plan_version',
  'e9000000-0000-4000-8000-000000000001',
  'e9000000-0000-4000-8000-000000000002',
  3,
  '{"region_revision": 5, "measurement_revision": 2}'::jsonb,
  null,
  'e8000000-0000-4000-8000-000000000001'
) as replay \gset replay_

select is(
  :'replay_approval_id', :'approval_approval_id',
  'replaying the same idempotency key and payload returns the same approval'
);
select is(:'replay_is_new', false, 'replay reports the result as not new');

select throws_ok(
  $$
    select graftvision_private.submit_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000003'),
      'e2000000-0000-4000-8000-000000000001',
      null,
      'graft_plan_version',
      'e9000000-0000-4000-8000-000000000001',
      'e9000000-0000-4000-8000-00000000ffff',
      3,
      '{"region_revision": 5, "measurement_revision": 2}'::jsonb,
      null,
      'e8000000-0000-4000-8000-000000000001'
    )
  $$,
  '22023',
  'IDEMPOTENCY_KEY_REUSED',
  'reusing an idempotency key with a different payload is rejected'
);

select throws_ok(
  $$
    select graftvision_private.submit_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000003'),
      'e2000000-0000-4000-8000-000000000001',
      null,
      'graft_plan_version',
      'e9000000-0000-4000-8000-000000000001',
      'e9000000-0000-4000-8000-000000000002',
      3,
      '{"region_revision": 5, "measurement_revision": 2}'::jsonb,
      null,
      'e8000000-0000-4000-8000-000000000002'
    )
  $$,
  '23505',
  'duplicate key value violates unique constraint "approval_request_one_open_per_root"',
  'a concurrent second open request for the same resource root is rejected'
);

-- ---------------------------------------------------------------------------
-- Approve with exact revision, audit, replay, and conflict
-- ---------------------------------------------------------------------------

select * from graftvision_private.approve_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  :'approval_approval_id',
  3,
  'Synthetic review complete',
  'e8000000-0000-4000-8000-000000000003'
) as approval \gset decision_

select is(:'decision_approval_status', 'approved', 'approve transitions a submitted request to approved');
select is(:'decision_is_new', true, 'approve reports the decision as new');

select is(
  (select count(*)::bigint from public.audit_event
   where action = 'approval.approved' and resource_id = :'approval_approval_id'),
  1::bigint,
  'approve writes exactly one approval audit event'
);

select * from graftvision_private.approve_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  :'approval_approval_id',
  3,
  'Synthetic review complete',
  'e8000000-0000-4000-8000-000000000003'
) as approval_replay \gset decision_replay_

select is(:'decision_replay_is_new', false, 'replaying an approval decision returns the recorded result');

select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000004',
  'e2000000-0000-4000-8000-000000000001'
);

select throws_ok(
  $$
    select graftvision_private.approve_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000004'),
      'e2000000-0000-4000-8000-000000000001',
      (select id from public.approval_request where resource_root_id = 'e9000000-0000-4000-8000-000000000001' and approval_status = 'approved'),
      3,
      'Second approver attempt',
      'e8000000-0000-4000-8000-000000000004'
    )
  $$,
  '22023',
  'APPROVAL_NOT_SUBMITTED',
  'a second approver cannot re-approve a decided request'
);

select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000003',
  'e2000000-0000-4000-8000-000000000001'
);

select * from graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'measurement_version',
  'e9000000-0000-4000-8000-000000000010',
  'e9000000-0000-4000-8000-000000000011',
  2,
  '{}'::jsonb,
  null,
  'e8000000-0000-4000-8000-000000000005'
) as stale_setup \gset stale_

select throws_ok(
  $$
    select graftvision_private.approve_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000003'),
      'e2000000-0000-4000-8000-000000000001',
      (select id from public.approval_request where resource_root_id = 'e9000000-0000-4000-8000-000000000010'),
      1,
      'Stale revision attempt',
      'e8000000-0000-4000-8000-000000000006'
    )
  $$,
  '40001',
  'APPROVAL_SOURCE_REVISION_CONFLICT',
  'approve rejects a stale expected source revision'
);

-- ---------------------------------------------------------------------------
-- Reject and amend require reasons
-- ---------------------------------------------------------------------------

select * from graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'hairline_design_version',
  'e9000000-0000-4000-8000-000000000003',
  'e9000000-0000-4000-8000-000000000004',
  1,
  '{}'::jsonb,
  null,
  'e8000000-0000-4000-8000-000000000007'
) as reject_setup \gset reject_

select throws_ok(
  $$
    select graftvision_private.reject_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000003'),
      'e2000000-0000-4000-8000-000000000001',
      (select id from public.approval_request where resource_root_id = 'e9000000-0000-4000-8000-000000000003'),
      null,
      'e8000000-0000-4000-8000-000000000008'
    )
  $$,
  '22023',
  'APPROVAL_REASON_REQUIRED',
  'reject without a decision reason is rejected'
);

select * from graftvision_private.reject_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  :'reject_approval_id',
  'Synthetic rejection: density unsafe',
  'e8000000-0000-4000-8000-000000000009'
) as rejection \gset rejected_

select is(:'rejected_approval_status', 'rejected', 'reject transitions a submitted request to rejected');

select * from graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'report_version',
  'e9000000-0000-4000-8000-000000000005',
  'e9000000-0000-4000-8000-000000000006',
  1,
  '{}'::jsonb,
  null,
  'e8000000-0000-4000-8000-000000000010'
) as amend_setup \gset amended_

select throws_ok(
  $$
    select graftvision_private.amend_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000003'),
      'e2000000-0000-4000-8000-000000000001',
      (select id from public.approval_request where resource_root_id = 'e9000000-0000-4000-8000-000000000005'),
      '   ',
      'e8000000-0000-4000-8000-000000000011'
    )
  $$,
  '22023',
  'APPROVAL_REASON_REQUIRED',
  'amend with a blank decision reason is rejected'
);

select * from graftvision_private.amend_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  :'amended_approval_id',
  'Synthetic amendment: correct the zone allocation',
  'e8000000-0000-4000-8000-000000000012'
) as amendment \gset amendment_

select is(:'amendment_approval_status', 'amended', 'amend transitions a submitted request to amended');

-- ---------------------------------------------------------------------------
-- Supersede: explicit replacement and automatic supersession on approve
-- ---------------------------------------------------------------------------

select * from graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'report_version',
  'e9000000-0000-4000-8000-000000000005',
  'e9000000-0000-4000-8000-000000000013',
  2,
  '{}'::jsonb,
  :'amendment_approval_id',
  'e8000000-0000-4000-8000-000000000014'
) as resubmit \gset resubmit_

select is(:'resubmit_approval_status', 'submitted', 'a corrected version can be resubmitted with amendment lineage');

select * from graftvision_private.approve_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  :'resubmit_approval_id',
  2,
  null,
  'e8000000-0000-4000-8000-000000000015'
) as resubmit_approval \gset resubmit_decision_

select is(:'resubmit_decision_approval_status', 'approved', 'the corrected version can be approved');

select * from graftvision_private.supersede_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  :'amendment_approval_id',
  :'resubmit_approval_id',
  'e8000000-0000-4000-8000-000000000016'
) as supersession \gset supersession_

select is(:'supersession_approval_status', 'superseded', 'explicit supersede retires the amended request');
select is(
  (select superseded_by_approval_id from public.approval_request where id = :'amendment_approval_id'),
  :'resubmit_approval_id',
  'supersession records the replacement approval'
);

select throws_ok(
  $$
    select graftvision_private.supersede_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000003'),
      'e2000000-0000-4000-8000-000000000001',
      (select id from public.approval_request where resource_root_id = 'e9000000-0000-4000-8000-000000000001' and approval_status = 'approved'),
      (select id from public.approval_request where resource_root_id = 'e9000000-0000-4000-8000-000000000003'),
      'e8000000-0000-4000-8000-000000000017'
    )
  $$,
  '22023',
  'APPROVAL_SUPERSEDE_MISMATCH',
  'supersede rejects a replacement from a different resource root'
);

-- Approving a newer revision automatically supersedes the prior approval.
select * from graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'graft_plan_version',
  'e9000000-0000-4000-8000-000000000001',
  'e9000000-0000-4000-8000-000000000012',
  4,
  '{"region_revision": 6, "measurement_revision": 3}'::jsonb,
  :'approval_approval_id',
  'e8000000-0000-4000-8000-000000000018'
) as revision_submit \gset revision_

select * from graftvision_private.approve_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  :'revision_approval_id',
  4,
  'Synthetic re-approval of revised plan',
  'e8000000-0000-4000-8000-000000000019'
) as revision_approval \gset revision_decision_

select is(
  (select approval_status from public.approval_request where id = :'approval_approval_id'),
  'superseded',
  'approving a newer revision automatically supersedes the prior approval'
);
select is(
  (select superseded_by_approval_id from public.approval_request where id = :'approval_approval_id'),
  :'revision_approval_id',
  'automatic supersession links the replacement approval'
);

-- ---------------------------------------------------------------------------
-- Foreign tenant, non-Doctor, direct mutation, and transaction rollback
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000006',
  'e2000000-0000-4000-8000-000000000002'
);

select throws_ok(
  $$
    select graftvision_private.approve_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000006'),
      'e2000000-0000-4000-8000-000000000002',
      (select id from public.approval_request where resource_root_id = 'e9000000-0000-4000-8000-000000000001' and approval_status = 'approved'),
      4,
      'Foreign tenant attempt',
      'e8000000-0000-4000-8000-000000000020'
    )
  $$,
  '42501',
  'APPROVAL_ACCESS_DENIED',
  'a Doctor from another clinic cannot decide a foreign approval'
);

select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000002',
  'e2000000-0000-4000-8000-000000000001'
);

select throws_ok(
  $$
    select graftvision_private.submit_approval(
      (select id from public.application_session where provider_session_id = 'e4000000-0000-4000-8000-000000000002'),
      'e2000000-0000-4000-8000-000000000001',
      null,
      'graft_plan_version',
      'e9000000-0000-4000-8000-000000000020',
      'e9000000-0000-4000-8000-000000000021',
      1,
      '{}'::jsonb,
      null,
      'e8000000-0000-4000-8000-000000000021'
    )
  $$,
  '42501',
  'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'a non-Doctor cannot submit an approval request'
);

select throws_ok(
  $$
    insert into public.approval_request (
      clinic_id, resource_type, resource_root_id, resource_id, source_revision,
      requested_by_platform_user_id, idempotency_key
    ) values (
      'e2000000-0000-4000-8000-000000000001', 'graft_plan_version',
      'e9000000-0000-4000-8000-000000000030', 'e9000000-0000-4000-8000-000000000031', 1,
      'e1000000-0000-4000-8000-000000000003', 'e8000000-0000-4000-8000-000000000022'
    )
  $$,
  '42501',
  'SCAN_CONTROLLED_MUTATION_REQUIRED',
  'direct approval request mutation is denied'
);

select graftvision_private.set_test_tenant_context(
  'e1000000-0000-4000-8000-000000000003',
  'e2000000-0000-4000-8000-000000000001'
);

savepoint approval_rollback;

select graftvision_private.submit_approval(
  :'doctor_session',
  'e2000000-0000-4000-8000-000000000001',
  null,
  'graft_plan_version',
  'e9000000-0000-4000-8000-000000000040',
  'e9000000-0000-4000-8000-000000000041',
  1,
  '{}'::jsonb,
  null,
  'e8000000-0000-4000-8000-000000000023'
);

rollback to savepoint approval_rollback;

select is(
  (select count(*)::bigint from public.approval_request
   where resource_root_id = 'e9000000-0000-4000-8000-000000000040'),
  0::bigint,
  'a failed transaction rolls back the approval, idempotency, and audit rows'
);

rollback;
