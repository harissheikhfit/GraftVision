-- SECURITY-003 file malware hardening and quarantine capability tests.
-- Synthetic fixtures only. Every assertion runs inside this transaction and is rolled back.
-- pgTAP execution pending on Docker hardware (no live database in this environment).

begin;

create extension if not exists pgtap with schema extensions;

select plan(22);

-- ---------------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------------
insert into public.clinic (id, clinic_code, display_name, status)
values ('71111111-1111-4111-8111-111111111111', 'quarantine-clinic', 'Quarantine Clinic', 'active');

insert into public.platform_user (id, external_identity_id, status)
values ('72222222-2222-4222-8222-222222222222', 'quarantine-actor', 'active');

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values ('73333333-3333-4333-8333-333333333333', '71111111-1111-4111-8111-111111111111',
        'GV-000001', 'active', 'MANUAL_REGISTRATION',
        '72222222-2222-4222-8222-222222222222', '72222222-2222-4222-8222-222222222222');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision)
values ('74444444-4444-4444-8444-444444444444', '71111111-1111-4111-8111-111111111111',
        '73333333-3333-4333-8333-333333333333', 'in_progress',
        '72222222-2222-4222-8222-222222222222', '72222222-2222-4222-8222-222222222222', 1);
select set_config('graftvision.consultation_controlled', 'off', true);

select set_config('graftvision.scan_controlled', 'on', true);
insert into public.scan_session (id, clinic_id, patient_id, consultation_id, created_by, status, token_hash, expires_at)
values ('75555555-5555-4555-8555-555555555555', '71111111-1111-4111-8111-111111111111',
        '73333333-3333-4333-8333-333333333333', '74444444-4444-4444-8444-444444444444',
        '72222222-2222-4222-8222-222222222222', 'paired', 'synthetic-token-hash',
        clock_timestamp() + interval '1 hour');

insert into public.scan_capture_asset (id, clinic_id, patient_id, consultation_id, scan_session_id,
  capture_step, capture_revision, object_key, mime_type, byte_size, checksum, upload_status, created_by)
values ('76666666-6666-4666-8666-666666666666', '71111111-1111-4111-8111-111111111111',
  '73333333-3333-4333-8333-333333333333', '74444444-4444-4444-8444-444444444444',
  '75555555-5555-4555-8555-555555555555',
  'front', 1,
  'clinics/71111111-1111-4111-8111-111111111111/patients/73333333-3333-4333-8333-333333333333/consultations/74444444-4444-4444-8444-444444444444/clinical-image-original/front/76666666-6666-4666-8666-666666666666/v0001/original.png',
  'image/png', 1024, repeat('a', 64), 'uploaded',
  '72222222-2222-4222-8222-222222222222');
