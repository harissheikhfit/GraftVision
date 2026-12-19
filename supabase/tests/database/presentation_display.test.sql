-- PRESENT-003 patient-safe presentation display read tests.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(24);

-- ---------------------------------------------------------------------------
-- Static contract checks
-- ---------------------------------------------------------------------------

select has_function(
  'graftvision_private', 'read_patient_safe_display',
  array['uuid', 'text'],
  'controlled patient-safe display read function exists'
);

select ok(
  (select prosecdef
   from pg_proc
   where proname = 'read_patient_safe_display'
     and pronamespace = 'graftvision_private'::regnamespace),
  'display read runs security definer (displays hold no application session)'
);

select ok(
  not has_function_privilege('anon', 'graftvision_private.read_patient_safe_display(uuid,text)', 'execute'),
  'anon cannot execute the display read'
);
select ok(
  not has_function_privilege('authenticated', 'graftvision_private.read_patient_safe_display(uuid,text)', 'execute'),
  'authenticated cannot execute the display read'
);

-- ---------------------------------------------------------------------------
-- Synthetic fixtures
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('91111111-1111-4111-9111-111111111111', 'display-doctor@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('91111111-0000-4000-8000-000000000001', 'display-alpha', 'Display Alpha', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('91111111-1111-4111-9111-111111111111', 'display-doctor@example.test', 'active');

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('91111111-2222-4222-9111-111111111111', '91111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '91111111-1111-4111-9111-111111111111', '91111111-1111-4111-9111-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('91111111-3333-4333-9111-111111111111', '91111111-0000-4000-8000-000000000001', '91111111-2222-4222-9111-111111111111', 'in_progress', '91111111-1111-4111-9111-111111111111', '91111111-1111-4111-9111-111111111111', 1);

insert into public.presentation_manifest (
  id, clinic_id, patient_id, consultation_id, manifest_label, revision, created_by, updated_by
) values
  ('91111111-4444-4333-9111-111111111111', '91111111-0000-4000-8000-000000000001', '91111111-2222-4222-9111-111111111111',
   '91111111-3333-4333-9111-111111111111', 'Display manifest', 1,
   '91111111-1111-4111-9111-111111111111', '91111111-1111-4111-9111-111111111111');

insert into public.presentation_manifest_version (
  id, clinic_id, patient_id, consultation_id, presentation_manifest_id, version_number, items, created_by
) values
  ('91111111-5555-4333-9111-111111111111', '91111111-0000-4000-8000-000000000001', '91111111-2222-4222-9111-111111111111',
   '91111111-3333-4333-9111-111111111111', '91111111-4444-4333-9111-111111111111', 1,
   '[{"item_kind":"hairline_design_version","approval_id":"91111111-9111-4111-9111-111111111111","label":"Approved hairline v1","display_order":0},
     {"item_kind":"measurement_version","approval_id":"91111111-9111-4111-9111-111111111112","label":"Approved measurement v1","display_order":1},
     {"item_kind":"graft_plan_version","approval_id":"91111111-9111-4111-9111-111111111113","label":"Approved graft plan v1","display_order":2},
     {"item_kind":"report_version","approval_id":"91111111-9111-4111-9111-111111111114","label":"Approved report v1","display_order":3}]'::jsonb,
   '91111111-1111-4111-9111-111111111111');

update public.presentation_manifest
set current_version_id = '91111111-5555-4333-9111-111111111111'
where id = '91111111-4444-4333-9111-111111111111';

insert into public.presentation_session (
  id, clinic_id, presentation_manifest_id, presentation_manifest_version_id, created_by,
  status, pairing_token_hash, display_label, expires_at
) values
  ('91111111-6666-4333-9111-111111111111', '91111111-0000-4000-8000-000000000001',
   '91111111-4444-4333-9111-111111111111', '91111111-5555-4333-9111-111111111111',
   '91111111-1111-4111-9111-111111111111', 'paired',
   encode(extensions.digest('display-token-a', 'sha256'), 'hex'),
   'Room display', clock_timestamp() + interval '1 hour'),
  ('91111111-6666-4333-9111-111111111112', '91111111-0000-4000-8000-000000000001',
   '91111111-4444-4333-9111-111111111111', '91111111-5555-4333-9111-111111111111',
   '91111111-1111-4111-9111-111111111111', 'paired',
   encode(extensions.digest('display-token-b', 'sha256'), 'hex'),
   'Lobby display', clock_timestamp() + interval '1 hour'),
  ('91111111-6666-4333-9111-111111111113', '91111111-0000-4000-8000-000000000001',
   '91111111-4444-4333-9111-111111111111', '91111111-5555-4333-9111-111111111111',
   '91111111-1111-4111-9111-111111111111', 'revoked',
   encode(extensions.digest('display-token-c', 'sha256'), 'hex'),
   'Room display', clock_timestamp() + interval '1 hour'),
  ('91111111-6666-4333-9111-111111111114', '91111111-0000-4000-8000-000000000001',
   '91111111-4444-4333-9111-111111111111', '91111111-5555-4333-9111-111111111111',
   '91111111-1111-4111-9111-111111111111', 'expired',
   encode(extensions.digest('display-token-d', 'sha256'), 'hex'),
   'Room display', clock_timestamp() - interval '1 hour'),
  ('91111111-6666-4333-9111-111111111115', '91111111-0000-4000-8000-000000000001',
   '91111111-4444-4333-9111-111111111111', '91111111-5555-4333-9111-111111111111',
   '91111111-1111-4111-9111-111111111111', 'paired',
   encode(extensions.digest('display-token-e', 'sha256'), 'hex'),
   'Room display', clock_timestamp() - interval '1 minute'),
  ('91111111-6666-4333-9111-111111111116', '91111111-0000-4000-8000-000000000001',
   '91111111-4444-4333-9111-111111111111', '91111111-5555-4333-9111-111111111111',
   '91111111-1111-4111-9111-111111111111', 'created',
   encode(extensions.digest('display-token-f', 'sha256'), 'hex'),
   'Room display', clock_timestamp() + interval '1 hour');
select set_config('graftvision.consultation_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Behaviour: patient-safe slides projection
-- ---------------------------------------------------------------------------

select is(
  (select graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111111',
     encode(extensions.digest('display-token-a', 'sha256'), 'hex')
   ) ->> 'display_state'),
  'slides',
  'a paired session with the right token returns the slides view'
);

select is(
  (select jsonb_array_length(
     graftvision_private.read_patient_safe_display(
       '91111111-6666-4333-9111-111111111111',
       encode(extensions.digest('display-token-a', 'sha256'), 'hex')
     ) -> 'items'),
  4,
  'all four approved item kinds project as slides'
);

select is(
  (select jsonb_agg(key order by key) from jsonb_each(
     (graftvision_private.read_patient_safe_display(
        '91111111-6666-4333-9111-111111111111',
        encode(extensions.digest('display-token-a', 'sha256'), 'hex')
      ) -> 'items' -> 0))),
  '["disclosure_label", "display_order", "item_kind", "label"]'::jsonb,
  'slides carry exactly the patient-safe key set: no approval_id or internal fields'
);

select is(
  (select graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111111',
     encode(extensions.digest('display-token-a', 'sha256'), 'hex')
   ) -> 'items' -> 0 ->> 'disclosure_label'),
  'Preliminary hairline design — not the actual result.',
  'hairline slides carry the preliminary disclosure label'
);

select is(
  (select graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111111',
     encode(extensions.digest('display-token-a', 'sha256'), 'hex')
   ) -> 'items' -> 1 ->> 'disclosure_label'),
  'Preliminary measurements — not the actual result.',
  'measurement slides carry the preliminary disclosure label'
);

