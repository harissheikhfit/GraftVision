-- AI-PLAN-001 AI-assisted planning proposal ledger tests.
-- Synthetic fixtures only; all changes are rolled back.
-- Execution happens on the owner's MacBook (no Docker in this environment).

begin;

select plan(106);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'ai_planning_proposal', 'proposal table exists');
select has_table('public', 'ai_planning_proposal_item', 'proposal item table exists');
select has_table('public', 'ai_planning_proposal_decision', 'proposal decision table exists');
select has_table('public', 'ai_planning_proposal_import', 'proposal import table exists');
select has_table('public', 'ai_planning_idempotency', 'proposal idempotency table exists');
select has_table('public', 'ai_planning_zone_overlay', 'zone overlay table exists');
select has_table('public', 'ai_planning_feedback', 'feedback table exists');

select has_column('public', 'ai_planning_zone_overlay', 'zone_kind', 'overlay has a zone kind');
select has_column('public', 'ai_planning_zone_overlay', 'color', 'overlay has a color');
select has_column('public', 'ai_planning_zone_overlay', 'boundary_points', 'overlay has boundary points');
select has_column('public', 'ai_planning_zone_overlay', 'source_note', 'overlay has a source note');
select has_column('public', 'ai_planning_feedback', 'field_name', 'feedback has a field name');
select has_column('public', 'ai_planning_feedback', 'ai_value', 'feedback has the AI value');
select has_column('public', 'ai_planning_feedback', 'doctor_value', 'feedback has the doctor value');
select has_column('public', 'ai_planning_feedback', 'decided_by_provider', 'feedback records the deciding provider');

select has_function(
  'graftvision_private', 'assert_ai_planning_doctor_authority', array['uuid', 'uuid'],
  'Doctor authority assertion function exists'
);
select has_function(
  'graftvision_private', 'assert_ai_planning_clinic_member', array['uuid', 'uuid', 'uuid'],
  'clinic member assertion function exists'
);
select has_function(
  'graftvision_private', 'propose_ai_planning',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid', 'text', 'jsonb', 'jsonb', 'jsonb', 'jsonb', 'jsonb', 'uuid'],
  'controlled proposal function exists'
);
select has_function(
  'graftvision_private', 'record_ai_planning_feedback',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid', 'uuid', 'text', 'jsonb', 'jsonb', 'uuid'],
  'controlled feedback function exists'
);
select has_function(
  'graftvision_private', 'supersede_ai_planning_proposal',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid', 'uuid'],
  'controlled supersede function exists'
);
select has_function(
  'graftvision_private', 'decide_ai_planning_proposal',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'jsonb', 'uuid'],
  'controlled decision function exists'
);
select has_function(
  'graftvision_private', 'mark_ai_planning_proposal_imported',
  array['uuid', 'uuid', 'uuid', 'uuid[]', 'uuid[]', 'uuid'],
  'controlled import function exists'
);
select has_function(
  'graftvision_private', 'read_ai_planning_proposal', array['uuid', 'uuid', 'uuid', 'uuid'],
  'controlled proposal read function exists'
);

select col_not_null('public', 'ai_planning_proposal', 'clinic_id', 'proposal is tenant bound');
select col_not_null('public', 'ai_planning_proposal', 'kind', 'proposal kind is required');
select col_not_null('public', 'ai_planning_proposal', 'status', 'proposal status is required');
select col_not_null('public', 'ai_planning_proposal_item', 'display_note', 'item display note is required');
select col_not_null('public', 'ai_planning_proposal_decision', 'decision', 'decision is required');
select col_not_null('public', 'ai_planning_idempotency', 'payload_hash', 'proposal idempotency payload is required');

select policies_are('public', 'ai_planning_proposal', array[]::name[], 'ordinary proposal access is denied');
select policies_are('public', 'ai_planning_proposal_item', array[]::name[], 'ordinary proposal item access is denied');
select policies_are('public', 'ai_planning_proposal_decision', array[]::name[], 'ordinary decision access is denied');
select policies_are('public', 'ai_planning_proposal_import', array[]::name[], 'ordinary import access is denied');
select policies_are('public', 'ai_planning_idempotency', array[]::name[], 'ordinary idempotency access is denied');
select policies_are('public', 'ai_planning_zone_overlay', array[]::name[], 'ordinary overlay access is denied');
select policies_are('public', 'ai_planning_feedback', array[]::name[], 'ordinary feedback access is denied');

