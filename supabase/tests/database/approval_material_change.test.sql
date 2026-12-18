-- APPROVAL-004 material-change detection, reapproval pointers, and the central
-- versioned clinical-rule registry (condition C2). Synthetic fixtures only;
-- all changes are rolled back.

begin;

select plan(61);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'clinical_rule', 'clinical rule registry table exists');
select has_table('public', 'material_change_event', 'material change event table exists');
select has_table('public', 'invalidation_override', 'invalidation override table exists');
select has_table('public', 'approval_pointer', 'approval pointer table exists');
select has_table('public', 'material_change_idempotency', 'material change idempotency table exists');

select has_function(
  'graftvision_private', 'register_clinical_rule',
  array['uuid', 'uuid', 'text', 'jsonb', 'uuid'],
  'clinical rule registration function exists'
);
select has_function(
  'graftvision_private', 'retire_clinical_rule',
  array['uuid', 'uuid', 'text', 'uuid'],
  'clinical rule retirement function exists'
);
select has_function(
  'graftvision_private', 'evaluate_material_change',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid', 'uuid', 'uuid', 'integer', 'integer', 'text[]', 'uuid'],
  'material change evaluation function exists'
);
select has_function(
  'graftvision_private', 'override_material_change',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'invalidation override function exists'
);
select has_function(
  'graftvision_private', 'note_approval_decision',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid', 'uuid', 'text', 'uuid'],
  'approval decision pointer function exists'
);
select has_function(
  'graftvision_private', 'version_requires_reapproval',
  array['uuid', 'uuid'],
  'reapproval predicate exists'
);
select has_function(
  'graftvision_private', 'read_material_change_state',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'material change read model exists'
);

select col_not_null('public', 'clinical_rule', 'rule_key', 'rule key is required');
select col_not_null('public', 'material_change_event', 'material_fields', 'material fields are required');
select col_not_null('public', 'invalidation_override', 'override_reason', 'override reason is required');

select policies_are('public', 'clinical_rule', array[]::name[], 'ordinary clinical rule access is denied');
select policies_are('public', 'material_change_event', array[]::name[], 'ordinary material change event access is denied');
select policies_are('public', 'invalidation_override', array[]::name[], 'ordinary invalidation override access is denied');
select policies_are('public', 'approval_pointer', array[]::name[], 'ordinary approval pointer access is denied');
select policies_are('public', 'material_change_idempotency', array[]::name[], 'ordinary material change idempotency access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.register_clinical_rule(uuid,uuid,text,jsonb,uuid)'::regprocedure) like '%CLINICAL_RULE_NOT_AUTHORIZED%'),
  'rule registration asserts platform-owner authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.override_material_change(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%INVALIDATION_OVERRIDE_REASON_REQUIRED%'),
  'invalidation override requires a clinical reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.evaluate_material_change(uuid,uuid,uuid,text,uuid,uuid,uuid,integer,integer,text[],uuid)'::regprocedure) like '%approval.material_change_detected%'),
  'evaluation writes the material change audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.override_material_change(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%approval.invalidation_overridden%'),
  'override writes the invalidation override audit action'
);

-- ---------------------------------------------------------------------------
-- Behavioural fixtures: two clinics, platform owner, verified Doctors, assistant
-- ---------------------------------------------------------------------------

insert into public.clinic (id, clinic_code, display_name, status) values
  ('91111111-0000-4000-8000-000000000001', 'approval-mc-a', 'Approval MC Clinic A', 'active'),
  ('91111111-0000-4000-8000-000000000002', 'approval-mc-b', 'Approval MC Clinic B', 'active');

insert into public.platform_user (id, external_identity_id, status) values
  ('91111111-1111-4111-8111-111111111111', 'approval-mc-owner@example.test', 'active'),
  ('92222222-2222-4222-8222-222222222222', 'approval-mc-doctor-a@example.test', 'active'),
  ('93333333-3333-4333-8333-333333333333', 'approval-mc-assistant-a@example.test', 'active'),
  ('94444444-4444-4444-8444-444444444444', 'approval-mc-doctor-b@example.test', 'active');

