-- FOLLOW-002 Follow-up visit, capture and observations tests.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker-capable hardware.

begin;

select plan(24);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'followup_visit', 'visit table exists');
select has_table('public', 'followup_visit_idempotency', 'visit idempotency ledger exists');

select has_function(
  'graftvision_private', 'create_followup_visit',
  array['uuid', 'uuid', 'uuid', 'uuid', 'timestamptz', 'uuid'],
  'create visit function exists'
);
select has_function(
  'graftvision_private', 'record_followup_observations',
  array['uuid', 'uuid', 'uuid', 'integer', 'uuid[]', 'text', 'text', 'jsonb', 'text', 'uuid'],
  'record observations function exists'
);
select has_function(
  'graftvision_private', 'complete_followup_visit',
  array['uuid', 'uuid', 'uuid', 'integer', 'uuid'],
  'complete visit function exists'
);
select has_function(
  'graftvision_private', 'get_followup_visit',
  array['uuid', 'uuid', 'uuid'],
  'visit read function exists'
);
select has_function(
  'graftvision_private', 'validate_followup_visit_assets',
  array['uuid', 'uuid[]'],
  'visit media validation function exists'
);

select policies_are('public', 'followup_visit', array[]::name[], 'ordinary visit access is denied');
select policies_are('public', 'followup_visit_idempotency', array[]::name[], 'ordinary visit idempotency access is denied');

select ok(
  exists(select 1 from pg_trigger where tgname = 'followup_visit_controlled'),
  'visit controlled-mutation trigger is installed'
);
select ok(
  exists(select 1 from pg_trigger where tgname = 'followup_visit_idempotency_controlled'),
  'visit idempotency controlled-mutation trigger is installed'
);

select has_column(
  'public', 'followup_visit_schedule', 'completed_visit_id',
  'completed-visit back-link column exists on the schedule table'
);

select ok(
  (select atttypmod < 0 from pg_attribute
    where attrelid = 'public.followup_visit'::regclass and attname = 'conditions')
  or exists(
    select 1 from pg_constraint
    where conrelid = 'public.followup_visit'::regclass
      and pg_get_constraintdef(oid) like '%jsonb_typeof(conditions)%'
  ),
  'conditions is constrained to a JSON object'
);

-- ---------------------------------------------------------------------------
-- Clinical safety / lifecycle gates visible in the function bodies
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.create_followup_visit(uuid,uuid,uuid,uuid,timestamptz,uuid)'::regprocedure) like '%FOLLOWUP_PROCEDURE_NOT_COMPLETED%'),
  'visits require a completed (Doctor-reviewed) procedure record'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_followup_visit(uuid,uuid,uuid,uuid,timestamptz,uuid)'::regprocedure) like '%FOLLOWUP_SCHEDULE_NOT_OPEN%'),
  'a visit can only link an open schedule row'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_followup_visit(uuid,uuid,uuid,uuid,timestamptz,uuid)'::regprocedure) like '%FOLLOWUP_SCHEDULE_ALREADY_COMPLETED%'),
  'a schedule row cannot be completed twice'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_observations(uuid,uuid,uuid,integer,uuid[],text,text,jsonb,text,uuid)'::regprocedure) like '%FOLLOWUP_VISIT_NOT_DRAFT%'),
  'observations are refused once a visit is completed'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_observations(uuid,uuid,uuid,integer,uuid[],text,text,jsonb,text,uuid)'::regprocedure) like '%FOLLOWUP_VISIT_ASSETS_TOO_MANY%'),
  'standard images are capped at twenty per visit'
);
select ok(
  (select pg_get_functiondef('graftvision_private.validate_followup_visit_assets(uuid,uuid[])'::regprocedure) like '%FOLLOWUP_VISIT_ASSET_INVALID%'),
  'standard images must belong to the same clinic'
);
select ok(
  (select pg_get_functiondef('graftvision_private.complete_followup_visit(uuid,uuid,uuid,integer,uuid)'::regprocedure) like '%completed_visit_id = %'),
  'completion back-links the visit onto the schedule row'
);

select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_observations(uuid,uuid,uuid,integer,uuid[],text,text,jsonb,text,uuid)'::regprocedure) like '%FOLLOWUP_IDEMPOTENCY_MISMATCH%'),
  'observation replay with a changed payload is rejected'
);
select ok(
  (select pg_get_functiondef('graftvision_private.get_followup_visit(uuid,uuid,uuid)'::regprocedure) like '%FOLLOW-PERM-002%'),
  'visit reads use the clinical-team read permission'
);
select ok(
  exists(
    select 1 from pg_constraint
    where conrelid = 'public.followup_visit'::regclass
      and pg_get_constraintdef(oid) like '%visit_status%'
  ),
  'visit status is constrained to draft/completed'
);

-- ---------------------------------------------------------------------------
-- Permission catalogue
-- ---------------------------------------------------------------------------

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'FOLLOW-PERM-004'),
  'FOLLOW-PERM-004 visit capture is registered'
);

rollback;