select ok(exists(select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname = 'ai_planning_zone_overlay' and c.relrowsecurity), 'overlay RLS is active');
select ok(exists(select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname = 'ai_planning_feedback' and c.relrowsecurity), 'feedback RLS is active');

select ok(
  (select pg_get_functiondef('graftvision_private.propose_ai_planning(uuid,uuid,uuid,uuid,uuid,text,jsonb,jsonb,jsonb,jsonb,jsonb,uuid)'::regprocedure) like '%IDEMPOTENCY_KEY_REUSED%'),
  'proposal rejects reused idempotency keys'
);
select ok(
  (select pg_get_functiondef('graftvision_private.propose_ai_planning(uuid,uuid,uuid,uuid,uuid,text,jsonb,jsonb,jsonb,jsonb,jsonb,uuid)'::regprocedure) like '%AI_PLAN_OVERLAY_COLOR_MISMATCH%'),
  'proposal validates overlay colors against zone kind'
);
select ok(
  (select pg_get_constraintdef(oid) from pg_constraint where conname = 'ai_planning_proposal_status_check') not like '%''approved''%',
  'proposal status check excludes approved (accepted is not an approval)'
);
select ok(
  (select pg_get_constraintdef(oid) from pg_constraint where conname = 'ai_planning_zone_overlay_canonical_color') like '%#2F9E44%',
  'overlay canonical color constraint pins donor green'
);
select ok(
  (select pg_get_constraintdef(oid) from pg_constraint where conname = 'ai_planning_zone_overlay_canonical_color') like '%#1C7ED6%',
  'overlay canonical color constraint pins implantation blue'
);
select ok(
  (select pg_get_constraintdef(oid) from pg_constraint where conname = 'ai_planning_zone_overlay_canonical_color') like '%#F08C00%',
  'overlay canonical color constraint pins hairline amber'
);
select has_trigger('public', 'ai_planning_feedback', 'ai_planning_feedback_append_only', 'feedback is append-only');
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_ai_planning_feedback_append_only()'::regprocedure) like '%AI_PLAN_FEEDBACK_IMMUTABLE%'),
  'feedback updates and deletes are denied'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_ai_planning_feedback(uuid,uuid,uuid,uuid,uuid,uuid,text,jsonb,jsonb,uuid)'::regprocedure) like '%ai_planning.feedback%'),
  'feedback records the feedback audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.supersede_ai_planning_proposal(uuid,uuid,uuid,uuid,uuid,uuid)'::regprocedure) like '%AI_PLAN_NOT_SUPERSEDABLE%'),
  'supersede requires the proposed state'
);
select ok(
  (select pg_get_functiondef('graftvision_private.supersede_ai_planning_proposal(uuid,uuid,uuid,uuid,uuid,uuid)'::regprocedure) like '%ai_planning.supersede%'),
  'supersede writes the supersede audit action'
);
select ok(
  (select obj_description('public.ai_planning_feedback'::regclass)) like '%training-data%only%',
  'feedback table is framed as training-data capture only'
);

select ok(
  (select pg_get_functiondef('graftvision_private.decide_ai_planning_proposal(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%AI_PLAN_NOT_DOCTOR_AUTHORIZED%'),
  'decision asserts Doctor authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.decide_ai_planning_proposal(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%AI_PLAN_NOT_PROPOSED%'),
  'decision requires proposed state'
);
select ok(
  (select pg_get_functiondef('graftvision_private.decide_ai_planning_proposal(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%ai_planning.decide%'),
  'decision writes the decide audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.decide_ai_planning_proposal(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%for update%'),
  'decision locks the proposal row'
);
select ok(
  (select pg_get_functiondef('graftvision_private.decide_ai_planning_proposal(uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%AI_PLAN_REASON_REQUIRED%'),
  'rejection requires a decision reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.mark_ai_planning_proposal_imported(uuid,uuid,uuid,uuid[],uuid[],uuid)'::regprocedure) like '%AI_PLAN_NOT_IMPORTABLE%'),
  'import rejects proposals that are not accepted or modified'
);
select ok(
  (select pg_get_functiondef('graftvision_private.mark_ai_planning_proposal_imported(uuid,uuid,uuid,uuid[],uuid[],uuid)'::regprocedure) like '%ai_planning.import%'),
  'import writes the import audit action'
);
select hasnt_column('public', 'ai_planning_proposal', 'region_code', 'proposal does not copy the region taxonomy');
select hasnt_column('public', 'ai_planning_proposal_item', 'region_code', 'proposal items do not copy the region taxonomy');

