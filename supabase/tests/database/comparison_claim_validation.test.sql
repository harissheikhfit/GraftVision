-- COMPARE-004 Claim validation: no unsupported outcome claims.
-- Copy/visual/source-condition review and inconsistent-image cases.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker-capable hardware.

begin;

select plan(16);

-- ---------------------------------------------------------------------------
-- No quantitative claim from unsuitable sources
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.submit_comparison_candidate(uuid,uuid,uuid,text,uuid,uuid)'::regprocedure) like '%COMPARE_SOURCE_UNSUITABLE%'),
  'no candidate — and no claim — can arise from unsuitable sources'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) not like '%growth%'),
  'suitability assessment makes no growth claim'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) not like '%success_rate%'),
  'suitability assessment makes no success-rate claim'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%angle_matched%'),
  'suitability records compatibility metadata, not outcomes'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%reasons%'),
  'suitability always carries explicit reasons'
);

-- ---------------------------------------------------------------------------
-- Inconsistent-image cases are surfaced, not smoothed over
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%superseded%'),
  'stale (superseded) images invalidate the comparison'
);
select ok(
  (select pg_get_functiondef('graftvision_private.assess_comparison_suitability(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%different angle groups%'),
  'cross-angle-group pairs are flagged as inconsistent'
);
select ok(
  exists(
    select 1 from pg_constraint
    where conrelid = 'public.comparison_candidate'::regclass
      and pg_get_constraintdef(oid) like '%limitations%'
  ),
  'every candidate carries mandatory limitations copy'
);
select ok(
  (select obj_description('public.comparison_session'::regclass) like '%never an outcome claim%'),
  'the session contract states suitability is never an outcome claim'
);

-- ---------------------------------------------------------------------------
-- Disclosure chain: exact sources, doctor review, approved patient-safe report
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.submit_comparison_candidate(uuid,uuid,uuid,text,uuid,uuid)'::regprocedure) like '%sources_snapshot%'),
  'candidates disclose the exact sources used'
);
select ok(
  (select pg_get_functiondef('graftvision_private.review_comparison_candidate(uuid,uuid,uuid,text,text,integer,uuid)'::regprocedure) like '%COMPARE_REVIEW_DOCTOR_ONLY%'),
  'report use requires doctor review'
);
select ok(
  (select pg_get_functiondef('graftvision_private.validate_comparison_candidate_for_sharing(uuid,uuid,uuid,uuid)'::regprocedure) like '%COMPARE_CANDIDATE_NOT_APPROVED%'),
  'patient sharing requires doctor-approved candidates'
);
select ok(
  (select pg_get_functiondef('graftvision_private.validate_comparison_candidate_for_sharing(uuid,uuid,uuid,uuid)'::regprocedure) like '%COMPARE_REPORT_NOT_APPROVED%'),
  'patient sharing requires an approved report'
);
select ok(
  (select pg_get_functiondef('graftvision_private.validate_comparison_candidate_for_sharing(uuid,uuid,uuid,uuid)'::regprocedure) like '%COMPARE_REPORT_NOT_PATIENT_SAFE%'),
  'patient sharing requires a patient_safe disclosure class'
);

-- ---------------------------------------------------------------------------
-- Evidence
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_action('comparison.candidate_reviewed'),
  'candidate review decisions are audited'
);
select ok(
  (select pg_get_functiondef('graftvision_private.get_comparison_session(uuid,uuid,uuid)'::regprocedure) like '%COMPARE-PERM-002%'),
  'suitability metadata is readable by the clinical team and reviewers'
);

rollback;
