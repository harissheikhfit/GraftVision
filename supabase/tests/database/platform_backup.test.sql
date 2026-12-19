-- OBSERVE-004 backup monitoring tests: coverage recomputation, consecutive
-- failures, fail-closed rule semantics, worker/owner gating, synthetic
-- restore drills, restore request ledger, tenant isolation, and audit.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(63);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_table('public', 'clinic_backup_status', 'clinic backup status table exists');
select has_table('public', 'backup_event', 'backup event table exists');
select has_table('public', 'restore_drill', 'restore drill table exists');
select has_table('public', 'clinic_restore_request', 'clinic restore request table exists');
select has_function(
  'graftvision_private', 'observe_backup_rule',
  array[]::text[],
  'backup rule loader function exists'
);
select has_function(
  'graftvision_private', 'backup_operator_actor_type',
  array['uuid', 'uuid'],
  'backup operator gate function exists'
);
select has_function(
  'graftvision_private', 'require_platform_owner_operator',
  array['uuid', 'uuid'],
  'platform owner operator gate function exists'
);
select has_function(
  'graftvision_private', 'record_backup_result',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'bigint', 'text', 'integer', 'text'],
  'controlled backup result function exists with exact positional args'
);
select has_function(
  'graftvision_private', 'record_restore_drill',
  array['uuid', 'uuid', 'uuid', 'text', 'text', 'boolean', 'text'],
  'controlled restore drill function exists with exact positional args'
);
select has_function(
  'graftvision_private', 'trigger_clinic_restore',
  array['uuid', 'uuid', 'uuid', 'text'],
  'controlled restore request function exists with exact positional args'
);

select col_not_null('public', 'clinic_backup_status', 'coverage_pct', 'coverage pct is required');
select col_not_null('public', 'backup_event', 'clinic_id', 'backup events are tenant bound');
select col_not_null('public', 'backup_event', 'duration_ms', 'backup duration is required');

select policies_are('public', 'clinic_backup_status', array[]::name[], 'ordinary backup status access is denied');
select policies_are('public', 'backup_event', array[]::name[], 'ordinary backup event access is denied');
select policies_are('public', 'restore_drill', array[]::name[], 'ordinary restore drill access is denied');
select policies_are('public', 'clinic_restore_request', array[]::name[], 'ordinary restore request access is denied');

select ok(
  (select pg_get_functiondef('graftvision_private.record_backup_result(uuid,uuid,uuid,text,text,bigint,text,integer,text)'::regprocedure) like '%OBSERVE_RULE_UNAVAILABLE%'),
  'backup result fails closed without the backup rule'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_backup_result(uuid,uuid,uuid,text,text,bigint,text,integer,text)'::regprocedure) like '%for update%'),
  'backup result re-checks status under lock'
);
select ok(
  (select pg_get_functiondef('graftvision_private.backup_operator_actor_type(uuid,uuid)'::regprocedure) like '%OBSERVE_BACKUP_FORBIDDEN%'),
  'backup operator gate denies callers without worker or owner authority'
);
select ok(
  (select pg_get_functiondef('graftvision_private.record_backup_result(uuid,uuid,uuid,text,text,bigint,text,integer,text)'::regprocedure) like '%OBSERVE_BACKUP_ERROR_CODE_INVALID%'),
  'backup result enforces the closed error vocabulary'
);
select ok(
  (select pg_get_functiondef('graftvision_private.trigger_clinic_restore(uuid,uuid,uuid,text)'::regprocedure) like '%OBSERVE_RESTORE_REASON_REQUIRED%'),
  'restore request requires a mandatory reason'
);
select ok(
  (select pg_get_functiondef('graftvision_private.trigger_clinic_restore(uuid,uuid,uuid,text)'::regprocedure) like '%OBSERVE_RESTORE_ALREADY_REQUESTED%'),
  'restore request is idempotent on the logical clinic identity'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_backup_event_immutable()'::regprocedure) like '%OBSERVE_BACKUP_EVENT_IMMUTABLE%'),
  'backup events are immutable'
);
select ok(
  (select pg_get_functiondef('graftvision_private.enforce_restore_drill_immutable()'::regprocedure) like '%OBSERVE_RESTORE_DRILL_IMMUTABLE%'),
  'restore drills are immutable'
);

-- ---------------------------------------------------------------------------
-- Audit catalog entries
-- ---------------------------------------------------------------------------

select ok(graftvision_private.is_valid_audit_action('platform.backup_recorded'), 'backup recorded audit action registered');
select ok(graftvision_private.is_valid_audit_action('platform.restore_drill_recorded'), 'restore drill audit action registered');
select ok(graftvision_private.is_valid_audit_action('platform.restore_requested'), 'restore requested audit action registered');
select ok(graftvision_private.is_valid_audit_resource_type('backup_event'), 'backup_event resource type registered');
select ok(graftvision_private.is_valid_audit_resource_type('clinic_backup_status'), 'clinic_backup_status resource type registered');
select ok(graftvision_private.is_valid_audit_resource_type('restore_drill'), 'restore_drill resource type registered');
select ok(graftvision_private.is_valid_audit_resource_type('clinic_restore_request'), 'clinic_restore_request resource type registered');

