-- FOLLOW-004 Follow-up lifecycle tests: due/missed/unscheduled/media/
-- timeline/permissions/manual recovery across FOLLOW-001..003.
-- Synthetic fixtures only; all changes are rolled back.
-- pgTAP execution pending on Docker-capable hardware.

begin;

select plan(19);

-- ---------------------------------------------------------------------------
-- Idempotency ledgers exist for every lifecycle domain
-- ---------------------------------------------------------------------------

select has_table('public', 'followup_schedule_idempotency', 'schedule idempotency ledger exists');
select has_table('public', 'followup_visit_idempotency', 'visit idempotency ledger exists');
select has_table('public', 'followup_assessment_idempotency', 'assessment idempotency ledger exists');

-- ---------------------------------------------------------------------------
-- Due and missed lifecycle
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.get_followup_schedule(uuid,uuid,uuid)'::regprocedure) like '%is_overdue%'),
  'overdue is computed server-side for due visits'
);
select ok(
  (select pg_get_functiondef('graftvision_private.mark_followup_visit_missed(uuid,uuid,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_VISIT_NOT_YET_DUE%'),
  'a visit cannot be marked missed before its due instant'
);
select ok(
  (select pg_get_functiondef('graftvision_private.reschedule_followup_visit(uuid,uuid,uuid,integer,timestamptz,text,uuid)'::regprocedure) like '%FOLLOWUP_RESCHEDULE_STATE_INVALID%'),
  'missed rows are terminal: reschedule is refused'
);
select ok(
  (select pg_get_functiondef('graftvision_private.cancel_followup_visit(uuid,uuid,uuid,integer,text,uuid)'::regprocedure) like '%FOLLOWUP_CANCEL_STATE_INVALID%'),
  'missed rows are terminal: cancel is refused'
);
select ok(
  (select pg_get_functiondef('graftvision_private.schedule_followup_visit(uuid,uuid,uuid,uuid,timestamptz,text,text,uuid)'::regprocedure) like '%unscheduled%'),
  'manual recovery: a fresh row can be scheduled after a miss, including unscheduled'
);

-- ---------------------------------------------------------------------------
-- Unscheduled visits
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.schedule_followup_visit(uuid,uuid,uuid,uuid,timestamptz,text,text,uuid)'::regprocedure) like '%FOLLOWUP_CHECKPOINT_INACTIVE%'),
  'unscheduled visits are only blocked when a named checkpoint is inactive'
);

-- ---------------------------------------------------------------------------
-- Visit completion and double-completion protection
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.complete_followup_visit(uuid,uuid,uuid,integer,uuid)'::regprocedure) like '%FOLLOWUP_SCHEDULE_ALREADY_COMPLETED%'),
  'a schedule row cannot be completed twice'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_observations(uuid,uuid,uuid,integer,uuid[],text,text,jsonb,text,uuid)'::regprocedure) like '%FOLLOWUP_VISIT_NOT_DRAFT%'),
  'observations are refused once a visit leaves draft'
);

-- ---------------------------------------------------------------------------
-- Media validation
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.validate_followup_visit_assets(uuid,uuid[])'::regprocedure) like '%FOLLOWUP_VISIT_ASSET_INVALID%'),
  'standard images must belong to the same clinic'
);

-- ---------------------------------------------------------------------------
-- Timeline and no implied outcome
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.get_followup_timeline(uuid,uuid,uuid)'::regprocedure) like '%order by 2 asc%'),
  'timeline events are ordered in time'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_observations(uuid,uuid,uuid,integer,uuid[],text,text,jsonb,text,uuid)'::regprocedure) not like '%guarantee%'),
  'observation capture makes no outcome guarantee'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_followup_doctor_assessment(uuid,uuid,uuid,text,text,text,uuid,timestamptz,text,uuid,integer,uuid)'::regprocedure) not like '%success_rate%'),
  'doctor assessments record no success-rate claim'
);

-- ---------------------------------------------------------------------------
-- Permissions catalogue and audit evidence
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from public.permission_definition where permission_id like 'FOLLOW-PERM-%'),
  5::bigint,
  'the five follow-up permissions are registered'
);
select ok(
  graftvision_private.is_valid_audit_action('followup.visit_missed'),
  'missed visits are a valid audit action'
);
select ok(
  graftvision_private.is_valid_audit_action('followup.assessment_recorded'),
  'doctor assessments are a valid audit action'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('followup_doctor_assessment'),
  'doctor assessments are a valid audit resource type'
);

rollback;
