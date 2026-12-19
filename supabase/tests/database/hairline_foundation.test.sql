-- HAIRLINE-001 manual hairline design domain tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(42);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'hairline_design', 'hairline design table exists');
select has_table('public', 'hairline_design_version', 'hairline design version table exists');
select has_table('public', 'hairline_design_idempotency', 'hairline design idempotency table exists');

select has_function(
  'graftvision_private', 'save_hairline_design',
  array['uuid', 'uuid', 'uuid', 'uuid', 'text', 'jsonb', 'jsonb', 'jsonb', 'jsonb', 'uuid', 'uuid', 'integer', 'uuid'],
  'controlled hairline save function exists'
);
select has_function(
  'graftvision_private', 'undo_hairline_design',
  array['uuid', 'uuid', 'uuid', 'uuid'],
  'controlled hairline undo function exists'
);
select has_function(
  'graftvision_private', 'assert_hairline_doctor_authority',
  array['uuid', 'uuid'],
  'hairline Doctor authority assertion function exists'
);

select col_not_null('public', 'hairline_design', 'clinic_id', 'hairline design is tenant bound');
select col_not_null('public', 'hairline_design_version', 'proposed_line_points', 'proposed line geometry is required');
select col_not_null('public', 'hairline_design_version', 'illustrative_label', 'illustrative label is required');