-- ---------------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------------

insert into public.clinic(id, clinic_code, display_name, status, timezone)
values
  ('94000000-0000-4000-8000-000000000001', 'face-test-a', 'FACE Synthetic Clinic A', 'active', 'Asia/Karachi'),
  ('94000000-0000-4000-8000-000000000002', 'face-test-b', 'FACE Synthetic Clinic B', 'active', 'Asia/Karachi');

select graftvision_private.bootstrap_first_platform_owner(
  '95000000-0000-4000-8000-000000000001', 'haris.sheikh@example.test'
);

select graftvision_private.create_application_session(
  '95000000-0000-4000-8000-000000000001', 'platform', null,
  '95000000-0000-4000-8000-0000000000a1', clock_timestamp() + interval '1 hour', 'owner', null
) as owner_session \gset

select graftvision_private.set_test_tenant_context('95000000-0000-4000-8000-000000000001', null);

-- ---------------------------------------------------------------------------
-- Fail-closed rule semantics
-- ---------------------------------------------------------------------------

select set_config('graftvision.backup_worker', 'on', true);

select throws_ok(
  $$select * from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'database', 'success', 1024, 'abc123', 5000, null)$$,
  '22023',
  'OBSERVE_RULE_UNAVAILABLE',
  'backup recording fails closed without the backup rule'
);

select is(
  (select version from graftvision_private.register_clinical_rule(
    :'owner_session', '95000000-0000-4000-8000-000000000001', 'observe.backup_v1',
    '{"description":"Backup monitoring policy v1 (OBSERVE-004).","resource_types":["measurement_version"],"material_fields":["backup_status"],"retention_days":30}'::jsonb,
    '95b00000-0000-4000-8000-000000000001'
  )),
  1,
  'platform owner registers the backup rule'
);

-- ---------------------------------------------------------------------------
-- Coverage progression and consecutive failures
-- ---------------------------------------------------------------------------

select is(
  (select coverage_pct from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'database', 'success', 1024, 'abc123', 5000, null)),
  50::numeric,
  'database success sets coverage to 50'
);
select is(
  (select consecutive_failures from public.clinic_backup_status where clinic_id = '94000000-0000-4000-8000-000000000001'),
  0,
  'success resets consecutive failures'
);
select is(
  (select coverage_pct from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'storage', 'success', 2048, 'def456', 7000, null)),
  100::numeric,
  'storage success sets coverage to 100'
);
select is(
  (select consecutive_failures from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'database', 'failed', null, null, 120000, 'BACKUP_TIMEOUT')),
  1,
  'failure increments consecutive failures'
);
select is(
  (select coverage_pct from public.clinic_backup_status where clinic_id = '94000000-0000-4000-8000-000000000001'),
  100::numeric,
  'coverage keeps prior successes inside the retention window'
);
select ok(
  (select last_successful_backup_at is not null from public.clinic_backup_status where clinic_id = '94000000-0000-4000-8000-000000000001'),
  'last successful backup timestamp recorded'
);
select is(
  (select consecutive_failures from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'database', 'success', 512, null, 3000, null)),
  0,
  'later success resets consecutive failures'
);

-- ---------------------------------------------------------------------------
-- Input validation
-- ---------------------------------------------------------------------------

select throws_ok(
  $$select * from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'tape', 'success', null, null, 1000, null)$$,
  '22023',
  'OBSERVE_BACKUP_TYPE_INVALID',
  'unknown backup type rejected'
);
select throws_ok(
  $$select * from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'database', 'success', null, null, 1000, 'BACKUP_TIMEOUT')$$,
  '22023',
  'OBSERVE_BACKUP_ERROR_CODE_INVALID',
  'error code on success rejected'
);
select throws_ok(
  $$select * from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'database', 'failed', null, null, 1000, 'DISK_ON_FIRE')$$,
  '22023',
  'OBSERVE_BACKUP_ERROR_CODE_INVALID',
  'error code outside the closed vocabulary rejected'
);
select throws_ok(
  $$select * from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000099', 'database', 'success', null, null, 1000, null)$$,
  '22023',
  'OBSERVE_CLINIC_NOT_FOUND',
  'unknown clinic rejected'
);

-- A rule version with a non-positive retention window fails closed, and the
-- owner restores service by registering a corrected version.
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'owner_session', '95000000-0000-4000-8000-000000000001', 'observe.backup_v1',
    '{"description":"Backup monitoring policy v1 (OBSERVE-004).","resource_types":["measurement_version"],"material_fields":["backup_status"],"retention_days":-5}'::jsonb,
    '95c00000-0000-4000-8000-000000000001'
  )),
  2,
  'platform owner registers backup rule version 2 with bad retention'
);
select throws_ok(
  $$select * from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000001', 'database', 'success', null, null, 1000, null)$$,
  '22023',
  'OBSERVE_RULE_UNAVAILABLE',
  'non-positive retention window fails closed'
);
select is(
  (select version from graftvision_private.register_clinical_rule(
    :'owner_session', '95000000-0000-4000-8000-000000000001', 'observe.backup_v1',
    '{"description":"Backup monitoring policy v1 (OBSERVE-004).","resource_types":["measurement_version"],"material_fields":["backup_status"],"retention_days":30}'::jsonb,
    '95d00000-0000-4000-8000-000000000001'
  )),
  3,
  'platform owner restores service with backup rule version 3'
);

