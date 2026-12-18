-- CROSS-TENANT-001 cross-clinic negative isolation suite.
-- Synthetic data only. All fixtures are transaction-local and roll back.
--
-- Scope: patients, consultations, scans, media, models, regions, plans,
-- approvals, reports, surgery, procedures, and platform-owner functions.
-- For every domain table the suite proves that a clinic-A actor can neither
-- read, insert, update, nor delete clinic-B rows (and symmetrically).
-- planning_package admits no ordinary access at all (deny-default catalogue);
-- the owner block proves clinic actors cannot assume platform-owner authority.
--
-- Deny model under test: every table forces RLS; ordinary web roles hold no
-- direct write policy (writes go through controlled SECURITY DEFINER functions),
-- so cross-clinic inserts fail closed with 42501 and cross-clinic updates and
-- deletes touch zero rows. Controlled-mutation triggers
-- (patient/consultation/scan/procedure/report_share) add a second layer.

begin;

create extension if not exists pgtap with schema extensions;

select plan(134);

-- ---------------------------------------------------------------------------
-- Fixtures: one resource chain per clinic, plus spare consultations/episodes
-- so negative probes stay constraint-plausible. Seed clinic-alpha/beta and
-- their owners are the two tenants under test (TENANT-003 fixtures).
-- ---------------------------------------------------------------------------

select set_config('graftvision.patient_controlled','on',true);
select set_config('graftvision.consultation_controlled','on',true);
select set_config('graftvision.scan_controlled','on',true);
select set_config('graftvision.procedure_controlled','on',true);
select set_config('graftvision.report_share_controlled','on',true);

insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by) values
  ('d1010001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','GV-800001','active','MANUAL_REGISTRATION','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by) values
  ('d1010002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','GV-800002','active','MANUAL_REGISTRATION','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.consultation (id, clinic_id, patient_id, created_by, updated_by) values
  ('d1020001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.consultation (id, clinic_id, patient_id, created_by, updated_by) values
  ('d1020002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.consultation (id, clinic_id, patient_id, created_by, updated_by) values
  ('d1020003-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.consultation (id, clinic_id, patient_id, created_by, updated_by) values
  ('d1020004-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('d1030001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','created','3bc15434f5982da9570d0fc300f31d3569d3db1bff30a93ace08c27c9a97bb84',clock_timestamp()+interval '1 hour');
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('d1030002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000003','created','e5b534a10f23e28ab9d5894bb404e00568fd4622ba578a5f3a76786efd6b19f6',clock_timestamp()+interval '1 hour');
insert into public.scan_capture_asset (id, clinic_id, patient_id, consultation_id, scan_session_id, capture_step, capture_revision, object_key, mime_type, byte_size, checksum, upload_status, created_by) values
  ('d1040001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','d1030001-0000-4000-8000-000000000001','front',1,'clinics/20000000-0000-4000-8000-000000000001/patients/d1010001-0000-4000-8000-000000000001/consultations/d1020001-0000-4000-8000-000000000001/clinical-image-original/front/d1040001-0000-4000-8000-000000000001/v0001/original.jpeg','image/jpeg',2048,'b4005adfea53d9a8fa0e70057f2284611c90cb60afcb248f54cf2cf2a3d22522','uploaded','10000000-0000-4000-8000-000000000001');
insert into public.scan_capture_asset (id, clinic_id, patient_id, consultation_id, scan_session_id, capture_step, capture_revision, object_key, mime_type, byte_size, checksum, upload_status, created_by) values
  ('d1040002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','d1030002-0000-4000-8000-000000000002','front',1,'clinics/20000000-0000-4000-8000-000000000002/patients/d1010002-0000-4000-8000-000000000002/consultations/d1020002-0000-4000-8000-000000000002/clinical-image-original/front/d1040002-0000-4000-8000-000000000002/v0001/original.jpeg','image/jpeg',2048,'52092ec1cdc9e234bd80a65938b2d44aace6dd82b939a95e8ac7d21c35630221','uploaded','10000000-0000-4000-8000-000000000003');
insert into public.media_upload_attempt (id, clinic_id, scan_session_id, scan_capture_asset_id, idempotency_key, attempt_number, stage, outcome, actor_platform_user_id) values
  ('d1050001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1030001-0000-4000-8000-000000000001','d1040001-0000-4000-8000-000000000001','xt-media-a',1,'authorise','started','10000000-0000-4000-8000-000000000001');
insert into public.media_upload_attempt (id, clinic_id, scan_session_id, scan_capture_asset_id, idempotency_key, attempt_number, stage, outcome, actor_platform_user_id) values
  ('d1050002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1030002-0000-4000-8000-000000000002','d1040002-0000-4000-8000-000000000002','xt-media-b',1,'authorise','started','10000000-0000-4000-8000-000000000003');
insert into public.scalp_model_package (id, clinic_id, patient_id, consultation_id, source_kind, upload_object_key, upload_checksum, upload_byte_size, upload_vertex_count, artifact_type, model_mode, engine_name, engine_version, execution_mode, geometry_revision, created_by) values
  ('d1060001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','direct_upload','xt-models/a/model.glb','71be3c58d50da18c7c8c23e7f009329fb59e73c416f8db15aba951bdc6234d53',4096,128,'mesh_glb','synthetic_mesh','direct-upload-v1','1.0.0','upload',1,'10000000-0000-4000-8000-000000000001');
insert into public.scalp_model_package (id, clinic_id, patient_id, consultation_id, source_kind, upload_object_key, upload_checksum, upload_byte_size, upload_vertex_count, artifact_type, model_mode, engine_name, engine_version, execution_mode, geometry_revision, created_by) values
  ('d1060002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','direct_upload','xt-models/b/model.glb','cd1873edd84854a3f9a6db3093cf0c68fa81c558f937feff8f8ca47266e7ea7f',4096,128,'mesh_glb','synthetic_mesh','direct-upload-v1','1.0.0','upload',1,'10000000-0000-4000-8000-000000000003');
insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by) values
  ('d1070001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','frontal_recipient_region','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by) values
  ('d1070002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','crown_region','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.graft_plan (id, clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by) values
  ('d1080001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','Synthetic cross-tenant plan A','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.graft_plan (id, clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by) values
  ('d1080002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','Synthetic cross-tenant plan B','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.approval_request (id, clinic_id, patient_id, resource_type, resource_root_id, resource_id, source_revision, requested_by_platform_user_id, idempotency_key) values
  ('d1090001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','graft_plan_version','d1080001-0000-4000-8000-000000000001','d1080001-0000-4000-8000-000000000001',1,'10000000-0000-4000-8000-000000000001',gen_random_uuid());
insert into public.approval_request (id, clinic_id, patient_id, resource_type, resource_root_id, resource_id, source_revision, requested_by_platform_user_id, idempotency_key) values
  ('d1090002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','graft_plan_version','d1080002-0000-4000-8000-000000000002','d1080002-0000-4000-8000-000000000002',1,'10000000-0000-4000-8000-000000000003',gen_random_uuid());
insert into public.report (id, clinic_id, patient_id, consultation_id, report_number, title, disclosure_class, created_by, updated_by) values
  ('d1100001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','GV-RPT-800001','Synthetic cross-tenant report','internal','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.report (id, clinic_id, patient_id, consultation_id, report_number, title, disclosure_class, created_by, updated_by) values
  ('d1100002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','GV-RPT-800002','Synthetic cross-tenant report','internal','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.report_version (id, clinic_id, report_id, consultation_id, version_number, title, sources_snapshot, created_by) values
  ('d1110001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1100001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001',1,'Synthetic cross-tenant report','[{"kind":"synthetic"}]'::jsonb,'10000000-0000-4000-8000-000000000001');
insert into public.report_version (id, clinic_id, report_id, consultation_id, version_number, title, sources_snapshot, created_by) values
  ('d1110002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1100002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002',1,'Synthetic cross-tenant report','[{"kind":"synthetic"}]'::jsonb,'10000000-0000-4000-8000-000000000003');
insert into public.report_share (id, clinic_id, report_id, report_version_id, report_number, version_number, disclosure_class, recipient_label, token_sha256, expires_at, max_downloads, created_by, updated_by) values
  ('d1120001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1100001-0000-4000-8000-000000000001','d1110001-0000-4000-8000-000000000001','GV-RPT-800001',1,'patient_safe','Synthetic recipient','26f24bf7359696dd4cb7ef59dfbf59610d04a187bd66dac8416c66042a9acbc0',clock_timestamp()+interval '1 day',3,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.report_share (id, clinic_id, report_id, report_version_id, report_number, version_number, disclosure_class, recipient_label, token_sha256, expires_at, max_downloads, created_by, updated_by) values
  ('d1120002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1100002-0000-4000-8000-000000000002','d1110002-0000-4000-8000-000000000002','GV-RPT-800002',1,'patient_safe','Synthetic recipient','e6177b58f98a5df2b0177d43ee2acde2e8ec908a25d28f77d514a3acdb45bbfd',clock_timestamp()+interval '1 day',3,'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.surgery_episode (id, clinic_id, patient_id, consultation_id, episode_date, preliminary_plan_link, created_by, updated_by) values
  ('d1130001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001',CURRENT_DATE,'{}'::jsonb,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.surgery_episode (id, clinic_id, patient_id, consultation_id, episode_date, preliminary_plan_link, created_by, updated_by) values
  ('d1130002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002',CURRENT_DATE,'{}'::jsonb,'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.surgery_episode (id, clinic_id, patient_id, consultation_id, episode_date, preliminary_plan_link, created_by, updated_by) values
  ('d1130003-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020003-0000-4000-8000-000000000003',CURRENT_DATE,'{}'::jsonb,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.surgery_episode (id, clinic_id, patient_id, consultation_id, episode_date, preliminary_plan_link, created_by, updated_by) values
  ('d1130004-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020004-0000-4000-8000-000000000004',CURRENT_DATE,'{}'::jsonb,'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');
insert into public.procedure_record (id, clinic_id, patient_id, consultation_id, surgery_episode_id, approved_plan_link, surgeon_doctor_id, created_by, updated_by) values
  ('d1140001-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','d1130001-0000-4000-8000-000000000001','{}'::jsonb,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001');
insert into public.procedure_record (id, clinic_id, patient_id, consultation_id, surgery_episode_id, approved_plan_link, surgeon_doctor_id, created_by, updated_by) values
  ('d1140002-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','d1130002-0000-4000-8000-000000000002','{}'::jsonb,'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003');

select set_config('graftvision.patient_controlled','off',true);
select set_config('graftvision.consultation_controlled','off',true);
select set_config('graftvision.scan_controlled','off',true);
select set_config('graftvision.procedure_controlled','off',true);
select set_config('graftvision.report_share_controlled','off',true);

-- ---------------------------------------------------------------------------
-- patient: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.patient), 2, 'patient fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.patient where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b patient rows');
select throws_ok($$
  insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by) values
  ('d1010009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','GV-800092','active','MANUAL_REGISTRATION','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b patient rows');
select results_eq($$
  update public.patient set status = 'active' where id = 'd1010002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.patient where false $$, 'clinic-A actor cannot update clinic-b patient rows');
select results_eq($$
  delete from public.patient where id = 'd1010002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.patient where false $$, 'clinic-A actor cannot delete clinic-b patient rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.patient where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a patient rows');
select throws_ok($$
  insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by) values
  ('d1010009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','GV-800091','active','MANUAL_REGISTRATION','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a patient rows');
select results_eq($$
  update public.patient set status = 'active' where id = 'd1010001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.patient where false $$, 'clinic-B actor cannot update clinic-a patient rows');
select results_eq($$
  delete from public.patient where id = 'd1010001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.patient where false $$, 'clinic-B actor cannot delete clinic-a patient rows');

reset role;

-- ---------------------------------------------------------------------------
-- consultation: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.consultation), 4, 'consultation fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.consultation where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b consultation rows');
select throws_ok($$
  insert into public.consultation (id, clinic_id, patient_id, created_by, updated_by) values
  ('d1020009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b consultation rows');
select results_eq($$
  update public.consultation set status = 'in_progress' where id = 'd1020002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.consultation where false $$, 'clinic-A actor cannot update clinic-b consultation rows');
select results_eq($$
  delete from public.consultation where id = 'd1020002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.consultation where false $$, 'clinic-A actor cannot delete clinic-b consultation rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.consultation where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a consultation rows');
select throws_ok($$
  insert into public.consultation (id, clinic_id, patient_id, created_by, updated_by) values
  ('d1020009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a consultation rows');
select results_eq($$
  update public.consultation set status = 'in_progress' where id = 'd1020001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.consultation where false $$, 'clinic-B actor cannot update clinic-a consultation rows');
select results_eq($$
  delete from public.consultation where id = 'd1020001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.consultation where false $$, 'clinic-B actor cannot delete clinic-a consultation rows');

reset role;

-- ---------------------------------------------------------------------------
-- scan_session: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.scan_session), 2, 'scan_session fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.scan_session where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b scan_session rows');
select throws_ok($$
  insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('d1030009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','created','528273d2a425211872e4e27bc4efa8598b081bd24732fac67b402c3c260ff04d',clock_timestamp()+interval '1 hour')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b scan_session rows');
select results_eq($$
  update public.scan_session set status = 'created' where id = 'd1030002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scan_session where false $$, 'clinic-A actor cannot update clinic-b scan_session rows');
select results_eq($$
  delete from public.scan_session where id = 'd1030002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scan_session where false $$, 'clinic-A actor cannot delete clinic-b scan_session rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.scan_session where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a scan_session rows');
select throws_ok($$
  insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('d1030009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000003','created','cd78231c76c748014a4965eae09cdaf808fd0c8a04df8bc0d9ba9303e98f4220',clock_timestamp()+interval '1 hour')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a scan_session rows');
select results_eq($$
  update public.scan_session set status = 'created' where id = 'd1030001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scan_session where false $$, 'clinic-B actor cannot update clinic-a scan_session rows');
select results_eq($$
  delete from public.scan_session where id = 'd1030001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scan_session where false $$, 'clinic-B actor cannot delete clinic-a scan_session rows');

reset role;

-- ---------------------------------------------------------------------------
-- scan_capture_asset: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.scan_capture_asset), 2, 'scan_capture_asset fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.scan_capture_asset where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b scan_capture_asset rows');
select throws_ok($$
  insert into public.scan_capture_asset (id, clinic_id, patient_id, consultation_id, scan_session_id, capture_step, capture_revision, object_key, mime_type, byte_size, checksum, upload_status, created_by) values
  ('d1040009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','d1030002-0000-4000-8000-000000000002','front',1,'clinics/20000000-0000-4000-8000-000000000002/patients/d1010002-0000-4000-8000-000000000002/consultations/d1020002-0000-4000-8000-000000000002/clinical-image-original/front/d1040009-0000-4000-8000-000000000009/v0001/original.jpeg','image/jpeg',2048,'de99602d3fad4ad76777d8436bc3c4221db684e533fb6c69429c68caf0b78a28','uploaded','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b scan_capture_asset rows');
select results_eq($$
  update public.scan_capture_asset set upload_status = 'superseded' where id = 'd1040002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scan_capture_asset where false $$, 'clinic-A actor cannot update clinic-b scan_capture_asset rows');
select results_eq($$
  delete from public.scan_capture_asset where id = 'd1040002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scan_capture_asset where false $$, 'clinic-A actor cannot delete clinic-b scan_capture_asset rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.scan_capture_asset where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a scan_capture_asset rows');
select throws_ok($$
  insert into public.scan_capture_asset (id, clinic_id, patient_id, consultation_id, scan_session_id, capture_step, capture_revision, object_key, mime_type, byte_size, checksum, upload_status, created_by) values
  ('d1040009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','d1030001-0000-4000-8000-000000000001','front',1,'clinics/20000000-0000-4000-8000-000000000001/patients/d1010001-0000-4000-8000-000000000001/consultations/d1020001-0000-4000-8000-000000000001/clinical-image-original/front/d1040009-0000-4000-8000-000000000009/v0001/original.jpeg','image/jpeg',2048,'9e3d76b0f42ebb1e7d723517dedd8f6e9b94124220846c957f34ee17d87264e8','uploaded','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a scan_capture_asset rows');
select results_eq($$
  update public.scan_capture_asset set upload_status = 'superseded' where id = 'd1040001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scan_capture_asset where false $$, 'clinic-B actor cannot update clinic-a scan_capture_asset rows');
select results_eq($$
  delete from public.scan_capture_asset where id = 'd1040001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scan_capture_asset where false $$, 'clinic-B actor cannot delete clinic-a scan_capture_asset rows');

reset role;

-- ---------------------------------------------------------------------------
-- media_upload_attempt: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.media_upload_attempt), 2, 'media_upload_attempt fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.media_upload_attempt where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b media_upload_attempt rows');
select throws_ok($$
  insert into public.media_upload_attempt (id, clinic_id, scan_session_id, scan_capture_asset_id, idempotency_key, attempt_number, stage, outcome, actor_platform_user_id) values
  ('d1050009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1030002-0000-4000-8000-000000000002','d1040002-0000-4000-8000-000000000002','xt-neg-media-b',1,'authorise','started','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b media_upload_attempt rows');
select results_eq($$
  update public.media_upload_attempt set outcome = 'failed' where id = 'd1050002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.media_upload_attempt where false $$, 'clinic-A actor cannot update clinic-b media_upload_attempt rows');
select results_eq($$
  delete from public.media_upload_attempt where id = 'd1050002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.media_upload_attempt where false $$, 'clinic-A actor cannot delete clinic-b media_upload_attempt rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.media_upload_attempt where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a media_upload_attempt rows');
select throws_ok($$
  insert into public.media_upload_attempt (id, clinic_id, scan_session_id, scan_capture_asset_id, idempotency_key, attempt_number, stage, outcome, actor_platform_user_id) values
  ('d1050009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1030001-0000-4000-8000-000000000001','d1040001-0000-4000-8000-000000000001','xt-neg-media-a',1,'authorise','started','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a media_upload_attempt rows');
select results_eq($$
  update public.media_upload_attempt set outcome = 'failed' where id = 'd1050001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.media_upload_attempt where false $$, 'clinic-B actor cannot update clinic-a media_upload_attempt rows');
select results_eq($$
  delete from public.media_upload_attempt where id = 'd1050001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.media_upload_attempt where false $$, 'clinic-B actor cannot delete clinic-a media_upload_attempt rows');

reset role;

-- ---------------------------------------------------------------------------
-- scalp_model_package: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.scalp_model_package), 2, 'scalp_model_package fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.scalp_model_package where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b scalp_model_package rows');
select throws_ok($$
  insert into public.scalp_model_package (id, clinic_id, patient_id, consultation_id, source_kind, upload_object_key, upload_checksum, upload_byte_size, upload_vertex_count, artifact_type, model_mode, engine_name, engine_version, execution_mode, geometry_revision, created_by) values
  ('d1060009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','direct_upload','xt-negative/b/model.glb','ec7c7f475e36bd5d8bc2627721751e0982c36a24621f47df66583cd760be2276',4096,128,'mesh_glb','synthetic_mesh','direct-upload-v1','1.0.0','upload',1,'10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b scalp_model_package rows');
select results_eq($$
  update public.scalp_model_package set geometry_revision = 2 where id = 'd1060002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scalp_model_package where false $$, 'clinic-A actor cannot update clinic-b scalp_model_package rows');
select results_eq($$
  delete from public.scalp_model_package where id = 'd1060002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scalp_model_package where false $$, 'clinic-A actor cannot delete clinic-b scalp_model_package rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.scalp_model_package where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a scalp_model_package rows');
select throws_ok($$
  insert into public.scalp_model_package (id, clinic_id, patient_id, consultation_id, source_kind, upload_object_key, upload_checksum, upload_byte_size, upload_vertex_count, artifact_type, model_mode, engine_name, engine_version, execution_mode, geometry_revision, created_by) values
  ('d1060009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','direct_upload','xt-negative/a/model.glb','552143b7e6a87a37d08a8c3a5b0625bd0739c368203b58aaf0d04b26a92ed9fd',4096,128,'mesh_glb','synthetic_mesh','direct-upload-v1','1.0.0','upload',1,'10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a scalp_model_package rows');
select results_eq($$
  update public.scalp_model_package set geometry_revision = 2 where id = 'd1060001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scalp_model_package where false $$, 'clinic-B actor cannot update clinic-a scalp_model_package rows');
select results_eq($$
  delete from public.scalp_model_package where id = 'd1060001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scalp_model_package where false $$, 'clinic-B actor cannot delete clinic-a scalp_model_package rows');

reset role;

-- ---------------------------------------------------------------------------
-- scalp_region: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.scalp_region), 2, 'scalp_region fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.scalp_region where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b scalp_region rows');
select throws_ok($$
  insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by) values
  ('d1070009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','mid_scalp_region','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b scalp_region rows');
select results_eq($$
  update public.scalp_region set lifecycle_state = 'archived' where id = 'd1070002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scalp_region where false $$, 'clinic-A actor cannot update clinic-b scalp_region rows');
select results_eq($$
  delete from public.scalp_region where id = 'd1070002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.scalp_region where false $$, 'clinic-A actor cannot delete clinic-b scalp_region rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.scalp_region where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a scalp_region rows');
select throws_ok($$
  insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by) values
  ('d1070009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','mid_scalp_region','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a scalp_region rows');
select results_eq($$
  update public.scalp_region set lifecycle_state = 'archived' where id = 'd1070001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scalp_region where false $$, 'clinic-B actor cannot update clinic-a scalp_region rows');
select results_eq($$
  delete from public.scalp_region where id = 'd1070001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.scalp_region where false $$, 'clinic-B actor cannot delete clinic-a scalp_region rows');

reset role;

-- ---------------------------------------------------------------------------
-- graft_plan: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.graft_plan), 2, 'graft_plan fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.graft_plan where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b graft_plan rows');
select throws_ok($$
  insert into public.graft_plan (id, clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by) values
  ('d1080009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','Cross-tenant probe','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b graft_plan rows');
select results_eq($$
  update public.graft_plan set plan_label = 'tampered' where id = 'd1080002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.graft_plan where false $$, 'clinic-A actor cannot update clinic-b graft_plan rows');
select results_eq($$
  delete from public.graft_plan where id = 'd1080002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.graft_plan where false $$, 'clinic-A actor cannot delete clinic-b graft_plan rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.graft_plan where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a graft_plan rows');
select throws_ok($$
  insert into public.graft_plan (id, clinic_id, patient_id, consultation_id, plan_label, created_by, updated_by) values
  ('d1080009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','Cross-tenant probe','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a graft_plan rows');
select results_eq($$
  update public.graft_plan set plan_label = 'tampered' where id = 'd1080001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.graft_plan where false $$, 'clinic-B actor cannot update clinic-a graft_plan rows');
select results_eq($$
  delete from public.graft_plan where id = 'd1080001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.graft_plan where false $$, 'clinic-B actor cannot delete clinic-a graft_plan rows');

reset role;

-- ---------------------------------------------------------------------------
-- approval_request: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.approval_request), 2, 'approval_request fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.approval_request where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b approval_request rows');
select throws_ok($$
  insert into public.approval_request (id, clinic_id, patient_id, resource_type, resource_root_id, resource_id, source_revision, requested_by_platform_user_id, idempotency_key) values
  ('d1090009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','graft_plan_version','d1080002-0000-4000-8000-000000000002','d1080002-0000-4000-8000-000000000002',1,'10000000-0000-4000-8000-000000000001',gen_random_uuid())
$$, '42501', null, 'clinic-A actor cannot insert clinic-b approval_request rows');
select results_eq($$
  update public.approval_request set approval_status = 'submitted' where id = 'd1090002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.approval_request where false $$, 'clinic-A actor cannot update clinic-b approval_request rows');
select results_eq($$
  delete from public.approval_request where id = 'd1090002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.approval_request where false $$, 'clinic-A actor cannot delete clinic-b approval_request rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.approval_request where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a approval_request rows');
select throws_ok($$
  insert into public.approval_request (id, clinic_id, patient_id, resource_type, resource_root_id, resource_id, source_revision, requested_by_platform_user_id, idempotency_key) values
  ('d1090009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','graft_plan_version','d1080001-0000-4000-8000-000000000001','d1080001-0000-4000-8000-000000000001',1,'10000000-0000-4000-8000-000000000003',gen_random_uuid())
$$, '42501', null, 'clinic-B actor cannot insert clinic-a approval_request rows');
select results_eq($$
  update public.approval_request set approval_status = 'submitted' where id = 'd1090001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.approval_request where false $$, 'clinic-B actor cannot update clinic-a approval_request rows');
select results_eq($$
  delete from public.approval_request where id = 'd1090001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.approval_request where false $$, 'clinic-B actor cannot delete clinic-a approval_request rows');

reset role;

-- ---------------------------------------------------------------------------
-- report: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.report), 2, 'report fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.report where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b report rows');
select throws_ok($$
  insert into public.report (id, clinic_id, patient_id, consultation_id, report_number, title, disclosure_class, created_by, updated_by) values
  ('d1100009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002','GV-RPT-800092','Cross-tenant probe','internal','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b report rows');
select results_eq($$
  update public.report set title = 'tampered' where id = 'd1100002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.report where false $$, 'clinic-A actor cannot update clinic-b report rows');
select results_eq($$
  delete from public.report where id = 'd1100002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.report where false $$, 'clinic-A actor cannot delete clinic-b report rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.report where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a report rows');
select throws_ok($$
  insert into public.report (id, clinic_id, patient_id, consultation_id, report_number, title, disclosure_class, created_by, updated_by) values
  ('d1100009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001','GV-RPT-800091','Cross-tenant probe','internal','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a report rows');
select results_eq($$
  update public.report set title = 'tampered' where id = 'd1100001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.report where false $$, 'clinic-B actor cannot update clinic-a report rows');
select results_eq($$
  delete from public.report where id = 'd1100001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.report where false $$, 'clinic-B actor cannot delete clinic-a report rows');

reset role;

-- ---------------------------------------------------------------------------
-- report_version: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.report_version), 2, 'report_version fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.report_version where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b report_version rows');
select throws_ok($$
  insert into public.report_version (id, clinic_id, report_id, consultation_id, version_number, title, sources_snapshot, created_by) values
  ('d1110009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1100002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002',2,'Cross-tenant probe','[{"kind":"synthetic"}]'::jsonb,'10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b report_version rows');
select results_eq($$
  update public.report_version set title = 'tampered' where id = 'd1110002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.report_version where false $$, 'clinic-A actor cannot update clinic-b report_version rows');
select results_eq($$
  delete from public.report_version where id = 'd1110002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.report_version where false $$, 'clinic-A actor cannot delete clinic-b report_version rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.report_version where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a report_version rows');
select throws_ok($$
  insert into public.report_version (id, clinic_id, report_id, consultation_id, version_number, title, sources_snapshot, created_by) values
  ('d1110009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1100001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001',2,'Cross-tenant probe','[{"kind":"synthetic"}]'::jsonb,'10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a report_version rows');
select results_eq($$
  update public.report_version set title = 'tampered' where id = 'd1110001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.report_version where false $$, 'clinic-B actor cannot update clinic-a report_version rows');
select results_eq($$
  delete from public.report_version where id = 'd1110001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.report_version where false $$, 'clinic-B actor cannot delete clinic-a report_version rows');

reset role;

-- ---------------------------------------------------------------------------
-- report_share: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.report_share), 2, 'report_share fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.report_share where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b report_share rows');
select throws_ok($$
  insert into public.report_share (id, clinic_id, report_id, report_version_id, report_number, version_number, disclosure_class, recipient_label, token_sha256, expires_at, max_downloads, created_by, updated_by) values
  ('d1120009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1100002-0000-4000-8000-000000000002','d1110002-0000-4000-8000-000000000002','GV-RPT-800002',1,'patient_safe','Cross-tenant probe','e790b69393b3a8948bbc68fa811a89b9dc7c963e07a7d81b395884cd2a09e144',clock_timestamp()+interval '1 day',3,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b report_share rows');
select results_eq($$
  update public.report_share set status = 'active' where id = 'd1120002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.report_share where false $$, 'clinic-A actor cannot update clinic-b report_share rows');
select results_eq($$
  delete from public.report_share where id = 'd1120002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.report_share where false $$, 'clinic-A actor cannot delete clinic-b report_share rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.report_share where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a report_share rows');
select throws_ok($$
  insert into public.report_share (id, clinic_id, report_id, report_version_id, report_number, version_number, disclosure_class, recipient_label, token_sha256, expires_at, max_downloads, created_by, updated_by) values
  ('d1120009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1100001-0000-4000-8000-000000000001','d1110001-0000-4000-8000-000000000001','GV-RPT-800001',1,'patient_safe','Cross-tenant probe','3bfe43032e9a2e062fcae8e6eabd0bd9f271e99e7768b79fed4f13db827de415',clock_timestamp()+interval '1 day',3,'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a report_share rows');
select results_eq($$
  update public.report_share set status = 'active' where id = 'd1120001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.report_share where false $$, 'clinic-B actor cannot update clinic-a report_share rows');
select results_eq($$
  delete from public.report_share where id = 'd1120001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.report_share where false $$, 'clinic-B actor cannot delete clinic-a report_share rows');

reset role;

-- ---------------------------------------------------------------------------
-- surgery_episode: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.surgery_episode), 4, 'surgery_episode fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.surgery_episode where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b surgery_episode rows');
select throws_ok($$
  insert into public.surgery_episode (id, clinic_id, patient_id, consultation_id, episode_date, preliminary_plan_link, created_by, updated_by) values
  ('d1130009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020004-0000-4000-8000-000000000004',CURRENT_DATE,'{}'::jsonb,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b surgery_episode rows');
select results_eq($$
  update public.surgery_episode set episode_state = 'cancelled' where id = 'd1130002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.surgery_episode where false $$, 'clinic-A actor cannot update clinic-b surgery_episode rows');
select results_eq($$
  delete from public.surgery_episode where id = 'd1130002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.surgery_episode where false $$, 'clinic-A actor cannot delete clinic-b surgery_episode rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.surgery_episode where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a surgery_episode rows');
select throws_ok($$
  insert into public.surgery_episode (id, clinic_id, patient_id, consultation_id, episode_date, preliminary_plan_link, created_by, updated_by) values
  ('d1130009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020003-0000-4000-8000-000000000003',CURRENT_DATE,'{}'::jsonb,'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a surgery_episode rows');
select results_eq($$
  update public.surgery_episode set episode_state = 'cancelled' where id = 'd1130001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.surgery_episode where false $$, 'clinic-B actor cannot update clinic-a surgery_episode rows');
select results_eq($$
  delete from public.surgery_episode where id = 'd1130001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.surgery_episode where false $$, 'clinic-B actor cannot delete clinic-a surgery_episode rows');

reset role;

-- ---------------------------------------------------------------------------
-- procedure_record: two-clinic negative tests.
-- ---------------------------------------------------------------------------

select is((select count(*)::integer from public.procedure_record), 2, 'procedure_record fixtures exist for both clinics (non-vacuous negative controls)');

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select is((select count(*)::integer from public.procedure_record where clinic_id = '20000000-0000-4000-8000-000000000002'), 0, 'clinic-A actor never reads clinic-b procedure_record rows');
select throws_ok($$
  insert into public.procedure_record (id, clinic_id, patient_id, consultation_id, surgery_episode_id, approved_plan_link, surgeon_doctor_id, created_by, updated_by) values
  ('d1140009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020004-0000-4000-8000-000000000004','d1130004-0000-4000-8000-000000000004','{}'::jsonb,'10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b procedure_record rows');
select results_eq($$
  update public.procedure_record set procedure_state = 'cancelled' where id = 'd1140002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.procedure_record where false $$, 'clinic-A actor cannot update clinic-b procedure_record rows');
select results_eq($$
  delete from public.procedure_record where id = 'd1140002-0000-4000-8000-000000000002' returning id
$$, $$ select id from public.procedure_record where false $$, 'clinic-A actor cannot delete clinic-b procedure_record rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select is((select count(*)::integer from public.procedure_record where clinic_id = '20000000-0000-4000-8000-000000000001'), 0, 'clinic-B actor never reads clinic-a procedure_record rows');
select throws_ok($$
  insert into public.procedure_record (id, clinic_id, patient_id, consultation_id, surgery_episode_id, approved_plan_link, surgeon_doctor_id, created_by, updated_by) values
  ('d1140009-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020003-0000-4000-8000-000000000003','d1130003-0000-4000-8000-000000000003','{}'::jsonb,'10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a procedure_record rows');
select results_eq($$
  update public.procedure_record set procedure_state = 'cancelled' where id = 'd1140001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.procedure_record where false $$, 'clinic-B actor cannot update clinic-a procedure_record rows');
select results_eq($$
  delete from public.procedure_record where id = 'd1140001-0000-4000-8000-000000000001' returning id
$$, $$ select id from public.procedure_record where false $$, 'clinic-B actor cannot delete clinic-a procedure_record rows');

reset role;

-- ---------------------------------------------------------------------------
-- planning_package: no ordinary access at all (deny-default catalogue).
-- ---------------------------------------------------------------------------

select policies_are('public', 'planning_package', array[]::name[], 'planning_package exposes no ordinary RLS policy');
select ok((select relforcerowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname = 'planning_package'), 'planning_package forces row-level security');
select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;

select throws_ok($$
  insert into public.planning_package (clinic_id, patient_id, consultation_id, annotation_package_id, model_package_id, reconstruction_output_manifest_id, geometry_revision, planning_engine_version, density_profile_version, donor_reserve_factor, crown_weighting, temporal_weighting, created_by) values
  ('20000000-0000-4000-8000-000000000002','d1010002-0000-4000-8000-000000000002','d1020002-0000-4000-8000-000000000002',gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),1,'graftvision-planning-package-v1','balanced',0.5,0.5,0.5,'10000000-0000-4000-8000-000000000001')
$$, '42501', null, 'clinic-A actor cannot insert clinic-b planning_package rows');

reset role;

select graftvision_private.set_test_tenant_context('10000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002');
set local role authenticated;

select throws_ok($$
  insert into public.planning_package (clinic_id, patient_id, consultation_id, annotation_package_id, model_package_id, reconstruction_output_manifest_id, geometry_revision, planning_engine_version, density_profile_version, donor_reserve_factor, crown_weighting, temporal_weighting, created_by) values
  ('20000000-0000-4000-8000-000000000001','d1010001-0000-4000-8000-000000000001','d1020001-0000-4000-8000-000000000001',gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),1,'graftvision-planning-package-v1','balanced',0.5,0.5,0.5,'10000000-0000-4000-8000-000000000003')
$$, '42501', null, 'clinic-B actor cannot insert clinic-a planning_package rows');

reset role;

-- ---------------------------------------------------------------------------
-- Platform-owner functions: clinic actors cannot assume owner authority,
-- and the owner sees no clinical rows through the web role.
-- ---------------------------------------------------------------------------

insert into public.platform_user (id, external_identity_id, status) values
  ('d1990001-0000-4000-8000-000000000001','owner.xt@example.test','active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('d1990001-0000-4000-8000-000000000001','PLATFORM_OWNER');

select graftvision_private.create_application_session(
  'd1990001-0000-4000-8000-000000000001','platform',null,
  'd1990002-0000-4000-8000-000000000002',
  clock_timestamp()+interval '1 hour','xt-owner',null
) owner_session \gset
select graftvision_private.create_application_session(
  '10000000-0000-4000-8000-000000000001','clinic','20000000-0000-4000-8000-000000000001',
  'd1990003-0000-4000-8000-000000000003',
  clock_timestamp()+interval '1 hour','xt-device-a',null
) clinic_a_session \gset

select lives_ok(format('select graftvision_private.require_platform_owner_operator(%L::uuid, %L::uuid)', :'owner_session', 'd1990001-0000-4000-8000-000000000001'), 'platform owner session passes the owner gate (positive control)');
select throws_ok(format('select graftvision_private.require_platform_owner_operator(%L::uuid, %L::uuid)', :'clinic_a_session', '10000000-0000-4000-8000-000000000001'), '42501', 'OBSERVE_BACKUP_FORBIDDEN', 'clinic-A actor cannot assume platform-owner authority');
select throws_ok(format('select * from graftvision_private.list_clinics_for_platform(%L::uuid, %L::uuid, null)', :'clinic_a_session', '10000000-0000-4000-8000-000000000001'), '42501', 'AUTH_PERMISSION_DENIED', 'clinic-A actor cannot invoke the owner clinic listing');

select graftvision_private.set_test_tenant_context('d1990001-0000-4000-8000-000000000001', null);
set local role authenticated;

select is((select count(*)::integer from public.patient), 0, 'owner without clinic context sees zero patients via the web role');

reset role;
select graftvision_private.clear_test_tenant_context();

