-- AUDIT-002 clinic-scoped audit read views. Synthetic data only.
-- Every assertion runs inside this transaction and is rolled back.
begin;

create extension if not exists pgtap with schema extensions;

select plan(24);

-- Fixtures: two clinics, staffed roles, sessions, and seeded audit events.
insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('a1000000-0000-4000-8000-000000000001','auditview-a','Synthetic AuditView A','active','Asia/Karachi'),
  ('a1000000-0000-4000-8000-000000000002','auditview-b','Synthetic AuditView B','active','Asia/Karachi');
insert into public.platform_user (id, external_identity_id, status) values
  ('a2000000-0000-4000-8000-000000000001','f9000000-0000-4000-8000-00000000a001','active'),
  ('a2000000-0000-4000-8000-000000000002','f9000000-0000-4000-8000-00000000a002','active'),
  ('a2000000-0000-4000-8000-000000000003','f9000000-0000-4000-8000-00000000a003','active'),
  ('a2000000-0000-4000-8000-000000000004','f9000000-0000-4000-8000-00000000a004','active'),
  ('a2000000-0000-4000-8000-000000000005','f9000000-0000-4000-8000-00000000a005','active'),
  ('a2000000-0000-4000-8000-000000000006','f9000000-0000-4000-8000-00000000a006','active'),
  ('a2000000-0000-4000-8000-000000000007','f9000000-0000-4000-8000-00000000a007','active'),
  ('a2000000-0000-4000-8000-000000000008','f9000000-0000-4000-8000-00000000a008','active');
insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('a3000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','active'),
  ('a3000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002','active'),
  ('a3000000-0000-4000-8000-000000000003','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000003','active'),
  ('a3000000-0000-4000-8000-000000000004','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000004','active'),
  ('a3000000-0000-4000-8000-000000000005','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000005','active'),
  ('a3000000-0000-4000-8000-000000000006','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000007','active'),
  ('a3000000-0000-4000-8000-000000000007','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000008','active'),
  ('a3000000-0000-4000-8000-000000000008','a1000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000006','active');
insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('a3000000-0000-4000-8000-000000000001','CLINIC_OWNER'),
  ('a3000000-0000-4000-8000-000000000002','CLINIC_ADMIN'),
  ('a3000000-0000-4000-8000-000000000003','DOCTOR'),
  ('a3000000-0000-4000-8000-000000000004','CLINICAL_ASSISTANT'),
  ('a3000000-0000-4000-8000-000000000005','RECEPTION'),
  ('a3000000-0000-4000-8000-000000000006','PATIENT'),
  ('a3000000-0000-4000-8000-000000000007','PRESENTATION'),
  ('a3000000-0000-4000-8000-000000000008','CLINIC_OWNER');

select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000001','clinic','a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000001',clock_timestamp()+interval '1 hour','auditview-a',null
) owner_a_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000002','clinic','a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000002',clock_timestamp()+interval '1 hour','auditview-a',null
) admin_a_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000003','clinic','a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000003',clock_timestamp()+interval '1 hour','auditview-a',null
) doctor_a_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000004','clinic','a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000004',clock_timestamp()+interval '1 hour','auditview-a',null
) assistant_a_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000005','clinic','a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000005',clock_timestamp()+interval '1 hour','auditview-a',null
) reception_a_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000006','clinic','a1000000-0000-4000-8000-000000000002',
  'a4000000-0000-4000-8000-000000000006',clock_timestamp()+interval '1 hour','auditview-b',null
) owner_b_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000007','clinic','a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000007',clock_timestamp()+interval '1 hour','auditview-a',null
) patient_a_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000008','clinic','a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000008',clock_timestamp()+interval '1 hour','auditview-a',null
) presentation_a_session \gset

-- Seeded clinic-scope events with explicit timestamps for date filtering.
insert into public.audit_event (
  audit_scope, clinic_id, actor_platform_user_id, actor_type, action,
  resource_type, resource_id, outcome, source_application, metadata, occurred_at
) values
  ('clinic','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','user',
   'patient.create','patient','a5000000-0000-4000-8000-000000000001','success','database','{}',
   '2026-10-01 08:00:00+00'),
  ('clinic','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000004','user',
   'scan.media_uploaded','scan_capture_asset','a5000000-0000-4000-8000-000000000002','success','database','{}',
   '2026-10-02 08:00:00+00'),
  ('clinic','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000003','user',
   'approval.decided','approval_request','a5000000-0000-4000-8000-000000000003','success','database','{}',
   '2026-10-03 08:00:00+00'),
  ('clinic','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002','user',
   'patient.create','patient','a5000000-0000-4000-8000-000000000001','success','database','{}',
   '2026-10-04 08:00:00+00'),
  ('clinic','a1000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000006','user',
   'patient.create','patient','a5000000-0000-4000-8000-000000000004','success','database','{}',
   '2026-10-02 08:00:00+00'),
  ('platform',null,'a2000000-0000-4000-8000-000000000001','user',
   'platform.admin','system',null,'success','database','{}',
   '2026-10-02 08:00:00+00');

