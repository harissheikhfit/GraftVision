-- SCAN-004 realtime scan session/capture event contract tests. Synthetic data only.
-- Covers scoped channels, cross-tenant isolation, event IDs, monotonic
-- sequence numbers, idempotent replay (dedupe), gap reconciliation on
-- reconnect, and the connection acknowledgement protocol.
-- pgTAP execution pending on Docker-capable hardware.
begin;
select plan(20);

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('e2000000-0000-4000-8000-000000000021','scan-rt-a','Synthetic Realtime Clinic A','active','Asia/Karachi'),
  ('e2000000-0000-4000-8000-000000000022','scan-rt-b','Synthetic Realtime Clinic B','active','Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('e1000000-0000-4000-8000-000000000021','e9000000-0000-4000-8000-000000000021','active'),
  ('e1000000-0000-4000-8000-000000000022','e9000000-0000-4000-8000-000000000022','active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('e3000000-0000-4000-8000-000000000021','e2000000-0000-4000-8000-000000000021','e1000000-0000-4000-8000-000000000021','active'),
  ('e3000000-0000-4000-8000-000000000022','e2000000-0000-4000-8000-000000000022','e1000000-0000-4000-8000-000000000022','active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('e3000000-0000-4000-8000-000000000021','DOCTOR'),
  ('e3000000-0000-4000-8000-000000000021','CLINIC_OWNER'),
  ('e3000000-0000-4000-8000-000000000022','DOCTOR'),
  ('e3000000-0000-4000-8000-000000000022','CLINIC_OWNER');

insert into public.permission_definition (permission_id) values ('CLINICAL-PERM-002')
  on conflict do nothing;
insert into public.role_permission (role_code, permission_id) values ('DOCTOR', 'CLINICAL-PERM-002')
  on conflict do nothing;

select set_config('graftvision.doctor_verification_transition','allowed',true);
insert into public.doctor_verification (
  id, clinic_id, platform_user_id, status, verified_at, expires_at
) values
  ('e5000000-0000-4000-8000-000000000021','e2000000-0000-4000-8000-000000000021','e1000000-0000-4000-8000-000000000021','verified', clock_timestamp(), clock_timestamp() + interval '1 year'),
  ('e5000000-0000-4000-8000-000000000022','e2000000-0000-4000-8000-000000000022','e1000000-0000-4000-8000-000000000022','verified', clock_timestamp(), clock_timestamp() + interval '1 year');
select set_config('graftvision.doctor_verification_transition','denied',true);

select set_config('graftvision.clinic_onboarding_controlled','on',true);
insert into public.clinic_onboarding_attestation (
  clinic_id, attestation_code, status, actor_platform_user_id, revision
) values
  ('e2000000-0000-4000-8000-000000000021','SECURITY_READY','attested','e1000000-0000-4000-8000-000000000021',1),
  ('e2000000-0000-4000-8000-000000000021','PROTOCOL_TEMPLATE_READY','attested','e1000000-0000-4000-8000-000000000021',1),
  ('e2000000-0000-4000-8000-000000000022','SECURITY_READY','attested','e1000000-0000-4000-8000-000000000022',1),
  ('e2000000-0000-4000-8000-000000000022','PROTOCOL_TEMPLATE_READY','attested','e1000000-0000-4000-8000-000000000022',1);
select set_config('graftvision.clinic_onboarding_controlled','off',true);

select set_config('graftvision.patient_controlled','on',true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by) values
  ('e4000000-0000-4000-8000-000000000021','e2000000-0000-4000-8000-000000000021','GV-900001','active','MANUAL_REGISTRATION','e1000000-0000-4000-8000-000000000021','e1000000-0000-4000-8000-000000000021'),
  ('e4000000-0000-4000-8000-000000000022','e2000000-0000-4000-8000-000000000022','GV-900002','active','MANUAL_REGISTRATION','e1000000-0000-4000-8000-000000000022','e1000000-0000-4000-8000-000000000022');
select set_config('graftvision.patient_controlled','off',true);

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000021', 'clinic', 'e2000000-0000-4000-8000-000000000021',
  'e8000000-0000-4000-8000-000000000021', clock_timestamp() + interval '1 hour', 'test-device', null
) rt_session1 \gset
select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000022', 'clinic', 'e2000000-0000-4000-8000-000000000022',
  'e8000000-0000-4000-8000-000000000022', clock_timestamp() + interval '1 hour', 'test-device-2', null
) rt_session2 \gset

select * from graftvision_private.create_consultation(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'e4000000-0000-4000-8000-000000000021', gen_random_uuid()
)
\gset rt_a_
select * from graftvision_private.create_consultation(
  :'rt_session2', 'e1000000-0000-4000-8000-000000000022',
  'e4000000-0000-4000-8000-000000000022', gen_random_uuid()
)
\gset rt_b_

-- psql variables do not interpolate inside throws_ok $$...$$ blocks, so
-- mirror the session IDs into settings for the negative cases.
select set_config('graftvision.test_rt_session1', :'rt_session1', false);
select set_config('graftvision.test_rt_session2', :'rt_session2', false);

select set_config('graftvision.scan_controlled','on',true);
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('c1000000-0000-4000-8000-000000000021','e2000000-0000-4000-8000-000000000021','e4000000-0000-4000-8000-000000000021',:'rt_a_id'::uuid,'e1000000-0000-4000-8000-000000000021','paired','rt-token-hash-000000000000000000021', clock_timestamp() + interval '1 hour'),
  ('c1000000-0000-4000-8000-000000000022','e2000000-0000-4000-8000-000000000022','e4000000-0000-4000-8000-000000000022',:'rt_b_id'::uuid,'e1000000-0000-4000-8000-000000000022','paired','rt-token-hash-000000000000000000022', clock_timestamp() + interval '1 hour');
select set_config('graftvision.scan_controlled','off',true);

-- Join-time connection acknowledgement: the server names the exact scoped
-- channel and reports the head sequence for reconciliation.
select * from graftvision_private.authorise_scan_realtime_channel(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021', 'c1000000-0000-4000-8000-000000000021'
) ch \gset

select is(:'ch_channel',
  'scan.e2000000-0000-4000-8000-000000000021.c1000000-0000-4000-8000-000000000021',
  'channel is exactly scoped as scan.{clinicId}.{scanSessionId}; no global broadcasts');
select is(:'ch_clinic_id'::text, 'e2000000-0000-4000-8000-000000000021',
  'join acknowledgement carries the clinic binding');
select is(:'ch_current_sequence'::int, 0,
  'join acknowledgement reports head sequence 0 before any event');

-- Publish two events with distinct idempotency keys.
select * from graftvision_private.publish_scan_realtime_event(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'c1000000-0000-4000-8000-000000000021',
  'scan.capture.step_completed', 'scan_capture_asset', 'c1000000-0000-4000-8000-000000000021',
  'device', '{"step_code":"front","asset_id":"c1000000-0000-4000-8000-000000000021"}'::jsonb,
  'd1000000-0000-4000-8000-000000000021'
) pub1 \gset

select is(:'pub1_sequence_number'::int, 1, 'first event takes sequence 1');
select is(:'pub1_is_new', true, 'first publish is new');

select * from graftvision_private.publish_scan_realtime_event(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'c1000000-0000-4000-8000-000000000021',
  'scan.capture.step_retaken', 'scan_capture_asset', 'c1000000-0000-4000-8000-000000000021',
  'device', '{"step_code":"front","retake_count":1}'::jsonb,
  'd1000000-0000-4000-8000-000000000022'
) pub2 \gset

select is(:'pub2_sequence_number'::int, 2, 'sequence numbers are monotonic per session');

-- Idempotent replay with the same key returns the original event: dedupe.
select * from graftvision_private.publish_scan_realtime_event(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'c1000000-0000-4000-8000-000000000021',
  'scan.capture.step_retaken', 'scan_capture_asset', 'c1000000-0000-4000-8000-000000000021',
  'device', '{"step_code":"front","retake_count":1}'::jsonb,
  'd1000000-0000-4000-8000-000000000022'
) replay \gset

select is(:'replay_is_new', false, 'idempotent replay is not a new event');
select is(:'replay_sequence_number'::int, 2, 'idempotent replay keeps the original sequence');
select is((select count(*)::int from public.scan_realtime_event
  where scan_session_id = 'c1000000-0000-4000-8000-000000000021'), 2,
  'replay wrote no duplicate event row');

-- Reconnect reconciliation: the outbox replays only events after the last
-- seen sequence, in order, within the same session scope.
select is((select count(*)::int from graftvision_private.read_scan_realtime_outbox(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'c1000000-0000-4000-8000-000000000021', 0, 100)), 2,
  'outbox read from 0 returns both events in sequence order');
select is((select min(sequence_number)::int from graftvision_private.read_scan_realtime_outbox(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'c1000000-0000-4000-8000-000000000021', 1, 100)), 2,
  'outbox read from 1 returns only the event the client missed');

-- Connection acknowledgement: monotonic per device role, bounded by the head.
select * from graftvision_private.acknowledge_scan_realtime_session(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'c1000000-0000-4000-8000-000000000021',
  'device', 'e7000000-0000-4000-8000-000000000021', 2
) ack1 \gset

select is(:'ack1_acknowledged_sequence'::int, 2, 'ack records the consumed sequence');
select is(:'ack1_current_sequence'::int, 2, 'ack answers with the current head sequence');

select * from graftvision_private.acknowledge_scan_realtime_session(
  :'rt_session1', 'e1000000-0000-4000-8000-000000000021',
  'c1000000-0000-4000-8000-000000000021',
  'device', 'e7000000-0000-4000-8000-000000000022', 1
) ack2 \gset

select is(:'ack2_acknowledged_sequence'::int, 2,
  'ack never moves the consumed marker backwards');

select throws_ok($$
  select * from graftvision_private.acknowledge_scan_realtime_session(
    current_setting('graftvision.test_rt_session1')::uuid, 'e1000000-0000-4000-8000-000000000021',
    'c1000000-0000-4000-8000-000000000021',
    'device', 'e7000000-0000-4000-8000-000000000023', 99
  )
$$, 'P0001', 'acknowledging beyond the head sequence is rejected');

-- Cross-tenant isolation: clinic B cannot publish, join, or read clinic A's
-- session events.
select throws_ok($$
  select * from graftvision_private.publish_scan_realtime_event(
    current_setting('graftvision.test_rt_session2')::uuid, 'e1000000-0000-4000-8000-000000000022',
    'c1000000-0000-4000-8000-000000000021',
    'scan.session.revoked', 'scan_session', 'c1000000-0000-4000-8000-000000000021',
    'laptop', '{"status":"revoked"}'::jsonb,
    'd1000000-0000-4000-8000-000000000023'
  )
$$, 'P0001', 'cross-tenant publish is denied');

select throws_ok($$
  select * from graftvision_private.authorise_scan_realtime_channel(
    current_setting('graftvision.test_rt_session2')::uuid, 'e1000000-0000-4000-8000-000000000022',
    'c1000000-0000-4000-8000-000000000021'
  )
$$, 'P0001', 'cross-tenant channel join is denied');

select throws_ok($$
  select * from graftvision_private.read_scan_realtime_outbox(
    current_setting('graftvision.test_rt_session2')::uuid, 'e1000000-0000-4000-8000-000000000022',
    'c1000000-0000-4000-8000-000000000021', 0, 100
  )
$$, 'P0001', 'cross-tenant outbox read is denied');

-- Payload discipline: the key allowlist rejects clinical or foreign content.
select throws_ok($$
  select * from graftvision_private.publish_scan_realtime_event(
    current_setting('graftvision.test_rt_session1')::uuid, 'e1000000-0000-4000-8000-000000000021',
    'c1000000-0000-4000-8000-000000000021',
    'scan.capture.step_completed', 'scan_capture_asset', 'c1000000-0000-4000-8000-000000000021',
    'device', '{"diagnosis":"androgenetic alopecia"}'::jsonb,
    'd1000000-0000-4000-8000-000000000024'
  )
$$, '23514', 'payload keys outside the operational allowlist are rejected');

select throws_ok($$
  select * from graftvision_private.publish_scan_realtime_event(
    current_setting('graftvision.test_rt_session1')::uuid, 'e1000000-0000-4000-8000-000000000021',
    'c1000000-0000-4000-8000-000000000021',
    'scan.diagnosis.ready', 'scan_session', 'c1000000-0000-4000-8000-000000000021',
    'system', '{"status":"ready"}'::jsonb,
    'd1000000-0000-4000-8000-000000000025'
  )
$$, '23514', 'event types outside the contract vocabulary are rejected');

rollback;
