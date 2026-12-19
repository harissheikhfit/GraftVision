-- FOLLOW-001 Follow-up schedule and status tests.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker-capable hardware.

begin;

select plan(26);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'followup_checkpoint_config', 'checkpoint config table exists');
select has_table('public', 'followup_visit_schedule', 'visit schedule table exists');
select has_table('public', 'followup_schedule_idempotency', 'schedule idempotency ledger exists');

select has_function(
  'graftvision_private', 'upsert_followup_checkpoint_config',
  array['uuid', 'uuid', 'text', 'text', 'integer', 'integer', 'integer', 'boolean', 'integer', 'uuid'],
  'checkpoint config upsert function exists'
);
select has_function(
  'graftvision_private', 'schedule_followup_visit',
  array['uuid', 'uuid', 'uuid', 'uuid', 'timestamptz', 'text', 'text', 'uuid'],
  'schedule visit function exists'
);
select has_function(
  'graftvision_private', 'reschedule_followup_visit',
  array['uuid', 'uuid', 'uuid', 'integer', 'timestamptz', 'text', 'uuid'],
  'reschedule visit function exists'
);
select has_function(
  'graftvision_private', 'mark_followup_visit_missed',
  array['uuid', 'uuid', 'uuid', 'integer', 'uuid'],
  'mark missed function exists'
);
select has_function(
  'graftvision_private', 'cancel_followup_visit',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'uuid'],
  'cancel visit function exists'
);
select has_function(
  'graftvision_private', 'get_followup_schedule',
  array['uuid', 'uuid', 'uuid'],
  'schedule read function exists'
);

select policies_are('public', 'followup_checkpoint_config', array[]::name[], 'ordinary config access is denied');
select policies_are('public', 'followup_visit_schedule', array[]::name[], 'ordinary schedule access is denied');
select policies_are('public', 'followup_schedule_idempotency', array[]::name[], 'ordinary idempotency access is denied');

select ok(
  exists(select 1 from pg_trigger where tgname = 'followup_checkpoint_config_controlled'),
  'config controlled-mutation trigger is installed'
);
select ok(
  exists(select 1 from pg_trigger where tgname = 'followup_visit_schedule_controlled'),
  'schedule controlled-mutation trigger is installed'
);

select ok(
  exists(select 1 from pg_constraint where conname = 'followup_checkpoint_config_clinic_code'),
  'checkpoint codes are unique per clinic'
);
select ok(
  (select indexdef from pg_indexes where indexname = 'followup_visit_schedule_patient_due_idx') like '%scheduled_for%',
  'open-visit due index exists'
);

-- ---------------------------------------------------------------------------
-- Clinical safety / lifecycle gates visible in the function bodies
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.schedule_followup_visit(uuid,uuid,uuid,uuid,timestamptz,text,text,uuid)'::regprocedure) like '%FOLLOWUP_PROCEDURE_NOT_COMPLETED%'),
  'scheduling requires a completed (Doctor-reviewed) procedure record'
);
select ok(
  (select pg_get_functiondef('graftvision_private.schedule_followup_visit(uuid,uuid,uuid,uuid,timestamptz,text,text,uuid)'::regprocedure) like '%FOLLOWUP_CHECKPOINT_INACTIVE%'),
  'inactive checkpoint configs cannot schedule visits'
);
select ok(
  (select pg_get_functiondef('graftvision_private.reschedule_followup_visit(uuid,uuid,uuid,integer,timestamptz,text,uuid)'::regprocedure) like '%FOLLOWUP_REASON_REQUIRED%'),
  'reschedule requires a mandatory reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.reschedule_followup_visit(uuid,uuid,uuid,integer,timestamptz,text,uuid)'::regprocedure) like '%FOLLOWUP_RESCHEDULE_STATE_INVALID%'),
  'reschedule is refused from terminal states'
);
select ok(
  (select pg_get_functiondef('graftvision_private.mark_followup_visit_missed(uuid,uuid,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_VISIT_NOT_YET_DUE%'),
  'missed cannot be marked before the due instant'
);
select ok(
  (select pg_get_functiondef('graftvision_private.cancel_followup_visit(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%FOLLOWUP_REASON_REQUIRED%'),
  'cancel requires a mandatory reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.schedule_followup_visit(uuid,uuid,uuid,uuid,timestamptz,text,text,uuid)'::regprocedure) like '%unscheduled%'),
  'visits without a checkpoint config are recorded as unscheduled'
);
select ok(
  (select pg_get_functiondef('graftvision_private.get_followup_schedule(uuid,uuid,uuid)'::regprocedure) like '%is_overdue%'),
  'schedule read computes overdue server-side'
);

-- ---------------------------------------------------------------------------
-- Permission catalogue
-- ---------------------------------------------------------------------------

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'FOLLOW-PERM-001'),
  'FOLLOW-PERM-001 schedule write is registered'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'FOLLOW-PERM-003'),
  'FOLLOW-PERM-003 config write is registered'
);

rollback;
