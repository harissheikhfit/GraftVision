-- SCAN-005 reconnect / expiry / revoke / local-cleanup recovery tests. Synthetic data only.
-- pgTAP execution pending on Docker-capable hardware.
begin;
select plan(15);

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('e2000000-0000-4000-8000-000000000001','scan-rec-a','Synthetic Recovery Clinic A','active','Asia/Karachi'),
  ('e2000000-0000-4000-8000-000000000002','scan-rec-b','Synthetic Recovery Clinic B','active','Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('e1000000-0000-4000-8000-000000000001','e9000000-0000-4000-8000-000000000001','active'),
  ('e1000000-0000-4000-8000-000000000002','e9000000-0000-4000-8000-000000000002','active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('e3000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000001','active'),
  ('e3000000-0000-4000-8000-000000000002','e2000000-0000-4000-8000-000000000002','e1000000-0000-4000-8000-000000000002','active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('e3000000-0000-4000-8000-000000000001','DOCTOR'),
  ('e3000000-0000-4000-8000-000000000001','CLINIC_OWNER'),
  ('e3000000-0000-4000-8000-000000000002','DOCTOR'),
  ('e3000000-0000-4000-8000-000000000002','CLINIC_OWNER');

insert into public.permission_definition (permission_id) values ('CLINICAL-PERM-002')
  on conflict do nothing;
insert into public.role_permission (role_code, permission_id) values ('DOCTOR', 'CLINICAL-PERM-002')
  on conflict do nothing;

select set_config('graftvision.doctor_verification_transition','allowed',true);
insert into public.doctor_verification (
  id, clinic_id, platform_user_id, status, verified_at, expires_at
) values (
  'e5000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001',
  'e1000000-0000-4000-8000-000000000001',
  'verified', clock_timestamp(), clock_timestamp() + interval '1 year'
);
select set_config('graftvision.doctor_verification_transition','denied',true);

select set_config('graftvision.clinic_onboarding_controlled','on',true);
insert into public.clinic_onboarding_attestation (
  clinic_id, attestation_code, status, actor_platform_user_id, revision
) values
  ('e2000000-0000-4000-8000-000000000001','SECURITY_READY','attested','e1000000-0000-4000-8000-000000000001',1),
  ('e2000000-0000-4000-8000-000000000001','PROTOCOL_TEMPLATE_READY','attested','e1000000-0000-4000-8000-000000000001',1);
select set_config('graftvision.clinic_onboarding_controlled','off',true);

select set_config('graftvision.patient_controlled','on',true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by) values
  ('e4000000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', 'e1000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001');
select set_config('graftvision.patient_controlled','off',true);

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000001', 'clinic', 'e2000000-0000-4000-8000-000000000001',
  'e8000000-0000-4000-8000-000000000001', clock_timestamp() + interval '1 hour', 'test-device', null
) rec_session1 \gset
select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000002', 'clinic', 'e2000000-0000-4000-8000-000000000002',
  'e8000000-0000-4000-8000-000000000002', clock_timestamp() + interval '1 hour', 'test-device-2', null
) rec_session2 \gset

select * from graftvision_private.create_consultation(
  :'rec_session1', 'e1000000-0000-4000-8000-000000000001',
  'e4000000-0000-4000-8000-000000000001', gen_random_uuid()
)
\gset rec_

select set_config('graftvision.test_rec_session1', :'rec_session1', false);
select set_config('graftvision.test_rec_session2', :'rec_session2', false);

-- Controlled direct inserts: lifecycle/recovery is under test here, not session creation.
select set_config('graftvision.scan_controlled','on',true);
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('b1000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001','e4000000-0000-4000-8000-000000000001',:'rec_id'::uuid,'e1000000-0000-4000-8000-000000000001','created','rec-token-hash-000000000000000000000001', clock_timestamp() + interval '1 hour'),
  ('b1000000-0000-4000-8000-000000000002','e2000000-0000-4000-8000-000000000001','e4000000-0000-4000-8000-000000000001',:'rec_id'::uuid,'e1000000-0000-4000-8000-000000000001','created','rec-token-hash-000000000000000000000002', clock_timestamp() - interval '1 minute'),
  ('b1000000-0000-4000-8000-000000000003','e2000000-0000-4000-8000-000000000001','e4000000-0000-4000-8000-000000000001',:'rec_id'::uuid,'e1000000-0000-4000-8000-000000000001','created','rec-token-hash-000000000000000000000003', clock_timestamp() + interval '1 hour'),
  ('b1000000-0000-4000-8000-000000000004','e2000000-0000-4000-8000-000000000001','e4000000-0000-4000-8000-000000000001',:'rec_id'::uuid,'e1000000-0000-4000-8000-000000000001','created','rec-token-hash-000000000000000000000004', clock_timestamp() + interval '1 hour'),
  ('b1000000-0000-4000-8000-000000000005','e2000000-0000-4000-8000-000000000001','e4000000-0000-4000-8000-000000000001',:'rec_id'::uuid,'e1000000-0000-4000-8000-000000000001','created','rec-token-hash-000000000000000000000005', clock_timestamp() + interval '1 hour');
insert into public.scan_session_event (scan_session_id, clinic_id, event_type, actor_platform_user_id)
select id, clinic_id, 'created', created_by from public.scan_session where id::text like 'b1000000-%';
select set_config('graftvision.scan_controlled','off',true);

-- Pair the sessions that need a capture context (S1, S3, S5).
select * from graftvision_private.pair_scan_session(
  current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
  'b1000000-0000-4000-8000-000000000001'::uuid,
  'rec-pairing-nonce-0000000000000000000001',
  'd9000000-0000-4000-8000-000000000001'
);
select * from graftvision_private.pair_scan_session(
  current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
  'b1000000-0000-4000-8000-000000000003'::uuid,
  'rec-pairing-nonce-0000000000000000000003',
  'd9000000-0000-4000-8000-000000000003'
);
select * from graftvision_private.pair_scan_session(
  current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
  'b1000000-0000-4000-8000-000000000005'::uuid,
  'rec-pairing-nonce-0000000000000000000005',
  'd9000000-0000-4000-8000-000000000005'
);

-- 1-4. Revocation from the paired state (device wipe path).
select is(
  (select status from graftvision_private.transition_scan_session_status(
    current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
    'b1000000-0000-4000-8000-000000000001'::uuid, 'revoked', 'DEVICE_WIPE',
    'd9000000-0000-4000-8000-000000000011'
  )),
  'revoked'::text,
  'transition_scan_session_status revokes a paired session'
);

select is(
  (select revocation_reason from public.scan_session where id = 'b1000000-0000-4000-8000-000000000001'),
  'DEVICE_WIPE'::text,
  'revocation reason is persisted for the device-wipe path'
);

select is(
  (select count(*) from public.scan_session_event where scan_session_id = 'b1000000-0000-4000-8000-000000000001' and event_type = 'revoked'),
  1::bigint,
  'a revoked event row is written on revocation'
);

select is(
  (select count(*) from public.audit_event where resource_type = 'scan_session' and resource_id = 'b1000000-0000-4000-8000-000000000001' and action = 'scan_session.transition'),
  1::bigint,
  'revocation writes an audit row'
);

-- 5. Revocation is idempotent: the same key replays without a second event.
select is(
  (select revision from graftvision_private.transition_scan_session_status(
    current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
    'b1000000-0000-4000-8000-000000000004'::uuid, 'revoked', 'DEVICE_WIPE',
    'd9000000-0000-4000-8000-000000000014'
  )),
  (select revision from graftvision_private.transition_scan_session_status(
    current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
    'b1000000-0000-4000-8000-000000000004'::uuid, 'revoked', 'DEVICE_WIPE',
    'd9000000-0000-4000-8000-000000000014'
  )),
  'repeated revocation with the same idempotency key returns the same revision'
);

select is(
  (select count(*) from public.scan_session_event where scan_session_id = 'b1000000-0000-4000-8000-000000000004' and event_type = 'revoked'),
  1::bigint,
  'idempotent revocation writes no duplicate revoked event'
);

-- 6-7. Revocation takes effect immediately on capture reads and uploads.
select throws_ok(
  $$
    select * from graftvision_private.read_scan_capture_state(
      current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
      'b1000000-0000-4000-8000-000000000001'::uuid
    )
  $$,
  '42501', 'SCAN_CAPTURE_DENIED',
  'a revoked session denies capture-state reads immediately'
);

select throws_ok(
  $$
    select * from graftvision_private.authorise_scan_capture_upload(
      current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
      'b2000000-0000-4000-8000-000000000001'::uuid, 'b1000000-0000-4000-8000-000000000001'::uuid,
      'front', 1, 'image/jpeg'
    )
  $$,
  '42501', 'SCAN_CAPTURE_DENIED',
  'a revoked session denies upload authorisation immediately'
);

-- 8. Confirmed work is protected: completed sessions cannot be revoked.
select * from graftvision_private.transition_scan_session_status(
  current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
  'b1000000-0000-4000-8000-000000000005'::uuid, 'completed', null,
  'd9000000-0000-4000-8000-000000000015'
);
select throws_ok(
  $$
    select * from graftvision_private.transition_scan_session_status(
      current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
      'b1000000-0000-4000-8000-000000000005'::uuid, 'revoked', 'DEVICE_WIPE',
      'd9000000-0000-4000-8000-000000000016'
    )
  $$,
  '40001', 'INVALID_LIFECYCLE_TRANSITION',
  'a completed session cannot be revoked'
);

-- 9-11. Expiry flips a stale created session at pairing time.
select throws_ok(
  $$
    select * from graftvision_private.pair_scan_session(
      current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
      'b1000000-0000-4000-8000-000000000002'::uuid,
      'rec-pairing-nonce-0000000000000000000002',
      'd9000000-0000-4000-8000-000000000002'
    )
  $$,
  '40001', 'SCAN_SESSION_EXPIRED',
  'pairing a session past its expiry fails closed'
);

select is(
  (select status from public.scan_session where id = 'b1000000-0000-4000-8000-000000000002'),
  'expired'::text,
  'the stale session is flipped to expired by the failed pairing'
);

select is(
  (select count(*) from public.scan_session_event where scan_session_id = 'b1000000-0000-4000-8000-000000000002' and event_type = 'expired'),
  1::bigint,
  'an expired event row is written on auto-expiry'
);

-- 12-13. Expiry is enforced on reads/uploads even for a paired session whose
-- expiry lapsed afterwards (no indefinite offline capture).
select set_config('graftvision.scan_controlled','on',true);
update public.scan_session
set expires_at = clock_timestamp() - interval '1 minute'
where id = 'b1000000-0000-4000-8000-000000000003';
select set_config('graftvision.scan_controlled','off',true);

select throws_ok(
  $$
    select * from graftvision_private.read_scan_capture_state(
      current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
      'b1000000-0000-4000-8000-000000000003'::uuid
    )
  $$,
  '42501', 'SCAN_CAPTURE_DENIED',
  'a paired session past expiry denies capture-state reads'
);

select throws_ok(
  $$
    select * from graftvision_private.authorise_scan_capture_upload(
      current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
      'b2000000-0000-4000-8000-000000000003'::uuid, 'b1000000-0000-4000-8000-000000000003'::uuid,
      'front', 1, 'image/jpeg'
    )
  $$,
  '42501', 'SCAN_CAPTURE_DENIED',
  'a paired session past expiry denies upload authorisation'
);

-- 14. A revoked session cannot be re-paired: reissue requires a fresh session.
select throws_ok(
  $$
    select * from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_rec_session1')::uuid, 'e1000000-0000-4000-8000-000000000001'::uuid,
      'rec-token-hash-000000000000000000000001',
      'rec-pairing-nonce-0000000000000000000099',
      'd9000000-0000-4000-8000-000000000099'
    )
  $$,
  '40001', 'INVALID_LIFECYCLE_TRANSITION',
  'a revoked token cannot re-pair the session'
);

select * from finish();
rollback;
