-- PRESENT-001 approved presentation manifest tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(38);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'presentation_manifest', 'presentation manifest table exists');
select has_table('public', 'presentation_manifest_version', 'presentation manifest version table exists');
select has_table('public', 'presentation_manifest_idempotency', 'presentation manifest idempotency table exists');

select has_function(
  'graftvision_private', 'save_presentation_manifest',
  array['uuid', 'uuid', 'uuid', 'uuid', 'text', 'jsonb', 'integer', 'uuid'],
  'controlled presentation manifest save function exists'
);
select has_function(
  'graftvision_private', 'assert_presentation_doctor_authority',
  array['uuid', 'uuid'],
  'presentation Doctor authority assertion function exists'
);

select col_not_null('public', 'presentation_manifest', 'clinic_id', 'presentation manifest is tenant bound');
select col_not_null('public', 'presentation_manifest_version', 'items', 'manifest items are required');

select policies_are('public', 'presentation_manifest', array[]::name[], 'ordinary presentation manifest access is denied');
select policies_are('public', 'presentation_manifest_version', array[]::name[], 'ordinary presentation manifest version access is denied');
select policies_are('public', 'presentation_manifest_idempotency', array[]::name[], 'ordinary presentation manifest idempotency access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.save_presentation_manifest(uuid,uuid,uuid,uuid,text,jsonb,integer,uuid)'::regprocedure) like '%PRESENTATION_NOT_DOCTOR_AUTHORIZED%'),
  'save asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_presentation_manifest(uuid,uuid,uuid,uuid,text,jsonb,integer,uuid)'::regprocedure) like '%presentation.manifest_created%'),
  'save writes the manifest audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_presentation_manifest(uuid,uuid,uuid,uuid,text,jsonb,integer,uuid)'::regprocedure) like '%presentation.manifest_version_created%'),
  'save writes the manifest version audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('presentation.manifest_created')),
  'presentation.manifest_created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('presentation.manifest_version_created')),
  'presentation.manifest_version_created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('presentation_manifest')),
  'presentation_manifest is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('presentation_manifest_version')),
  'presentation_manifest_version is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_action('graft.plan_version_created')),
  'sibling GRAFT-001 audit action is preserved in the catalog'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('graft_plan_version')),
  'sibling GRAFT-001 audit resource type is preserved in the catalog'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('71111111-1111-4111-8111-111111111111', 'presentation-doctor@example.test'),
  ('72222222-2222-4222-8222-222222222222', 'presentation-assistant@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('71111111-0000-4000-8000-000000000001', 'present-alpha', 'Present Alpha', 'active', 'Asia/Karachi'),
  ('71111111-0000-4000-8000-000000000002', 'present-beta', 'Present Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('71111111-1111-4111-8111-111111111111', 'presentation-doctor@example.test', 'active'),
  ('72222222-2222-4222-8222-222222222222', 'presentation-assistant@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('73333333-1000-4000-8000-000000000001', '71111111-0000-4000-8000-000000000001', '71111111-1111-4111-8111-111111111111', 'active'),
  ('73333333-2000-4000-8000-000000000001', '71111111-0000-4000-8000-000000000001', '72222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('73333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('73333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('71111111-0000-4000-8000-000000000003', '71111111-0000-4000-8000-000000000001', '71111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('71111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '71111111-1111-4111-8111-111111111111', 1),
  ('71111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '71111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('71111111-2222-4222-8222-222222222222', '71111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111'),
  ('71111111-2222-4222-8222-222222222223', '71111111-0000-4000-8000-000000000001', 'GV-900002', 'active', 'MANUAL_REGISTRATION', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111'),
  ('71111111-2222-4222-8222-222222222224', '71111111-0000-4000-8000-000000000002', 'GV-900003', 'active', 'MANUAL_REGISTRATION', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('71111111-3333-4333-8333-333333333333', '71111111-0000-4000-8000-000000000001', '71111111-2222-4222-8222-222222222222', 'in_progress', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 1),
  ('71111111-3333-4333-8333-333333333334', '71111111-0000-4000-8000-000000000002', '71111111-2222-4222-8222-222222222224', 'in_progress', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('71111111-0000-4000-8000-000000000001', '71111111-3333-4333-8333-333333333333', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

-- Approval fixtures: the manifest references already-approved clinical
-- items. Approvals are inserted through the controlled scan flag because
-- the test is not exercising the approval domain itself.
select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, patient_id, resource_type, resource_root_id, resource_id,
  source_revision, approval_status, requested_by_platform_user_id,
  decided_by_platform_user_id, decided_at, decision_reason, idempotency_key
) values
  ('71111111-9111-4111-8111-111111111111', '71111111-0000-4000-8000-000000000001', '71111111-2222-4222-8222-222222222222',
   'hairline_design_version', '71111111-9111-4111-8111-111111111101', '71111111-9111-4111-8111-111111111102',
   1, 'approved', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for presentation fixture', '81111111-9111-4111-8111-111111111121'),
  ('71111111-9111-4111-8111-111111111112', '71111111-0000-4000-8000-000000000001', '71111111-2222-4222-8222-222222222222',
   'measurement_version', '71111111-9111-4111-8111-111111111103', '71111111-9111-4111-8111-111111111104',
   1, 'approved', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for presentation fixture', '81111111-9111-4111-8111-111111111122'),
  ('71111111-9111-4111-8111-111111111113', '71111111-0000-4000-8000-000000000001', '71111111-2222-4222-8222-222222222222',
   'report_version', '71111111-9111-4111-8111-111111111105', '71111111-9111-4111-8111-111111111106',
   1, 'approved', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for presentation fixture', '81111111-9111-4111-8111-111111111123'),
  ('71111111-9111-4111-8111-111111111114', '71111111-0000-4000-8000-000000000001', '71111111-2222-4222-8222-222222222222',
   'measurement_version', '71111111-9111-4111-8111-111111111107', '71111111-9111-4111-8111-111111111108',
   1, 'submitted', '71111111-1111-4111-8111-111111111111', null, null,
   null, '81111111-9111-4111-8111-111111111124'),
  ('71111111-9111-4111-8111-111111111115', '71111111-0000-4000-8000-000000000002', '71111111-2222-4222-8222-222222222224',
   'measurement_version', '71111111-9111-4111-8111-111111111109', '71111111-9111-4111-8111-111111111110',
   1, 'approved', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for presentation fixture', '81111111-9111-4111-8111-111111111125'),
  ('71111111-9111-4111-8111-111111111116', '71111111-0000-4000-8000-000000000001', '71111111-2222-4222-8222-222222222223',
   'measurement_version', '71111111-9111-4111-8111-111111111111', '71111111-9111-4111-8111-111111111112',
   1, 'approved', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', clock_timestamp(),
   'Approved for presentation fixture', '81111111-9111-4111-8111-111111111126');
select set_config('graftvision.scan_controlled', 'off', true);

select graftvision_private.create_application_session('71111111-1111-4111-8111-111111111111', 'clinic', '71111111-0000-4000-8000-000000000001', '71111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'presentation-test', null) doctor_session \gset
select graftvision_private.create_application_session('72222222-2222-4222-8222-222222222222', 'clinic', '71111111-0000-4000-8000-000000000001', '72222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'presentation-test', null) assistant_session \gset

-- The controlled functions resolve the acting user from the transaction
-- tenant context; the doctor acts in the alpha clinic for all saves below.
select graftvision_private.set_test_tenant_context('71111111-1111-4111-8111-111111111111', '71111111-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_presentation_manifest(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333333', null, 'Alpha visit manifest',
  '[{"item_kind":"hairline_design_version","approval_id":"71111111-9111-4111-8111-111111111111","label":"Approved hairline v1","display_order":0},{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111112","label":"Approved measurement v1","display_order":1}]'::jsonb,
  0,
  '81111111-1111-4111-8111-111111111111'::uuid
) \gset m1_

select is(:'m1_revision'::integer, 1, 'doctor can create the first manifest revision');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'m1_manifest_id' and action = 'presentation.manifest_created'),
  1,
  'manifest save is audited'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'m1_version_id' and action = 'presentation.manifest_version_created'),
  1,
  'manifest version save is audited'
);
select ok(
  (select (items->0->>'label') = 'Approved hairline v1'
      and (items->1->>'label') = 'Approved measurement v1'
      and (items->0->>'display_order') = '0'
      and (items->1->>'display_order') = '1'
   from public.presentation_manifest_version where id = :'m1_version_id'),
  'item order is preserved in the version payload'
);

-- Idempotent replay of the identical request.
select * from graftvision_private.save_presentation_manifest(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333333', null, 'Alpha visit manifest',
  '[{"item_kind":"hairline_design_version","approval_id":"71111111-9111-4111-8111-111111111111","label":"Approved hairline v1","display_order":0},{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111112","label":"Approved measurement v1","display_order":1}]'::jsonb,
  0,
  '81111111-1111-4111-8111-111111111111'::uuid
) \gset m1r_

select is(:'m1r_is_new'::boolean, false, 'replaying the same idempotency key returns the existing manifest');
select is(:'m1r_version_id'::uuid, :'m1_version_id'::uuid, 'idempotency replay preserves the original version identity');

select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Alpha visit manifest', '[{"item_kind":"hairline_design_version","approval_id":"71111111-9111-4111-8111-111111111111","label":"Relabelled hairline","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111111'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_IDEMPOTENCY_MISMATCH%', 'changed replay payload is rejected'
);

-- Second revision preserves immutable lineage.
select * from graftvision_private.save_presentation_manifest(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333333', :'m1_manifest_id', 'Alpha visit manifest',
  '[{"item_kind":"hairline_design_version","approval_id":"71111111-9111-4111-8111-111111111111","label":"Approved hairline v1","display_order":0},{"item_kind":"report_version","approval_id":"71111111-9111-4111-8111-111111111113","label":"Approved report v1","display_order":1}]'::jsonb,
  1,
  '81111111-1111-4111-8111-111111111112'::uuid
) \gset m2_

select is(:'m2_revision'::integer, 2, 'doctor can append a new manifest revision');
select is(
  (select supersedes_version_id from public.presentation_manifest_version where id = :'m2_version_id'),
  :'m1_version_id'::uuid,
  'new version supersedes the previous version'
);

-- Revision, item, and authority guards.
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', %L::uuid, 'Alpha visit manifest', '[{"item_kind":"hairline_design_version","approval_id":"71111111-9111-4111-8111-111111111111","label":"Approved hairline v1","display_order":0}]'::jsonb, 1, '81111111-1111-4111-8111-111111111113'::uuid)$sql$, :'doctor_session', :'m1_manifest_id'),
  '%PRESENTATION_REVISION_CONFLICT%', 'stale revision is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Unapproved manifest', '[{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111114","label":"Submitted measurement","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111114'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_ITEM_UNAPPROVED%', 'unapproved item is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Foreign manifest', '[{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111115","label":"Beta measurement","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111115'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_ITEM_FOREIGN%', 'foreign-clinic item is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Foreign patient manifest', '[{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111116","label":"Other patient measurement","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111116'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_ITEM_FOREIGN%', 'foreign-patient item is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Unknown manifest', '[{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-999999999999","label":"Missing approval","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111117'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_APPROVAL_UNKNOWN%', 'unknown approval is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Empty manifest', '[]'::jsonb, 0, '81111111-1111-4111-8111-111111111118'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_ITEMS_INVALID%', 'empty items are rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Dup order manifest', '[{"item_kind":"hairline_design_version","approval_id":"71111111-9111-4111-8111-111111111111","label":"Approved hairline v1","display_order":0},{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111112","label":"Approved measurement v1","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111119'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_ITEMS_INVALID%', 'duplicate display_order is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Kind mismatch manifest', '[{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111113","label":"Report labelled as measurement","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111120'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_ITEMS_INVALID%', 'item kind mismatching the approval resource type is rejected'
);
select graftvision_private.set_test_tenant_context('72222222-2222-4222-8222-222222222222', '71111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '72222222-2222-4222-8222-222222222222', '71111111-3333-4333-8333-333333333333', null, 'Assistant manifest', '[{"item_kind":"hairline_design_version","approval_id":"71111111-9111-4111-8111-111111111111","label":"Approved hairline v1","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111121'::uuid)$sql$, :'assistant_session'),
  '%PRESENTATION_NOT_DOCTOR_AUTHORIZED%', 'assistant cannot save a presentation manifest'
);

-- Cross-clinic consultation is rejected: the doctor is not verified in the beta clinic.
select graftvision_private.set_test_tenant_context('71111111-1111-4111-8111-111111111111', '71111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.save_presentation_manifest(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333334', null, 'Beta manifest', '[{"item_kind":"measurement_version","approval_id":"71111111-9111-4111-8111-111111111115","label":"Beta measurement","display_order":0}]'::jsonb, 0, '81111111-1111-4111-8111-111111111122'::uuid)$sql$, :'doctor_session'),
  '%PRESENTATION_NOT_DOCTOR_AUTHORIZED%', 'cross-clinic consultation save is rejected'
);

select * from finish();

rollback;
