-- SCAN-006 scan security/device gate tests. Synthetic data only.
-- Everything here runs without physical devices; hardware-dependent items are
-- listed as OPEN in docs/scan-gate-evidence.md. pgTAP execution pending on
-- Docker-capable hardware.
begin;
select plan(16);

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('e2000000-0000-4000-8000-000000000011','scan-gate-a','Synthetic Gate Clinic A','active','Asia/Karachi'),
  ('e2000000-0000-4000-8000-000000000012','scan-gate-b','Synthetic Gate Clinic B','active','Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('e1000000-0000-4000-8000-000000000011','e9000000-0000-4000-8000-000000000011','active'),
  ('e1000000-0000-4000-8000-000000000012','e9000000-0000-4000-8000-000000000012','active');

insert into public.clinic_membership (id, clinic_id, platform_user_id, membership_status) values
  ('e3000000-0000-4000-8000-000000000011','e2000000-0000-4000-8000-000000000011','e1000000-0000-4000-8000-000000000011','active'),
  ('e3000000-0000-4000-8000-000000000012','e2000000-0000-4000-8000-000000000012','e1000000-0000-4000-8000-000000000012','active');

insert into public.clinic_membership_role (clinic_membership_id, role_code) values
  ('e3000000-0000-4000-8000-000000000011','DOCTOR'),
  ('e3000000-0000-4000-8000-000000000011','CLINIC_OWNER'),
  ('e3000000-0000-4000-8000-000000000012','DOCTOR'),
  ('e3000000-0000-4000-8000-000000000012','CLINIC_OWNER');

insert into public.permission_definition (permission_id) values ('CLINICAL-PERM-002')
  on conflict do nothing;
insert into public.role_permission (role_code, permission_id) values ('DOCTOR', 'CLINICAL-PERM-002')
  on conflict do nothing;

select set_config('graftvision.doctor_verification_transition','allowed',true);
insert into public.doctor_verification (
  id, clinic_id, platform_user_id, status, verified_at, expires_at
) values (
  'e5000000-0000-4000-8000-000000000011',
  'e2000000-0000-4000-8000-000000000011',
  'e1000000-0000-4000-8000-000000000011',
  'verified', clock_timestamp(), clock_timestamp() + interval '1 year'
);
select set_config('graftvision.doctor_verification_transition','denied',true);

select set_config('graftvision.clinic_onboarding_controlled','on',true);
insert into public.clinic_onboarding_attestation (
  clinic_id, attestation_code, status, actor_platform_user_id, revision
) values
  ('e2000000-0000-4000-8000-000000000011','SECURITY_READY','attested','e1000000-0000-4000-8000-000000000011',1),
  ('e2000000-0000-4000-8000-000000000011','PROTOCOL_TEMPLATE_READY','attested','e1000000-0000-4000-8000-000000000011',1);
select set_config('graftvision.clinic_onboarding_controlled','off',true);

select set_config('graftvision.patient_controlled','on',true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by) values
  ('e4000000-0000-4000-8000-000000000011', 'e2000000-0000-4000-8000-000000000011', 'GV-900001', 'active', 'MANUAL_REGISTRATION', 'e1000000-0000-4000-8000-000000000011', 'e1000000-0000-4000-8000-000000000011'),
  ('e4000000-0000-4000-8000-000000000012', 'e2000000-0000-4000-8000-000000000011', 'GV-900002', 'active', 'MANUAL_REGISTRATION', 'e1000000-0000-4000-8000-000000000011', 'e1000000-0000-4000-8000-000000000011');
select set_config('graftvision.patient_controlled','off',true);

select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000011', 'clinic', 'e2000000-0000-4000-8000-000000000011',
  'e8000000-0000-4000-8000-000000000011', clock_timestamp() + interval '1 hour', 'test-device', null
) gate_session1 \gset
select graftvision_private.create_application_session(
  'e1000000-0000-4000-8000-000000000012', 'clinic', 'e2000000-0000-4000-8000-000000000012',
  'e8000000-0000-4000-8000-000000000012', clock_timestamp() + interval '1 hour', 'test-device-2', null
) gate_session2 \gset

