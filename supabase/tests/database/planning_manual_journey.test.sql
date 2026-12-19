-- PLANNING-001 manual-fallback planning journey gate suite.
--
-- End-to-end manual path without 3D or AI: a synthetic consultation advances
-- through region (manual_draw) -> measurement (manual_entry) -> hairline
-- (manual_draw, illustrative) -> graft plan (manual zones, final_candidate)
-- -> submitted approval -> Doctor approval. Manual fallback paths (unavailable
-- measurement, no-scale units) are exercised; AI/3D sources are refused.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker hardware.

begin;

select plan(35);

-- ---------------------------------------------------------------------------
-- Static contract checks: the manual journey surface exists
-- ---------------------------------------------------------------------------

select has_function(
  'graftvision_private', 'save_scalp_region',
  array['uuid','uuid','uuid','uuid','text','text','uuid','integer','text','text','text','jsonb','integer','uuid'],
  'controlled manual region save exists'
);
select has_function(
  'graftvision_private', 'save_measurement',
  array['uuid','uuid','uuid','uuid','uuid','text','numeric','numeric','numeric','text','text','text','text','uuid','uuid','integer','text','uuid','text','text','text','integer','uuid'],
  'controlled manual measurement save exists'
);
select has_function(
  'graftvision_private', 'save_hairline_design',
  array['uuid','uuid','uuid','uuid','text','jsonb','jsonb','jsonb','jsonb','uuid','uuid','integer','uuid'],
  'controlled manual hairline save exists'
);
select has_function(
  'graftvision_private', 'save_graft_plan',
  array['uuid','uuid','uuid','uuid','text','jsonb','jsonb','text','uuid','integer','uuid'],
  'controlled graft plan save exists'
);
select has_function(
  'graftvision_private', 'submit_approval',
  array['uuid','uuid','uuid','text','uuid','uuid','integer','jsonb','uuid','uuid'],
  'controlled approval submission exists'
);
select has_function(
  'graftvision_private', 'approve_approval',
  array['uuid','uuid','uuid','integer','text','uuid'],
  'controlled approval decision exists'
);

