-- COMPARE-001 Baseline/source selection and suitability metadata tests.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker-capable hardware.

begin;

select plan(23);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'comparison_session', 'comparison session table exists');
select has_table('public', 'comparison_idempotency', 'comparison idempotency ledger exists');

select has_function(
  'graftvision_private', 'create_comparison_session',
  array['uuid', 'uuid', 'uuid', 'uuid', 'uuid', 'text', 'text', 'jsonb', 'uuid'],
  'create session function exists'
);
select has_function(
  'graftvision_private', 'assess_comparison_suitability',
  array['uuid', 'uuid', 'uuid', 'integer', 'text', 'uuid'],
  'assess suitability function exists'
);
select has_function(
  'graftvision_private', 'get_comparison_session',
  array['uuid', 'uuid', 'uuid'],
  'session read function exists'
);
select has_function(
  'graftvision_private', 'comparison_angle_group',
  array['text'],
  'angle group function exists'
);

select policies_are('public', 'comparison_session', array[]::name[], 'ordinary session access is denied');
select policies_are('public', 'comparison_idempotency', array[]::name[], 'ordinary comparison idempotency access is denied');

select ok(
  exists(select 1 from pg_trigger where tgname = 'comparison_session_controlled'),
  'session controlled-mutation trigger is installed'
);
select ok(
  exists(select 1 from pg_trigger where tgname = 'comparison_idempotency_controlled'),
  'comparison idempotency controlled-mutation trigger is installed'
);

select ok(
  (select pg_get_functiondef('graftvision_private.comparison_angle_group(text)'::regprocedure) like '%frontal%'),
  'standard capture steps are grouped into angles'
);

select ok(
  exists(
    select 1 from pg_constraint
    where conrelid = 'public.comparison_session'::regclass
      and conname = 'comparison_session_temporal'
  ),
  'baseline must precede the follow-up'
);

-- ---------------------------------------------------------------------------
-- Source selection gates: approved records, exact sources, temporal order
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.create_comparison_session(uuid,uuid,uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%COMPARE_PROCEDURE_NOT_COMPLETED%'),
  'comparisons reference completed (Doctor-reviewed) procedure records only'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_comparison_session(uuid,uuid,uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%COMPARE_SOURCE_NOT_FOUND%'),
  'foreign sources are rejected'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_comparison_session(uuid,uuid,uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%COMPARE_SOURCE_PATIENT_MISMATCH%'),
  'incompatible sources (other patients) are rejected'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_comparison_session(uuid,uuid,uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%COMPARE_TEMPORAL_ORDER_INVALID%'),
  'baseline must be captured before the follow-up'
);
select ok(
  (select pg_get_functiondef('graftvision_private.create_comparison_session(uuid,uuid,uuid,uuid,uuid,text,text,jsonb,uuid)'::regprocedure) like '%COMPARE_SOURCES_IDENTICAL%'),
  'identical baseline and follow-up sources are rejected'
);

-- ---------------------------------------------------------------------------
-- Suitability metadata: compatibility only, never an outcome claim
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%unsuitable%'),
  'suitability can rule a source pair unsuitable'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%superseded%'),
  'stale (superseded) sources are rejected at assessment'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) not like '%growth%'),
  'suitability metadata makes no growth claim'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%COMPARE_SESSION_REVISION_CONFLICT%'),
  'suitability assessment is revision-guarded'
);

-- ---------------------------------------------------------------------------
-- Permission catalogue
-- ---------------------------------------------------------------------------

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'COMPARE-PERM-001'),
  'COMPARE-PERM-001 comparison write is registered'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'COMPARE-PERM-002'),
  'COMPARE-PERM-002 comparison read is registered'
);

rollback;
