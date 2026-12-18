-- DELETE-002 + DELETE-003 governed deletion machinery. Synthetic data only.
-- Every assertion runs inside this transaction and is rolled back.
begin;

create extension if not exists pgtap with schema extensions;

select plan(76);

-- ---------------------------------------------------------------------------
-- Static contracts
-- ---------------------------------------------------------------------------

select has_table('public', 'deletion_request', 'deletion request table exists');
select has_table('public', 'deletion_idempotency', 'deletion idempotency table exists');
select has_table('public', 'deletion_execution', 'deletion execution table exists');
select has_table('public', 'deletion_execution_item', 'deletion execution item table exists');
select has_table('public', 'deletion_reconciliation', 'deletion reconciliation table exists');
select has_function(
  'graftvision_private', 'request_deletion',
  array['uuid', 'uuid', 'jsonb', 'text', 'uuid'],
  'controlled deletion request function exists'
);
select has_function(
  'graftvision_private', 'place_deletion_hold',
  array['uuid', 'uuid', 'uuid', 'text'],
  'controlled hold place function exists'
);
select has_function(
  'graftvision_private', 'release_deletion_hold',
  array['uuid', 'uuid', 'uuid'],
  'controlled hold release function exists'
);
select has_function(
  'graftvision_private', 'decide_deletion_request',
  array['uuid', 'uuid', 'uuid', 'text', 'text'],
  'controlled deletion decide function exists'
);
select has_function(
  'graftvision_private', 'schedule_deletion_request',
  array['uuid', 'uuid', 'uuid', 'timestamptz'],
  'controlled deletion schedule function exists'
);
select has_function(
  'graftvision_private', 'claim_deletion_execution',
  array['text'],
  'controlled deletion execution claim function exists'
);
select has_function(
  'graftvision_private', 'rehearse_deletion_execution',
  array['uuid', 'uuid', 'uuid'],
  'controlled deletion rehearsal function exists'
);
select has_function(
  'graftvision_private', 'execute_deletion_item',
  array['text', 'uuid', 'integer', 'text', 'jsonb'],
  'controlled deletion item execution function exists'
);
select has_function(
  'graftvision_private', 'record_deletion_reconciliation',
  array['uuid', 'uuid', 'uuid', 'jsonb', 'text', 'text', 'text'],
  'controlled reconciliation record function exists'
);
select has_function(
  'graftvision_private', 'deletion_policy_rule',
  array[]::text[],
  'deletion policy rule loader exists'
);
select policies_are('public', 'deletion_request', array[]::name[], 'ordinary deletion request access is denied');
select policies_are('public', 'deletion_execution', array[]::name[], 'ordinary deletion execution access is denied');
select policies_are('public', 'deletion_execution_item', array[]::name[], 'ordinary deletion item access is denied');
select ok(
  (select pg_get_functiondef('graftvision_private.decide_deletion_request(uuid,uuid,uuid,text,text)'::regprocedure) like '%DELETION_POLICY_UNDECIDED%'),
  'deletion approval fails closed without the deletion policy'
);
select ok(
  (select pg_get_functiondef('graftvision_private.schedule_deletion_request(uuid,uuid,uuid,timestamptz)'::regprocedure) like '%DELETION_POLICY_UNDECIDED%'),
  'deletion scheduling fails closed without the deletion policy'
);
select ok(
  (select pg_get_functiondef('graftvision_private.execute_deletion_item(text,uuid,integer,text,jsonb)'::regprocedure) like '%DELETION_POLICY_UNDECIDED%'),
  'deletion item execution fails closed without the deletion policy'
);
select ok(
  graftvision_private.is_valid_audit_action('deletion.requested'),
  'deletion.requested is a registered audit action'
);
select ok(
  graftvision_private.is_valid_audit_action('deletion.hold_placed'),
  'deletion.hold_placed is a registered audit action'
);
select ok(
  graftvision_private.is_valid_audit_action('deletion.execution_rehearsed'),
  'deletion.execution_rehearsed is a registered audit action'
);
select ok(
  graftvision_private.is_valid_audit_action('deletion.reconciliation_recorded'),
  'deletion.reconciliation_recorded is a registered audit action'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('deletion_request'),
  'deletion_request is a registered audit resource type'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('deletion_execution_item'),
  'deletion_execution_item is a registered audit resource type'
);

