-- PROC-005 Doctor review and immutable procedure snapshot tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(14);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'procedure_review', 'review ledger table exists');
select has_table('public', 'procedure_snapshot', 'immutable snapshot table exists');

select has_function(
  'graftvision_private', 'submit_procedure_review',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'uuid'],
  'doctor-only review function exists'
);
select has_function(
  'graftvision_private', 'get_procedure_snapshot',
  array['uuid', 'uuid', 'uuid'],
  'controlled snapshot read function exists'
);

select policies_are('public', 'procedure_review', array[]::name[], 'ordinary review access is denied');
select policies_are('public', 'procedure_snapshot', array[]::name[], 'ordinary snapshot access is denied');

select ok(
  exists(select 1 from pg_trigger where tgname = 'procedure_snapshot_immutable'),
  'snapshot immutability trigger is installed'
);
select ok(
  exists(select 1 from pg_constraint where conname = 'procedure_snapshot_one_per_procedure'),
  'one sealed snapshot per procedure'
);

select ok(
  (select pg_get_functiondef('graftvision_private.submit_procedure_review(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PROCEDURE_REVIEW_RECONCILIATION_INCOMPLETE%'),
  'review without a complete reconciliation is refused'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_procedure_review(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PROCEDURE_REVIEW_POSTOP_INCOMPLETE%'),
  'review without a finalised post-op record is refused'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_procedure_review(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%PROCEDURE_REVIEW_COMMENT_REQUIRED%'),
  'changes_requested requires a doctor comment'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_procedure_review(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%procedure.review_submitted%'),
  'review writes the review audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_procedure_review(uuid,uuid,uuid,text,text,uuid)'::regprocedure) like '%procedure.snapshot_sealed%'),
  'approval seals the snapshot audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.procedure_completion_gate(uuid,text)'::regprocedure) like '%PROCEDURE_REVIEW_REQUIRED%'),
  'completion requires a sealed Doctor review snapshot'
);
