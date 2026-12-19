-- PLATFORM-001/002/003 synthetic, rollback-only policy and integration tests.
begin;
select plan(62);

create extension if not exists pgtap with schema extensions;

-- ---------------------------------------------------------------------------
-- Fixtures: owner, doctor, support; four clinics; subscriptions; memberships.
-- ---------------------------------------------------------------------------

insert into public.platform_user(id,external_identity_id,status) values
  ('91000000-0000-4000-8000-000000000001','owner@example.test','active'),
  ('91000000-0000-4000-8000-000000000002','doctor@example.test','active'),
  ('91000000-0000-4000-8000-000000000003','support@example.test','active');

insert into public.platform_user_role(platform_user_id,role_code) values
  ('91000000-0000-4000-8000-000000000001','PLATFORM_OWNER'),
  ('91000000-0000-4000-8000-000000000003','PLATFORM_SUPPORT');

insert into public.clinic(id,clinic_code,display_name,status,timezone) values
  ('92000000-0000-4000-8000-000000000001','iso-clinic-a','Isolation Clinic A','active','Asia/Karachi'),
  ('92000000-0000-4000-8000-000000000002','iso-clinic-b','Isolation Clinic B','active','Asia/Karachi'),
  ('92000000-0000-4000-8000-000000000003','iso-clinic-c','Isolation Clinic C','inactive','Asia/Karachi'),
  ('92000000-0000-4000-8000-000000000004','iso-clinic-d','Isolation Clinic D','active','Asia/Karachi');

insert into public.clinic_subscription(clinic_id,plan_id,status,current_period_start,current_period_end) values
  ('92000000-0000-4000-8000-000000000001',(select id from public.platform_plan where code='starter-monthly'),'active',clock_timestamp()-interval '10 days',clock_timestamp()+interval '20 days'),
  ('92000000-0000-4000-8000-000000000002',(select id from public.platform_plan where code='starter-monthly'),'suspended',clock_timestamp()-interval '40 days',clock_timestamp()-interval '10 days'),
  ('92000000-0000-4000-8000-000000000003',(select id from public.platform_plan where code='growth-quarterly'),'trial',clock_timestamp(),clock_timestamp()+interval '14 days'),
  ('92000000-0000-4000-8000-000000000004',(select id from public.platform_plan where code='starter-monthly'),'active',clock_timestamp()-interval '5 days',clock_timestamp()+interval '25 days');

insert into public.clinic_membership(clinic_id,platform_user_id,membership_status) values
  ('92000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000002','active'),
  ('92000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000002','active'),
  ('92000000-0000-4000-8000-000000000004','91000000-0000-4000-8000-000000000002','active');

insert into public.clinic_membership_role(clinic_membership_id,role_code)
select m.id,'DOCTOR' from public.clinic_membership m
where m.platform_user_id='91000000-0000-4000-8000-000000000002';

insert into public.platform_plan(code,name,billing_period,max_doctors,max_patients,max_storage_bytes,max_consultations_per_month,is_active)
values('retired-test','Retired Test Plan','monthly',1,10,1073741824,10,false);

-- ---------------------------------------------------------------------------
-- Clinical fixtures inside clinic A (synthetic only).
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context(
  '92000000-0000-4000-8000-000000000001',
  '91000000-0000-4000-8000-000000000002'
);

insert into public.patient(id,clinic_id,patient_number,status,provenance_code,created_by,updated_by) values
  ('93100000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','GV-000001','active','MANUAL_REGISTRATION','91000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000002');

insert into public.consultation(id,clinic_id,patient_id,created_by,updated_by) values
  ('94100000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','93100000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000002');

insert into public.report(id,clinic_id,patient_id,consultation_id,report_number,title,disclosure_class,created_by,updated_by) values
  ('95100000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','93100000-0000-4000-8000-000000000001','94100000-0000-4000-8000-000000000001','GV-RPT-000001','Synthetic report','internal','91000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000002');

insert into public.scan_session(id,clinic_id,patient_id,consultation_id,created_by,status,token_hash,expires_at) values
  ('96100000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','93100000-0000-4000-8000-000000000001','94100000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000002','created','aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899',clock_timestamp()+interval '1 hour');

insert into public.clinic_usage_daily(clinic_id,usage_date,doctor_count,patient_count,reports_generated,storage_bytes) values
  ('92000000-0000-4000-8000-000000000001',current_date,3,120,40,8589934592);