-- ---------------------------------------------------------------------------
-- Fixtures: two clinics, staffed roles, sessions, archived/current patients,
-- an archived scalp region (DELETE-001 hook).
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('d1000000-0000-4000-8000-000000000001','deletion-alpha','Synthetic Deletion Alpha','active','Asia/Karachi'),
  ('d1000000-0000-4000-8000-000000000002','deletion-beta','Synthetic Deletion Beta','active','Asia/Karachi');
insert into public.platform_user (id, external_identity_id, status) values
  ('d2000000-0000-4000-8000-000000000001','f9000000-0000-4000-8000-00000000d001','active'),
  ('d2000000-0000-4000-8000-000000000002','f9000000-0000-4000-8000-00000000d002','active'),
  ('d2000000-0000-4000-8000-000000000003','f9000000-0000-4000-8000-00000000d003','active'),
  ('d2000000-0000-4000-8000-000000000004','f9000000-0000-4000-8000-00000000d004','active'),
  ('d2000000-0000-4000-8000-000000000005','f9000000-0000-4000-8000-00000000d005','active'),
  ('d2000000-0000-4000-8000-000000000006','f9000000-0000-4000-8000-00000000d006','active');
insert into public.platform_user_role (platform_user_id, role_code) values
  ('d2000000-0000-4000-8000-000000000006','PLATFORM_OWNER');
insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('d3000000-0000-4000-8000-000000000001','d1000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000001','active'),
  ('d3000000-0000-4000-8000-000000000002','d1000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000002','active'),
  ('d3000000-0000-4000-8000-000000000003','d1000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000003','active'),
  ('d3000000-0000-4000-8000-000000000004','d1000000-0000-4000-8000-000000000002','d2000000-0000-4000-8000-000000000005','active');
insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('d3000000-0000-4000-8000-000000000001','CLINIC_OWNER'),
  ('d3000000-0000-4000-8000-000000000002','CLINIC_ADMIN'),
  ('d3000000-0000-4000-8000-000000000003','DOCTOR'),
  ('d3000000-0000-4000-8000-000000000004','CLINIC_OWNER');

select graftvision_private.create_application_session(
  'd2000000-0000-4000-8000-000000000001','clinic','d1000000-0000-4000-8000-000000000001',
  'd4000000-0000-4000-8000-000000000001',clock_timestamp()+interval '1 hour','deletion-test',null
) owner_session \gset
select graftvision_private.create_application_session(
  'd2000000-0000-4000-8000-000000000002','clinic','d1000000-0000-4000-8000-000000000001',
  'd4000000-0000-4000-8000-000000000002',clock_timestamp()+interval '1 hour','deletion-test',null
) admin_session \gset
select graftvision_private.create_application_session(
  'd2000000-0000-4000-8000-000000000003','clinic','d1000000-0000-4000-8000-000000000001',
  'd4000000-0000-4000-8000-000000000003',clock_timestamp()+interval '1 hour','deletion-test',null
) doctor_session \gset
select graftvision_private.create_application_session(
  'd2000000-0000-4000-8000-000000000004','clinic','d1000000-0000-4000-8000-000000000001',
  'd4000000-0000-4000-8000-000000000004',clock_timestamp()+interval '1 hour','deletion-test',null
) plain_session \gset
select graftvision_private.create_application_session(
  'd2000000-0000-4000-8000-000000000005','clinic','d1000000-0000-4000-8000-000000000002',
  'd4000000-0000-4000-8000-000000000005',clock_timestamp()+interval '1 hour','deletion-test',null
) beta_owner_session \gset
select graftvision_private.create_application_session(
  'd2000000-0000-4000-8000-000000000006','platform',null,
  'd4000000-0000-4000-8000-000000000006',clock_timestamp()+interval '1 hour','deletion-test',null
) platform_session \gset

