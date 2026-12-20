-- PROC-004 deviations and postoperative record/media tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(16);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'procedure_deviation', 'deviation ledger table exists');
select has_table('public', 'procedure_postop_record', 'post-op record table exists');

select has_function(
  'graftvision_private', 'record_procedure_deviation',
  array['uuid', 'uuid', 'uuid', 'text', 'text'],
  'controlled deviation recording function exists'
);
select has_function(
  'graftvision_private', 'save_procedure_postop_draft',
  array['uuid', 'uuid', 'uuid', 'text', 'integer', 'jsonb', 'uuid[]'],
  'controlled post-op draft function exists'
);
select has_function(
  'graftvision_private', 'finalise_procedure_postop',
  array['uuid', 'uuid', 'uuid', 'uuid'],
  'doctor-only post-op finalisation function exists'
);

select policies_are('public', 'procedure_deviation', array[]::name[], 'ordinary deviation access is denied');
select policies_are('public', 'procedure_postop_record', array[]::name[], 'ordinary post-op access is denied');

select ok(
  exists(select 1 from pg_trigger where tgname = 'procedure_deviation_immutable'),
  'deviation immutability trigger is installed'
);
select ok(
  exists(select 1 from pg_trigger where tgname = 'procedure_postop_record_immutable_after_finalise'),
  'post-op immutability-after-finalise trigger is installed'
);
select ok(
  exists(select 1 from pg_constraint where conname = 'procedure_postop_record_one_per_procedure'),
  'one post-op record per procedure'
);

select ok(
  (select pg_get_functiondef('graftvision_private.record_procedure_deviation(uuid,uuid,uuid,text,text)'::regprocedure) like '%procedure.deviation_recorded%'),
  'deviation recording writes the deviation audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_procedure_postop_draft(uuid,uuid,uuid,text,integer,jsonb,uuid[])'::regprocedure) like '%media_validation_receipt%'),
  'post-op media links require validated media assets'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_procedure_postop_draft(uuid,uuid,uuid,text,integer,jsonb,uuid[])'::regprocedure) like '%PROCEDURE_POSTOP_MEDIA_INVALID%'),
  'unvalidated or foreign media assets are refused'
);
select ok(
  (select pg_get_functiondef('graftvision_private.save_procedure_postop_draft(uuid,uuid,uuid,text,integer,jsonb,uuid[])'::regprocedure) like '%procedure.postop_draft_saved%'),
  'draft save writes the draft audit action'
);
select ok(
  (select pg_get_functiondef('graftvision_private.finalise_procedure_postop(uuid,uuid,uuid,uuid)'::regprocedure) like '%PROCEDURE_POSTOP_DRAFT_REQUIRED%'),
  'finalisation requires an existing draft'
);
select ok(
  (select pg_get_functiondef('graftvision_private.finalise_procedure_postop(uuid,uuid,uuid,uuid)'::regprocedure) like '%procedure.postop_finalised%'),
  'finalisation writes the finalise audit action'
);
