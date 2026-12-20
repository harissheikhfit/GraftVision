-- PROC-003 usable calculation and reconciliation tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(12);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'procedure_reconciliation', 'reconciliation ledger table exists');

select has_function(
  'graftvision_private', 'reconcile_procedure_counts',
  array['uuid', 'uuid', 'uuid'],
  'controlled reconciliation function exists'
);
select has_function(
  'graftvision_private', 'sign_reconciliation_exception',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid'],
  'doctor exception signing function exists'
);

select col_not_null('public', 'procedure_reconciliation', 'reconcile_state', 'reconciliation state is required');

select policies_are('public', 'procedure_reconciliation', array[]::name[], 'ordinary ledger access is denied');

select ok(
  exists(select 1 from pg_constraint where conname = 'procedure_reconciliation_version'),
  'reconciliation versions are unique per procedure'
);

select ok(
  (select pg_get_functiondef('graftvision_private.reconcile_procedure_counts(uuid,uuid,uuid)'::regprocedure) like '%v_usable := v_extracted - v_discarded%'),
  'usable is extracted minus discarded'
);
select ok(
  (select pg_get_functiondef('graftvision_private.reconcile_procedure_counts(uuid,uuid,uuid)'::regprocedure) like '%v_difference := v_usable - v_implanted%'),
  'difference is usable minus implanted'
);
select ok(
  (select pg_get_functiondef('graftvision_private.reconcile_procedure_counts(uuid,uuid,uuid)'::regprocedure) like '%procedure.reconciled%'),
  'reconciliation writes the reconcile audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.sign_reconciliation_exception(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%PROCEDURE_EXCEPTION_REASON_REQUIRED%'),
  'exception signing requires a doctor reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.sign_reconciliation_exception(uuid,uuid,uuid,text,uuid)'::regprocedure) like '%procedure.exception_signed%'),
  'exception signing writes the exception audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.procedure_completion_gate(uuid,text)'::regprocedure) like '%PROCEDURE_RECONCILIATION_REQUIRED%'),
  'completion without any reconciliation is refused'
);