select policies_are('public', 'hairline_design', array[]::name[], 'ordinary hairline design access is denied');
select policies_are('public', 'hairline_design_version', array[]::name[], 'ordinary hairline design version access is denied');
select policies_are('public', 'hairline_design_idempotency', array[]::name[], 'ordinary hairline idempotency access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.save_hairline_design(uuid,uuid,uuid,uuid,text,jsonb,jsonb,jsonb,jsonb,uuid,uuid,integer,uuid)'::regprocedure) like '%HAIRLINE_NOT_DOCTOR_AUTHORIZED%'),
  'save asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.undo_hairline_design(uuid,uuid,uuid,uuid)'::regprocedure) like '%HAIRLINE_NOT_DOCTOR_AUTHORIZED%'),
  'undo asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_hairline_design(uuid,uuid,uuid,uuid,text,jsonb,jsonb,jsonb,jsonb,uuid,uuid,integer,uuid)'::regprocedure) like '%hairline.version_created%'),
  'save writes the hairline audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.undo_hairline_design(uuid,uuid,uuid,uuid)'::regprocedure) like '%hairline.version_undone%'),
  'undo writes the hairline undo audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('hairline.version_created')),
  'hairline.version_created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('hairline.version_undone')),
  'hairline.version_undone is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('hairline_design_version')),
  'hairline_design_version is a registered audit resource type'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('71111111-1111-4111-8111-111111111111', 'hairline-doctor@example.test'),
  ('72222222-2222-4222-8222-222222222222', 'hairline-assistant@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('71111111-0000-4000-8000-000000000001', 'hairline-alpha', 'Hairline Alpha', 'active', 'Asia/Karachi'),
  ('71111111-0000-4000-8000-000000000002', 'hairline-beta', 'Hairline Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('71111111-1111-4111-8111-111111111111', 'hairline-doctor@example.test', 'active'),
  ('72222222-2222-4222-8222-222222222222', 'hairline-assistant@example.test', 'active');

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

select set_config('graftvision.patient_controlled', 'off', true);
select throws_ok($$
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('71111111-2222-4222-8222-222222222222', '71111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');
$$, '55000', 'direct patient insert blocked without control');
select set_config('graftvision.patient_controlled', 'on', true);
-- Now actually create the patient fixture with control enabled.
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('71111111-2222-4222-8222-222222222222', '71111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('71111111-3333-4333-8333-333333333333', '71111111-0000-4000-8000-000000000001', '71111111-2222-4222-8222-222222222222', 'in_progress', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('71111111-0000-4000-8000-000000000001', '71111111-3333-4333-8333-333333333333', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

-- Beta-clinic fixtures for the cross-tenant source test.
select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('71111111-2222-4222-8222-222222222223', '71111111-0000-4000-8000-000000000002', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);
select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('71111111-3333-4333-8333-333333333334', '71111111-0000-4000-8000-000000000002', '71111111-2222-4222-8222-222222222223', 'in_progress', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111', 1);
-- scalp_region and scalp_region_version also require consultation_controlled='on'
insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by)
values ('71111111-5555-4555-8555-555555555555', '71111111-0000-4000-8000-000000000002', '71111111-2222-4222-8222-222222222223', '71111111-3333-4333-8333-333333333334', 'frontal_recipient_region', '71111111-1111-4111-8111-111111111111', '71111111-1111-4111-8111-111111111111');
insert into public.scalp_region_version (id, clinic_id, patient_id, consultation_id, scalp_region_id, region_code, version_number, source_kind, coordinate_frame_version, authoring_method, region_status, created_by)
values ('71111111-6666-4666-8666-666666666666', '71111111-0000-4000-8000-000000000002', '71111111-2222-4222-8222-222222222223', '71111111-3333-4333-8333-333333333334', '71111111-5555-4555-8555-555555555555', 'frontal_recipient_region', 1, 'manual', 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '71111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select graftvision_private.create_application_session('71111111-1111-4111-8111-111111111111', 'clinic', '71111111-0000-4000-8000-000000000001', '71111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'hairline-test', null) doctor_session \gset
select graftvision_private.create_application_session('72222222-2222-4222-8222-222222222222', 'clinic', '71111111-0000-4000-8000-000000000001', '72222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'hairline-test', null) assistant_session \gset

-- ---------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------

-- The controlled functions resolve the acting user from the transaction
-- tenant context; the doctor acts in the alpha clinic for all saves below.
select graftvision_private.set_test_tenant_context('71111111-1111-4111-8111-111111111111', '71111111-0000-4000-8000-000000000001');

select * from graftvision_private.save_hairline_design(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333333', null, 'Frontal design A',
  '[{"x": 0.2, "y": 0.55}, {"x": 0.5, "y": 0.5}, {"x": 0.8, "y": 0.55}]'::jsonb,
  '[{"x": 0.22, "y": 0.5}, {"x": 0.5, "y": 0.45}, {"x": 0.78, "y": 0.5}]'::jsonb,
  '["glabella", "mid_frontal", "left_temporal_peak", "right_temporal_peak"]'::jsonb,
  '{"forehead_profile": "rounded", "temple_closure": "conservative"}'::jsonb,
  null, null, 0,
  '81111111-1111-4111-8111-111111111111'::uuid
) \gset h1_

select is(:'h1_revision'::integer, 1, 'Doctor can create the first hairline design revision');
select is(
  (select illustrative_label from public.hairline_design_version where id = :'h1_version_id'),
  'Illustrative design aid — not a prediction of outcome.',
  'every design version carries the illustrative label'
);
select is(
  (select design_method from public.hairline_design_version where id = :'h1_version_id'),
  'manual_draw',
  'design method is manual only; no AI hairline'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'h1_design_id' and action = 'hairline.version_created'),
  1,
  'hairline save is audited'
);

-- Idempotent replay of the identical request.
select * from graftvision_private.save_hairline_design(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333333', null, 'Frontal design A',
  '[{"x": 0.2, "y": 0.55}, {"x": 0.5, "y": 0.5}, {"x": 0.8, "y": 0.55}]'::jsonb,
  '[{"x": 0.22, "y": 0.5}, {"x": 0.5, "y": 0.45}, {"x": 0.78, "y": 0.5}]'::jsonb,
  '["glabella", "mid_frontal", "left_temporal_peak", "right_temporal_peak"]'::jsonb,
  '{"forehead_profile": "rounded", "temple_closure": "conservative"}'::jsonb,
  null, null, 0,
  '81111111-1111-4111-8111-111111111111'::uuid
) \gset h1r_

select is(:'h1r_is_new'::boolean, false, 'replaying the same idempotency key returns the existing design');
select is(:'h1r_version_id'::uuid, :'h1_version_id'::uuid, 'idempotency stores the original version identity');

select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Frontal design A', '[{"x": 0.2, "y": 0.55}]'::jsonb, '[{"x": 0.22, "y": 0.5}, {"x": 0.5, "y": 0.45}]'::jsonb, '["glabella"]'::jsonb, '{}'::jsonb, null, null, 0, '81111111-1111-4111-8111-111111111111'::uuid)$sql$, :'doctor_session'),
  '%HAIRLINE_IDEMPOTENCY_MISMATCH%', 'changed replay payload is rejected'
);

-- Second revision preserves immutable lineage.
select * from graftvision_private.save_hairline_design(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333333', :'h1_design_id', 'Frontal design A',
  '[{"x": 0.2, "y": 0.55}, {"x": 0.5, "y": 0.5}, {"x": 0.8, "y": 0.55}]'::jsonb,
  '[{"x": 0.24, "y": 0.48}, {"x": 0.5, "y": 0.43}, {"x": 0.76, "y": 0.48}]'::jsonb,
  '["glabella", "mid_frontal", "left_temporal_peak", "right_temporal_peak"]'::jsonb,
  '{"forehead_profile": "rounded", "temple_closure": "moderate"}'::jsonb,
  null, null, 1,
  '81111111-1111-4111-8111-111111111112'::uuid
) \gset h2_

select is(:'h2_revision'::integer, 2, 'Doctor can append a new design revision');
select is(
  (select supersedes_version_id from public.hairline_design_version where id = :'h2_version_id'),
  :'h1_version_id'::uuid,
  'new version preserves immutable lineage'
);

-- Undo restores the previous version as a new, audited version.
select * from graftvision_private.undo_hairline_design(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'h1_design_id',
  '81111111-1111-4111-8111-111111111113'::uuid
) \gset hu_

select is(:'hu_revision'::integer, 3, 'undo creates a new revision');
select is(
  (select is_undo from public.hairline_design_version where id = :'hu_version_id'),
  true,
  'undo version is flagged as an undo'
);
select is(
  (select proposed_line_points from public.hairline_design_version where id = :'hu_version_id'),
  (select proposed_line_points from public.hairline_design_version where id = :'h1_version_id'),
  'undo restores the previous version geometry'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'h1_design_id' and action = 'hairline.version_undone'),
  1,
  'undo is audited'
);

-- Undo replay is idempotent.
select * from graftvision_private.undo_hairline_design(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  :'h1_design_id',
  '81111111-1111-4111-8111-111111111113'::uuid
) \gset hur_

select is(:'hur_is_new'::boolean, false, 'undo replay returns the existing undo version');

-- Geometry, vocabulary, and revision guards.
select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Bad geometry', '[]'::jsonb, '[]'::jsonb, '["glabella"]'::jsonb, '{}'::jsonb, null, null, 0, '81111111-1111-4111-8111-111111111114'::uuid)$sql$, :'doctor_session'),
  '%HAIRLINE_PROPOSED_LINE_INVALID%', 'empty proposed line is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Bad landmark', '[]'::jsonb, '[{"x": 0.5, "y": 0.5}]'::jsonb, '["nose_tip"]'::jsonb, '{}'::jsonb, null, null, 0, '81111111-1111-4111-8111-111111111115'::uuid)$sql$, :'doctor_session'),
  '%HAIRLINE_LANDMARKS_INVALID%', 'unknown landmark is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Bad option', '[]'::jsonb, '[{"x": 0.5, "y": 0.5}]'::jsonb, '["glabella"]'::jsonb, '{"forehead_profile": "spiky"}'::jsonb, null, null, 0, '81111111-1111-4111-8111-111111111116'::uuid)$sql$, :'doctor_session'),
  '%HAIRLINE_OPTIONS_INVALID%', 'unknown design option is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', %L::uuid, 'Frontal design A', '[]'::jsonb, '[{"x": 0.5, "y": 0.5}]'::jsonb, '["glabella"]'::jsonb, '{}'::jsonb, null, null, 0, '81111111-1111-4111-8111-111111111117'::uuid)$sql$, :'doctor_session', :'h1_design_id'),
  '%HAIRLINE_REVISION_CONFLICT%', 'stale revision is rejected'
);