-- ---------------------------------------------------------------------------
-- Authority gating
-- ---------------------------------------------------------------------------

select set_config('graftvision.backup_worker', 'off', true);

select throws_ok(
  $$select * from graftvision_private.record_backup_result('95000000-0000-4000-8000-000000000099', '95000000-0000-4000-8000-000000000099', '94000000-0000-4000-8000-000000000001', 'database', 'success', null, null, 1000, null)$$,
  '42501',
  'OBSERVE_BACKUP_FORBIDDEN',
  'unknown caller is denied backup recording'
);

select set_config('graftvision.backup_worker', 'on', true);

-- ---------------------------------------------------------------------------
-- Tenant isolation
-- ---------------------------------------------------------------------------

select ok(
  not exists (select 1 from public.clinic_backup_status where clinic_id = '94000000-0000-4000-8000-000000000002'),
  'tenant isolation: clinic B untouched by clinic A reports'
);
select is(
  (select coverage_pct from graftvision_private.record_backup_result(null, null, '94000000-0000-4000-8000-000000000002', 'database', 'success', 100, null, 1000, null)),
  50::numeric,
  'clinic B coverage is independent of clinic A'
);

-- ---------------------------------------------------------------------------
-- Restore drills (owner-only)
-- ---------------------------------------------------------------------------

select ok(
  (select graftvision_private.record_restore_drill(:'owner_session', '95000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001', 'synthetic', 'success', true, 'synthetic drill ok')) is not null,
  'restore drill recorded'
);
select ok(
  (select last_restore_drill_at is not null from public.clinic_backup_status where clinic_id = '94000000-0000-4000-8000-000000000001'),
  'last restore drill timestamp recorded'
);
select ok(
  exists (select 1 from public.restore_drill where clinic_id = '94000000-0000-4000-8000-000000000001' and tenant_integrity_ok and performed_by = '95000000-0000-4000-8000-000000000001'),
  'drill records tenant integrity attestation and performer'
);
select throws_ok(
  format(
    $sql$select graftvision_private.record_restore_drill(%L::uuid, %L::uuid, '94000000-0000-4000-8000-000000000001', 'live', 'success', true, null)$sql$,
    :'owner_session', '95000000-0000-4000-8000-000000000001'
  ),
  '22023',
  'OBSERVE_DRILL_TYPE_INVALID',
  'non-synthetic drill type rejected'
);
select throws_ok(
  $$select graftvision_private.record_restore_drill(null, null, '94000000-0000-4000-8000-000000000001', 'synthetic', 'success', true, null)$$,
  '42501',
  'OBSERVE_BACKUP_FORBIDDEN',
  'backup worker cannot record restore drills'
);

-- ---------------------------------------------------------------------------
-- Restore request ledger (owner-only, request only)
-- ---------------------------------------------------------------------------

select ok(
  (select graftvision_private.trigger_clinic_restore(:'owner_session', '95000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001', 'Quarterly DR validation')) is not null,
  'restore request recorded'
);
select throws_ok(
  format(
    $sql$select graftvision_private.trigger_clinic_restore(%L::uuid, %L::uuid, '94000000-0000-4000-8000-000000000002', '   ')$sql$,
    :'owner_session', '95000000-0000-4000-8000-000000000001'
  ),
  '22023',
  'OBSERVE_RESTORE_REASON_REQUIRED',
  'blank restore reason rejected'
);
select throws_ok(
  format(
    $sql$select graftvision_private.trigger_clinic_restore(%L::uuid, %L::uuid, '94000000-0000-4000-8000-000000000001', 'Second request while one is pending')$sql$,
    :'owner_session', '95000000-0000-4000-8000-000000000001'
  ),
  '22023',
  'OBSERVE_RESTORE_ALREADY_REQUESTED',
  'duplicate pending restore request rejected'
);
select ok(
  exists (select 1 from public.audit_event where action = 'platform.restore_requested' and resource_type = 'clinic_restore_request'),
  'restore request writes audit'
);

-- ---------------------------------------------------------------------------
-- Immutability and audit
-- ---------------------------------------------------------------------------

select throws_ok(
  $$update public.backup_event set status = 'failed'$$,
  '55000',
  'OBSERVE_BACKUP_EVENT_IMMUTABLE',
  'backup events cannot be updated'
);
select throws_ok(
  $$delete from public.restore_drill$$,
  '55000',
  'OBSERVE_RESTORE_DRILL_IMMUTABLE',
  'restore drills cannot be deleted'
);
select ok(
  exists (select 1 from public.audit_event where action = 'platform.backup_recorded' and resource_type = 'backup_event'),
  'backup recording writes audit'
);

rollback;
