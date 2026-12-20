-- PROC-001 procedure/team/timing domain tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(29);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'procedure_record', 'procedure record table exists');
select has_table('public', 'procedure_record_idempotency', 'procedure idempotency table exists');

select has_function(
  'graftvision_private', 'create_procedure_record',
  array['uuid', 'uuid', 'uuid', 'uuid', 'jsonb', 'uuid'],
  'controlled procedure creation function exists'
);
select has_function(
  'graftvision_private', 'transition_procedure_record',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'text', 'uuid'],
  'controlled procedure transition function exists'
);
select has_function(
  'graftvision_private', 'update_procedure_team',
  array['uuid', 'uuid', 'uuid', 'integer', 'jsonb', 'text', 'uuid'],
  'controlled team update function exists'
);
select has_function(
  'graftvision_private', 'get_procedure_record',
  array['uuid', 'uuid', 'uuid'],
  'controlled procedure read function exists'
);
select has_function(
  'graftvision_private', 'procedure_completion_gate',
  array['uuid', 'text'],
  'replaceable completion gate exists'
);
select has_function(
  'graftvision_private', 'validate_procedure_team',
  array['jsonb'],
  'team roster validator exists'
);
select has_function(
  'graftvision_private', 'enforce_controlled_procedure_mutation',
  array[]::text[],
  'controlled procedure mutation trigger function exists'
);

select col_not_null('public', 'procedure_record', 'clinic_id', 'record is tenant bound');
select col_not_null('public', 'procedure_record', 'surgery_episode_id', 'record references a surgery episode');
select col_not_null('public', 'procedure_record', 'approved_plan_link', 'pinned plan link is required');
select col_not_null('public', 'procedure_record', 'surgeon_doctor_id', 'surgeon attribution is required');

select policies_are('public', 'procedure_record', array[]::name[], 'ordinary record access is denied');
select policies_are('public', 'procedure_record_idempotency', array[]::name[], 'ordinary idempotency access is denied');

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'PROC-PERM-001'),
  'record write permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'PROC-PERM-001'),
  'Doctor holds the record write permission'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'PROC-PERM-002'),
  'record read permission is seeded'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'PROC-PERM-002'),
  'Doctor holds the record read permission'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'PROC-PERM-003'),
  'count event permission is seeded'
);

select ok(
  exists(select 1 from pg_constraint where conname = 'procedure_record_one_per_episode'),
  'one procedure per surgery episode'
);

select ok(
  (select pg_get_functiondef('graftvision_private.create_procedure_record(uuid,uuid,uuid,uuid,jsonb,uuid)'::regprocedure) like '%PROCEDURE_SURGEON_NOT_VERIFIED%'),
  'creation requires a verified clinic surgeon'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_procedure_record(uuid,uuid,uuid,uuid,jsonb,uuid)'::regprocedure) like '%PROCEDURE_ALREADY_EXISTS%'),
  'creation refuses a second procedure for the same episode'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_procedure_record(uuid,uuid,uuid,uuid,jsonb,uuid)'::regprocedure) like '%procedure.record_created%'),
  'creation writes the record audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_procedure_record(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%PROCEDURE_TRANSITION_INVALID%'),
  'transition rejects illegal lifecycle moves'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_procedure_record(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%PROCEDURE_REASON_REQUIRED%'),
  'transition requires a reason for lifecycle endings'
);
select ok(
  (select pg_get_functiondef('graftvision_private.transition_procedure_record(uuid,uuid,uuid,integer,text,text,uuid)'::regprocedure) like '%procedure.record_transitioned%'),
  'transition writes the transition audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.update_procedure_team(uuid,uuid,uuid,integer,jsonb,text,uuid)'::regprocedure) like '%PROCEDURE_TEAM_LOCKED%'),
  'team updates are refused once the record leaves the open states'
);
select ok(
  (select pg_get_functiondef('graftvision_private.update_procedure_team(uuid,uuid,uuid,integer,jsonb,text,uuid)'::regprocedure) like '%procedure.team_updated%'),
  'team update writes the team audit action'
);