insert into public.platform_user_role (platform_user_id, role_code) values
  ('91111111-1111-4111-8111-111111111111', 'PLATFORM_OWNER');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('95555555-0000-4000-8000-000000000001', '91111111-0000-4000-8000-000000000001', '92222222-2222-4222-8222-222222222222', 'active'),
  ('95555555-0000-4000-8000-000000000002', '91111111-0000-4000-8000-000000000001', '93333333-3333-4333-8333-333333333333', 'active'),
  ('95555555-0000-4000-8000-000000000003', '91111111-0000-4000-8000-000000000002', '94444444-4444-4444-8444-444444444444', 'active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('95555555-0000-4000-8000-000000000001', 'DOCTOR'),
  ('95555555-0000-4000-8000-000000000002', 'CLINICAL_ASSISTANT'),
  ('95555555-0000-4000-8000-000000000003', 'DOCTOR');

select set_config('graftvision.doctor_verification_transition', 'allowed', true);
insert into public.doctor_verification (id, clinic_id, platform_user_id, status, verified_at, expires_at)
values
  ('91111111-0000-4000-8000-000000000003', '91111111-0000-4000-8000-000000000001', '92222222-2222-4222-8222-222222222222', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year'),
  ('91111111-0000-4000-8000-000000000004', '91111111-0000-4000-8000-000000000002', '94444444-4444-4444-8444-444444444444', 'verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition', 'denied', true);

select graftvision_private.create_application_session(
  '91111111-1111-4111-8111-111111111111', 'platform', null,
  '91111111-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'mc-platform', null
) as platform_session \gset
select graftvision_private.create_application_session(
  '92222222-2222-4222-8222-222222222222', 'clinic', '91111111-0000-4000-8000-000000000001',
  '92222222-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'mc-doctor-a', null
) as doctor_session \gset
select graftvision_private.create_application_session(
  '93333333-3333-4333-8333-333333333333', 'clinic', '91111111-0000-4000-8000-000000000001',
  '93333333-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'mc-assistant-a', null
) as assistant_session \gset
select graftvision_private.create_application_session(
  '94444444-4444-4444-8444-444444444444', 'clinic', '91111111-0000-4000-8000-000000000002',
  '94444444-4444-4444-8444-444444444444', clock_timestamp() + interval '1 hour', 'mc-doctor-b', null
) as doctor_b_session \gset

-- ---------------------------------------------------------------------------
-- Registry: authority, versioning, idempotency
-- ---------------------------------------------------------------------------

select throws_ok(
  $$insert into public.clinical_rule (rule_key, version, payload, registered_by_platform_user_id)
    values ('direct.write', 1, '{}', '91111111-1111-4111-8111-111111111111')$$,
  '42501', 'MATERIAL_CHANGE_CONTROLLED_MUTATION_REQUIRED',
  'direct clinical rule writes are denied'
);

select graftvision_private.set_test_tenant_context('91111111-1111-4111-8111-111111111111', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '91111111-1111-4111-8111-111111111111', 'hairline.materiality',
    '{"description":"Hairline materiality","resource_types":["hairline_design_version"],"material_fields":["proposed_line_points","landmarks"]}'::jsonb,
    '99999999-9999-4999-8999-999999999991'
  )),
  1, 'platform owner registers rule version 1'
);

select is(
  (select count(*)::int from public.clinical_rule
   where rule_key = 'hairline.materiality' and effective_to is null),
  1, 'exactly one effective version exists'
);

select graftvision_private.set_test_tenant_context('93333333-3333-4333-8333-333333333333', '91111111-0000-4000-8000-000000000001');