select ok(
  (select pg_get_functiondef('graftvision_private.save_scalp_region(uuid,uuid,uuid,uuid,text,text,uuid,integer,text,text,text,jsonb,integer,uuid)'::regprocedure) like '%manual_draw%'),
  'region authoring stays in the manual vocabulary'
);
select ok(
  exists(select 1 from pg_constraint
         where conrelid = 'public.hairline_design_version'::regclass
           and pg_get_constraintdef(oid) like '%manual_draw%'),
  'hairline design method is constrained to manual_draw: no AI hairline'
);
select ok(
  (select pg_get_functiondef('graftvision_private.graft_plan_zones_valid(jsonb)'::regprocedure) like '%area_times_density_v1%'),
  'graft plan zone formula is a disclosed catalogued formula'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_approval(uuid,uuid,uuid,text,uuid,uuid,integer,jsonb,uuid,uuid)'::regprocedure) like '%dependency_revisions%'),
  'approval submission pins exact dependency revisions'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures: one clinic, one verified Doctor, one consultation
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('d1000000-0000-4000-8000-000000000001', 'journey-alpha', 'Journey Clinic', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('d1111111-1111-4111-8111-111111111111', 'journey-doctor@example.test', 'active'),
  ('d1222222-2222-4222-8222-222222222222', 'journey-assistant@example.test', 'active'),
  ('d1333333-3333-4333-8333-333333333333', 'journey-owner@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('d2000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000001', 'd1111111-1111-4111-8111-111111111111', 'active'),
  ('d2000000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000001', 'd1222222-2222-4222-8222-222222222222', 'active'),
  ('d2000000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000001', 'd1333333-3333-4333-8333-333333333333', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('d2000000-0000-4000-8000-000000000001', 'DOCTOR'),
  ('d2000000-0000-4000-8000-000000000002', 'CLINICAL_ASSISTANT'),
  ('d2000000-0000-4000-8000-000000000003', 'CLINIC_OWNER');

select graftvision_private.create_application_session('d1111111-1111-4111-8111-111111111111', 'clinic', 'd1000000-0000-4000-8000-000000000001', 'd4000000-0000-4000-8000-000000000001', clock_timestamp() + interval '1 hour', 'journey-test', null) as doctor_session \gset
select graftvision_private.create_application_session('d1222222-2222-4222-8222-222222222222', 'clinic', 'd1000000-0000-4000-8000-000000000001', 'd4000000-0000-4000-8000-000000000002', clock_timestamp() + interval '1 hour', 'journey-test', null) as assistant_session \gset
select graftvision_private.create_application_session('d1333333-3333-4333-8333-333333333333', 'clinic', 'd1000000-0000-4000-8000-000000000001', 'd4000000-0000-4000-8000-000000000003', clock_timestamp() + interval '1 hour', 'journey-test', null) as owner_session \gset

select graftvision_private.set_test_tenant_context('d1333333-3333-4333-8333-333333333333', 'd1000000-0000-4000-8000-000000000001');
select graftvision_private.transition_doctor_verification(:'owner_session', 'd1111111-1111-4111-8111-111111111111', 'pending', 'INITIAL_REVIEW', null, null, null, null, null);
select graftvision_private.transition_doctor_verification(:'owner_session', 'd1111111-1111-4111-8111-111111111111', 'verified', 'VERIFICATION_APPROVED', clock_timestamp() + interval '30 days', 'professional_registration', 'Synthetic Medical Council', 'SYN-JRN-001', null);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('d1444444-4444-4444-8444-444444444444', 'd1000000-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', 'd1111111-1111-4111-8111-111111111111', 'd1111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('d1555555-5555-4555-8555-555555555555', 'd1000000-0000-4000-8000-000000000001', 'd1444444-4444-4444-8444-444444444444', 'in_progress', 'd1111111-1111-4111-8111-111111111111', 'd1111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('d1000000-0000-4000-8000-000000000001', 'd1555555-5555-4555-8555-555555555555', 'd1111111-1111-4111-8111-111111111111', 'd1333333-3333-4333-8333-333333333333', 'd1333333-3333-4333-8333-333333333333');
select set_config('graftvision.consultation_controlled', 'off', true);

select graftvision_private.set_test_tenant_context('d1111111-1111-4111-8111-111111111111', 'd1000000-0000-4000-8000-000000000001');

-- ---------------------------------------------------------------------------
-- Step 1: region, drawn manually (no model, no image, no AI)
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_scalp_region(
  :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
  'd1555555-5555-4555-8555-555555555555', null, 'frontal_recipient_region',
  'manual', null, null, 'graftvision-manual-relative-v1', 'manual_draw', 'draft',
  '[{"id":"d6000000-0000-4000-8000-000000000001","order_index":0,"x":0,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000002","order_index":1,"x":1,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000003","order_index":2,"x":1,"y":1,"z":0},{"id":"d6000000-0000-4000-8000-000000000004","order_index":3,"x":0,"y":1,"z":0}]'::jsonb,
  0, 'd7000000-0000-4000-8000-000000000001'
) \gset region_

select is(:'region_revision'::integer, 1, 'the Doctor draws the first manual region revision');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'region_region_id' and action = 'region.version_created'),
  1,
  'the manual region save is audited'
);

-- The Doctor advances the manual region to review.
select * from graftvision_private.save_scalp_region(
  :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
  'd1555555-5555-4555-8555-555555555555', :'region_region_id', 'frontal_recipient_region',
  'manual', null, null, 'graftvision-manual-relative-v1', 'manual_draw', 'review',
  '[{"id":"d6000000-0000-4000-8000-000000000001","order_index":0,"x":0,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000002","order_index":1,"x":1,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000003","order_index":2,"x":1,"y":1,"z":0},{"id":"d6000000-0000-4000-8000-000000000004","order_index":3,"x":0,"y":1,"z":0}]'::jsonb,
  1, 'd7000000-0000-4000-8000-000000000002'
) \gset region2_

select is(:'region2_revision'::integer, 2, 'the manual region advances to review with immutable lineage');

-- ---------------------------------------------------------------------------
-- Step 2: measurement, entered manually (no scale, no calibration hardware)
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_measurement(
  :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
  'd1555555-5555-4555-8555-555555555555', null, null,
  'surface_area', 38.5, null, null, 'relative_unit', 'manual_entry', null, 'manual',
  null, null, null, 'not_applicable', null, null, 'preliminary', null,
  0, 'd7000000-0000-4000-8000-000000000003'
) \gset measure_

select is(:'measure_revision'::integer, 1, 'the Doctor records the first manual measurement');
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'measure_measurement_id' and action = 'measurement.version_created'),
  1,
  'the manual measurement save is audited'
);

-- Manual fallback: no value can be taken, so the unavailable reason is recorded instead.
select * from graftvision_private.save_measurement(
  :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
  'd1555555-5555-4555-8555-555555555555', null, null,
  'donor_density', null, null, null, 'relative_unit', 'manual_entry', null, 'manual',
  null, null, null, 'not_applicable', null, null, 'preliminary', 'Donor area could not be assessed at this visit.',
  0, 'd7000000-0000-4000-8000-000000000004'
) \gset measure_fallback_

select is(:'measure_fallback_revision'::integer, 1, 'the manual fallback records an unavailable measurement with a reason');

-- ---------------------------------------------------------------------------
-- Step 3: hairline, drawn manually and labelled illustrative
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_hairline_design(
  :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
  'd1555555-5555-4555-8555-555555555555', null, 'Frontal design A',
  '[{"x": 0.2, "y": 0.55}, {"x": 0.5, "y": 0.5}, {"x": 0.8, "y": 0.55}]'::jsonb,
  '[{"x": 0.22, "y": 0.5}, {"x": 0.5, "y": 0.45}, {"x": 0.78, "y": 0.5}]'::jsonb,
  '["glabella", "mid_frontal", "left_temporal_peak", "right_temporal_peak"]'::jsonb,
  '{"forehead_profile": "rounded", "temple_closure": "conservative"}'::jsonb,
  :'region_region_version_id', :'measure_measurement_version_id', 0,
  'd7000000-0000-4000-8000-000000000005'
) \gset hairline_

select is(:'hairline_revision'::integer, 1, 'the Doctor draws the first manual hairline design');
select is(
  (select design_method from public.hairline_design_version where id = :'hairline_version_id'),
  'manual_draw',
  'the hairline design method is manual; there is no AI hairline'
);
select is(
  (select illustrative_label from public.hairline_design_version where id = :'hairline_version_id'),
  'Illustrative design aid — not a prediction of outcome.',
  'every hairline version carries the illustrative label'
);
select is(
  (select count(*)::integer from public.hairline_design_version
   where id = :'hairline_version_id'
     and source_region_version_id = :'region_region_version_id'::uuid
     and source_measurement_version_id = :'measure_measurement_version_id'::uuid),
  1,
  'the hairline design pins its exact region and measurement source versions'
);

-- ---------------------------------------------------------------------------
-- Step 4: graft plan, manual zones with a disclosed formula
-- ---------------------------------------------------------------------------

select * from graftvision_private.save_graft_plan(
  :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
  'd1555555-5555-4555-8555-555555555555', null, 'Manual frontal plan',
  '[{"region_version_id": "d0000000-0000-4000-8000-000000000001", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000},
    {"region_version_id": "d0000000-0000-4000-8000-000000000002", "zone_label": "Mid-scalp", "area_cm2": 25, "density_per_cm2": 40, "formula": "area_times_density_v1", "range_low_grafts": 800, "range_high_grafts": 1200}]'::jsonb,
  '{"donor_region_version_ids": [], "donor_note": "Donor assessed manually; extraction within safe reserve.", "estimated_capacity_grafts": 6000}'::jsonb,
  'draft', :'hairline_version_id', 0,
  'd7000000-0000-4000-8000-000000000006'
) \gset plan_