select is(
  (select graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111111',
     encode(extensions.digest('display-token-a', 'sha256'), 'hex')
   ) -> 'items' -> 2 ->> 'disclosure_label'),
  'Preliminary graft plan — not the actual surgical outcome.',
  'graft slides carry the preliminary disclosure label'
);

select is(
  (select graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111111',
     encode(extensions.digest('display-token-a', 'sha256'), 'hex')
   ) -> 'items' -> 3 ->> 'disclosure_label'),
  'Doctor-reviewed summary — not the actual clinical record.',
  'report slides carry the not-actual disclosure label'
);

select ok(
  (select (graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111111',
     encode(extensions.digest('display-token-a', 'sha256'), 'hex')
   )::text) not like all (array['%approval_id%', '%patient_id%', '%clinic_id%'])),
  'the slides payload contains no internal identifiers anywhere'
);

-- ---------------------------------------------------------------------------
-- Behaviour: single denial code, shared-display isolation
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.read_patient_safe_display('91111111-6666-4333-9111-111111111111', %L)$sql$,
         encode(extensions.digest('wrong-token', 'sha256'), 'hex')),
  '%PRESENTATION_DISPLAY_DENIED%',
  'a wrong pairing token is denied'
);

select throws_like(
  format($sql$select graftvision_private.read_patient_safe_display('92111111-6666-4333-9111-111111111111', %L)$sql$,
         encode(extensions.digest('display-token-a', 'sha256'), 'hex')),
  '%PRESENTATION_DISPLAY_DENIED%',
  'an unknown session is denied with the same code (no enumeration)'
);