select throws_ok(
  $$select * from graftvision_private.register_clinical_rule(
    :'assistant_session', '93333333-3333-4333-8333-333333333333', 'hairline.materiality',
    '{"description":"x","resource_types":["hairline_design_version"],"material_fields":["landmarks"]}'::jsonb,
    '99999999-9999-4999-8999-999999999992'
  )$$,
  '42501', 'CLINICAL_RULE_NOT_AUTHORIZED',
  'non platform owner cannot register rules'
);

select graftvision_private.set_test_tenant_context('91111111-1111-4111-8111-111111111111', null);

select throws_ok(
  $$select * from graftvision_private.register_clinical_rule(
    :'platform_session', '91111111-1111-4111-8111-111111111111', 'hairline.materiality',
    '{"description":"Bad rule","resource_types":["hairline_design_version"],"material_fields":[]}'::jsonb,
    '99999999-9999-4999-8999-999999999993'
  )$$,
  '22023', 'CLINICAL_RULE_PAYLOAD_INVALID',
  'empty material fields are rejected'
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '91111111-1111-4111-8111-111111111111', 'hairline.materiality',
    '{"description":"Hairline materiality v2","resource_types":["hairline_design_version"],"material_fields":["proposed_line_points"]}'::jsonb,
    '99999999-9999-4999-8999-999999999994'
  )),
  2, 're-registration creates version 2'
);

select ok(
  (select effective_to is not null from public.clinical_rule
   where rule_key = 'hairline.materiality' and version = 1),
  'version 1 is retired on re-registration'
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '91111111-1111-4111-8111-111111111111', 'hairline.materiality',
    '{"description":"Hairline materiality v2","resource_types":["hairline_design_version"],"material_fields":["proposed_line_points"]}'::jsonb,
    '99999999-9999-4999-8999-999999999994'
  )),
  2, 'idempotent replay returns version 2'
);

select is(
  (select count(*)::int from public.clinical_rule where rule_key = 'hairline.materiality'),
  2, 'replay does not create a new version'
);

select throws_ok(
  $$select * from graftvision_private.register_clinical_rule(
    :'platform_session', '91111111-1111-4111-8111-111111111111', 'hairline.materiality',
    '{"description":"Different payload","resource_types":["hairline_design_version"],"material_fields":["landmarks"]}'::jsonb,
    '99999999-9999-4999-8999-999999999994'
  )$$,
  '23505', 'IDEMPOTENCY_KEY_REUSED',
  'reused idempotency key with different payload is rejected'
);

select is(
  (select version from graftvision_private.retire_clinical_rule(
    :'platform_session', '91111111-1111-4111-8111-111111111111', 'hairline.materiality',
    '99999999-9999-4999-8999-999999999995'
  )),
  2, 'retirement targets the effective version'
);

select is(
  (select count(*)::int from public.clinical_rule
   where rule_key = 'hairline.materiality' and effective_to is null),
  0, 'no effective version remains after retirement'
);

-- ---------------------------------------------------------------------------
-- Evaluation: materiality, pointers, authority
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('92222222-2222-4222-8222-222222222222', '91111111-0000-4000-8000-000000000001');

select ok(
  (select event_id from graftvision_private.evaluate_material_change(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666',
    '97777777-7777-4777-8777-777777777777', '98888888-8888-4888-8888-888888888888',
    1, 2, array['proposed_line_points'],
    '99999999-9999-4999-8999-999999999996'
  )) is null,
  'no effective rule means no material change event'
);

select is(
  (select new_draft_version_id::text from public.approval_pointer
   where clinic_id = '91111111-0000-4000-8000-000000000001'
     and resource_type = 'hairline_design_version'
     and resource_root_id = '96666666-6666-4666-8666-666666666666'),
  '98888888-8888-4888-8888-888888888888',
  'draft pointer advances even for non-material edits'
);

select graftvision_private.set_test_tenant_context('91111111-1111-4111-8111-111111111111', null);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'platform_session', '91111111-1111-4111-8111-111111111111', 'hairline.materiality',
    '{"description":"Hairline materiality v3","resource_types":["hairline_design_version"],"material_fields":["proposed_line_points"]}'::jsonb,
    '99999999-9999-4999-8999-999999999997'
  )),
  3, 'rule re-registered as version 3'
);