-- An archived patient (eligible), a current patient (ineligible), and a
-- foreign archived patient (cross-tenant proof).
select * from graftvision_private.create_patient_root(
  :'owner_session','d2000000-0000-4000-8000-000000000001',
  'd6000000-0000-4000-8000-000000000001','active','MANUAL_REGISTRATION'
) \gset patient_arch_
select * from graftvision_private.transition_patient_lifecycle(
  :'owner_session','d2000000-0000-4000-8000-000000000001',:'patient_arch_id',1,
  'archived','administrative_cleanup','d6000000-0000-4000-8000-000000000011'
) \gset
select * from graftvision_private.create_patient_root(
  :'owner_session','d2000000-0000-4000-8000-000000000001',
  'd6000000-0000-4000-8000-000000000002','active','MANUAL_REGISTRATION'
) \gset patient_cur_
select * from graftvision_private.create_patient_root(
  :'beta_owner_session','d2000000-0000-4000-8000-000000000005',
  'd6000000-0000-4000-8000-000000000003','active','MANUAL_REGISTRATION'
) \gset patient_beta_
select * from graftvision_private.transition_patient_lifecycle(
  :'beta_owner_session','d2000000-0000-4000-8000-000000000005',:'patient_beta_id',1,
  'archived','administrative_cleanup','d6000000-0000-4000-8000-000000000013'
) \gset