-- 1-2. Owner sees only their own clinic's events (tenant isolation).
select is(count(*)::bigint, 5::bigint, 'owner sees own clinic events plus the audit.read marker')
from graftvision_private.read_filtered_clinic_audit(
  :'owner_a_session','a2000000-0000-4000-8000-000000000001');
with v as (
  select * from graftvision_private.read_filtered_clinic_audit(
    :'owner_a_session','a2000000-0000-4000-8000-000000000001')
)
select is(count(*)::bigint, 0::bigint, 'no cross-clinic event leaks into the owner view')
from v where resource_id = 'a5000000-0000-4000-8000-000000000004';

-- 3. Patient filter.
with v as (
  select * from graftvision_private.read_filtered_clinic_audit(
    :'owner_a_session','a2000000-0000-4000-8000-000000000001',
    'a5000000-0000-4000-8000-000000000001')
)
select is(count(*)::bigint, 2::bigint, 'patient filter returns only that patient''s events') from v;

-- 4. Action filter.
with v as (
  select * from graftvision_private.read_filtered_clinic_audit(
    :'owner_a_session','a2000000-0000-4000-8000-000000000001',
    null, 'patient.create')
)
select is(count(*)::bigint, 2::bigint, 'action filter returns only matching events') from v;

-- 5. Date filter.
with v as (
  select * from graftvision_private.read_filtered_clinic_audit(
    :'owner_a_session','a2000000-0000-4000-8000-000000000001',
    null, null, '2026-10-02 00:00:00+00', '2026-10-03 00:00:00+00')
)
select is(count(*)::bigint, 1::bigint, 'date window returns only events inside it') from v;

-- 6. Cursor pagination excludes the first page.
with first_page as (
  select id, occurred_at from graftvision_private.read_filtered_clinic_audit(
    :'owner_a_session','a2000000-0000-4000-8000-000000000001',
    null, null, null, null, null, null, 2)
),
second_page as (
  select * from graftvision_private.read_filtered_clinic_audit(
    :'owner_a_session','a2000000-0000-4000-8000-000000000001',
    null, null, null, null,
    (select occurred_at from first_page order by occurred_at desc, id desc limit 1),
    (select id from first_page order by occurred_at desc, id desc limit 1), 10)
)
select is(count(*)::bigint, 8::bigint, 'cursor page excludes already-seen rows')
from second_page s where not exists (select 1 from first_page f where f.id = s.id);

-- 7-10. Filter validation.
select throws_ok(format($sql$select * from graftvision_private.read_filtered_clinic_audit(%L::uuid,%L::uuid,null,null,null,null,null,null,0)$sql$,
  :'owner_a_session','a2000000-0000-4000-8000-000000000001'),
  '22023','INVALID_AUDIT_FILTER','zero limit is rejected');
select throws_ok(format($sql$select * from graftvision_private.read_filtered_clinic_audit(%L::uuid,%L::uuid,null,null,null,null,null,null,51)$sql$,
  :'owner_a_session','a2000000-0000-4000-8000-000000000001'),
  '22023','INVALID_AUDIT_FILTER','oversized limit is rejected');
select throws_ok(format($sql$select * from graftvision_private.read_filtered_clinic_audit(%L::uuid,%L::uuid,null,%L)$sql$,
  :'owner_a_session','a2000000-0000-4000-8000-000000000001','not.an.action'),
  '22023','INVALID_AUDIT_FILTER','unknown action filter is rejected');
select throws_ok(format($sql$select * from graftvision_private.read_filtered_clinic_audit(%L::uuid,%L::uuid,null,null,%L::timestamptz,%L::timestamptz)$sql$,
  :'owner_a_session','a2000000-0000-4000-8000-000000000001','2026-10-05 00:00:00+00','2026-10-01 00:00:00+00'),
  '22023','INVALID_AUDIT_FILTER','inverted date window is rejected');

-- 11-12. Staff without AUDIT-PERM-002 are denied the full view.
select throws_ok(format($sql$select * from graftvision_private.read_filtered_clinic_audit(%L::uuid,%L::uuid)$sql$,
  :'assistant_a_session','a2000000-0000-4000-8000-000000000004'),
  '42501','AUDIT_READ_DENIED','assistant is denied the full clinic view');
