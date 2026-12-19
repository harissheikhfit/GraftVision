-- GRAFT-001 doctor-authored graft-plan domain tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(51);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'graft_plan', 'graft plan table exists');
select has_table('public', 'graft_plan_version', 'graft plan version table exists');
select has_table('public', 'graft_plan_idempotency', 'graft plan idempotency table exists');

select has_function(
  'graftvision_private', 'save_graft_plan',
  array['uuid', 'uuid', 'uuid', 'uuid', 'text', 'jsonb', 'jsonb', 'text', 'uuid', 'integer', 'uuid'],
  'controlled graft plan save function exists'
);
select has_function(
  'graftvision_private', 'invalidate_graft_plan',
  array['uuid', 'uuid', 'uuid', 'integer', 'jsonb', 'uuid'],
  'controlled graft plan invalidate function exists'
);
select has_function(
  'graftvision_private', 'assert_graft_plan_doctor_authority',
  array['uuid', 'uuid'],
  'graft plan Doctor authority assertion function exists'
);

select col_not_null('public', 'graft_plan', 'clinic_id', 'graft plan is tenant bound');
select col_not_null('public', 'graft_plan_version', 'zones', 'zone allocations are required');
select col_not_null('public', 'graft_plan_version', 'preliminary_label', 'preliminary label is required');
select col_not_null('public', 'graft_plan_version', 'total_estimate_grafts', 'plan totals are required');