-- Cross-clinic source versions are rejected; the reference stays opaque.
select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333333', null, 'Cross clinic source', '[]'::jsonb, '[{"x": 0.5, "y": 0.5}]'::jsonb, '["glabella"]'::jsonb, '{}'::jsonb, '71111111-6666-4666-8666-666666666666'::uuid, null, 0, '81111111-1111-4111-8111-111111111118'::uuid)$sql$, :'doctor_session'),
  '%HAIRLINE_SOURCE_INVALID%', 'foreign-clinic source version is rejected'
);

-- Access control: assistants cannot author hairline designs.
select graftvision_private.set_test_tenant_context('72222222-2222-4222-8222-222222222222', '71111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '72222222-2222-4222-8222-222222222222', '71111111-3333-4333-8333-333333333333', null, 'Assistant design', '[]'::jsonb, '[{"x": 0.5, "y": 0.5}]'::jsonb, '["glabella"]'::jsonb, '{}'::jsonb, null, null, 0, '81111111-1111-4111-8111-111111111119'::uuid)$sql$, :'assistant_session'),
  '%HAIRLINE_NOT_DOCTOR_AUTHORIZED%', 'assistant cannot save a hairline design'
);
select throws_like(
  format($sql$select graftvision_private.undo_hairline_design(%L::uuid, '72222222-2222-4222-8222-222222222222', %L::uuid, '81111111-1111-4111-8111-111111111120'::uuid)$sql$, :'assistant_session', :'h1_design_id'),
  '%HAIRLINE_NOT_DOCTOR_AUTHORIZED%', 'assistant cannot undo a hairline design'
);