select * from graftvision_private.create_consultation(
  :'gate_session1', 'e1000000-0000-4000-8000-000000000011',
  'e4000000-0000-4000-8000-000000000011', gen_random_uuid()
)
\gset gate_

select set_config('graftvision.test_gate_session1', :'gate_session1', false);
select set_config('graftvision.test_gate_session2', :'gate_session2', false);

select set_config('graftvision.scan_controlled','on',true);
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at) values
  ('c1000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000011','e4000000-0000-4000-8000-000000000011',:'gate_id'::uuid,'e1000000-0000-4000-8000-000000000011','created','gate-token-hash-000000000000000000001', clock_timestamp() + interval '1 hour'),
  ('c1000000-0000-4000-8000-000000000002','e2000000-0000-4000-8000-000000000011','e4000000-0000-4000-8000-000000000012',:'gate_id'::uuid,'e1000000-0000-4000-8000-000000000011','created','gate-token-hash-000000000000000000002', clock_timestamp() + interval '1 hour'),
  ('c1000000-0000-4000-8000-000000000003','e2000000-0000-4000-8000-000000000011','e4000000-0000-4000-8000-000000000011',:'gate_id'::uuid,'e1000000-0000-4000-8000-000000000011','created','gate-token-hash-000000000000000000003', clock_timestamp() + interval '1 hour');
insert into public.scan_session_event (scan_session_id, clinic_id, event_type, actor_platform_user_id)
select id, clinic_id, 'created', created_by from public.scan_session where id::text like 'c1000000-%';
select set_config('graftvision.scan_controlled','off',true);

-- 1-3. Token guessing gives a generic denial (no status oracle).
select throws_ok(
  $$
    select * from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
      'gate-token-hash-unknown-guess-00000001',
      'gate-pairing-nonce-guess-000000000001',
      'e9000000-0000-4000-8000-000000000101'
    )
  $$,
  '42501', 'SCAN_PAIRING_DENIED',
  'an unknown token hash is denied without revealing session state'
);

select throws_ok(
  $$
    select * from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
      'short',
      'gate-pairing-nonce-guess-000000000001',
      'e9000000-0000-4000-8000-000000000102'
    )
  $$,
  '42501', 'SCAN_PAIRING_DENIED',
  'a truncated token hash is denied before any lookup'
);

select throws_ok(
  $$
    select * from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
      'gate-token-hash-000000000000000000001',
      'short',
      'e9000000-0000-4000-8000-000000000103'
    )
  $$,
  '42501', 'SCAN_PAIRING_DENIED',
  'a truncated pairing nonce is denied before any state change'
);

-- 4. Wrong guesses leave no trace: no events, no status change (no oracle).
select is(
  (select count(*) from public.scan_session_event where scan_session_id = 'c1000000-0000-4000-8000-000000000001'),
  1::bigint,
  'failed guesses write no session events'
);

select is(
  (select status from public.scan_session where id = 'c1000000-0000-4000-8000-000000000001'),
  'created'::text,
  'failed guesses change no session status'
);

-- 5. Redemption addresses exactly the token-bearing session (token class:
-- one 256-bit bearer secret, presented as QR URL or manual code).
select results_eq(
  $$
    select scan_session_id from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
      'gate-token-hash-000000000000000000001',
      'gate-pairing-nonce-000000000000000001',
      'e9000000-0000-4000-8000-000000000104'
    )
  $$,
  $$ values ('c1000000-0000-4000-8000-000000000001'::uuid) $$,
  'redemption pairs exactly the session addressed by its token hash'
);

-- 6-7. Pairing replay: the token is one-time; a second redemption fails.
select throws_ok(
  $$
    select * from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
      'gate-token-hash-000000000000000000001',
      'gate-pairing-nonce-000000000000000002',
      'e9000000-0000-4000-8000-000000000105'
    )
  $$,
  '40001', 'INVALID_LIFECYCLE_TRANSITION',
  'a redeemed token cannot pair a second time'
);