select set_config('graftvision.scan_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Ledger structure and access control
-- ---------------------------------------------------------------------------
select has_table('public', 'security_file_quarantine', 'quarantine ledger exists');
select has_function('graftvision_private', 'record_file_quarantine',
  array['uuid','uuid','text','text','text','text[]','uuid','text'],
  'hold placement is a controlled function');
select has_function('graftvision_private', 'release_file_quarantine',
  array['uuid','uuid','uuid','text'],
  'hold release is a controlled function');
select has_function('graftvision_private', 'is_asset_quarantined',
  array['uuid'],
  'clinical read paths can test the hold predicate');
select ok(
  (select relrowsecurity from pg_class where relname = 'security_file_quarantine'),
  'RLS enabled on the quarantine ledger'
);
select ok(
  (select relforcerowsecurity from pg_class where relname = 'security_file_quarantine'),
  'RLS forced on the quarantine ledger'
);

-- ---------------------------------------------------------------------------
-- Hold lifecycle
-- ---------------------------------------------------------------------------
select lives_ok(
  $$select graftvision_private.record_file_quarantine(
    '71111111-1111-4111-8111-111111111111',
    '76666666-6666-4666-8666-666666666666',
    repeat('b', 64),
    'held',
    'baseline',
    array['eicar_test_signature'],
    '72222222-2222-4222-8222-222222222222',
    'vendor scan pending'
  )$$,
  'valid quarantine hold records'
);

select ok(
  graftvision_private.is_asset_quarantined('76666666-6666-4666-8666-666666666666'),
  'asset is quarantined while the hold is open'
);

select throws_ok(
  $$select graftvision_private.record_file_quarantine(
    '71111111-1111-4111-8111-111111111111',
    '76666666-6666-4666-8666-666666666666',
    repeat('b', 64),
    'held',
    'baseline',
    '{}',
    '72222222-2222-4222-8222-222222222222',
    null
  )$$,
  '40001',
  'FILE_QUARANTINE_ALREADY_HELD',
  'second open hold on the same asset is rejected'
);

select throws_ok(
  $$select graftvision_private.record_file_quarantine(
    '71111111-1111-4111-8111-111111111111',
    '76666666-6666-4666-8666-666666666666',
    repeat('b', 64),
    'not_a_verdict',
    'baseline',
    '{}',
    '72222222-2222-4222-8222-222222222222',
    null
  )$$,
  '22023',
  'FILE_QUARANTINE_INVALID_VERDICT',
  'unknown verdict rejected'
);

select throws_ok(
  $$select graftvision_private.record_file_quarantine(
    '71111111-1111-4111-8111-111111111111',
    '76666666-6666-4666-8666-666666666666',
    'not-a-sha256',
    'held',
    'baseline',
    '{}',
    '72222222-2222-4222-8222-222222222222',
    null
  )$$,
  '22023',
  'FILE_QUARANTINE_INVALID_CHECKSUM',
  'malformed checksum rejected'
);

select throws_ok(
  $$select graftvision_private.record_file_quarantine(
    '71111111-1111-4111-8111-111111111111',
    '70000000-0000-4000-8000-000000000000',
    repeat('b', 64),
    'held',
    'baseline',
    '{}',
    '72222222-2222-4222-8222-222222222222',
    null
  )$$,
  '22023',
  'FILE_QUARANTINE_UNKNOWN_ASSET',
  'hold on an unknown asset rejected'
);

-- Release requires a note; the hold record is retained for audit.
select lives_ok(
  $$select graftvision_private.release_file_quarantine(
    (select id from public.security_file_quarantine
     where scan_capture_asset_id = '76666666-6666-4666-8666-666666666666' and released_at is null),
    '71111111-1111-4111-8111-111111111111',
    '72222222-2222-4222-8222-222222222222',
    'vendor scan cleared the asset'
  )$$,
  'release with a note succeeds'
);

select ok(
  not graftvision_private.is_asset_quarantined('76666666-6666-4666-8666-666666666666'),
  'asset is no longer quarantined after release'
);

select throws_ok(
  $$select graftvision_private.release_file_quarantine(
    (select id from public.security_file_quarantine limit 1),
    '71111111-1111-4111-8111-111111111111',
    '72222222-2222-4222-8222-222222222222',
    'second release attempt'
  )$$,
  '40001',
  'FILE_QUARANTINE_ALREADY_RELEASED',
  'double release rejected'
);

select throws_ok(
  $$select graftvision_private.release_file_quarantine(
    (select id from public.security_file_quarantine limit 1),
    '71111111-1111-4111-8111-111111111111',
    '72222222-2222-4222-8222-222222222222',
    null
  )$$,
  '22023',
  'FILE_QUARANTINE_INVALID_RELEASE_NOTE',
  'release without a note rejected'
);

-- Service-only write path: the authenticated role cannot insert directly.
set role authenticated;
prepare quarantine_direct_insert as
  insert into public.security_file_quarantine
    (clinic_id, scan_capture_asset_id, sha256, verdict, scanner, held_by)
  values ('71111111-1111-4111-8111-111111111111', '76666666-6666-4666-8666-666666666666',
          repeat('c', 64), 'held', 'baseline', '72222222-2222-4222-8222-222222222222');
select throws_ok('quarantine_direct_insert', '42501', null, 'authenticated role cannot insert directly');
reset role;

-- ---------------------------------------------------------------------------
-- Validation pipeline malware wiring
-- ---------------------------------------------------------------------------
select ok(
  (select position('malware_suspect' in pg_get_constraintdef(oid)) > 0
   from pg_constraint
   where conname = 'media_validation_receipt_reason_code_check'),
  'receipt reason_code admits malware_suspect'
);
select ok(
  (select position('malware_detected' in pg_get_constraintdef(oid)) > 0
   from pg_constraint
   where conname = 'media_validation_event_event_type_check'),
  'validation event_type admits malware_detected'
);
select has_function('graftvision_private', 'finalise_media_asset',
  array['uuid','uuid','uuid','uuid','text','text','text','boolean','integer','text','integer','integer','integer','boolean','boolean','boolean'],
  'finalisation carries the malware verdict parameter');
select ok(
  position('malware_suspect' in pg_get_functiondef(
    'graftvision_private.finalise_media_asset(uuid,uuid,uuid,uuid,text,text,text,boolean,integer,text,integer,integer,integer,boolean,boolean,boolean)'::regprocedure
  )) > 0,
  'finalisation quarantines malware-suspect assets'
);
select ok(
  position('is_asset_quarantined' in pg_get_functiondef(
    'graftvision_private.read_media_capture_completion(uuid,uuid,uuid)'::regprocedure
  )) > 0,
  'clinical completion excludes quarantined assets'
);

select * from finish();

rollback;
