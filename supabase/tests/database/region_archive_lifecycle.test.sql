-- DELETE-001 controlled scalp-region archive/restore. Synthetic data only.
-- Every assertion runs inside this transaction and is rolled back.
begin;

create extension if not exists pgtap with schema extensions;

select plan(22);

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('a1000000-0000-4000-8000-000000000001','region-arch-a','Synthetic RegionArch A','active','Asia/Karachi'),
  ('a1000000-0000-4000-8000-000000000002','region-arch-b','Synthetic RegionArch B','active','Asia/Karachi');
insert into public.platform_user (id, external_identity_id, status) values
  ('a2000000-0000-4000-8000-000000000001','f9000000-0000-4000-8000-00000000b001','active'),
  ('a2000000-0000-4000-8000-000000000002','f9000000-0000-4000-8000-00000000b002','active'),
  ('a2000000-0000-4000-8000-000000000003','f9000000-0000-4000-8000-00000000b003','active'),
  ('a2000000-0000-4000-8000-000000000004','f9000000-0000-4000-8000-00000000b004','active');
insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('a3000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','active'),
  ('a3000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002','active'),
  ('a3000000-0000-4000-8000-000000000003','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000003','active'),
  ('a3000000-0000-4000-8000-000000000004','a1000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000004','active');
insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('a3000000-0000-4000-8000-000000000001','CLINIC_OWNER'),
  ('a3000000-0000-4000-8000-000000000002','DOCTOR'),
  ('a3000000-0000-4000-8000-000000000003','RECEPTION'),
  ('a3000000-0000-4000-8000-000000000004','DOCTOR');
select set_config('graftvision.doctor_verification_transition','allowed',true);
insert into public.doctor_verification (
  id, clinic_id, platform_user_id, status, verified_at, expires_at
) values
  ('r5000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000002','verified',clock_timestamp(),clock_timestamp()+interval '30 days'),
  ('r5000000-0000-4000-8000-000000000004','a1000000-0000-4000-8000-000000000002','a2000000-0000-4000-8000-000000000004','verified',clock_timestamp(),clock_timestamp()+interval '30 days');
select set_config('graftvision.doctor_verification_transition','denied',true);
select set_config('graftvision.clinic_onboarding_controlled','on',true);
insert into public.clinic_onboarding_attestation (
  clinic_id, attestation_code, status, actor_platform_user_id, revision
) values
  ('a1000000-0000-4000-8000-000000000001','SECURITY_READY','attested','a2000000-0000-4000-8000-000000000001',1),
  ('a1000000-0000-4000-8000-000000000001','PROTOCOL_TEMPLATE_READY','attested','a2000000-0000-4000-8000-000000000001',1);
select set_config('graftvision.clinic_onboarding_controlled','off',true);

select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000001','clinic','a1000000-0000-4000-8000-000000000001',
  'r4000000-0000-4000-8000-000000000001',clock_timestamp()+interval '1 hour','region-arch-a',null
) owner_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000002','clinic','a1000000-0000-4000-8000-000000000001',
  'r4000000-0000-4000-8000-000000000002',clock_timestamp()+interval '1 hour','region-arch-a',null
) doctor_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000003','clinic','a1000000-0000-4000-8000-000000000001',
  'r4000000-0000-4000-8000-000000000003',clock_timestamp()+interval '1 hour','region-arch-a',null
) registrar_session \gset
select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000004','clinic','a1000000-0000-4000-8000-000000000002',
  'r4000000-0000-4000-8000-000000000004',clock_timestamp()+interval '1 hour','region-arch-b',null
) doctor_b_session \gset

select * from graftvision_private.create_patient_root(
  :'registrar_session','a2000000-0000-4000-8000-000000000003',
  'ra000000-0000-4000-8000-000000000001','active','MANUAL_REGISTRATION'
) \gset patient_
select set_config('graftvision.patient_controlled','on',true);
insert into public.patient_registration (
  patient_id, clinic_id, full_name, normalised_name, date_of_birth, phone,
  email, provenance_code, created_by, updated_by
) values (
  :'patient_id','a1000000-0000-4000-8000-000000000001',
  'Synthetic Patient','synthetic patient','1990-01-01','+923001234567',
  'synthetic@example.test','REGISTRATION_FORM',
  'a2000000-0000-4000-8000-000000000003','a2000000-0000-4000-8000-000000000003'
);
select set_config('graftvision.patient_controlled','off',true);

select * from graftvision_private.create_consultation(
  :'registrar_session','a2000000-0000-4000-8000-000000000003',
  :'patient_id','ra000000-0000-4000-8000-000000000002'
) \gset consultation_
select * from graftvision_private.assign_consultation_doctor(
  :'owner_session','a2000000-0000-4000-8000-000000000001',:'consultation_id',
  'a2000000-0000-4000-8000-000000000002',1,'INITIAL_ASSIGNMENT',
  'ra000000-0000-4000-8000-000000000003'
);