select graftvision_private.set_test_tenant_context('92222222-2222-4222-8222-222222222222', '91111111-0000-4000-8000-000000000001');

select is(
  (select material from graftvision_private.evaluate_material_change(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666',
    '97777777-7777-4777-8777-777777777777', '98888888-8888-4888-8888-888888888888',
    1, 2, array['proposed_line_points', 'design_note'],
    '99999999-9999-4999-8999-999999999998'
  )),
  true, 'material change is detected'
);

select is(
  (select material_fields from graftvision_private.evaluate_material_change(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666',
    '97777777-7777-4777-8777-777777777777', '98888888-8888-4888-8888-888888888888',
    1, 2, array['proposed_line_points', 'design_note'],
    '99999999-9999-4999-8999-999999999998'
  )),
  array['proposed_line_points'],
  'material fields are pinned to the rule vocabulary'
);

select is(
  (select rule_version from public.material_change_event
   where resource_root_id = '96666666-6666-4666-8666-666666666666'
     and to_version_id = '98888888-8888-4888-8888-888888888888'),
  3, 'event pins the effective rule version'
);

select ok(
  graftvision_private.version_requires_reapproval(
    '96666666-6666-4666-8666-666666666666', '98888888-8888-4888-8888-888888888888'
  ),
  'materially changed version requires reapproval'
);

select ok(
  not graftvision_private.version_requires_reapproval(
    '96666666-6666-4666-8666-666666666666', '97777777-7777-4777-8777-777777777777'
  ),
  'unchanged version does not require reapproval'
);

select is(
  (select count(*)::int from public.material_change_event),
  1, 'idempotent replay does not duplicate the event'
);

select graftvision_private.set_test_tenant_context('93333333-3333-4333-8333-333333333333', '91111111-0000-4000-8000-000000000001');

select throws_ok(
  $$select * from graftvision_private.evaluate_material_change(
    :'assistant_session', '93333333-3333-4333-8333-333333333333',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666',
    '97777777-7777-4777-8777-777777777777', '98888888-8888-4888-8888-888888888888',
    1, 2, array['landmarks'],
    '99999999-9999-4999-8999-999999999999'
  )$$,
  '42501', 'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'non-Doctor cannot evaluate material changes'
);

select graftvision_private.set_test_tenant_context('94444444-4444-4444-8444-444444444444', '91111111-0000-4000-8000-000000000002');

select throws_ok(
  $$select * from graftvision_private.evaluate_material_change(
    :'doctor_b_session', '94444444-4444-4444-8444-444444444444',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666',
    '97777777-7777-4777-8777-777777777777', '98888888-8888-4888-8888-888888888888',
    1, 2, array['landmarks'],
    '91111111-9111-4911-8911-911111111111'
  )$$,
  '42501', 'APPROVAL_NOT_DOCTOR_AUTHORIZED',
  'Doctor from another clinic cannot evaluate'
);

-- ---------------------------------------------------------------------------
-- Override: mandatory clinical reason, exactly one per event
-- ---------------------------------------------------------------------------

select graftvision_private.set_test_tenant_context('92222222-2222-4222-8222-222222222222', '91111111-0000-4000-8000-000000000001');

select throws_ok(
  $$select * from graftvision_private.override_material_change(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    (select id from public.material_change_event limit 1),
    '   ',
    '91111111-9111-4911-8911-911111111112'
  )$$,
  '22023', 'INVALIDATION_OVERRIDE_REASON_REQUIRED',
  'blank override reason is rejected'
);

select ok(
  (select override_id from graftvision_private.override_material_change(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    (select id from public.material_change_event limit 1),
    'Clinically reviewed: the proposed line shift is within the agreed conservative zone.',
    '91111111-9111-4911-8911-911111111113'
  )) is not null,
  'override is recorded with a clinical reason'
);

