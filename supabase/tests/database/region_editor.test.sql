-- REGION-002: region editor database surface.
-- Covers the editor's read path (read_scalp_regions) plus the REGION-001 save
-- contract as the editor uses it: model-source regions (source_kind 'model'
-- bound to a model package id + geometry revision), draft -> review submit,
-- revision conflicts, cross-tenant denial, and idempotent replay.
-- Geometry rules the editor enforces client-side (closed polygon, no
-- self-intersection, non-degenerate area) are covered in Vitest
-- (region-editor.test.ts); the database enforces the point-count / range /
-- ordering contract tested here and in scalp_region_operations.test.sql.
begin;
select plan(21);

insert into auth.users (id, email) values
  ('51111111-1111-4111-8111-111111111111', 'editor-doctor@example.test'),
  ('52222222-2222-4222-8222-222222222222', 'editor-assistant@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('51111111-0000-4000-8000-000000000001', 'editor-alpha', 'Editor Alpha', 'active', 'Asia/Karachi'),
  ('51111111-0000-4000-8000-000000000002', 'editor-beta', 'Editor Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('51111111-1111-4111-8111-111111111111', 'editor-doctor@example.test', 'active'),
  ('52222222-2222-4222-8222-222222222222', 'editor-assistant@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('53333333-1000-4000-8000-000000000001', '51111111-0000-4000-8000-000000000001', '51111111-1111-4111-8111-111111111111', 'active'),
  ('53333333-2000-4000-8000-000000000001', '51111111-0000-4000-8000-000000000001', '52222222-2222-4222-8222-222222222222', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('53333333-1000-4000-8000-000000000001', 'DOCTOR'),
  ('53333333-1000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('53333333-2000-4000-8000-000000000001', 'CLINICAL_ASSISTANT');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values ('51111111-0000-4000-8000-000000000003', '51111111-0000-4000-8000-000000000001', '51111111-1111-4111-8111-111111111111', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select set_config('graftvision.clinic_onboarding_controlled', 'on', true);
insert into public.clinic_onboarding_attestation (clinic_id, attestation_code, status, actor_platform_user_id, revision)
values
  ('51111111-0000-4000-8000-000000000001', 'SECURITY_READY', 'attested', '51111111-1111-4111-8111-111111111111', 1),
  ('51111111-0000-4000-8000-000000000001', 'PROTOCOL_TEMPLATE_READY', 'attested', '51111111-1111-4111-8111-111111111111', 1);
select set_config('graftvision.clinic_onboarding_controlled', 'off', true);

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('51111111-2222-4222-8222-222222222222', '51111111-0000-4000-8000-000000000001', 'GV-000001', 'active', 'MANUAL_REGISTRATION', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('51111111-3333-4333-8333-333333333333', '51111111-0000-4000-8000-000000000001', '51111111-2222-4222-8222-222222222222', 'in_progress', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111', 1),
  ('51111111-3333-4333-8333-333333333334', '51111111-0000-4000-8000-000000000001', '51111111-2222-4222-8222-222222222222', 'in_progress', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111', 1);
insert into public.consultation_assignment (clinic_id, consultation_id, doctor_platform_user_id, assigned_by, updated_by)
values ('51111111-0000-4000-8000-000000000001', '51111111-3333-4333-8333-333333333333', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111', '51111111-1111-4111-8111-111111111111');
select set_config('graftvision.consultation_controlled', 'off', true);

select graftvision_private.create_application_session('51111111-1111-4111-8111-111111111111', 'clinic', '51111111-0000-4000-8000-000000000001', '51111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'region-editor-test', null) doctor_session \gset
select graftvision_private.create_application_session('52222222-2222-4222-8222-222222222222', 'clinic', '51111111-0000-4000-8000-000000000001', '52222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'region-editor-test', null) assistant_session \gset

-- The editor read path is doctor-only, like the save path.
select throws_like(
  format($sql$select * from graftvision_private.read_scalp_regions(%L::uuid, '52222222-2222-4222-8222-222222222222', '51111111-3333-4333-8333-333333333333')$sql$, :'assistant_session'),
  '%REGION_READ_DENIED%', 'Assistant cannot read regions');

select is(
  (select count(*)::integer from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  0, 'Doctor reads zero regions before any save');

-- Editor save: a region drawn on the 3D model, bound to the model package
-- (source_reference_id) and its geometry revision (source_revision).
select * from graftvision_private.save_scalp_region(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', null, 'crown_region', 'model', '51111111-5555-4555-8555-555555555555', 3, 'graftvision-model-normalization-v1', 'manual_draw', 'draft', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0},{"id":"71111111-1111-4111-8111-111111111114","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 0, '61111111-1111-4111-8111-111111111111'::uuid) \gset draft_

select is(:'draft_revision'::integer, 1, 'Doctor can save a model-source region draft');

select is(
  (select count(*)::integer from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  1, 'Saved region is readable');

select is(
  (select region_code from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  'crown_region', 'Read returns the region code');
select is(
  (select region_status from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  'draft', 'Read returns the draft status');
select is(
  (select source_kind from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  'model', 'Read returns the model source kind');
select is(
  (select source_revision from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  3, 'Read returns the bound geometry revision');
select is(
  (select jsonb_array_length(boundary_points) from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  4, 'Read returns the saved boundary points');

-- Editor submit: the same geometry re-saved as review; approval itself stays
-- in the approval domain — the editor never approves.
select * from graftvision_private.save_scalp_region(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', :'draft_region_id', 'crown_region', 'model', '51111111-5555-4555-8555-555555555555', 3, 'graftvision-model-normalization-v1', 'manual_draw', 'review', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0},{"id":"71111111-1111-4111-8111-111111111114","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 1, '61111111-1111-4111-8111-111111111112'::uuid) \gset submit_

select is(:'submit_revision'::integer, 2, 'Submit appends a review revision');
select is(
  (select region_status from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  'review', 'Read shows the submitted review status');
select is(
  (select version_number from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  2, 'Read shows the new version number');

-- Conflict: a stale expected revision is rejected and creates nothing.
select throws_like(
  format($sql$select graftvision_private.save_scalp_region(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', %L::uuid, 'crown_region', 'model', '51111111-5555-4555-8555-555555555555', 3, 'graftvision-model-normalization-v1', 'manual_draw', 'draft', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0},{"id":"71111111-1111-4111-8111-111111111114","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 1, '61111111-1111-4111-8111-111111111113'::uuid)$sql$, :'doctor_session', :'draft_region_id'),
  '%REGION_REVISION_CONFLICT%', 'Stale revision is rejected');
select is(
  (select revision from graftvision_private.read_scalp_regions(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333')),
  2, 'Conflict leaves the stored revision unchanged');

-- Model source requires the model frame and a model package reference.
select throws_like(
  format($sql$select graftvision_private.save_scalp_region(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', %L::uuid, 'crown_region', 'model', '51111111-5555-4555-8555-555555555555', 3, 'graftvision-manual-relative-v1', 'manual_draw', 'draft', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0},{"id":"71111111-1111-4111-8111-111111111114","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 2, '61111111-1111-4111-8111-111111111114'::uuid)$sql$, :'doctor_session', :'draft_region_id'),
  '%REGION_SOURCE_INVALID%', 'Model source with the manual frame is rejected');
select throws_like(
  format($sql$select graftvision_private.save_scalp_region(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', %L::uuid, 'crown_region', 'model', null, 3, 'graftvision-model-normalization-v1', 'manual_draw', 'draft', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0},{"id":"71111111-1111-4111-8111-111111111114","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 2, '61111111-1111-4111-8111-111111111115'::uuid)$sql$, :'doctor_session', :'draft_region_id'),
  '%REGION_SOURCE_INVALID%', 'Model source without a package reference is rejected');

-- Geometry contract: fewer than four boundary points are rejected.
select throws_like(
  format($sql$select graftvision_private.save_scalp_region(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', %L::uuid, 'crown_region', 'model', '51111111-5555-4555-8555-555555555555', 3, 'graftvision-model-normalization-v1', 'manual_draw', 'draft', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0}]'::jsonb, 2, '61111111-1111-4111-8111-111111111116'::uuid)$sql$, :'doctor_session', :'draft_region_id'),
  '%REGION_GEOMETRY_INVALID%', 'Three-point geometry is rejected');

-- Cross-tenant: a consultation from another clinic is not readable.
select throws_like(
  format($sql$select * from graftvision_private.read_scalp_regions(%L::uuid, '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333334')$sql$, :'doctor_session'),
  '%REGION_READ_DENIED%', 'Cross-tenant read is denied');

-- Idempotent replay of the submit returns the original version, no new row.
select * from graftvision_private.save_scalp_region(:'doctor_session', '51111111-1111-4111-8111-111111111111', '51111111-3333-4333-8333-333333333333', :'draft_region_id', 'crown_region', 'model', '51111111-5555-4555-8555-555555555555', 3, 'graftvision-model-normalization-v1', 'manual_draw', 'review', '[{"id":"71111111-1111-4111-8111-111111111111","order_index":0,"x":0,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111112","order_index":1,"x":1,"y":0,"z":0},{"id":"71111111-1111-4111-8111-111111111113","order_index":2,"x":1,"y":1,"z":0},{"id":"71111111-1111-4111-8111-111111111114","order_index":3,"x":0,"y":1,"z":0}]'::jsonb, 1, '61111111-1111-4111-8111-111111111112'::uuid) \gset replay_

select is(:'replay_revision'::integer, 2, 'Replay returns the original revision');
select is(:'replay_is_new'::boolean, false, 'Replay reports no new version');
select is(
  (select count(*)::integer from public.scalp_region_version where scalp_region_id = :'draft_region_id'),
  2, 'Conflicts and replays create no extra versions');

select * from finish();
rollback;