select is(:'plan_revision'::integer, 1, 'the Doctor drafts the manual graft plan');
select is(
  :'plan_total_estimate_grafts'::integer, 2800,
  'the plan total is the disclosed formula result: 40x45 + 25x40'
);
select is(
  (select count(*)::integer from public.audit_event where resource_id = :'plan_plan_id' and action = 'graft.plan_version_created'),
  1,
  'the graft plan save is audited'
);

-- The Doctor finalises the plan as a candidate for approval.
select * from graftvision_private.save_graft_plan(
  :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
  'd1555555-5555-4555-8555-555555555555', :'plan_plan_id', 'Manual frontal plan',
  '[{"region_version_id": "d0000000-0000-4000-8000-000000000001", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "area_times_density_v1", "range_low_grafts": 1600, "range_high_grafts": 2000},
    {"region_version_id": "d0000000-0000-4000-8000-000000000002", "zone_label": "Mid-scalp", "area_cm2": 25, "density_per_cm2": 40, "formula": "area_times_density_v1", "range_low_grafts": 800, "range_high_grafts": 1200}]'::jsonb,
  '{"donor_region_version_ids": [], "donor_note": "Donor assessed manually; extraction within safe reserve.", "estimated_capacity_grafts": 6000}'::jsonb,
  'final_candidate', :'hairline_version_id', 1,
  'd7000000-0000-4000-8000-000000000007'
) \gset plan2_