-- ---------------------------------------------------------------------------
-- Behavioural fixtures: two clinics, verified Doctors, one non-Doctor member
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('a1000000-0000-4000-8000-000000000001', 'aiplan-a', 'AI Plan Clinic A', 'active'),
  ('a1000000-0000-4000-8000-000000000002', 'aiplan-b', 'AI Plan Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('a2000000-0000-4000-8000-000000000001', 'aiplan-owner-a@example.test', 'active'),
  ('a2000000-0000-4000-8000-000000000002', 'aiplan-admin-a@example.test', 'active'),
  ('a2000000-0000-4000-8000-000000000003', 'aiplan-doctor-a@example.test', 'active'),
  ('a2000000-0000-4000-8000-000000000004', 'aiplan-owner-b@example.test', 'active'),
  ('a2000000-0000-4000-8000-000000000005', 'aiplan-doctor-b@example.test', 'active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('a3000000-0000-4000-8000-000000000001', 'a1000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000001', 'active'),
  ('a3000000-0000-4000-8000-000000000002', 'a1000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000002', 'active'),
  ('a3000000-0000-4000-8000-000000000003', 'a1000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000003', 'active'),
  ('a3000000-0000-4000-8000-000000000004', 'a1000000-0000-4000-8000-000000000002', 'a2000000-0000-4000-8000-000000000004', 'active'),
  ('a3000000-0000-4000-8000-000000000005', 'a1000000-0000-4000-8000-000000000002', 'a2000000-0000-4000-8000-000000000005', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('a3000000-0000-4000-8000-000000000001', 'CLINIC_OWNER'),
  ('a3000000-0000-4000-8000-000000000002', 'CLINIC_ADMIN'),
  ('a3000000-0000-4000-8000-000000000003', 'DOCTOR'),
  ('a3000000-0000-4000-8000-000000000004', 'CLINIC_OWNER'),
  ('a3000000-0000-4000-8000-000000000005', 'DOCTOR');

select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000001', 'clinic',
  'a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000001',
  clock_timestamp() + interval '1 hour', 'aiplan-owner-a', null
) as owner_session \gset

select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000002', 'clinic',
  'a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000002',
  clock_timestamp() + interval '1 hour', 'aiplan-admin-a', null
) as admin_session \gset

select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000003', 'clinic',
  'a1000000-0000-4000-8000-000000000001',
  'a4000000-0000-4000-8000-000000000003',
  clock_timestamp() + interval '1 hour', 'aiplan-doctor-a', null
) as doctor_session \gset

select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000004', 'clinic',
  'a1000000-0000-4000-8000-000000000002',
  'a4000000-0000-4000-8000-000000000004',
  clock_timestamp() + interval '1 hour', 'aiplan-owner-b', null
) as owner_b_session \gset

select graftvision_private.create_application_session(
  'a2000000-0000-4000-8000-000000000005', 'clinic',
  'a1000000-0000-4000-8000-000000000002',
  'a4000000-0000-4000-8000-000000000005',
  clock_timestamp() + interval '1 hour', 'aiplan-doctor-b', null
) as doctor_b_session \gset

-- Verify the two Doctors through their clinic owners.
select graftvision_private.set_test_tenant_context(
  'a2000000-0000-4000-8000-000000000001',
  'a1000000-0000-4000-8000-000000000001'
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', 'a2000000-0000-4000-8000-000000000003',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_session', 'a2000000-0000-4000-8000-000000000003',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-AIPLAN-001', null
);

select graftvision_private.set_test_tenant_context(
  'a2000000-0000-4000-8000-000000000004',
  'a1000000-0000-4000-8000-000000000002'
);

select graftvision_private.transition_doctor_verification(
  :'owner_b_session', 'a2000000-0000-4000-8000-000000000005',
  'pending', 'INITIAL_REVIEW',
  null, null, null, null, null
);

select graftvision_private.transition_doctor_verification(
  :'owner_b_session', 'a2000000-0000-4000-8000-000000000005',
  'verified', 'VERIFICATION_APPROVED',
  clock_timestamp() + interval '30 days',
  'professional_registration', 'Synthetic Medical Council', 'SYN-AIPLAN-002', null
);

-- Patient and consultation fixtures for the proposal context.
select set_config('graftvision.patient_controlled', 'on', true);

insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('a5000000-0000-4000-8000-000000000001', 'a1000000-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', 'a2000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000001');

select set_config('graftvision.consultation_controlled', 'on', true);

insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('a6000000-0000-4000-8000-000000000001', 'a1000000-0000-4000-8000-000000000001', 'a5000000-0000-4000-8000-000000000001', 'in_progress', 'a2000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000001', 1);

select set_config('graftvision.consultation_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Propose, decide, import happy path
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context(
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001'
);

select * from graftvision_private.propose_ai_planning(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  'a6000000-0000-4000-8000-000000000001',
  'a5000000-0000-4000-8000-000000000001',
  'graft_estimate',
  '{"method":"FUE","method_yield":0.9,"coverage_factor":1.0,"uncertainty":0.1}'::jsonb,
  '{"pipeline":"graftvision-ai-planning","pipeline_version":"v1-prototype","formula":"graft_estimator","formula_version":"v1-prototype","adapter":"synthetic","adapter_version":"v1","model_name":null,"model_version":null,"artifact_checksum":null,"input_contract":"ai-planning-v1","generated_at":"2026-09-28T00:00:00Z"}'::jsonb,
  '{"region_version_ids":[]}'::jsonb,
  '[{"item_kind":"region_range","label":"Total graft estimate","value_min":1800,"value_max":2200,"unit_code":"graft_count","display_note":"AI suggestion — provisional, doctor review required"},{"item_kind":"region_range","label":"Frontal zone estimate","value_min":900,"value_max":1100,"unit_code":"graft_count","display_note":"AI suggestion — provisional, doctor review required"}]'::jsonb,
  '[]'::jsonb,
  'a7000000-0000-4000-8000-000000000001'
) as proposal \\gset p1_

select is(:'p1_proposal_status', 'proposed', 'proposal is created with proposed status');
select is(:'p1_is_new', true, 'proposal creation reports is_new');

select is(
  (select count(*)::bigint from public.ai_planning_proposal_item where proposal_id = :'p1_proposal_id'),
  2::bigint,
  'proposal items are stored'
);

select is(
  (select assumptions from public.ai_planning_proposal where id = :'p1_proposal_id'),
  '{"method":"FUE","method_yield":0.9,"coverage_factor":1.0,"uncertainty":0.1}'::jsonb,
  'proposal assumptions are stored verbatim'
);

-- Idempotent replay returns the recorded proposal.
select * from graftvision_private.propose_ai_planning(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  'a6000000-0000-4000-8000-000000000001',
  'a5000000-0000-4000-8000-000000000001',
  'graft_estimate',
  '{"method":"FUE","method_yield":0.9,"coverage_factor":1.0,"uncertainty":0.1}'::jsonb,
  '{"pipeline":"graftvision-ai-planning","pipeline_version":"v1-prototype","formula":"graft_estimator","formula_version":"v1-prototype","adapter":"synthetic","adapter_version":"v1","model_name":null,"model_version":null,"artifact_checksum":null,"input_contract":"ai-planning-v1","generated_at":"2026-09-28T00:00:00Z"}'::jsonb,
  '{"region_version_ids":[]}'::jsonb,
  '[{"item_kind":"region_range","label":"Total graft estimate","value_min":1800,"value_max":2200,"unit_code":"graft_count","display_note":"AI suggestion — provisional, doctor review required"},{"item_kind":"region_range","label":"Frontal zone estimate","value_min":900,"value_max":1100,"unit_code":"graft_count","display_note":"AI suggestion — provisional, doctor review required"}]'::jsonb,
  '[]'::jsonb,
  'a7000000-0000-4000-8000-000000000001'
) as replay \\gset replay_

select is(:'replay_proposal_id', :'p1_proposal_id', 'idempotent replay returns the same proposal');
select is(:'replay_is_new', false, 'idempotent replay reports is_new false');

-- Changed payload on a reused key is rejected.
select throws_like(
  format($sql$select graftvision_private.propose_ai_planning(%L::uuid, 'a2000000-0000-4000-8000-000000000003', 'a1000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-000000000001', 'a5000000-0000-4000-8000-000000000001', 'donor_assessment', '{}'::jsonb, '{}'::jsonb, '{}'::jsonb, '[{"item_kind":"region_range","label":"Donor capacity","value_min":1000,"value_max":1500,"unit_code":"graft_count","display_note":"note"}]'::jsonb, '[]'::jsonb, 'a7000000-0000-4000-8000-000000000001')$sql$, :'doctor_session'),
  '%IDEMPOTENCY_KEY_REUSED%', 'changed replay payload is rejected'
);

-- A non-Doctor clinic member cannot record a decision.
select throws_like(
  format($sql$select graftvision_private.decide_ai_planning_proposal(%L::uuid, 'a1000000-0000-4000-8000-000000000001', %L::uuid, 'accepted', 'Looks good.', null, 'a7000000-0000-4000-8000-000000000002')$sql$, :'admin_session', :'p1_proposal_id'),
  '%AI_PLAN_NOT_DOCTOR_AUTHORIZED%', 'non-Doctor decision is denied'
);

-- Rejection without a reason is denied.
select throws_like(
  format($sql$select graftvision_private.decide_ai_planning_proposal(%L::uuid, 'a1000000-0000-4000-8000-000000000001', %L::uuid, 'rejected', null, null, 'a7000000-0000-4000-8000-000000000003')$sql$, :'doctor_session', :'p1_proposal_id'),
  '%AI_PLAN_REASON_REQUIRED%', 'rejection without a reason is denied'
);

-- The Doctor accepts the proposal.
select * from graftvision_private.decide_ai_planning_proposal(
  :'doctor_session',
  'a1000000-0000-4000-8000-000000000001',
  :'p1_proposal_id',
  'accepted',
  'Ranges look conservative and reasonable.',
  null,
  'a7000000-0000-4000-8000-000000000004'
) as decision \\gset d1_

select is(:'d1_proposal_status', 'accepted', 'decision moves the proposal to accepted');
select is(:'d1_is_new', true, 'decision reports is_new');

select is(
  (select decided_by_provider from public.ai_planning_proposal_decision where proposal_id = :'p1_proposal_id'),
  'a2000000-0000-4000-8000-000000000003',
  'the deciding doctor is recorded'
);

-- A second decision on the same proposal is denied.
select throws_like(
  format($sql$select graftvision_private.decide_ai_planning_proposal(%L::uuid, 'a1000000-0000-4000-8000-000000000001', %L::uuid, 'rejected', 'Changed my mind.', null, 'a7000000-0000-4000-8000-000000000005')$sql$, :'doctor_session', :'p1_proposal_id'),
  '%AI_PLAN_NOT_PROPOSED%', 'a second decision on the same proposal is denied'
);

-- A foreign clinic Doctor cannot decide on this clinic's proposal.
select throws_like(
  format($sql$select graftvision_private.decide_ai_planning_proposal(%L::uuid, 'a1000000-0000-4000-8000-000000000001', %L::uuid, 'accepted', 'Foreign review.', null, 'a7000000-0000-4000-8000-000000000006')$sql$, :'doctor_b_session', :'p1_proposal_id'),
  '%AI_PLAN_NOT_DOCTOR_AUTHORIZED%', 'foreign-clinic decision is denied'
);

-- Import links the proposal to its created clinical versions.
select * from graftvision_private.mark_ai_planning_proposal_imported(
  :'doctor_session',
  'a1000000-0000-4000-8000-000000000001',
  :'p1_proposal_id',
  '{b1000000-0000-4000-8000-000000000001,b1000000-0000-4000-8000-000000000002}'::uuid[],
  '{}'::uuid[],
  'a7000000-0000-4000-8000-000000000007'
) as import \\gset i1_

select is(:'i1_proposal_status', 'imported', 'import moves the proposal to imported');
select is(:'i1_is_new', true, 'import reports is_new');

select is(
  (select imported_measurement_version_ids from public.ai_planning_proposal_import where proposal_id = :'p1_proposal_id'),
  '{b1000000-0000-4000-8000-000000000001,b1000000-0000-4000-8000-000000000002}'::uuid[],
  'import records the created measurement version ids'
);

-- Proposal lifecycle is audited.
select ok(
  exists(
    select 1 from public.audit_event
    where action = 'ai_planning.propose'
      and resource_id = :'p1_proposal_id'
      and outcome = 'success'
  ),
  'proposal creation is audited'
);
select ok(
  exists(
    select 1 from public.audit_event
    where action = 'ai_planning.decide'
      and resource_id = :'p1_proposal_id'
      and outcome = 'success'
  ),
  'proposal decision is audited'
);
select ok(
  exists(
    select 1 from public.audit_event
    where action = 'ai_planning.import'
      and resource_id = :'p1_proposal_id'
      and outcome = 'success'
  ),
  'proposal import is audited'
);

-- ---------------------------------------------------------------------------
-- Rejected proposals are terminal and can never import
-- ---------------------------------------------------------------------------

select * from graftvision_private.propose_ai_planning(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  'a6000000-0000-4000-8000-000000000001',
  'a5000000-0000-4000-8000-000000000001',
  'donor_assessment',
  '{"safety_factor":0.8,"uncertainty":0.15}'::jsonb,
  '{"pipeline":"graftvision-ai-planning","pipeline_version":"v1-prototype","formula":"donor_assessment","formula_version":"v1-prototype","adapter":"synthetic","adapter_version":"v1","model_name":null,"model_version":null,"artifact_checksum":null,"input_contract":"ai-planning-v1","generated_at":"2026-09-28T00:00:00Z"}'::jsonb,
  '{}'::jsonb,
  '[{"item_kind":"zone_capacity","label":"Donor capacity","value_min":1200,"value_max":1600,"unit_code":"graft_count","display_note":"AI suggestion — provisional, doctor review required"}]'::jsonb,
  '[]'::jsonb,
  'a7000000-0000-4000-8000-000000000008'
) as proposal \\gset p2_

select is(:'p2_proposal_status', 'proposed', 'second proposal is created as proposed');

select * from graftvision_private.decide_ai_planning_proposal(
  :'doctor_session',
  'a1000000-0000-4000-8000-000000000001',
  :'p2_proposal_id',
  'rejected',
  'Donor miniaturization data is missing; do not use.',
  null,
  'a7000000-0000-4000-8000-000000000009'
) as decision \\gset d2_

select is(:'d2_proposal_status', 'rejected', 'doctor rejects the second proposal');

select throws_like(
  format($sql$select graftvision_private.mark_ai_planning_proposal_imported(%L::uuid, 'a1000000-0000-4000-8000-000000000001', %L::uuid, '{}'::uuid[], '{}'::uuid[], 'a7000000-0000-4000-8000-000000000010')$sql$, :'doctor_session', :'p2_proposal_id'),
  '%AI_PLAN_NOT_IMPORTABLE%', 'a rejected proposal cannot import'
);

-- Import replay is idempotent.
select * from graftvision_private.mark_ai_planning_proposal_imported(
  :'doctor_session',
  'a1000000-0000-4000-8000-000000000001',
  :'p1_proposal_id',
  '{b1000000-0000-4000-8000-000000000001,b1000000-0000-4000-8000-000000000002}'::uuid[],
  '{}'::uuid[],
  'a7000000-0000-4000-8000-000000000007'
) as import_replay \\gset ireplay_

select is(:'ireplay_proposal_status', 'imported', 'import replay returns the imported proposal');
select is(:'ireplay_is_new', false, 'import replay reports is_new false');

-- ---------------------------------------------------------------------------
-- Zone overlays: canonical colors, mismatch rejection, read envelope
-- ---------------------------------------------------------------------------

select * from graftvision_private.propose_ai_planning(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  'a6000000-0000-4000-8000-000000000001',
  'a5000000-0000-4000-8000-000000000001',
  'hairline_suggestion',
  '{"age":38,"method":"FUE"}'::jsonb,
  '{"pipeline":"graftvision-ai-planning","pipeline_version":"v1-prototype","formula":"hairline_suggestor","formula_version":"v1-prototype","adapter":"synthetic","adapter_version":"v1","model_name":null,"model_version":null,"artifact_checksum":null,"input_contract":"ai-planning-v1","generated_at":"2026-09-28T00:00:00Z"}'::jsonb,
  '{}'::jsonb,
  '[{"item_kind":"hairline_variant","label":"Balanced variant","display_note":"AI suggestion — provisional, doctor review required"}]'::jsonb,
  '[{"zone_kind":"donor_area","label":"Donor safe zone","boundary_points":[{"x":0.1,"y":0.2,"z":0.0},{"x":0.4,"y":0.2,"z":0.0},{"x":0.4,"y":0.5,"z":0.0},{"x":0.1,"y":0.5,"z":0.0}],"source_note":"donor assessment v1-prototype"},{"zone_kind":"implantation_area","label":"Frontal implantation","boundary_points":[{"x":0.4,"y":0.6,"z":0.0},{"x":0.6,"y":0.6,"z":0.0},{"x":0.6,"y":0.8,"z":0.0},{"x":0.4,"y":0.8,"z":0.0}],"source_note":"graft estimator v1-prototype"},{"zone_kind":"front_hairline","label":"Hairline balanced","boundary_points":[{"x":0.35,"y":0.75,"z":0.0},{"x":0.5,"y":0.72,"z":0.0},{"x":0.65,"y":0.75,"z":0.0},{"x":0.5,"y":0.78,"z":0.0}],"source_note":"hairline suggestor v1-prototype"}]'::jsonb,
  'a7000000-0000-4000-8000-000000000011'
) as proposal \\gset p3_

select is(:'p3_proposal_status', 'proposed', 'overlay proposal is created as proposed');

select is(
  (select color from public.ai_planning_zone_overlay where proposal_id = :'p3_proposal_id' and zone_kind = 'donor_area'),
  '#2F9E44',
  'donor overlay carries the canonical green'
);
select is(
  (select color from public.ai_planning_zone_overlay where proposal_id = :'p3_proposal_id' and zone_kind = 'implantation_area'),
  '#1C7ED6',
  'implantation overlay carries the canonical blue'
);
select is(
  (select color from public.ai_planning_zone_overlay where proposal_id = :'p3_proposal_id' and zone_kind = 'front_hairline'),
  '#F08C00',
  'hairline overlay carries the canonical amber'
);

select is(
  jsonb_array_length(
    (
      select graftvision_private.read_ai_planning_proposal(
        :'doctor_session',
        'a2000000-0000-4000-8000-000000000003',
        'a1000000-0000-4000-8000-000000000001',
        :'p3_proposal_id'
      )
    ) -> 'overlays'
  ),
  3,
  'proposal read returns the zone overlays'
);

-- A client-supplied color that does not match the canonical zone color is rejected.
select throws_like(
  format($sql$select graftvision_private.propose_ai_planning(%L::uuid, 'a2000000-0000-4000-8000-000000000003', 'a1000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-000000000001', 'a5000000-0000-4000-8000-000000000001', 'hairline_suggestion', '{}'::jsonb, '{}'::jsonb, '{}'::jsonb, '[]'::jsonb, '[{\"zone_kind\":\"donor_area\",\"label\":\"Donor\",\"color\":\"#FF0000\",\"boundary_points\":[{\"x\":0.1,\"y\":0.2,\"z\":0.0},{\"x\":0.4,\"y\":0.2,\"z\":0.0},{\"x\":0.4,\"y\":0.5,\"z\":0.0}],\"source_note\":\"test\"}]'::jsonb, 'a7000000-0000-4000-8000-000000000012')$sql$, :'doctor_session'),
  '%AI_PLAN_OVERLAY_COLOR_MISMATCH%', 'overlay color mismatch is rejected'
);

-- ---------------------------------------------------------------------------
-- Feedback: append-only training-data capture with tenant isolation
-- ---------------------------------------------------------------------------

select * from graftvision_private.record_ai_planning_feedback(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  'a6000000-0000-4000-8000-000000000001',
  :'p3_proposal_id',
  null,
  'graft_range_max',
  '2200'::jsonb,
  '1900'::jsonb,
  'a7000000-0000-4000-8000-000000000013'
) as feedback \\gset f1_

select is(:'f1_is_new', true, 'feedback is recorded');
select ok(
  exists(select 1 from public.ai_planning_feedback where id = :'f1_feedback_id' and field_name = 'graft_range_max'),
  'feedback row exists'
);

select * from graftvision_private.record_ai_planning_feedback(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  'a6000000-0000-4000-8000-000000000001',
  :'p3_proposal_id',
  null,
  'graft_range_max',
  '2200'::jsonb,
  '1900'::jsonb,
  'a7000000-0000-4000-8000-000000000013'
) as feedback_replay \\gset freplay_

select is(:'freplay_feedback_id', :'f1_feedback_id', 'feedback replay returns the same row');
select is(:'freplay_is_new', false, 'feedback replay reports is_new false');

-- A member of another clinic cannot record feedback on this clinic's proposal.
select throws_like(
  format($sql$select graftvision_private.record_ai_planning_feedback(%L::uuid, 'a2000000-0000-4000-8000-000000000006', 'a1000000-0000-4000-8000-000000000001', 'a6000000-0000-4000-8000-000000000001', %L::uuid, null, 'graft_range_max', '2200'::jsonb, '1900'::jsonb, 'a7000000-0000-4000-8000-000000000014')$sql$, :'doctor_b_session', :'p3_proposal_id'),
  '%AI_PLAN_MEMBER_DENIED%', 'feedback is tenant isolated'
);

-- Updates and deletes are denied even inside a controlled session.
select set_config('graftvision.scan_controlled', 'on', true);

select throws_like(
  format($sql$update public.ai_planning_feedback set field_name = 'mutated' where id = %L::uuid$sql$, :'f1_feedback_id'),
  '%AI_PLAN_FEEDBACK_IMMUTABLE%', 'feedback updates are denied'
);
select throws_like(
  format($sql$delete from public.ai_planning_feedback where id = %L::uuid$sql$, :'f1_feedback_id'),
  '%AI_PLAN_FEEDBACK_IMMUTABLE%', 'feedback deletes are denied'
);

select set_config('graftvision.scan_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Supersede: proposed -> superseded with history preserved
-- ---------------------------------------------------------------------------

select * from graftvision_private.propose_ai_planning(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  'a6000000-0000-4000-8000-000000000001',
  'a5000000-0000-4000-8000-000000000001',
  'hairline_suggestion',
  '{"manual_edit":true}'::jsonb,
  '{"pipeline":"graftvision-ai-planning","pipeline_version":"v1-prototype","formula":"hairline_suggestor","formula_version":"v1-prototype","adapter":"synthetic","adapter_version":"v1","model_name":null,"model_version":null,"artifact_checksum":null,"input_contract":"ai-planning-v1","generated_at":"2026-09-28T00:00:00Z"}'::jsonb,
  '{}'::jsonb,
  '[]'::jsonb,
  '[{"item_kind":"hairline_variant","label":"Edited balanced variant","display_note":"AI suggestion — provisional, doctor review required"}]'::jsonb,
  'a7000000-0000-4000-8000-000000000015'
) as proposal \\gset p4_

select * from graftvision_private.supersede_ai_planning_proposal(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  :'p3_proposal_id',
  :'p4_proposal_id',
  'a7000000-0000-4000-8000-000000000016'
) as supersede \\gset s1_

select is(:'s1_proposal_status', 'superseded', 'supersede moves the proposal to superseded');
select is(:'s1_is_new', true, 'supersede reports is_new true');
select is(
  (select status from public.ai_planning_proposal where id = :'p3_proposal_id'),
  'superseded',
  'old proposal row is superseded'
);
select is(
  (select superseded_by_proposal_id from public.ai_planning_proposal where id = :'p3_proposal_id'),
  :'p4_proposal_id',
  'superseding proposal is recorded'
);
select ok(
  exists(
    select 1 from public.audit_event
    where action = 'ai_planning.supersede'
      and resource_id = :'p3_proposal_id'
      and outcome = 'success'
  ),
  'supersede is audited'
);

-- A superseded proposal cannot be superseded again.
select throws_like(
  format($sql$select graftvision_private.supersede_ai_planning_proposal(%L::uuid, 'a2000000-0000-4000-8000-000000000003', 'a1000000-0000-4000-8000-000000000001', %L::uuid, %L::uuid, 'a7000000-0000-4000-8000-000000000017')$sql$, :'doctor_session', :'p3_proposal_id', :'p4_proposal_id'),
  '%AI_PLAN_NOT_SUPERSEDABLE%', 'double supersede is denied'
);

-- An accepted (non-proposed) proposal cannot be superseded.
select throws_like(
  format($sql$select graftvision_private.supersede_ai_planning_proposal(%L::uuid, 'a2000000-0000-4000-8000-000000000003', 'a1000000-0000-4000-8000-000000000001', %L::uuid, %L::uuid, 'a7000000-0000-4000-8000-000000000018')$sql$, :'doctor_session', :'p1_proposal_id', :'p4_proposal_id'),
  '%AI_PLAN_NOT_SUPERSEDABLE%', 'supersede of a non-proposed proposal is denied'
);

-- Supersede replay is idempotent.
select * from graftvision_private.supersede_ai_planning_proposal(
  :'doctor_session',
  'a2000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000001',
  :'p3_proposal_id',
  :'p4_proposal_id',
  'a7000000-0000-4000-8000-000000000016'
) as supersede_replay \\gset srep_

select is(:'srep_proposal_id', :'p3_proposal_id', 'supersede replay returns the same proposal');
select is(:'srep_is_new', false, 'supersede replay reports is_new false');

rollback;