select throws_ok(format($sql$select * from graftvision_private.read_filtered_clinic_audit(%L::uuid,%L::uuid)$sql$,
  :'doctor_a_session','a2000000-0000-4000-8000-000000000003'),
  '42501','AUDIT_READ_DENIED','doctor is denied the full clinic view');

-- 13. Own-event view returns only the caller's events (plus its own read marker).
select graftvision_private.set_test_tenant_context(
  'a2000000-0000-4000-8000-000000000004','a1000000-0000-4000-8000-000000000001');
with v as (
  select * from graftvision_private.read_own_clinic_audit(
    :'assistant_a_session','a2000000-0000-4000-8000-000000000004')
)
select is(count(*)::bigint, 2::bigint, 'assistant sees only their own events plus the read marker') from v;
with v as (
  select * from graftvision_private.read_own_clinic_audit(
    :'assistant_a_session','a2000000-0000-4000-8000-000000000004')
)
select is(count(*)::bigint, 0::bigint, 'assistant never sees another actor''s events')
from v where action = 'approval.decided';

-- 14-16. Explicit-approval and disallowed roles.
select graftvision_private.set_test_tenant_context(
  'a2000000-0000-4000-8000-000000000003','a1000000-0000-4000-8000-000000000001');
select throws_ok(format($sql$select * from graftvision_private.read_own_clinic_audit(%L::uuid,%L::uuid)$sql$,
  :'doctor_a_session','a2000000-0000-4000-8000-000000000003'),
  '42501','AUDIT_READ_APPROVAL_REQUIRED','doctor needs explicit approval for audit reads');
select graftvision_private.set_test_tenant_context(
  'a2000000-0000-4000-8000-000000000007','a1000000-0000-4000-8000-000000000001');
select throws_ok(format($sql$select * from graftvision_private.read_own_clinic_audit(%L::uuid,%L::uuid)$sql$,
  :'patient_a_session','a2000000-0000-4000-8000-000000000007'),
  '42501','AUDIT_READ_DENIED','patient role has no audit read');
select graftvision_private.set_test_tenant_context(
  'a2000000-0000-4000-8000-000000000008','a1000000-0000-4000-8000-000000000001');
select throws_ok(format($sql$select * from graftvision_private.read_own_clinic_audit(%L::uuid,%L::uuid)$sql$,
  :'presentation_a_session','a2000000-0000-4000-8000-000000000008'),
  '42501','AUDIT_READ_DENIED','presentation user has no audit read');

-- 17. Audit access is itself audited.
select ok(exists(
  select 1 from public.audit_event
  where action = 'audit.read' and reason_code = 'CLINIC_AUDIT_VIEWED'
    and clinic_id = 'a1000000-0000-4000-8000-000000000001'
), 'clinic audit reads write a CLINIC_AUDIT_VIEWED event');
select ok(exists(
  select 1 from public.audit_event
  where action = 'audit.read' and reason_code = 'OWN_AUDIT_VIEWED'
), 'own audit reads write an OWN_AUDIT_VIEWED event');

-- 18-19. Tamper: audit rows remain immutable.
select throws_ok($sql$update public.audit_event set outcome='failure' where action='patient.create'$sql$,
  '55000','audit events are immutable','audit rows cannot be updated');
select throws_ok($sql$delete from public.audit_event where action='patient.create'$sql$,
  '55000','audit events are immutable','audit rows cannot be deleted');

-- 20. Session/identity mismatch is denied without confirming anything.
select throws_ok(format($sql$select * from graftvision_private.read_filtered_clinic_audit(%L::uuid,%L::uuid)$sql$,
  :'owner_a_session','a2000000-0000-4000-8000-000000000004'),
  '42501','AUDIT_READ_DENIED','mismatched session identity is denied');

-- 21. Masking: actor references are labels, never raw identifiers.
with v as (
  select * from graftvision_private.read_filtered_clinic_audit(
    :'admin_a_session','a2000000-0000-4000-8000-000000000002', null, 'patient.create')
)
select is(count(*)::bigint, 0::bigint, 'actor references are masked labels')
from v where actor_reference not like 'Clinic user %';

-- 22. Administrator shares the leadership view.
select ok(
  (select count(*)::bigint from graftvision_private.read_filtered_clinic_audit(
    :'admin_a_session','a2000000-0000-4000-8000-000000000002')) >= 2::bigint,
  'clinic administrator can read the clinic audit view');

rollback;
