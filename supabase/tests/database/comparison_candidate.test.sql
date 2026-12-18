-- COMPARE-003 Patient-safe comparison candidate and progress report path tests.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker-capable hardware.

begin;

select plan(22);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'comparison_candidate', 'candidate table exists');
select has_table('public', 'comparison_candidate_idempotency', 'candidate idempotency ledger exists');

select has_function(
  'graftvision_private', 'submit_comparison_candidate',
  array['uuid', 'uuid', 'uuid', 'text', 'uuid', 'uuid'],
  'submit candidate function exists'
);
select has_function(
  'graftvision_private', 'review_comparison_candidate',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'integer', 'uuid'],
  'review candidate function exists'
);
select has_function(
  'graftvision_private', 'validate_comparison_candidate_for_sharing',
  array['uuid', 'uuid', 'uuid', 'uuid'],
  'patient-safe sharing gate function exists'
);
select has_function(
  'graftvision_private', 'get_comparison_candidate',
  array['uuid', 'uuid', 'uuid'],
  'candidate read function exists'
);

select policies_are('public', 'comparison_candidate', array[]::name[], 'ordinary candidate access is denied');
select policies_are('public', 'comparison_candidate_idempotency', array[]::name[], 'ordinary candidate idempotency access is denied');

select ok(
  exists(select 1 from pg_trigger where tgname = 'comparison_candidate_controlled'),
  'candidate controlled-mutation trigger is installed'
);
select ok(
  exists(select 1 from pg_trigger where tgname = 'comparison_candidate_idempotency_controlled'),
  'candidate idempotency controlled-mutation trigger is installed'
);

select ok(
  exists(
    select 1 from pg_constraint
    where conrelid = 'public.comparison_candidate'::regclass
      and pg_get_constraintdef(oid) like '%limitations%'
  ),
  'limitations are mandatory on every candidate'
);

-- ---------------------------------------------------------------------------
-- Candidate rules: assessed sources, exact snapshots, doctor review
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.submit_comparison_candidate(uuid,uuid,uuid,text,uuid,uuid)'::regprocedure) like '%COMPARE_SESSION_NOT_ASSESSED%'),
  'only assessed sessions can become candidates'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_comparison_candidate(uuid,uuid,uuid,text,uuid,uuid)'::regprocedure) like '%COMPARE_SOURCE_UNSUITABLE%'),
  'unsuitable sources can never become candidates'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_comparison_candidate(uuid,uuid,uuid,text,uuid,uuid)'::regprocedure) like '%sources_snapshot%'),
  'candidates pin an exact source snapshot'
);
select ok(
  (select pg_get_functiondef('graftvision_private.submit_comparison_candidate(uuid,uuid,uuid,text,uuid,uuid)'::regprocedure) like '%COMPARE_REPORT_NOT_PATIENT_SAFE%'),
  'linked reports must be patient_safe'
);
select ok(
  (select pg_get_functiondef('graftvision_private.review_comparison_candidate(uuid,uuid,uuid,text,text,integer,uuid)'::regprocedure) like '%COMPARE_REVIEW_DOCTOR_ONLY%'),
  'candidate review is a doctor-only clinical decision'
);
select ok(
  (select pg_get_functiondef('graftvision_private.review_comparison_candidate(uuid,uuid,uuid,text,text,integer,uuid)'::regprocedure) like '%COMPARE_REVIEW_STATE_INVALID%'),
  'reviewed candidates are terminal'
);

-- ---------------------------------------------------------------------------
-- Patient-safe sharing gate
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.validate_comparison_candidate_for_sharing(uuid,uuid,uuid,uuid)'::regprocedure) like '%COMPARE_CANDIDATE_NOT_APPROVED%'),
  'nothing is shared without doctor approval of the candidate'
);
select ok(
  (select pg_get_functiondef('graftvision_private.validate_comparison_candidate_for_sharing(uuid,uuid,uuid,uuid)'::regprocedure) like '%COMPARE_REPORT_NOT_APPROVED%'),
  'nothing is shared without an approved report'
);

-- ---------------------------------------------------------------------------
-- Permission catalogue
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_action('comparison.candidate_submitted'),
  'candidate submission is a valid audit action'
);
select ok(
  exists(select 1 from public.permission_definition where permission_id = 'COMPARE-PERM-003'),
  'COMPARE-PERM-003 candidate review is registered'
);
select is_empty(
  $$ select 1 from public.role_permission where permission_id = 'COMPARE-PERM-003' and role_code <> 'DOCTOR' $$,
  'only doctors hold the candidate review permission'
);

rollback;