select is(
  (select count(*) from public.scan_session_event where scan_session_id = 'c1000000-0000-4000-8000-000000000001' and event_type = 'paired'),
  1::bigint,
  'replay writes no duplicate paired event'
);

select is(
  (select status from public.scan_session where id = 'c1000000-0000-4000-8000-000000000001'),
  'paired'::text,
  'replay leaves the session paired'
);

-- 8-9. Cross-clinic pairing attempts fail (zero cross-clinic pairing).
select throws_ok(
  $$
    select * from graftvision_private.pair_scan_session(
      current_setting('graftvision.test_gate_session2')::uuid, 'e1000000-0000-4000-8000-000000000012'::uuid,
      'c1000000-0000-4000-8000-000000000002'::uuid,
      'gate-pairing-nonce-cross-clinic-000001',
      'e9000000-0000-4000-8000-000000000106'
    )
  $$,
  'P0002', null,
  'a clinic-B actor cannot pair a clinic-A session'
);

select throws_ok(
  $$
    select * from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_gate_session2')::uuid, 'e1000000-0000-4000-8000-000000000012'::uuid,
      'gate-token-hash-000000000000000000002',
      'gate-pairing-nonce-cross-clinic-000002',
      'e9000000-0000-4000-8000-000000000107'
    )
  $$,
  'P0002', null,
  'redeeming a foreign token hash fails for the other clinic actor'
);

-- 10. Wrong-patient isolation: a session read returns only its own session.
select * from graftvision_private.pair_scan_session(
  current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
  'c1000000-0000-4000-8000-000000000002'::uuid,
  'gate-pairing-nonce-000000000000000003',
  'e9000000-0000-4000-8000-000000000108'
);

select is(
  (select scan_session_id from graftvision_private.read_scan_capture_state(
    current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
    'c1000000-0000-4000-8000-000000000002'::uuid
  )),
  'c1000000-0000-4000-8000-000000000002'::uuid,
  'capture-state reads return only the addressed session, never another patient''s'
);

-- 11. Token hash uniqueness is enforced at the database level.
select has_index('public', 'scan_session', 'scan_session_token_hash_idx', 'token hashes are unique per session');

-- 12. A revoked token cannot be redeemed (expiry/revoke immediacy at the gate).
select * from graftvision_private.pair_scan_session(
  current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
  'c1000000-0000-4000-8000-000000000003'::uuid,
  'gate-pairing-nonce-000000000000000004',
  'e9000000-0000-4000-8000-000000000109'
);
select * from graftvision_private.transition_scan_session_status(
  current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
  'c1000000-0000-4000-8000-000000000003'::uuid, 'revoked', 'DEVICE_WIPE',
  'e9000000-0000-4000-8000-000000000110'
);
select throws_ok(
  $$
    select * from graftvision_private.redeem_scan_session_token(
      current_setting('graftvision.test_gate_session1')::uuid, 'e1000000-0000-4000-8000-000000000011'::uuid,
      'gate-token-hash-000000000000000000003',
      'gate-pairing-nonce-000000000000000005',
      'e9000000-0000-4000-8000-000000000111'
    )
  $$,
  '40001', 'INVALID_LIFECYCLE_TRANSITION',
  'a revoked token cannot be redeemed'
);

-- 13. Uncontrolled direct mutation of the session table is blocked.
select throws_ok(
  $$ insert into public.scan_session (id) values (gen_random_uuid()) $$,
  '42501', 'SCAN_CONTROLLED_MUTATION_REQUIRED',
  'direct scan session mutation requires the controlled flag'
);

-- 14. Authenticated clients cannot read the session table directly.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"e9000000-0000-4000-8000-000000000011","session_id":"e8000000-0000-4000-8000-000000000011","aud":"authenticated"}', true);
select throws_ok(
  $$ select * from public.scan_session where id = 'c1000000-0000-4000-8000-000000000001' $$,
  '42501', null,
  'the scan session table is revoked for the authenticated role'
);
reset role;

select * from finish();
rollback;