-- Cross-tenant consultation is rejected: the doctor is not verified in the beta clinic.
-- Doctor authority must pass first so the cross-consultation check is reached.
select graftvision_private.set_test_tenant_context('71111111-1111-4111-8111-111111111111', '71111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.save_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', '71111111-3333-4333-8333-333333333334', null, 'Foreign design', '[]'::jsonb, '[{"x": 0.5, "y": 0.5}]'::jsonb, '["glabella"]'::jsonb, '{}'::jsonb, null, null, 0, '81111111-1111-4111-8111-111111111123'::uuid)$sql$, :'doctor_session'),
  '%HAIRLINE_NOT_DOCTOR_AUTHORIZED%', 'cross-clinic consultation save is rejected'
);

-- Undo with a single version is rejected.
select * from graftvision_private.save_hairline_design(
  :'doctor_session', '71111111-1111-4111-8111-111111111111',
  '71111111-3333-4333-8333-333333333333', null, 'Solo design',
  '[]'::jsonb,
  '[{"x": 0.3, "y": 0.5}, {"x": 0.5, "y": 0.46}, {"x": 0.7, "y": 0.5}]'::jsonb,
  '["glabella"]'::jsonb,
  '{}'::jsonb,
  null, null, 0,
  '81111111-1111-4111-8111-111111111121'::uuid
) \gset hs_

select throws_like(
  format($sql$select graftvision_private.undo_hairline_design(%L::uuid, '71111111-1111-4111-8111-111111111111', %L::uuid, '81111111-1111-4111-8111-111111111122'::uuid)$sql$, :'doctor_session', :'hs_design_id'),
  '%HAIRLINE_NOTHING_TO_UNDO%', 'undo with a single version is rejected'
);

select * from finish();

rollback;