select * from graftvision_private.save_scalp_region(
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'consultation_id',null,
  'frontal_recipient_region','manual',null,null,'graftvision-manual-relative-v1',
  'manual_draw','draft',
  '[{"id":"b1000000-0000-4000-8000-000000000001","order_index":0,"x":-0.5,"y":0.25,"z":0.1},{"id":"b1000000-0000-4000-8000-000000000002","order_index":1,"x":0.5,"y":0.25,"z":0.1},{"id":"b1000000-0000-4000-8000-000000000003","order_index":2,"x":0.5,"y":-0.25,"z":0.1},{"id":"b1000000-0000-4000-8000-000000000004","order_index":3,"x":-0.5,"y":-0.25,"z":0.1}]'::jsonb,
  0,'ra000000-0000-4000-8000-000000000004'
) \gset region_

-- 1. Region starts active.
select is((select lifecycle_state from public.scalp_region where id=:'region_id'),'active','region starts active');

-- 2-5. Doctor archives the region: state, revision, provenance, history, audit.
select * from graftvision_private.transition_scalp_region_lifecycle(
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id',1,
  'archived','marked_in_error','ra000000-0000-4000-8000-000000000005'
) \gset archived_
select is(:'archived_lifecycle_state'::text,'archived'::text,'archive succeeds');
select is(:'archived_revision'::integer,2,'archive increments revision once');
select is((select count(*) from public.scalp_region_lifecycle_history where scalp_region_id=:'region_id'),1::bigint,'archive appends immutable history');
select is((select count(*) from public.audit_event where action='region.archive' and resource_id=:'region_id'),1::bigint,'archive writes region.archive audit');
select ok((select archived_at is not null and archive_reason_code='marked_in_error'
  and archived_by='a2000000-0000-4000-8000-000000000002'::uuid
  from public.scalp_region where id=:'region_id'),'archive provenance is recorded');

-- 6. Archived regions accept no new geometry versions.
select throws_ok(format($sql$select * from graftvision_private.save_scalp_region(%L::uuid,%L::uuid,%L::uuid,%L::uuid,'frontal_recipient_region','manual',null,null,'graftvision-manual-relative-v1','manual_draw','draft','[{"id":"b1000000-0000-4000-8000-000000000011","order_index":0,"x":0,"y":0,"z":0},{"id":"b1000000-0000-4000-8000-000000000012","order_index":1,"x":0.1,"y":0,"z":0},{"id":"b1000000-0000-4000-8000-000000000013","order_index":2,"x":0.1,"y":0.1,"z":0},{"id":"b1000000-0000-4000-8000-000000000014","order_index":3,"x":0,"y":0.1,"z":0}]'::jsonb,2,%L::uuid)$sql$,
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'consultation_id',:'region_id','ra000000-0000-4000-8000-000000000006'),
  '42501','REGION_ARCHIVED','new versions on an archived region are denied');