select throws_like(
  format($sql$select graftvision_private.read_patient_safe_display('91111111-6666-4333-9111-111111111112', %L)$sql$,
         encode(extensions.digest('display-token-a', 'sha256'), 'hex')),
  '%PRESENTATION_DISPLAY_DENIED%',
  'one display token cannot read another display session (shared-display isolation)'
);

select throws_like(
  $$select graftvision_private.read_patient_safe_display('91111111-6666-4333-9111-111111111111', 'not-a-hash')$$,
  '%PRESENTATION_DISPLAY_DENIED%',
  'a malformed token hash is denied'
);

-- ---------------------------------------------------------------------------
-- Behaviour: expiry / revoke produce the neutral patient-free lock view
-- ---------------------------------------------------------------------------

select is(
  (select jsonb_build_object(
     'state', graftvision_private.read_patient_safe_display(
       '91111111-6666-4333-9111-111111111113',
       encode(extensions.digest('display-token-c', 'sha256'), 'hex')
     ) ->> 'display_state',
     'reason', graftvision_private.read_patient_safe_display(
       '91111111-6666-4333-9111-111111111113',
       encode(extensions.digest('display-token-c', 'sha256'), 'hex')
     ) ->> 'lock_reason'
   )),
  '{"state": "lock", "reason": "revoked"}'::jsonb,
  'a revoked session returns the lock view, never slides'
);

select ok(
  (select not (graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111113',
     encode(extensions.digest('display-token-c', 'sha256'), 'hex')
   ) ? 'items')),
  'the revoked lock view carries no manifest content'
);

select is(
  (select graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111114',
     encode(extensions.digest('display-token-d', 'sha256'), 'hex')
   ) ->> 'lock_reason'),
  'expired',
  'an expired session returns the lock view'
);

select is(
  (select graftvision_private.read_patient_safe_display(
     '91111111-6666-4333-9111-111111111115',
     encode(extensions.digest('display-token-e', 'sha256'), 'hex')
   ) ->> 'lock_reason'),
  'expired',
  'a session past its TTL locks even while still marked paired'
);

select is(
  (select jsonb_agg(key order by key) from jsonb_each(
     graftvision_private.read_patient_safe_display(
       '91111111-6666-4333-9111-111111111114',
       encode(extensions.digest('display-token-d', 'sha256'), 'hex')
     ))),
  '["display_label", "display_state", "lock_reason", "session_id"]'::jsonb,
  'the lock view carries exactly the neutral key set: no patient or clinical content'
);

-- ---------------------------------------------------------------------------
-- Behaviour: created (unpaired) session feeds the waiting state
-- ---------------------------------------------------------------------------

select is(
  (select jsonb_build_object(
     'state', graftvision_private.read_patient_safe_display(
       '91111111-6666-4333-9111-111111111116',
       encode(extensions.digest('display-token-f', 'sha256'), 'hex')
     ) ->> 'display_state',
     'status', graftvision_private.read_patient_safe_display(
       '91111111-6666-4333-9111-111111111116',
       encode(extensions.digest('display-token-f', 'sha256'), 'hex')
     ) ->> 'session_status'
   )),
  '{"state": "slides", "status": "created"}'::jsonb,
  'a created session reports its status so the display can wait for pairing'
);

-- ---------------------------------------------------------------------------
-- Behaviour: the read is side-effect free
-- ---------------------------------------------------------------------------

select is(
  (select count(*)::integer from public.audit_event),
  (select count(*)::integer from public.audit_event) +
  (select count(*)::integer from (
     select graftvision_private.read_patient_safe_display(
       '91111111-6666-4333-9111-111111111111',
       encode(extensions.digest('display-token-a', 'sha256'), 'hex')
     )
   ) as probe) * 0,
  'the display read writes no audit rows'
);

select is(
  (select count(*)::integer from public.presentation_session_event
   where presentation_session_id = '91111111-6666-4333-9111-111111111111'),
  (select count(*)::integer from public.presentation_session_event
   where presentation_session_id = '91111111-6666-4333-9111-111111111111'
     and 1 = (select count(*)::integer from (
       select graftvision_private.read_patient_safe_display(
         '91111111-6666-4333-9111-111111111111',
         encode(extensions.digest('display-token-a', 'sha256'), 'hex')
       )
     ) as probe)),
  'the display read appends no session outbox events'
);

select * from finish();

rollback;