-- An archived scalp region via the DELETE-001 controlled path.
select set_config('graftvision.doctor_verification_transition','allowed',true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('d5000000-0000-4000-8000-000000000001','d1000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000003','verified',clock_timestamp(),clock_timestamp()+interval '30 days');
select set_config('graftvision.doctor_verification_transition','denied',true);
select * from graftvision_private.create_consultation(
  :'owner_session','d2000000-0000-4000-8000-000000000001',
  :'patient_arch_id','d6000000-0000-4000-8000-000000000021'
) \gset consultation_
select * from graftvision_private.assign_consultation_doctor(
  :'owner_session','d2000000-0000-4000-8000-000000000001',:'consultation_id',
  'd2000000-0000-4000-8000-000000000003',1,'INITIAL_ASSIGNMENT',
  'd6000000-0000-4000-8000-000000000022'
);
select * from graftvision_private.save_scalp_region(
  :'doctor_session','d2000000-0000-4000-8000-000000000003',:'consultation_id',null,
  'frontal_recipient_region','manual',null,null,'graftvision-manual-relative-v1',
  'manual_draw','draft',
  '[{"id":"d7000000-0000-4000-8000-000000000001","order_index":0,"x":-0.5,"y":0.25,"z":0.1},{"id":"d7000000-0000-4000-8000-000000000002","order_index":1,"x":0.5,"y":0.25,"z":0.1},{"id":"d7000000-0000-4000-8000-000000000003","order_index":2,"x":0.5,"y":-0.25,"z":0.1},{"id":"d7000000-0000-4000-8000-000000000004","order_index":3,"x":-0.5,"y":-0.25,"z":0.1}]'::jsonb,
  0,'d6000000-0000-4000-8000-000000000023'
) \gset region_
select * from graftvision_private.transition_scalp_region_lifecycle(
  :'doctor_session','d2000000-0000-4000-8000-000000000003',:'region_id',1,
  'archived','marked_in_error','d6000000-0000-4000-8000-000000000024'
) \gset

select graftvision_private.set_test_tenant_context('d1000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Behaviour: request, idempotency, archived-first scope validation.
-- ---------------------------------------------------------------------------

select * from graftvision_private.request_deletion(
  :'owner_session','d2000000-0000-4000-8000-000000000001',
  ('{"scope_items":[{"domain":"patient","resource_id":"'||:'patient_arch_id'||'"}]}')::jsonb,
  'Patient erasure request; record archived first.','d8000000-0000-4000-8000-000000000001'
) rq \gset
select ok(:'rq_is_new', 'new deletion request reports is_new');
select is(:'rq_status', 'requested', 'new deletion request is requested');
select is(
  (select count(*) from public.audit_event where action='deletion.requested' and resource_id=:'rq_request_id'),
  1::bigint, 'request writes deletion.requested audit'
);

select * from graftvision_private.request_deletion(
  :'owner_session','d2000000-0000-4000-8000-000000000001',
  ('{"scope_items":[{"domain":"patient","resource_id":"'||:'patient_arch_id'||'"}]}')::jsonb,
  'Patient erasure request; record archived first.','d8000000-0000-4000-8000-000000000001'
) rq2 \gset
select ok(not :'rq2_is_new', 'replay with the same key is not new');
select is(:'rq2_request_id', :'rq_request_id', 'replay returns the existing request');

select throws_like(
  format($sql$select graftvision_private.request_deletion(%L::uuid,'d2000000-0000-4000-8000-000000000001','{"scope_items":[]}'::jsonb,'Other.','d8000000-0000-4000-8000-000000000001'::uuid)$sql$, :'owner_session'),
  '%DELETION_IDEMPOTENCY_MISMATCH%', 'reused key with a different payload is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_deletion(%L::uuid,'d2000000-0000-4000-8000-000000000001','{"scope_items":[]}'::jsonb,'Reason.','d8000000-0000-4000-8000-000000000011'::uuid)$sql$, :'owner_session'),
  '%DELETION_SCOPE_INVALID%', 'an empty scope is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_deletion(%L::uuid,'d2000000-0000-4000-8000-000000000001','{"scope_items":[{"domain":"nope","resource_id":"'||:'patient_arch_id'||'"}]}'::jsonb,'Reason.','d8000000-0000-4000-8000-000000000012'::uuid)$sql$, :'owner_session'),
  '%DELETION_SCOPE_INVALID%', 'an unknown scope domain is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_deletion(%L::uuid,'d2000000-0000-4000-8000-000000000001','{"scope_items":[{"domain":"consultation","resource_id":"'||:'consultation_id'||'"}]}'::jsonb,'Reason.','d8000000-0000-4000-8000-000000000013'::uuid)$sql$, :'owner_session'),
  '%DELETION_SCOPE_INELIGIBLE%', 'consultations are ineligible for deletion'
);
select throws_like(
  format($sql$select graftvision_private.request_deletion(%L::uuid,'d2000000-0000-4000-8000-000000000001',('{"scope_items":[{"domain":"patient","resource_id":"'||:'patient_cur_id'||'"}]}')::jsonb,'Reason.','d8000000-0000-4000-8000-000000000014'::uuid)$sql$, :'owner_session'),
  '%DELETION_SCOPE_NOT_ARCHIVED%', 'a non-archived patient is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_deletion(%L::uuid,'d2000000-0000-4000-8000-000000000001',('{"scope_items":[{"domain":"patient","resource_id":"'||:'patient_beta_id'||'"}]}')::jsonb,'Reason.','d8000000-0000-4000-8000-000000000015'::uuid)$sql$, :'owner_session'),
  '%DELETION_SCOPE_FOREIGN%', 'a foreign archived patient is rejected'
);
select throws_like(
  format($sql$select graftvision_private.request_deletion(%L::uuid,'d2000000-0000-4000-8000-000000000004',('{"scope_items":[{"domain":"patient","resource_id":"'||:'patient_arch_id'||'"}]}')::jsonb,'Reason.','d8000000-0000-4000-8000-000000000016'::uuid)$sql$, :'plain_session'),
  '%DELETION_NOT_CLINIC_AUTHORIZED%', 'a user without a clinic role cannot request'
);

-- An archived region scope is eligible (DELETE-001 hook).
select * from graftvision_private.request_deletion(
  :'admin_session','d2000000-0000-4000-8000-000000000002',
  ('{"scope_items":[{"domain":"scalp_region","resource_id":"'||:'region_id'||'"}]}')::jsonb,
  'Region cleanup.','d8000000-0000-4000-8000-000000000021'
) rqr \gset
select is(:'rqr_status', 'requested', 'an archived region scope is eligible');

-- ---------------------------------------------------------------------------
-- Fail closed: approval without the deletion policy; hold lifecycle.
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.decide_deletion_request(%L::uuid,'d2000000-0000-4000-8000-000000000002',%L::uuid,'approve','Retention elapsed.')$sql$, :'admin_session', :'rq_request_id'),
  '%DELETION_POLICY_UNDECIDED%', 'approval fails closed without the deletion policy'
);
select throws_like(
  format($sql$select graftvision_private.decide_deletion_request(%L::uuid,'d2000000-0000-4000-8000-000000000001',%L::uuid,'approve','Self approve.')$sql$, :'owner_session', :'rq_request_id'),
  '%DELETION_SEPARATION_VIOLATED%', 'the requester can never approve their own request'
);