select is(
  (select override_id from graftvision_private.override_material_change(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    (select id from public.material_change_event limit 1),
    'Clinically reviewed: the proposed line shift is within the agreed conservative zone.',
    '91111111-9111-4911-8911-911111111114'
  )),
  (select id from public.invalidation_override limit 1),
  'second override converges on the existing row'
);

select is(
  (select count(*)::int from public.invalidation_override),
  1, 'exactly one override exists per event'
);

select ok(
  graftvision_private.version_requires_reapproval(
    '96666666-6666-4666-8666-666666666666', '98888888-8888-4888-8888-888888888888'
  ),
  'override does not resurrect approval for the new version'
);

-- ---------------------------------------------------------------------------
-- Pointer: approval decisions advance the current-approved pointer
-- ---------------------------------------------------------------------------

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.approval_request (
  id, clinic_id, resource_type, resource_root_id, resource_id, source_revision,
  requested_by_platform_user_id, decided_by_platform_user_id, decided_at,
  approval_status, idempotency_key
) values (
  '91111111-9111-4911-8911-911111111115', '91111111-0000-4000-8000-000000000001',
  'hairline_design_version', '96666666-6666-4666-8666-666666666666',
  '98888888-8888-4888-8888-888888888888', 2,
  '92222222-2222-4222-8222-222222222222', '92222222-2222-4222-8222-222222222222',
  clock_timestamp(), 'approved', '91111111-9111-4911-8911-911111111116'
);
select set_config('graftvision.scan_controlled', 'off', true);

select is(
  (select pointer_updated from graftvision_private.note_approval_decision(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666',
    '91111111-9111-4911-8911-911111111115', 'approved',
    '91111111-9111-4911-8911-911111111117'
  )),
  true, 'approval decision advances the pointer'
);

select is(
  (select current_approved_version_id::text from public.approval_pointer
   where clinic_id = '91111111-0000-4000-8000-000000000001'
     and resource_type = 'hairline_design_version'
     and resource_root_id = '96666666-6666-4666-8666-666666666666'),
  '98888888-8888-4888-8888-888888888888',
  'current-approved pointer tracks the approved version'
);

select ok(
  (select new_draft_version_id is null from public.approval_pointer
   where clinic_id = '91111111-0000-4000-8000-000000000001'
     and resource_type = 'hairline_design_version'
     and resource_root_id = '96666666-6666-4666-8666-666666666666'),
  'draft pointer clears once its version is approved'
);

select throws_ok(
  $$select * from graftvision_private.note_approval_decision(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666',
    '91111111-9111-4911-8911-911111111115', 'rejected',
    '91111111-9111-4911-8911-911111111118'
  )$$,
  '22023', 'APPROVAL_DECISION_MISMATCH',
  'decision must match the recorded approval status'
);

-- ---------------------------------------------------------------------------
-- Read model and audit evidence
-- ---------------------------------------------------------------------------

select is(
  (select jsonb_array_length(material_change_events) from graftvision_private.read_material_change_state(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666'
  )),
  1, 'read model returns the material change event'
);

select is(
  (select jsonb_array_length(invalidation_overrides) from graftvision_private.read_material_change_state(
    :'doctor_session', '92222222-2222-4222-8222-222222222222',
    '91111111-0000-4000-8000-000000000001', 'hairline_design_version',
    '96666666-6666-4666-8666-666666666666'
  )),
  1, 'read model returns the invalidation override'
);

select ok(
  exists(select 1 from public.audit_event
         where action = 'clinical_rule.registered'
           and resource_type = 'clinical_rule'),
  'rule registration is audited'
);

select ok(
  exists(select 1 from public.audit_event
         where action = 'approval.material_change_detected'
           and resource_type = 'material_change_event'),
  'material change detection is audited'
);

select ok(
  exists(select 1 from public.audit_event
         where action = 'approval.invalidation_overridden'
           and resource_type = 'invalidation_override'),
  'invalidation override is audited'
);

select finish();

rollback;