-- 7-9. Concurrency, validation, and authority guards.
select throws_ok(format($sql$select * from graftvision_private.transition_scalp_region_lifecycle(%L::uuid,%L::uuid,%L::uuid,1,'archived','marked_in_error',%L::uuid)$sql$,
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id','ra000000-0000-4000-8000-000000000007'),
  '40001','REGION_LIFECYCLE_CONFLICT','stale revision is rejected');
select throws_ok(format($sql$select * from graftvision_private.transition_scalp_region_lifecycle(%L::uuid,%L::uuid,%L::uuid,2,'archived','not_a_reason',%L::uuid)$sql$,
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id','ra000000-0000-4000-8000-000000000008'),
  '22023','INVALID_REGION_LIFECYCLE_REQUEST','unknown reason code is rejected');
select throws_ok(format($sql$select * from graftvision_private.transition_scalp_region_lifecycle(%L::uuid,%L::uuid,%L::uuid,2,'archived','marked_in_error',%L::uuid)$sql$,
  :'registrar_session','a2000000-0000-4000-8000-000000000003',:'region_id','ra000000-0000-4000-8000-000000000009'),
  '42501','REGION_ARCHIVE_DENIED','non-doctor archive is denied');

-- 10. Cross-clinic isolation.
select throws_ok(format($sql$select * from graftvision_private.transition_scalp_region_lifecycle(%L::uuid,%L::uuid,%L::uuid,2,'archived','marked_in_error',%L::uuid)$sql$,
  :'doctor_b_session','a2000000-0000-4000-8000-000000000004',:'region_id','ra000000-0000-4000-8000-000000000010'),
  'P0002','REGION_NOT_FOUND','foreign clinic cannot archive the region');

-- 11-13. Restore reverses the archive; history and audit append.
select * from graftvision_private.transition_scalp_region_lifecycle(
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id',2,
  'active','archived_in_error','ra000000-0000-4000-8000-000000000011'
) \gset restored_
select is(:'restored_lifecycle_state'::text,'active'::text,'restore succeeds');
select is((select count(*) from public.scalp_region_lifecycle_history where scalp_region_id=:'region_id'),2::bigint,'restore appends history');
select is((select count(*) from public.audit_event where action='region.restore' and resource_id=:'region_id'),1::bigint,'restore writes region.restore audit');

-- 14-15. Idempotency: replay returns state; reused key with new payload is rejected.
select * from graftvision_private.transition_scalp_region_lifecycle(
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id',2,
  'active','archived_in_error','ra000000-0000-4000-8000-000000000011'
) \gset replayed_
select is(:'replayed_revision'::integer,3,'idempotent replay returns the current state');
select is((select count(*) from public.scalp_region_lifecycle_history where scalp_region_id=:'region_id'),2::bigint,'replay appends no duplicate history');
select throws_ok(format($sql$select * from graftvision_private.transition_scalp_region_lifecycle(%L::uuid,%L::uuid,%L::uuid,3,'archived','duplicate_region',%L::uuid)$sql$,
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id','ra000000-0000-4000-8000-000000000011'),
  '22023','IDEMPOTENCY_KEY_REUSED','reused key with a different payload is rejected');

-- 16. Archive is reversible again after restore.
select * from graftvision_private.transition_scalp_region_lifecycle(
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id',3,
  'archived','excluded_from_plan','ra000000-0000-4000-8000-000000000012'
) \gset rearchived_
select is(:'rearchived_lifecycle_state'::text,'archived'::text,'re-archive after restore succeeds');

-- 17. Superseded regions are lineage, not working geometry: no archive transition.
select * from graftvision_private.save_scalp_region(
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'consultation_id',null,
  'crown_region','manual',null,null,'graftvision-manual-relative-v1',
  'manual_draw','draft',
  '[{"id":"b1000000-0000-4000-8000-000000000021","order_index":0,"x":-0.4,"y":0.2,"z":0.1},{"id":"b1000000-0000-4000-8000-000000000022","order_index":1,"x":0.4,"y":0.2,"z":0.1},{"id":"b1000000-0000-4000-8000-000000000023","order_index":2,"x":0.4,"y":-0.2,"z":0.1},{"id":"b1000000-0000-4000-8000-000000000024","order_index":3,"x":-0.4,"y":-0.2,"z":0.1}]'::jsonb,
  0,'ra000000-0000-4000-8000-000000000013'
) \gset region_b_
select set_config('graftvision.consultation_controlled','on',true);
select set_config('graftvision.region_controlled','on',true);
update public.scalp_region set lifecycle_state='superseded' where id=:'region_b_region_id';
select set_config('graftvision.region_controlled','off',true);
select set_config('graftvision.consultation_controlled','off',true);
select throws_ok(format($sql$select * from graftvision_private.transition_scalp_region_lifecycle(%L::uuid,%L::uuid,%L::uuid,1,'archived','marked_in_error',%L::uuid)$sql$,
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_b_region_id','ra000000-0000-4000-8000-000000000014'),
  '22023','INVALID_REGION_LIFECYCLE_TRANSITION','superseded region cannot be archived');

-- 18-19. History is immutable; lifecycle columns need the controlled path.
select throws_ok($sql$update public.scalp_region_lifecycle_history set reason_code='archived_in_error'$sql$,
  '55000','CLINIC_STATUS_HISTORY_IMMUTABLE','lifecycle history cannot be updated');
select set_config('graftvision.consultation_controlled','on',true);
select throws_ok(format($sql$update public.scalp_region set lifecycle_state='active' where id=%L::uuid$sql$,:'region_id'),
  '55000','REGION_LIFECYCLE_CONTROLLED_REQUIRED','direct lifecycle writes are denied');
select set_config('graftvision.consultation_controlled','off',true);

-- 20. Timeline projection is doctor-gated and masked.
select is((select count(*) from graftvision_private.list_scalp_region_lifecycle_events(
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id')),3::bigint,
  'timeline lists all three transitions');
select ok((select bool_and(actor_reference like 'Clinic user %')
  from graftvision_private.list_scalp_region_lifecycle_events(
    :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id')),
  'timeline masks actor identity');

-- 21. Version lineage survives archive: nothing is deleted.
select is((select count(*) from public.scalp_region_version where scalp_region_id=:'region_id'),1::bigint,
  'region versions are retained through archive');

-- 22. Relationship rule: regions of an archived patient stay frozen.
select * from graftvision_private.transition_patient_lifecycle(
  :'registrar_session','a2000000-0000-4000-8000-000000000003',:'patient_id',1,
  'archived','administrative_cleanup','ra000000-0000-4000-8000-000000000015'
);
select throws_ok(format($sql$select * from graftvision_private.transition_scalp_region_lifecycle(%L::uuid,%L::uuid,%L::uuid,4,'active','administrative_restore',%L::uuid)$sql$,
  :'doctor_session','a2000000-0000-4000-8000-000000000002',:'region_id','ra000000-0000-4000-8000-000000000016'),
  '42501','REGION_PATIENT_ARCHIVED','archived patient freezes region transitions');

rollback;