select is(:'plan2_revision'::integer, 2, 'the plan advances to final_candidate for approval');

-- ---------------------------------------------------------------------------
-- Step 5: submit for approval, then the Doctor decides
-- ---------------------------------------------------------------------------

select * from graftvision_private.submit_approval(
  :'doctor_session', 'd1000000-0000-4000-8000-000000000001',
  'd1444444-4444-4444-8444-444444444444',
  'graft_plan_version', :'plan_plan_id', :'plan2_version_id',
  2, '{"region_revision": 2, "measurement_revision": 1, "hairline_revision": 1}'::jsonb, null,
  'd7000000-0000-4000-8000-000000000008'
) as submission \gset approval_

select is(:'approval_approval_status', 'submitted', 'the manual plan is submitted for Doctor review');
select is(
  (select source_revision from public.approval_request where id = :'approval_approval_id'),
  2,
  'the submission pins the exact plan revision'
);
select is(
  (select dependency_revisions from public.approval_request where id = :'approval_approval_id'),
  '{"region_revision": 2, "measurement_revision": 1, "hairline_revision": 1}'::jsonb,
  'the submission pins the exact upstream revisions'
);

select is(
  (select already_requested from graftvision_private.request_review_notification(
    :'doctor_session', 'd1111111-1111-4111-8111-111111111111',
    'd1000000-0000-4000-8000-000000000001', :'approval_approval_id',
    'd7000000-0000-4000-8000-000000000009'
  )),
  false,
  'a review notification is raised for the submitted manual plan'
);

select * from graftvision_private.approve_approval(
  :'doctor_session', 'd1000000-0000-4000-8000-000000000001', :'approval_approval_id',
  2, 'Manual plan reviewed against the consultation record', 'd7000000-0000-4000-8000-000000000010'
) as decision \gset decision_

select is(:'decision_approval_status', 'approved', 'the verified Doctor approves the exact reviewed revision');

select ok(
  (select count(distinct action)::integer from public.audit_event
   where action in ('region.version_created', 'measurement.version_created', 'hairline.version_created',
                    'graft.plan_version_created', 'approval.submitted', 'approval.review_requested', 'approval.approved')) = 7,
  'the whole manual journey is present in the audit ledger'
);

-- ---------------------------------------------------------------------------
-- Manual-fallback discipline: non-manual sources and shortcuts are refused
-- ---------------------------------------------------------------------------