-- ---------------------------------------------------------------------------
-- Application sessions for the owner and the support operator.
-- ---------------------------------------------------------------------------

select graftvision_private.create_application_session(
  '91000000-0000-4000-8000-000000000001',
  'platform', null,
  '93000000-0000-4000-8000-000000000001',
  clock_timestamp() + interval '1 hour',
  'owner', null
) owner_session \gset

select graftvision_private.create_application_session(
  '91000000-0000-4000-8000-000000000003',
  'platform', null,
  '93000000-0000-4000-8000-000000000003',
  clock_timestamp() + interval '1 hour',
  'support', null
) support_session \gset

-- ---------------------------------------------------------------------------
-- PLATFORM-003: clinical tables force RLS and grant nothing to the web roles.
-- ---------------------------------------------------------------------------

select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'patient'),
  'patient forces row-level security'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'consultation'),
  'consultation forces row-level security'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'report'),
  'report forces row-level security'
);
select ok(
  (select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'scan_session'),
  'scan_session forces row-level security'
);

select is(
  (select count(*)
   from information_schema.role_table_grants
   where table_schema = 'public'
     and table_name in ('patient','consultation','report','scan_session')
     and grantee in ('PUBLIC','anon','authenticated')),
  0::bigint,
  'clinical tables grant nothing to public/anon/authenticated'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-003: the owner sees zero clinical rows under the web role.
-- ---------------------------------------------------------------------------

set local role authenticated;

select is((select count(*) from public.patient), 0::bigint, 'owner sees zero patients via authenticated role');
select is((select count(*) from public.consultation), 0::bigint, 'owner sees zero consultations via authenticated role');
select is((select count(*) from public.report), 0::bigint, 'owner sees zero reports via authenticated role');
select is((select count(*) from public.scan_session), 0::bigint, 'owner sees zero scan sessions via authenticated role');

reset role;

-- ---------------------------------------------------------------------------
-- PLATFORM-003: owner authority is a positive control; support lacks it.
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.has_platform_owner_admin_authority(
    :'owner_session','91000000-0000-4000-8000-000000000001','TENANT-ACCESS-002'
  ),
  'owner session carries owner admin authority (positive control)'
);
select ok(
  not graftvision_private.has_platform_owner_admin_authority(
    :'support_session','91000000-0000-4000-8000-000000000003','TENANT-ACCESS-002'
  ),
  'support session lacks owner admin authority'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-003: SUPPORT-001/003 have landed. Assert the bounded-support
-- contract directly: an approved grant is scoped to a single clinic, a
-- fixed action set, and an expiry; clinical_approve, role_change, share,
-- export, and delete are never support-permitted, while an in-scope view
-- is allowed. (Replaces the former absence tripwire.)
-- ---------------------------------------------------------------------------

-- Clinic owner for the bounded-support fixtures (clinic A).
insert into public.platform_user(id,external_identity_id,status) values
  ('91000000-0000-4000-8000-000000000004','clinicowner@example.test','active');

insert into public.clinic_membership(clinic_id,platform_user_id,membership_status) values
  ('92000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000004','active');

insert into public.clinic_membership_role(clinic_membership_id,role_code)
select m.id,'CLINIC_OWNER' from public.clinic_membership m
where m.platform_user_id='91000000-0000-4000-8000-000000000004';

select graftvision_private.create_application_session(
  '91000000-0000-4000-8000-000000000004',
  'clinic','92000000-0000-4000-8000-000000000001',
  '93000000-0000-4000-8000-000000000004',
  clock_timestamp() + interval '1 hour',
  'clinic-owner', null
) clinic_owner_session \gset

-- The support-access rule is fail-closed until the platform owner
-- registers it.
select graftvision_private.set_test_tenant_context('91000000-0000-4000-8000-000000000001', null);

select graftvision_private.register_clinical_rule(
  :'owner_session','91000000-0000-4000-8000-000000000001','support-access-v1',
  '{"description":"Support access policy v1 (platform isolation fixtures).","resource_types":["clinic_subscription"],"material_fields":["grant"],"max_duration_hours":72,"max_concurrent_active_grants_per_clinic":3}'::jsonb,
  '93000000-0000-4000-8000-000000000101'
);

-- Clinic A owner requests and approves a bounded grant for the support
-- operator; the support operator activates it.
select graftvision_private.set_test_tenant_context('91000000-0000-4000-8000-000000000004','92000000-0000-4000-8000-000000000001');

select * from graftvision_private.request_support_grant(
  :'clinic_owner_session','91000000-0000-4000-8000-000000000004',
  '92000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000003',
  'clinic_settings', null, array['view','diagnose'], 'Platform isolation bounded-grant check.', 24,
  '93000000-0000-4000-8000-000000000102'::uuid
) sg_rq \gset

select * from graftvision_private.approve_support_grant(
  :'clinic_owner_session','91000000-0000-4000-8000-000000000004', :'sg_rq_grant_id'
) sg_ap \gset

select graftvision_private.set_test_tenant_context('91000000-0000-4000-8000-000000000003', null);

select * from graftvision_private.activate_support_session(
  :'support_session','91000000-0000-4000-8000-000000000003', :'sg_rq_grant_id',
  '93000000-0000-4000-8000-000000000103'::uuid
) sg_ac \gset

-- The grant gate exists with the bounded-grant signature.
select has_function(
  'graftvision_private','assert_support_action_allowed',
  array['uuid','uuid','uuid','text','text','uuid'],
  'SUPPORT-001/003 grant gate is present with the bounded-grant signature'
);

-- The five forbidden actions are denied through the gate.
select throws_like(
  format($sql$select graftvision_private.assert_support_action_allowed(%L::uuid,'91000000-0000-4000-8000-000000000003',%L::uuid,'clinical_approve','clinic_settings',null)$sql$, :'support_session', :'sg_rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'bounded grant denies clinical_approve to support'
);
select throws_like(
  format($sql$select graftvision_private.assert_support_action_allowed(%L::uuid,'91000000-0000-4000-8000-000000000003',%L::uuid,'role_change','clinic_settings',null)$sql$, :'support_session', :'sg_rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'bounded grant denies role_change to support'
);
select throws_like(
  format($sql$select graftvision_private.assert_support_action_allowed(%L::uuid,'91000000-0000-4000-8000-000000000003',%L::uuid,'share','clinic_settings',null)$sql$, :'support_session', :'sg_rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'bounded grant denies share to support'
);
select throws_like(
  format($sql$select graftvision_private.assert_support_action_allowed(%L::uuid,'91000000-0000-4000-8000-000000000003',%L::uuid,'export','clinic_settings',null)$sql$, :'support_session', :'sg_rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'bounded grant denies export to support'
);
select throws_like(
  format($sql$select graftvision_private.assert_support_action_allowed(%L::uuid,'91000000-0000-4000-8000-000000000003',%L::uuid,'delete','clinic_settings',null)$sql$, :'support_session', :'sg_rq_grant_id'),
  '%SUPPORT_ACTION_FORBIDDEN%', 'bounded grant denies delete to support'
);

-- An in-scope action is allowed through the gate.
select lives_ok(
  format($sql$select graftvision_private.assert_support_action_allowed(%L::uuid,'91000000-0000-4000-8000-000000000003',%L::uuid,'view','clinic_settings',null)$sql$, :'support_session', :'sg_rq_grant_id'),
  'bounded grant allows an in-scope view action to support'
);

-- Restore the tenant context this file had before the fixtures.
select graftvision_private.set_test_tenant_context(
  '92000000-0000-4000-8000-000000000001',
  '91000000-0000-4000-8000-000000000002'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-001: list/detail projections carry operational metadata only.
-- ---------------------------------------------------------------------------

create temp view platform_list_projection as
select * from graftvision_private.list_clinics_for_platform(
  :'owner_session','91000000-0000-4000-8000-000000000001',null
) limit 0;

select is(
  (select coalesce(array_agg(column_name order by ordinal_position), '{}'::text[])
   from information_schema.columns
   where table_schema = 'pg_temp' and table_name = 'platform_list_projection'),
  array['clinic_id','name','status','subscription_status','plan_code','billing_period','created_at']::text[],
  'clinic list projection carries metadata columns only'
);
select ok(
  not (select coalesce(array_agg(column_name), '{}'::text[])
       from information_schema.columns
       where table_schema = 'pg_temp' and table_name = 'platform_list_projection')::text
      ~* 'patient|consultation|report|scan|diagnosis|birth|address|phone|email',
  'clinic list projection names no patient-identifiable columns'
);

create temp view platform_detail_projection as
select * from graftvision_private.get_clinic_detail_for_platform(
  :'owner_session','91000000-0000-4000-8000-000000000001',
  '92000000-0000-4000-8000-000000000001'
) limit 0;

select is(
  (select coalesce(array_agg(column_name order by ordinal_position), '{}'::text[])
   from information_schema.columns
   where table_schema = 'pg_temp' and table_name = 'platform_detail_projection'),
  array['clinic_id','name','clinic_code','status','timezone','created_at','subscription_status','plan_code','plan_name','billing_period','max_doctors','max_patients','max_storage_bytes','max_consultations_per_month','current_period_start','current_period_end','grace_until','doctor_count','patient_count','reports_generated','data_volume_bytes','backup_coverage_pct','last_successful_backup_at','consecutive_backup_failures']::text[],
  'clinic detail projection carries metadata columns only'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-002: overview projection is metadata-only and touches no
-- clinical table in its definition.
-- ---------------------------------------------------------------------------

create temp view platform_overview_projection as
select * from graftvision_private.platform_clinic_overview(
  :'owner_session','91000000-0000-4000-8000-000000000001'
) limit 0;

select is(
  (select coalesce(array_agg(column_name order by ordinal_position), '{}'::text[])
   from information_schema.columns
   where table_schema = 'pg_temp' and table_name = 'platform_overview_projection'),
  array['clinic_id','name','clinic_code','status','subscription_status','plan_code','plan_name','billing_period','onboarding_stage','doctor_count','max_doctors','patient_count','max_patients','reports_generated','max_consultations_per_month','data_volume_bytes','max_storage_bytes','backup_coverage_pct','last_successful_backup_at','grace_until','days_until_period_end']::text[],
  'overview projection carries metadata columns only'
);
select ok(
  pg_get_functiondef('graftvision_private.platform_clinic_overview(uuid,uuid)'::regprocedure)
    !~ 'public\.(patient|consultation|report|scan_session)',
  'overview function definition never references clinical tables'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-001: suspended subscriptions gate clinic session creation.
-- ---------------------------------------------------------------------------

select throws_ok(
  format(
    $sql$select graftvision_private.create_application_session('91000000-0000-4000-8000-000000000002','clinic','92000000-0000-4000-8000-000000000002','93000000-0000-4000-8000-000000000002',clock_timestamp()+interval '1 hour','doctor',null)$sql$
  ),
  '42501', 'CLINIC_ACCESS_SUSPENDED',
  'suspended subscription prevents clinic session creation'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-001: lifecycle transitions are idempotent and guarded.
-- ---------------------------------------------------------------------------

select throws_ok(
  format(
    $sql$select graftvision_private.platform_grant_clinic_access(%L::uuid,%L::uuid,%L::uuid,'Approved')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004'
  ),
  '22023', 'CLINIC_ACCESS_TRANSITION_INVALID',
  'granting access to an active clinic is refused'
);

select is(
  (select is_new from graftvision_private.platform_suspend_clinic(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004','Synthetic suspension hold'
  )),
  true,
  'suspend transitions an active clinic exactly once'
);
select is(
  (select is_new from graftvision_private.platform_suspend_clinic(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004','Synthetic suspension hold'
  )),
  false,
  'replayed suspend is an idempotent no-op'
);
select is(
  (select is_new from graftvision_private.platform_block_clinic(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004','Synthetic block for cause'
  )),
  true,
  'block transitions a suspended clinic exactly once'
);
select throws_ok(
  format(
    $sql$select graftvision_private.platform_grant_clinic_access(%L::uuid,%L::uuid,%L::uuid,'Approved')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004'
  ),
  '22023', 'CLINIC_ACCESS_TRANSITION_INVALID',
  'granting access to a blocked clinic is refused'
);
select is(
  (select is_new from graftvision_private.platform_reactivate_clinic(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004','Synthetic reinstatement'
  )),
  true,
  'reactivate transitions a blocked clinic exactly once'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-003: a suspended clinic status invalidates clinic sessions.
-- ---------------------------------------------------------------------------

select is(
  (select is_new from graftvision_private.platform_suspend_clinic(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004','Second synthetic suspension'
  )),
  true,
  'clinic D suspended again for the session layer check'
);
select throws_ok(
  format(
    $sql$select graftvision_private.create_application_session('91000000-0000-4000-8000-000000000002','clinic','92000000-0000-4000-8000-000000000004','93000000-0000-4000-8000-000000000004',clock_timestamp()+interval '1 hour','doctor',null)$sql$
  ),
  '28000', 'ACTIVE_CLINIC_ROLE_REQUIRED',
  'suspended clinic status prevents clinic session creation'
);
select is(
  (select is_new from graftvision_private.platform_reactivate_clinic(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004','Synthetic reinstatement'
  )),
  true,
  'clinic D reactivated after the session layer check'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-001: remaining lifecycle guards and audit trail.
-- ---------------------------------------------------------------------------

select is(
  (select is_new from graftvision_private.platform_grant_clinic_access(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000003','Synthetic onboarding approval'
  )),
  true,
  'grant transitions an inactive clinic exactly once'
);
select throws_ok(
  format(
    $sql$select graftvision_private.platform_suspend_clinic(%L::uuid,%L::uuid,%L::uuid,'   ')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000004'
  ),
  '22023', 'CLINIC_ACCESS_REASON_REQUIRED',
  'blank operator reason is refused'
);
select throws_ok(
  format(
    $sql$select graftvision_private.platform_suspend_clinic(%L::uuid,%L::uuid,%L::uuid,'No')$sql$,
    :'support_session',
    '91000000-0000-4000-8000-000000000003',
    '92000000-0000-4000-8000-000000000004'
  ),
  '42501', 'AUTH_PERMISSION_DENIED',
  'support operator cannot suspend a clinic'
);
select is(
  (select is_new from graftvision_private.platform_block_clinic(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000003','Synthetic block from active'
  )),
  true,
  'block transitions an active clinic exactly once'
);
select is(
  (select count(*) from public.platform_admin_history
   where action = 'clinic_access_suspend'
     and clinic_id = '92000000-0000-4000-8000-000000000004'),
  2::bigint,
  'two effective suspensions recorded; the replayed no-op wrote no history'
);
select ok(
  exists(
    select 1 from public.audit_event
    where audit_scope = 'platform'
      and action = 'clinic_access_block'
      and resource_type = 'clinic'
      and resource_id = '92000000-0000-4000-8000-000000000003'
  ),
  'blocking a clinic writes a platform audit event'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-001: plan assignment is idempotent and guarded.
-- ---------------------------------------------------------------------------

select is(
  (select is_new from graftvision_private.platform_assign_plan(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000001','growth-quarterly','Synthetic upgrade'
  )),
  true,
  'assigning growth-quarterly to clinic A succeeds once'
);
select is(
  (select is_new from graftvision_private.platform_assign_plan(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000001','growth-quarterly','Synthetic upgrade'
  )),
  false,
  'replayed plan assignment is an idempotent no-op'
);
select throws_ok(
  format(
    $sql$select graftvision_private.platform_assign_plan(%L::uuid,%L::uuid,%L::uuid,'retired-test','No')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000001'
  ),
  '22023', 'PLATFORM_PLAN_NOT_AVAILABLE',
  'deactivated plan codes are refused'
);
select throws_ok(
  format(
    $sql$select graftvision_private.platform_assign_plan(%L::uuid,%L::uuid,%L::uuid,'no-such-plan','No')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000001'
  ),
  '22023', 'PLATFORM_PLAN_NOT_AVAILABLE',
  'unknown plan codes are refused'
);
select throws_ok(
  format(
    $sql$select graftvision_private.platform_assign_plan(%L::uuid,%L::uuid,%L::uuid,'starter-monthly','   ')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000001'
  ),
  '22023', 'CLINIC_PLAN_REASON_REQUIRED',
  'blank plan assignment reason is refused'
);
select throws_ok(
  format(
    $sql$select graftvision_private.platform_assign_plan(%L::uuid,%L::uuid,%L::uuid,'starter-monthly','No')$sql$,
    :'support_session',
    '91000000-0000-4000-8000-000000000003',
    '92000000-0000-4000-8000-000000000001'
  ),
  '42501', 'AUTH_PERMISSION_DENIED',
  'support operator cannot assign plans'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-002: platform user and role management.
-- ---------------------------------------------------------------------------

select is(
  (select is_new from graftvision_private.assign_platform_role(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000003','PLATFORM_ADMIN','Synthetic administrator grant'
  )),
  true,
  'granting PLATFORM_ADMIN to the support user succeeds once'
);
select is(
  (select is_new from graftvision_private.assign_platform_role(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000003','PLATFORM_ADMIN','Synthetic administrator grant'
  )),
  false,
  'replayed role grant is an idempotent no-op'
);
select throws_ok(
  format(
    $sql$select graftvision_private.assign_platform_role(%L::uuid,%L::uuid,%L::uuid,'PLATFORM_OWNER','No')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000003'
  ),
  '42501', 'PLATFORM_OWNER_GRANT_FORBIDDEN',
  'granting PLATFORM_OWNER is forbidden outside bootstrap'
);
select throws_ok(
  format(
    $sql$select graftvision_private.remove_platform_role(%L::uuid,%L::uuid,%L::uuid,'PLATFORM_OWNER','No')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000001'
  ),
  '42501', 'PLATFORM_OWNER_GRANT_FORBIDDEN',
  'removing PLATFORM_OWNER is forbidden outside bootstrap'
);
select is(
  (select is_new from graftvision_private.remove_platform_role(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000003','PLATFORM_ADMIN','Synthetic role removal'
  )),
  true,
  'removing PLATFORM_ADMIN from the support user succeeds once'
);
select is(
  (select is_new from graftvision_private.remove_platform_role(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000003','PLATFORM_ADMIN','Synthetic role removal'
  )),
  false,
  'replayed role removal is an idempotent no-op'
);
select throws_ok(
  format(
    $sql$select graftvision_private.remove_platform_role(%L::uuid,%L::uuid,%L::uuid,'PLATFORM_SUPPORT','No')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000999'
  ),
  '22023', 'PLATFORM_USER_NOT_FOUND',
  'removing a role from an unknown user is refused'
);
select throws_ok(
  format(
    $sql$select graftvision_private.assign_platform_role(%L::uuid,%L::uuid,%L::uuid,'PLATFORM_SUPPORT','   ')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001',
    '91000000-0000-4000-8000-000000000003'
  ),
  '22023', 'PLATFORM_ROLE_REASON_REQUIRED',
  'blank role change reason is refused'
);
select throws_ok(
  format(
    $sql$select graftvision_private.assign_platform_role(%L::uuid,%L::uuid,%L::uuid,'PLATFORM_ADMIN','No')$sql$,
    :'support_session',
    '91000000-0000-4000-8000-000000000003',
    '91000000-0000-4000-8000-000000000002'
  ),
  '42501', 'AUTH_PERMISSION_DENIED',
  'support operator cannot grant platform roles'
);

-- ---------------------------------------------------------------------------
-- PLATFORM-001/002: list, detail, and overview reads.
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from graftvision_private.list_clinics_for_platform(
    :'owner_session','91000000-0000-4000-8000-000000000001',null
  )),
  4::bigint,
  'owner lists all four clinics'
);
select is(
  (select count(*) from graftvision_private.list_clinics_for_platform(
    :'owner_session','91000000-0000-4000-8000-000000000001','blocked'
  )),
  1::bigint,
  'blocked filter returns exactly the blocked clinic'
);
select throws_ok(
  format(
    $sql$select graftvision_private.list_clinics_for_platform(%L::uuid,%L::uuid,'archived')$sql$,
    :'owner_session',
    '91000000-0000-4000-8000-000000000001'
  ),
  '22023', 'INVALID_STATUS_FILTER',
  'unknown status filters are refused'
);
select throws_ok(
  format(
    $sql$select graftvision_private.list_clinics_for_platform(%L::uuid,%L::uuid,null)$sql$,
    :'support_session',
    '91000000-0000-4000-8000-000000000003'
  ),
  '42501', 'AUTH_PERMISSION_DENIED',
  'support operator cannot list clinics'
);
select is(
  (select (max_doctors, max_patients) from graftvision_private.get_clinic_detail_for_platform(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000001'
  ))::text,
  '(5,1000)',
  'clinic detail carries the assigned growth-quarterly plan limits'
);
select ok(
  (select last_successful_backup_at is null
        and backup_coverage_pct is null
        and consecutive_backup_failures is null
   from graftvision_private.get_clinic_detail_for_platform(
    :'owner_session','91000000-0000-4000-8000-000000000001',
    '92000000-0000-4000-8000-000000000001'
  )),
  'clinic detail reports null backup state before any backup row lands'
);
select is(
  (select count(*) from graftvision_private.platform_clinic_overview(
    :'owner_session','91000000-0000-4000-8000-000000000001'
  )),
  4::bigint,
  'overview returns one row per clinic'
);
select ok(
  (select doctor_count = 3 and patient_count = 120 and reports_generated = 40
   from graftvision_private.platform_clinic_overview(
    :'owner_session','91000000-0000-4000-8000-000000000001'
  )
   where clinic_id = '92000000-0000-4000-8000-000000000001'),
  'overview pairs the daily usage aggregates with the clinic'
);

rollback;