-- The hold is the safety brake: a doctor may place one, only owner/admin
-- may release it.
select * from graftvision_private.place_deletion_hold(
  :'doctor_session','d2000000-0000-4000-8000-000000000003',:'rq_request_id','Counsel review pending.'
) hd \gset
select is(:'hd_status', 'on_hold', 'a doctor places the hold');
select is(
  (select count(*) from public.audit_event where action='deletion.hold_placed' and resource_id=:'rq_request_id'),
  1::bigint, 'hold writes deletion.hold_placed audit'
);
select throws_like(
  format($sql$select graftvision_private.release_deletion_hold(%L::uuid,'d2000000-0000-4000-8000-000000000003',%L::uuid)$sql$, :'doctor_session', :'rq_request_id'),
  '%DELETION_NOT_CLINIC_AUTHORIZED%', 'a doctor cannot release the hold'
);
select * from graftvision_private.release_deletion_hold(
  :'admin_session','d2000000-0000-4000-8000-000000000002',:'rq_request_id'
) hr \gset
select is(:'hr_status', 'requested', 'release restores the previous status');
select is(
  (select count(*) from public.audit_event where action='deletion.hold_released' and resource_id=:'rq_request_id'),
  1::bigint, 'release writes deletion.hold_released audit'
);

-- ---------------------------------------------------------------------------
-- The synthetic policy is registered: approval, scheduling, execution.
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('d2000000-0000-4000-8000-000000000006', null);
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session','d2000000-0000-4000-8000-000000000006','deletion-policy-v1',
    '{"description":"Synthetic deletion policy for pgTAP only.","minimum_scheduled_lead_hours":72}'::jsonb,
    'd8000000-0000-4000-8000-000000000031'
  )),
  1, 'platform owner registers deletion-policy-v1'
);
select graftvision_private.set_test_tenant_context('d1000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000002');

select * from graftvision_private.decide_deletion_request(
  :'admin_session','d2000000-0000-4000-8000-000000000002',:'rq_request_id',
  'approve','Retention window elapsed per synthetic policy.'
) appr \gset
select is(:'appr_status', 'approved', 'approval succeeds with the policy registered');
select is(
  (select count(*) from public.deletion_execution where deletion_request_id=:'rq_request_id' and status='queued'),
  1::bigint, 'approval creates a queued execution'
);

select throws_like(
  format($sql$select graftvision_private.schedule_deletion_request(%L::uuid,'d2000000-0000-4000-8000-000000000002',%L::uuid,clock_timestamp()+interval '1 hour')$sql$, :'admin_session', :'rq_request_id'),
  '%DELETION_SCHEDULE_TOO_SOON%', 'scheduling inside the policy lead time is rejected'
);