select throws_ok(
  format($sql$select graftvision_private.save_scalp_region(%L::uuid, 'd1111111-1111-4111-8111-111111111111', 'd1555555-5555-4555-8555-555555555555', null, 'crown_region', 'manual', null, null, 'graftvision-manual-relative-v1', 'auto_segment', 'draft', '[{"id":"d6000000-0000-4000-8000-000000000011","order_index":0,"x":0,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000012","order_index":1,"x":1,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000013","order_index":2,"x":1,"y":1,"z":0},{"id":"d6000000-0000-4000-8000-000000000014","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 0, 'd7000000-0000-4000-8000-000000000011'::uuid)$sql$, :'doctor_session'),
  '22023',
  'REGION_INVALID',
  'an automated authoring method cannot enter the manual journey'
);

select throws_ok(
  format($sql$select graftvision_private.save_scalp_region(%L::uuid, 'd1111111-1111-4111-8111-111111111111', 'd1555555-5555-4555-8555-555555555555', null, 'crown_region', 'model', null, null, 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '[{"id":"d6000000-0000-4000-8000-000000000021","order_index":0,"x":0,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000022","order_index":1,"x":1,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000023","order_index":2,"x":1,"y":1,"z":0},{"id":"d6000000-0000-4000-8000-000000000024","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 0, 'd7000000-0000-4000-8000-000000000012'::uuid)$sql$, :'doctor_session'),
  '22023',
  'REGION_SOURCE_INVALID',
  'a model source cannot masquerade as a manual coordinate frame'
);

select throws_ok(
  format($sql$select graftvision_private.save_measurement(%L::uuid, 'd1111111-1111-4111-8111-111111111111', 'd1555555-5555-4555-8555-555555555555', null, null, 'surface_area', 120.0, null, null, 'cm2', 'manual_entry', null, 'manual', null, null, null, 'unverified', null, null, 'preliminary', null, 0, 'd7000000-0000-4000-8000-000000000013'::uuid)$sql$, :'doctor_session'),
  '40001',
  'MEASUREMENT_CALIBRATION_REQUIRED',
  'no scale means no cm2: the manual fallback keeps relative units'
);

select throws_ok(
  format($sql$select graftvision_private.save_graft_plan(%L::uuid, 'd1111111-1111-4111-8111-111111111111', 'd1555555-5555-4555-8555-555555555555', null, 'Bad plan', '[{"region_version_id": "d0000000-0000-4000-8000-000000000001", "zone_label": "Frontal", "area_cm2": 40, "density_per_cm2": 45, "formula": "mystery_v9", "range_low_grafts": 1600, "range_high_grafts": 2000}]'::jsonb, '{"donor_note": "ok"}'::jsonb, 'draft', null, 0, 'd7000000-0000-4000-8000-000000000014'::uuid)$sql$, :'doctor_session'),
  '22023',
  'GRAFT_PLAN_ZONES_INVALID',
  'an undisclosed zone formula cannot enter the manual journey'
);

select graftvision_private.set_test_tenant_context('d1222222-2222-4222-8222-222222222222', 'd1000000-0000-4000-8000-000000000001');

select throws_ok(
  format($sql$select graftvision_private.save_scalp_region(%L::uuid, 'd1222222-2222-4222-8222-222222222222', 'd1555555-5555-4555-8555-555555555555', null, 'crown_region', 'manual', null, null, 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '[{"id":"d6000000-0000-4000-8000-000000000031","order_index":0,"x":0,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000032","order_index":1,"x":1,"y":0,"z":0},{"id":"d6000000-0000-4000-8000-000000000033","order_index":2,"x":1,"y":1,"z":0},{"id":"d6000000-0000-4000-8000-000000000034","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 0, 'd7000000-0000-4000-8000-000000000015'::uuid)$sql$, :'assistant_session'),
  '42501',
  'REGION_ACCESS_DENIED',
  'an assistant cannot advance the manual planning journey'
);

select * from finish();

rollback;
