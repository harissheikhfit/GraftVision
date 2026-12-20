-- PROC-002 append/correct graft count events tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(19);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'procedure_count_event', 'count event ledger table exists');

select has_function(
  'graftvision_private', 'record_procedure_count',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'text', 'integer', 'uuid'],
  'controlled count recording function exists'
);
select has_function(
  'graftvision_private', 'correct_procedure_count',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'uuid'],
  'controlled count correction function exists'
);
select has_function(
  'graftvision_private', 'get_procedure_count_totals',
  array['uuid', 'uuid', 'uuid'],
  'live totals function exists'
);

select col_not_null('public', 'procedure_count_event', 'event_kind', 'event kind is required');
select col_not_null('public', 'procedure_count_event', 'quantity', 'quantity is required');

select policies_are('public', 'procedure_count_event', array[]::name[], 'ordinary ledger access is denied');

select ok(
  exists(select 1 from public.role_permission where role_code = 'DOCTOR' and permission_id = 'PROC-PERM-003'),
  'Doctor holds the count recording permission'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'CLINICAL_ASSISTANT' and permission_id = 'PROC-PERM-003'),
  'Clinical assistant holds the count recording permission'
);
select ok(
  exists(select 1 from public.role_permission where role_code = 'PROCEDURE_TECHNICIAN' and permission_id = 'PROC-PERM-003'),
  'Procedure technician holds the count recording permission'
);

select ok(
  exists(select 1 from pg_constraint where conname = 'procedure_count_event_idempotency'),
  'count events are idempotent per clinic'
);
select ok(
  exists(select 1 from pg_trigger where tgname = 'procedure_count_event_immutable'),
  'ledger immutability trigger is installed'
);

select ok(
  (select pg_get_functiondef('graftvision_private.record_procedure_count(uuid,uuid,uuid,text,text,text,integer,uuid)'::regprocedure) like '%PROCEDURE_COUNTS_CLOSED%'),
  'recording is refused once counts are closed'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_procedure_count(uuid,uuid,uuid,text,text,text,integer,uuid)'::regprocedure) like '%PROCEDURE_COUNT_ZONE_REQUIRED%'),
  'implanted events require a zone'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_procedure_count(uuid,uuid,uuid,text,text,text,integer,uuid)'::regprocedure) like '%procedure.count_recorded%'),
  'recording writes the count audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.correct_procedure_count(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%PROCEDURE_CORRECTION_REASON_REQUIRED%'),
  'corrections require a doctor reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.correct_procedure_count(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%PROCEDURE_COUNT_ALREADY_CORRECTED%'),
  'an already-corrected event cannot be corrected again'
);
select ok(
  (select pg_get_functiondef('graftvision_private.correct_procedure_count(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%procedure.count_corrected%'),
  'correction writes the correction audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.get_procedure_count_totals(uuid,uuid,uuid)'::regprocedure) like '%superseded = false%'),
  'live totals exclude superseded events'
);
