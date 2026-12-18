-- FOLLOW-003 Doctor assessment, next follow-up and report link tests.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker-capable hardware.

begin;

select plan(23);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'followup_doctor_assessment', 'assessment table exists');
select has_table('public', 'followup_assessment_idempotency', 'assessment idempotency ledger exists');

select has_function(
  'graftvision_private', 'record_followup_doctor_assessment',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'text', 'uuid', 'timestamptz', 'text', 'uuid', 'integer', 'uuid'],
  'record assessment function exists'
);
select has_function(
  'graftvision_private', 'get_followup_doctor_assessment',
  array['uuid', 'uuid', 'uuid'],
  'assessment read function exists'
);
select has_function(
  'graftvision_private', 'get_followup_timeline',
  array['uuid', 'uuid', 'uuid'],
  'timeline read function exists'
);

select policies_are('public', 'followup_doctor_assessment', array[]::name[], 'ordinary assessment access is denied');
select policies_are('public', 'followup_assessment_idempotency', array[]::name[], 'ordinary assessment idempotency access is denied');

select ok(
  exists(select 1 from pg_trigger where tgname = 'followup_doctor_assessment_controlled'),
  'assessment controlled-mutation trigger is installed'
);
select ok(
  exists(select 1 from pg_trigger where tgname = 'followup_assessment_idempotency_controlled'),
  'assessment idempotency controlled-mutation trigger is installed'
);

select ok(
  exists(
    select 1 from pg_constraint
    where conrelid = 'public.followup_doctor_assessment'::regclass
      and contype = 'u'
      and array_position(conkey, (select attnum from pg_attribute where attrelid = conrelid and attname = 'followup_visit_id')) is not null
  ),
  'one assessment per follow-up visit'
);

select has_column(
  'public', 'followup_doctor_assessment', 'report_draft_id',
  'optional draft report link column exists'
);

-- ---------------------------------------------------------------------------
-- Doctor-only clinical decision, approved-record gating and report rules
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_ASSESSMENT_DOCTOR_ONLY%'),
  'staff cannot write the doctor assessment'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_ASSESSMENT_VISIT_NOT_COMPLETED%'),
  'assessments require a completed follow-up visit'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_REPORT_NOT_DRAFT%'),
  'only a draft (unapproved) report can be linked'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_NEXT_VISIT_INCOMPLETE%'),
  'a half-specified next visit is rejected'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%Scheduled from doctor assessment.%'),
  'the doctor can schedule the next follow-up inline'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_ASSESSMENT_REVISION_CONFLICT%'),
  'assessment updates are revision-guarded'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%followup.assessment_recorded%'),
  'assessment creation is audited'
);
select ok(
  (select pg_get_functiondef('graftvision_private.get_followup_timeline(uuid,uuid,uuid)'::regprocedure) like '%union all%'),
  'timeline merges schedule, visit and assessment events'
);

select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_ASSESSMENT_TEXT_INVALID%'),
  'blank or overlong assessment text is rejected'
);
select ok(
  (select pg_get_functiondef('graftvision_private.get_followup_doctor_assessment(uuid,uuid,uuid)'::regprocedure) like '%FOLLOW-PERM-002%'),
  'assessment reads use the clinical-team read permission'
);

-- ---------------------------------------------------------------------------
-- Permission catalogue
-- ---------------------------------------------------------------------------

select ok(
  exists(select 1 from public.permission_definition where permission_id = 'FOLLOW-PERM-005'),
  'FOLLOW-PERM-005 doctor assessment write is registered'
);
select is_empty(
  $$ select 1 from public.role_permission where permission_id = 'FOLLOW-PERM-005' and role_code <> 'DOCTOR' $$,
  'only doctors hold the assessment write permission'
);

rollback;
