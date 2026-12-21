-- SECURITY-002 rate/abuse security signal ledger tests.
-- Synthetic fixtures only. Every assertion runs inside this transaction and is rolled back.

begin;

create extension if not exists pgtap with schema extensions;

select plan(16);

insert into public.clinic (id, clinic_code, display_name, status)
values ('f2000000-0000-4000-8000-000000000001', 'signal-clinic', 'Signal Clinic', 'active');

select has_table('public', 'security_signal', 'security_signal exists');

-- Valid signal records and returns an id.
select lives_ok(
  $$select graftvision_private.record_security_signal(
    null,
    'rate_limit_exceeded',
    'login:user@example.test:0123456789abcdef0123456789abcdef',
    '0123456789abcdef0123456789abcdef',
    'login',
    '{"limit": 5}'::jsonb
  )$$,
  'valid rate-limit signal records'
);

select is(
  (select count(*) from public.security_signal where signal_type = 'rate_limit_exceeded'),
  1::bigint,
  'signal row persisted'
);

-- Clinic-scoped signal accepted for a real clinic.
select lives_ok(
  $$select graftvision_private.record_security_signal(
    'f2000000-0000-4000-8000-000000000001',
    'brute_force_suspected',
    'login:victim@example.test:0123456789abcdef0123456789abcdef',
    'withheld',
    'login',
    '{"consecutiveFailures": 10}'::jsonb
  )$$,
  'clinic-scoped brute-force signal records'
);

-- Unknown clinic rejected.
select throws_ok(
  $$select graftvision_private.record_security_signal(
    'f2000000-0000-4000-8000-000000000002',
    'brute_force_suspected',
    'login:victim@example.test:0123456789abcdef0123456789abcdef',
    'withheld',
    'login',
    '{}'::jsonb
  )$$,
  '22023',
  'SECURITY_SIGNAL_UNKNOWN_CLINIC',
  'unknown clinic rejected'
);

-- Unknown signal type rejected.
select throws_ok(
  $$select graftvision_private.record_security_signal(
    null, 'not_a_signal', 'actor', 'unknown', 'login', '{}'::jsonb
  )$$,
  '22023',
  'SECURITY_SIGNAL_INVALID_TYPE',
  'unknown signal type rejected'
);

-- Raw IP rejected: only hashes or sentinels allowed.
select throws_ok(
  $$select graftvision_private.record_security_signal(
    null, 'rate_limit_exceeded', 'actor', '203.0.113.7', 'login', '{}'::jsonb
  )$$,
  '22023',
  'SECURITY_SIGNAL_INVALID_IP_HASH',
  'raw IP address rejected'
);

-- Oversized actor key rejected.
select throws_ok(
  format(
    $$select graftvision_private.record_security_signal(null, 'rate_limit_exceeded', %L, 'unknown', 'login', '{}'::jsonb)$$,
    repeat('a', 201)
  ),
  '22023',
  'SECURITY_SIGNAL_INVALID_ACTOR',
  'oversized actor key rejected'
);

-- Non-object detail rejected.
select throws_ok(
  $$select graftvision_private.record_security_signal(
    null, 'rate_limit_exceeded', 'actor', 'unknown', 'login', '[1,2]'::jsonb
  )$$,
  '22023',
  'SECURITY_SIGNAL_INVALID_DETAIL',
  'non-object detail rejected'
);

-- Append-only: updates rejected.
prepare signal_update as
  update public.security_signal set action = 'tampered' where signal_type = 'rate_limit_exceeded';
select throws_ok(
  'signal_update',
  '55000',
  'SECURITY_SIGNAL_IMMUTABLE',
  'signal rows cannot be updated'
);

-- Append-only: deletes rejected.
prepare signal_delete as
  delete from public.security_signal where signal_type = 'rate_limit_exceeded';
select throws_ok(
  'signal_delete',
  '55000',
  'SECURITY_SIGNAL_IMMUTABLE',
  'signal rows cannot be deleted'
);

-- RLS is forced on the ledger.
select ok(
  (select relrowsecurity from pg_class where relname = 'security_signal'),
  'RLS enabled on security_signal'
);
select ok(
  (select relforcerowsecurity from pg_class where relname = 'security_signal'),
  'RLS forced on security_signal'
);

-- Direct inserts by the authenticated role are denied (service-only write path).
set role authenticated;
prepare direct_insert as
  insert into public.security_signal (signal_type, actor_key, ip_hash, action)
  values ('rate_limit_exceeded', 'actor', 'unknown', 'login');
select throws_ok('direct_insert', '42501', null, 'authenticated role cannot insert directly');
reset role;

select is(
  (select count(*) from public.security_signal),
  2::bigint,
  'ledger holds exactly the two recorded signals'
);

select * from finish();

rollback;