select policies_are('public', 'graft_plan', array[]::name[], 'ordinary graft plan access is denied');
select policies_are('public', 'graft_plan_version', array[]::name[], 'ordinary graft plan version access is denied');
select policies_are('public', 'graft_plan_idempotency', array[]::name[], 'ordinary graft plan idempotency access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.save_graft_plan(uuid,uuid,uuid,uuid,text,jsonb,jsonb,text,uuid,integer,uuid)'::regprocedure) like '%GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED%'),
  'save asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_graft_plan(uuid,uuid,uuid,uuid,text,jsonb,jsonb,text,uuid,integer,uuid)'::regprocedure) like '%graft.plan_version_created%'),
  'save writes the graft plan audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.invalidate_graft_plan(uuid,uuid,uuid,integer,jsonb,uuid)'::regprocedure) like '%graft.plan_invalidated%'),
  'invalidate writes the graft plan invalidation audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('graft.plan_version_created')),
  'graft.plan_version_created is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_action('graft.plan_invalidated')),
  'graft.plan_invalidated is a registered audit action'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('graft_plan')),
  'graft_plan is a registered audit resource type'
);
select ok(
  (select graftvision_private.is_valid_audit_resource_type('graft_plan_version')),
  'graft_plan_version is a registered audit resource type'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('81111111-1111-4111-8111-111111111111', 'graft-doctor@example.test'),
  ('82222222-2222-4222-8222-222222222222', 'graft-assistant@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('81111111-0000-4000-8000-000000000001', 'graft-alpha', 'Graft Alpha', 'active', 'Asia/Karachi'),
  ('81111111-0000-4000-8000-000000000002', 'graft-beta', 'Graft Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('81111111-1111-4111-8111-111111111111', 'graft-doctor@example.test', 'active'),
  ('82222222-2222-4222-8222-222222222222', 'graft-assistant@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('83333333-1000-4000-8000-000000000001', '81111111-0000-4000-8000-000000000001', '81111111-1111-4111-8111-111111111111', 'active'),
  ('83333333-2000-4000-8000-000000000001', '81111111-0000-4000-8000-000000000001', '82222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('83333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('83333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('81111111-0000-4000-8000-000000000003', '81111111-0000-4000-8000-000000000001', '81111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('81111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '81111111-1111-4111-8111-111111111111', 1),
  ('81111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '81111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('81111111-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('81111111-3333-4333-8333-333333333333', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', 'in_progress', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('81111111-0000-4000-8000-000000000001', '81111111-3333-4333-8333-333333333333', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('81111111-3333-4333-8333-333333333335', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', 'in_progress', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', 1);

-- Alpha-clinic region version + measurement version + hairline version fixtures.
insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by)
values ('81111111-5555-4555-8555-555555555555', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', 'frontal_recipient_region', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
insert into public.scalp_region_version (id, clinic_id, patient_id, consultation_id, scalp_region_id, region_code, version_number, source_kind, coordinate_frame_version, authoring_method, region_status, created_by)
values ('81111111-6666-4666-8666-666666666666', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', '81111111-5555-4555-8555-555555555555', 'frontal_recipient_region', 1, 'manual', 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '81111111-1111-4111-8111-111111111111');

insert into public.measurement (id, clinic_id, patient_id, consultation_id, scalp_region_id, created_by, updated_by)
values ('81111111-7777-4777-8777-777777777777', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', '81111111-5555-4555-8555-555555555555', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
insert into public.measurement_version (id, clinic_id, patient_id, consultation_id, measurement_id, version_number, kind, value_numeric, unit_code, method_code, source_kind, calibration_state, measurement_status, created_by)
values ('81111111-8888-4888-8888-888888888888', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', '81111111-7777-4777-8777-777777777777', 1, 'area', 40, 'cm2', 'manual_planimetry', 'manual', 'verified', 'preliminary', '81111111-1111-4111-8111-111111111111');

insert into public.hairline_design (id, clinic_id, patient_id, consultation_id, design_label, created_by, updated_by)
values ('81111111-9999-4999-8999-999999999999', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', 'Alpha design', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
insert into public.hairline_design_version (id, clinic_id, patient_id, consultation_id, hairline_design_id, version_number, existing_line_points, proposed_line_points, landmarks, design_options, created_by)
values ('81111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '81111111-0000-4000-8000-000000000001', '81111111-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', '81111111-9999-4999-8999-999999999999', 1, '[]'::jsonb, '[{"x": 0.5, "y": 0.5}]'::jsonb, '["glabella"]'::jsonb, '{}'::jsonb, '81111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

-- Beta-clinic fixtures for the cross-tenant source tests.
select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('81111111-2222-4222-8222-222222222223', '81111111-0000-4000-8000-000000000002', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);
select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('81111111-3333-4333-8333-333333333334', '81111111-0000-4000-8000-000000000002', '81111111-2222-4222-8222-222222222223', 'in_progress', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111', 1);
insert into public.scalp_region (id, clinic_id, patient_id, consultation_id, region_code, created_by, updated_by)
values ('81111111-5555-4555-8555-555555555556', '81111111-0000-4000-8000-000000000002', '81111111-2222-4222-8222-222222222223', '81111111-3333-4333-8333-333333333334', 'frontal_recipient_region', '81111111-1111-4111-8111-111111111111', '81111111-1111-4111-8111-111111111111');
insert into public.scalp_region_version (id, clinic_id, patient_id, consultation_id, scalp_region_id, region_code, version_number, source_kind, coordinate_frame_version, authoring_method, region_status, created_by)
values ('81111111-6666-4666-8666-666666666667', '81111111-0000-4000-8000-000000000002', '81111111-2222-4222-8222-222222222223', '81111111-3333-4333-8333-333333333334', '81111111-5555-4555-8555-555555555556', 'frontal_recipient_region', 1, 'manual', 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '81111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select graftvision_private.create_application_session('81111111-1111-4111-8111-111111111111', 'clinic', '81111111-0000-4000-8000-000000000001', '81111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'graft-plan-test', null) doctor_session \gset
select graftvision_private.create_application_session('82222222-2222-4222-8222-222222222222', 'clinic', '81111111-0000-4000-8000-000000000001', '82222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'graft-plan-test', null) assistant_session \gset

-- ---------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------

-- The controlled functions resolve the acting user from the transaction
-- tenant context; the doctor acts in the alpha clinic for all saves below.
select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001');

-- First plan: two zones; zone B carries a doctor adjustment with a reason.
select * from graftvision_private.save_graft_plan(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  '81111111-3333-4333-8333-333333333333', null, 'Frontal restoration plan',
  '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "area_measurement_version_id": "81111111-8888-4888-8888-888888888888", "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000},
    {"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Mid-scalp", "area_cm2": 25, "density_per_cm2": 40, "formula": "area_times_density_v1", "range_low_grafts": 900, "range_high_grafts": 1300, "doctor_adjusted_grafts": 1200, "adjustment_reason": "Higher native density observed on trichoscopy."}]'::jsonb,
  '{"donor_region_version_ids": ["81111111-6666-4666-8666-666666666666"], "donor_note": "Donor assessed adequate for the planned extraction.", "estimated_capacity_grafts": 6000}'::jsonb,
  'draft', '81111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 0,
  '91111111-1111-4111-8111-111111111111'::uuid
) \gset g1_

select is(:'g1_revision'::integer, 1, 'Doctor can create the first graft plan revision');
select is(:'g1_is_new'::boolean, true, 'first save reports a new plan');
select is(
  (select preliminary_label from public.graft_plan_version where id = :'g1_version_id'),
  'Preliminary graft plan — requires formal doctor approval.',
  'every plan version carries the preliminary label'
);
select is(
  (select (zones->0->>'estimate_grafts')::integer from public.graft_plan_version where id = :'g1_version_id'),
  1800,
  'server recomputes the zone estimate from area and density'
);
select is(:'g1_total_estimate_grafts'::integer, 3000, 'plan totals equal the zone sums');
select is(:'g1_total_range_low_grafts'::integer, 2500, 'plan range low equals the zone range sum');
select is(:'g1_total_range_high_grafts'::integer, 3300, 'plan range high equals the zone range sum');
select is(
  (select (zones->1->>'effective_grafts')::integer from public.graft_plan_version where id = :'g1_version_id'),
  1200,
  'doctor adjustment overrides the computed estimate with a reason'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'g1_version_id' and action = 'graft.plan_version_created'),
  1,
  'graft plan save is audited'
);

-- Idempotent replay of the identical request.
select * from graftvision_private.save_graft_plan(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  '81111111-3333-4333-8333-333333333333', null, 'Frontal restoration plan',
  '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "area_measurement_version_id": "81111111-8888-4888-8888-888888888888", "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000},
    {"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Mid-scalp", "area_cm2": 25, "density_per_cm2": 40, "formula": "area_times_density_v1", "range_low_grafts": 900, "range_high_grafts": 1300, "doctor_adjusted_grafts": 1200, "adjustment_reason": "Higher native density observed on trichoscopy."}]'::jsonb,
  '{"donor_region_version_ids": ["81111111-6666-4666-8666-666666666666"], "donor_note": "Donor assessed adequate for the planned extraction.", "estimated_capacity_grafts": 6000}'::jsonb,
  'draft', '81111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 0,
  '91111111-1111-4111-8111-111111111111'::uuid
) \gset g1r_

select is(:'g1r_is_new'::boolean, false, 'replaying the same idempotency key returns the existing plan');
select is(:'g1r_version_id'::uuid, :'g1_version_id'::uuid, 'idempotency stores the original version identity');

select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Changed label', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111111'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_IDEMPOTENCY_MISMATCH%', 'changed replay payload is rejected'
);

-- Second revision preserves immutable lineage.
select * from graftvision_private.save_graft_plan(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  '81111111-3333-4333-8333-333333333333', :'g1_plan_id', 'Frontal restoration plan',
  '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 42, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1700, "range_high_grafts": 2100}]'::jsonb,
  '{"donor_note": "Donor still adequate."}'::jsonb,
  'final_candidate', null, 1,
  '91111111-1111-4111-8111-111111111112'::uuid
) \gset g2_

select is(:'g2_revision'::integer, 2, 'Doctor can append a new plan revision');
select is(
  (select supersedes_version_id from public.graft_plan_version where id = :'g2_version_id'),
  :'g1_version_id'::uuid,
  'new version preserves immutable lineage'
);

select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', %L::uuid, 'Frontal restoration plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 42, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1700, "range_high_grafts": 2100}]'::jsonb, '{"donor_note": "Donor still adequate."}'::jsonb, 'draft', null, 1, '91111111-1111-4111-8111-111111111113'::uuid)$sql$, :'doctor_session', :'g1_plan_id'),
  '%GRAFT_PLAN_REVISION_CONFLICT%', 'stale revision is rejected'
);

-- No hidden defaults: every numeric input is required and validated.
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111114'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_ZONES_INVALID%', 'missing density is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111115'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_ZONES_INVALID%', 'missing area is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "mystery_v9", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111116'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_ZONES_INVALID%', 'unknown formula is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 2100, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111117'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_ZONES_INVALID%', 'inverted range is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000, "doctor_adjusted_grafts": 1900}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111118'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_ZONES_INVALID%', 'adjustment without a reason is rejected'
);

-- Tenant-scoped sources.
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666667", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111119'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_REGION_INVALID%', 'foreign-clinic region version is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "area_measurement_version_id": "81111111-8888-4888-8888-888888888888", "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', '81111111-aaaa-4aaa-8aaa-aaaaaaaaaaab', 0, '91111111-1111-4111-8111-111111111120'::uuid)$sql$, :'doctor_session'),
  '%GRAFT_PLAN_HAIRLINE_INVALID%', 'foreign-clinic hairline version is rejected'
);

-- Invalidation appends a stale version and is audited.
select * from graftvision_private.invalidate_graft_plan(
  :'doctor_session', '81111111-1111-4111-8111-111111111111',
  :'g1_plan_id', 2,
  '{"note": "Frontal region remapped after rescan.", "region_version_id": "81111111-6666-4666-8666-666666666666"}'::jsonb,
  '92111111-1111-4111-8111-111111111111'::uuid
) \gset gi_

select is(:'gi_revision'::integer, 3, 'invalidation appends a new revision');
select is(
  (select plan_state from public.graft_plan_version where id = :'gi_version_id'),
  'stale',
  'invalidation appends a stale version recording the trigger'
);
select is(
  (select stale_trigger->>'note' from public.graft_plan_version where id = :'gi_version_id'),
  'Frontal region remapped after rescan.',
  'stale version records the triggering change'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'gi_version_id' and action = 'graft.plan_invalidated'),
  1,
  'invalidation is audited'
);

select throws_like(
  format($sql$select graftvision_private.invalidate_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', %L::uuid, 3, '{"note": "again"}'::jsonb, '92111111-1111-4111-8111-111111111112'::uuid)$sql$, :'doctor_session', :'g1_plan_id'),
  '%GRAFT_PLAN_NOT_INVALIDATABLE%', 'invalidating an already-stale plan is rejected'
);
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333333', %L::uuid, 'Frontal restoration plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 3, '91111111-1111-4111-8111-111111111121'::uuid)$sql$, :'doctor_session', :'g1_plan_id'),
  '%GRAFT_PLAN_STALE%', 'saving on a stale plan is rejected'
);

-- Authority and tenant boundaries.
select graftvision_private.set_test_tenant_context('82222222-2222-4222-8222-222222222222', '81111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '82222222-2222-4222-8222-222222222222', '81111111-3333-4333-8333-333333333333', null, 'Bad plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, '91111111-1111-4111-8111-111111111122'::uuid)$sql$, :'assistant_session'),
  '%GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED%', 'assistant cannot save a graft plan'
);
select throws_like(
  format($sql$select graftvision_private.invalidate_graft_plan(%L::uuid, '82222222-2222-4222-8222-222222222222', %L::uuid, 3, '{"note": "x"}'::jsonb, '92111111-1111-4111-8111-111111111113'::uuid)$sql$, :'assistant_session', :'g1_plan_id'),
  '%GRAFT_PLAN_NOT_DOCTOR_AUTHORIZED%', 'assistant cannot invalidate a graft plan'
);
-- Doctor authority must pass first so the cross-consultation check is reached.
select graftvision_private.set_test_tenant_context('81111111-1111-4111-8111-111111111111', '81111111-0000-4000-8000-000000000001');
select throws_like(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, '81111111-1111-4111-8111-111111111111', '81111111-3333-4333-8333-333333333335', %L::uuid, 'Frontal restoration plan', '[{"region_version_id": "81111111-6666-4666-8666-666666666666", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 2, '91111111-1111-4111-8111-111111111123'::uuid)$sql$, :'doctor_session', :'g1_plan_id'),
  '%GRAFT_PLAN_ACCESS_DENIED%', 'mismatched consultation save is rejected'
);

select * from finish();

rollback;