-- A zero-lead synthetic rule version lets the due-execution path run.
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session','d2000000-0000-4000-8000-000000000006','deletion-policy-v1',
    '{"description":"Synthetic deletion policy for pgTAP only.","minimum_scheduled_lead_hours":0}'::jsonb,
    'd8000000-0000-4000-8000-000000000032'
  )),
  2, 'platform owner registers deletion-policy-v1 version 2'
);
select graftvision_private.set_test_tenant_context('d1000000-0000-4000-8000-000000000001','d2000000-0000-4000-8000-000000000002');

select * from graftvision_private.schedule_deletion_request(
  :'admin_session','d2000000-0000-4000-8000-000000000002',:'rq_request_id',clock_timestamp()
) sch \gset
select is(:'sch_status', 'scheduled', 'scheduling succeeds at the policy lead time');
select is(
  (select count(*) from public.audit_event where action='deletion.scheduled' and resource_id=:'rq_request_id'),
  1::bigint, 'scheduling writes deletion.scheduled audit'
);

-- ---------------------------------------------------------------------------
-- DELETE-003: claim, rehearsal, attested item execution, reconciliation.
-- ---------------------------------------------------------------------------

select * from graftvision_private.claim_deletion_execution('deletion-worker-1') cl \gset
select is(
  :'cl_item_count'::integer, 5,
  'claim expands one patient scope into five cleanup-dimension items'
);
select is(
  (select status from public.deletion_request where id=:'rq_request_id'),
  'executing', 'claim moves the request to executing'
);

create temp table rehearsal_verdicts as
select * from graftvision_private.rehearse_deletion_execution(
  :'admin_session','d2000000-0000-4000-8000-000000000002',:'cl_execution_id'
);
select is((select count(*) from rehearsal_verdicts), 1::bigint, 'rehearsal returns one verdict per scope unit');
select is((select verdict from rehearsal_verdicts), 'ok', 'rehearsal proves the scope unit is same-clinic and archived');
select is(
  (select status from public.deletion_execution where id=:'cl_execution_id'),
  'rehearsed', 'a passing rehearsal marks the execution rehearsed'
);
select is(
  (select count(*) from public.audit_event where action='deletion.execution_rehearsed' and resource_id=:'cl_execution_id'),
  1::bigint, 'rehearsal writes deletion.execution_rehearsed audit'
);

-- One attested item completes; a bad attestation is rejected.
select graftvision_private.execute_deletion_item(
  'deletion-worker-1',:'cl_execution_id',0,'tombstone',
  '{"cleanup_channel":"storage-plane-v1","cleanup_reference":"op-1"}'::jsonb
);
select is(
  (select status from public.deletion_execution_item
   where deletion_execution_id=:'cl_execution_id' and scope_index=0 and cleanup_category='tombstone'),
  'completed', 'an attested item completes'
);
select is(
  (select status from public.deletion_execution where id=:'cl_execution_id'),
  'executing', 'item execution moves the execution to executing'
);
select is(
  (select count(*) from public.audit_event where action='deletion.execution_item_completed'),
  1::bigint, 'item execution writes deletion.execution_item_completed audit'
);
select throws_like(
  format($sql$select graftvision_private.execute_deletion_item('deletion-worker-1',%L::uuid,0,'derived','{"cleanup_channel":"x"}'::jsonb)$sql$, :'cl_execution_id'),
  '%DELETION_ATTESTATION_INVALID%', 'an attestation without a cleanup reference is rejected'
);

-- Terminal completion refuses while items are open ...
select throws_like(
  format($sql$select graftvision_private.complete_deletion_execution('deletion-worker-1',%L::uuid)$sql$, :'cl_execution_id'),
  '%DELETION_ITEMS_INCOMPLETE%', 'completion refuses while items are open'
);

-- ... and while a backup residual awaits counsel.
select * from graftvision_private.record_deletion_reconciliation(
  :'admin_session','d2000000-0000-4000-8000-000000000002',:'cl_execution_id',
  '{"domain":"patient","resource_id":"placeholder"}'::jsonb,
  'backup_residual','pending_decision','Awaiting counsel on the backup window.'
) rc \gset
select ok(:'rc_reconciliation_id' is not null, 'reconciliation finding is recorded');
select is(
  (select count(*) from public.audit_event where action='deletion.reconciliation_recorded' and resource_id=:'rc_reconciliation_id'),
  1::bigint, 'reconciliation writes deletion.reconciliation_recorded audit'
);
select graftvision_private.execute_deletion_item(
  'deletion-worker-1',:'cl_execution_id',0,'derived',
  '{"cleanup_channel":"storage-plane-v1","cleanup_reference":"op-2"}'::jsonb
);
select graftvision_private.execute_deletion_item(
  'deletion-worker-1',:'cl_execution_id',0,'storage',
  '{"cleanup_channel":"storage-plane-v1","cleanup_reference":"op-3"}'::jsonb
);
select graftvision_private.execute_deletion_item(
  'deletion-worker-1',:'cl_execution_id',0,'share',
  '{"cleanup_channel":"share-plane-v1","cleanup_reference":"op-4"}'::jsonb
);
select graftvision_private.execute_deletion_item(
  'deletion-worker-1',:'cl_execution_id',0,'session',
  '{"cleanup_channel":"session-plane-v1","cleanup_reference":"op-5"}'::jsonb
);
select is(
  (select count(*) from public.deletion_execution_item
   where deletion_execution_id=:'cl_execution_id' and status='completed'),
  5::bigint, 'all five cleanup-dimension items complete'
);
select throws_like(
  format($sql$select graftvision_private.complete_deletion_execution('deletion-worker-1',%L::uuid)$sql$, :'cl_execution_id'),
  '%DELETION_BACKUP_RESIDUAL_UNDECIDED%', 'completion refuses while a backup residual is undecided'
);

-- Fail / retry / reclaim the execution; cancellation is impossible mid-flight.
select graftvision_private.fail_deletion_execution('deletion-worker-1',:'cl_execution_id','CLEANUP_CHANNEL_FAILED','plane timeout');
select is(
  (select status from public.deletion_execution where id=:'cl_execution_id'),
  'failed', 'failed execution is failed'
);
select is(
  (select attempt_count from public.deletion_execution where id=:'cl_execution_id'),
  1, 'execution failure counts the attempt'
);
select graftvision_private.retry_deletion_execution('deletion-worker-1',:'cl_execution_id');
select is(
  (select status from public.deletion_execution where id=:'cl_execution_id'),
  'queued', 'retry requeues the execution'
);
select * from graftvision_private.claim_deletion_execution('deletion-worker-1') clb \gset
select is(
  :'clb_execution_id', :'cl_execution_id', 'reclaim returns the same execution'
);
select throws_like(
  format($sql$select graftvision_private.cancel_deletion_request(%L::uuid,'d2000000-0000-4000-8000-000000000001',%L::uuid,'Too late.')$sql$, :'owner_session', :'rq_request_id'),
  '%DELETION_REQUEST_NOT_CANCELLABLE%', 'an executing request cannot be cancelled'
);

-- Denial creates no execution.
select * from graftvision_private.request_deletion(
  :'admin_session','d2000000-0000-4000-8000-000000000002',
  ('{"scope_items":[{"domain":"scalp_region","resource_id":"'||:'region_id'||'"}]}')::jsonb,
  'Region cleanup second.','d8000000-0000-4000-8000-000000000041'
) rq5 \gset
select * from graftvision_private.decide_deletion_request(
  :'owner_session','d2000000-0000-4000-8000-000000000001',:'rq5_request_id','deny','Not yet.'
) dn \gset
select is(:'dn_status', 'denied', 'denial succeeds');
select is(
  (select count(*) from public.deletion_execution where deletion_request_id=:'rq5_request_id'),
  0::bigint, 'denial creates no execution'
);

rollback;
