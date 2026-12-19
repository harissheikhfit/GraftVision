-- PRESENT-004 presentation disclosure gates: negative content, shared
-- display isolation, and exposure contracts.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(12);

-- ---------------------------------------------------------------------------
-- Static contract checks: the disclosure boundary cannot be widened by
-- accident.
-- ---------------------------------------------------------------------------

select ok(
  (select pg_get_functiondef('graftvision_private.read_patient_safe_display(uuid,text)'::regprocedure)
     like '%PRESENTATION_DISPLAY_DENIED%'),
  'the display read denies with a single code (no session enumeration)'
);

select ok(
  (select pg_get_functiondef('graftvision_private.read_patient_safe_display(uuid,text)'::regprocedure)
     not like '%assert_presentation_doctor_authority%'),
  'the display read is token-only: it never demands doctor credentials'
);

select ok(
  (select pg_get_functiondef('graftvision_private.control_presentation_session(uuid,uuid,uuid,jsonb,uuid)'::regprocedure)
     like '%PRESENTATION_CONTROL_INVALID%'),
  'session control validates the read-only pointer payload structurally'
);

select ok(
  (select pg_get_functiondef('graftvision_private.control_presentation_session(uuid,uuid,uuid,jsonb,uuid)'::regprocedure)
     like '%''slide_index'', ''manifest_item_display_order''%'),
  'session control admits only the two approved pointer keys'
);

select ok(
  (select pg_get_functiondef('graftvision_private.save_presentation_manifest(uuid,uuid,uuid,uuid,text,jsonb,integer,uuid)'::regprocedure)
     like '%PRESENTATION_ITEM_UNAPPROVED%'),
  'unapproved content can never enter a presentation manifest'
);

select policies_are('public', 'presentation_session', array[]::name[], 'ordinary presentation session access is denied');

-- ---------------------------------------------------------------------------
-- Synthetic fixtures: two clinics, one tainted manifest item, one unknown
-- item kind, one label-less item.
-- ---------------------------------------------------------------------------

insert into auth.users (id, email) values
  ('92111111-1111-4111-9211-111111111111', 'disclosure-doctor@example.test');

insert into public.clinic (id, clinic_code, display_name, status, timezone) values
  ('92111111-0000-4000-8000-000000000001', 'disclosure-alpha', 'Disclosure Alpha', 'active', 'Asia/Karachi'),
  ('92111111-0000-4000-8000-000000000002', 'disclosure-beta', 'Disclosure Beta', 'active', 'Asia/Karachi');

insert into public.platform_user (id, external_identity_id, status) values
  ('92111111-1111-4111-9211-111111111111', 'disclosure-doctor@example.test', 'active');

select set_config('graftvision.patient_controlled', 'on', true);
insert into public.patient (id, clinic_id, patient_number, status, provenance_code, created_by, updated_by)
values
  ('92111111-2222-4222-9211-111111111111', '92111111-0000-4000-8000-000000000001', 'GV-900001', 'active', 'MANUAL_REGISTRATION', '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111'),
  ('92111111-2222-4222-9211-111111111112', '92111111-0000-4000-8000-000000000002', 'GV-900002', 'active', 'MANUAL_REGISTRATION', '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111');
select set_config('graftvision.patient_controlled', 'off', true);

select set_config('graftvision.consultation_controlled', 'on', true);
insert into public.consultation (id, clinic_id, patient_id, status, created_by, updated_by, revision) values
  ('92111111-3333-4333-9211-111111111111', '92111111-0000-4000-8000-000000000001', '92111111-2222-4222-9211-111111111111', 'in_progress', '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111', 1),
  ('92111111-3333-4333-9211-111111111112', '92111111-0000-4000-8000-000000000002', '92111111-2222-4222-9211-111111111112', 'in_progress', '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111', 1);

-- Manifest A: one clean item plus one item smuggling internal keys.
insert into public.presentation_manifest (
  id, clinic_id, patient_id, consultation_id, manifest_label, revision, created_by, updated_by
) values
  ('92111111-4444-4333-9211-111111111111', '92111111-0000-4000-8000-000000000001', '92111111-2222-4222-9211-111111111111',
   '92111111-3333-4333-9211-111111111111', 'Tainted manifest', 1,
   '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111');

insert into public.presentation_manifest_version (
  id, clinic_id, patient_id, consultation_id, presentation_manifest_id, version_number, items, created_by
) values
  ('92111111-5555-4333-9211-111111111111', '92111111-0000-4000-8000-000000000001', '92111111-2222-4222-9211-111111111111',
   '92111111-3333-4333-9211-111111111111', '92111111-4444-4333-9211-111111111111', 1,
   '[{"item_kind":"hairline_design_version","approval_id":"92111111-9111-4111-9211-111111111111","label":"Approved hairline v1","display_order":0,"internal_note":"doctor eyes only","ai_proposal_id":"92111111-9111-4111-9211-111111111119","contact_phone":"+92-300-0000000"},
     {"item_kind":"measurement_version","approval_id":"92111111-9111-4111-9211-111111111112","label":"Approved measurement v1","display_order":1}]'::jsonb,
   '92111111-1111-4111-9211-111111111111');

update public.presentation_manifest
set current_version_id = '92111111-5555-4333-9211-111111111111'
where id = '92111111-4444-4333-9211-111111111111';

-- Manifest B: unknown item kind (must fail closed at read time).
insert into public.presentation_manifest (
  id, clinic_id, patient_id, consultation_id, manifest_label, revision, created_by, updated_by
) values
  ('92111111-4444-4333-9211-111111111112', '92111111-0000-4000-8000-000000000001', '92111111-2222-4222-9211-111111111111',
   '92111111-3333-4333-9211-111111111111', 'Unknown-kind manifest', 1,
   '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111');

insert into public.presentation_manifest_version (
  id, clinic_id, patient_id, consultation_id, presentation_manifest_id, version_number, items, created_by
) values
  ('92111111-5555-4333-9211-111111111112', '92111111-0000-4000-8000-000000000001', '92111111-2222-4222-9211-111111111111',
   '92111111-3333-4333-9211-111111111111', '92111111-4444-4333-9211-111111111112', 1,
   '[{"item_kind":"doctor_private_note","approval_id":"92111111-9111-4111-9211-111111111111","label":"Private note","display_order":0}]'::jsonb,
   '92111111-1111-4111-9211-111111111111');

update public.presentation_manifest
set current_version_id = '92111111-5555-4333-9211-111111111112'
where id = '92111111-4444-4333-9211-111111111112';

-- Manifest D: item missing its label (must fail closed at read time).
insert into public.presentation_manifest (
  id, clinic_id, patient_id, consultation_id, manifest_label, revision, created_by, updated_by
) values
  ('92111111-4444-4333-9211-111111111114', '92111111-0000-4000-8000-000000000001', '92111111-2222-4222-9211-111111111111',
   '92111111-3333-4333-9211-111111111111', 'Label-less manifest', 1,
   '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111');

insert into public.presentation_manifest_version (
  id, clinic_id, patient_id, consultation_id, presentation_manifest_id, version_number, items, created_by
) values
  ('92111111-5555-4333-9211-111111111114', '92111111-0000-4000-8000-000000000001', '92111111-2222-4222-9211-111111111111',
   '92111111-3333-4333-9211-111111111111', '92111111-4444-4333-9211-111111111114', 1,
   '[{"item_kind":"measurement_version","approval_id":"92111111-9111-4111-9211-111111111112","display_order":0}]'::jsonb,
   '92111111-1111-4111-9211-111111111111');

update public.presentation_manifest
set current_version_id = '92111111-5555-4333-9211-111111111114'
where id = '92111111-4444-4333-9211-111111111114';

-- Manifest C in clinic Beta.
insert into public.presentation_manifest (
  id, clinic_id, patient_id, consultation_id, manifest_label, revision, created_by, updated_by
) values
  ('92111111-4444-4333-9211-111111111113', '92111111-0000-4000-8000-000000000002', '92111111-2222-4222-9211-111111111112',
   '92111111-3333-4333-9211-111111111112', 'Beta manifest', 1,
   '92111111-1111-4111-9211-111111111111', '92111111-1111-4111-9211-111111111111');

insert into public.presentation_manifest_version (
  id, clinic_id, patient_id, consultation_id, presentation_manifest_id, version_number, items, created_by
) values
  ('92111111-5555-4333-9211-111111111113', '92111111-0000-4000-8000-000000000002', '92111111-2222-4222-9211-111111111112',
   '92111111-3333-4333-9211-111111111112', '92111111-4444-4333-9211-111111111113', 1,
   '[{"item_kind":"measurement_version","approval_id":"92111111-9111-4111-9211-111111111113","label":"Clinic Beta measurement","display_order":0}]'::jsonb,
   '92111111-1111-4111-9211-111111111111');

update public.presentation_manifest
set current_version_id = '92111111-5555-4333-9211-111111111113'
where id = '92111111-4444-4333-9211-111111111113';

insert into public.presentation_session (
  id, clinic_id, presentation_manifest_id, presentation_manifest_version_id, created_by,
  status, pairing_token_hash, display_label, expires_at
) values
  ('92111111-6666-4333-9211-111111111111', '92111111-0000-4000-8000-000000000001',
   '92111111-4444-4333-9211-111111111111', '92111111-5555-4333-9211-111111111111',
   '92111111-1111-4111-9211-111111111111', 'paired',
   encode(extensions.digest('gate-token-a', 'sha256'), 'hex'),
   'Room display', clock_timestamp() + interval '1 hour'),
  ('92111111-6666-4333-9211-111111111112', '92111111-0000-4000-8000-000000000001',
   '92111111-4444-4333-9211-111111111112', '92111111-5555-4333-9211-111111111112',
   '92111111-1111-4111-9211-111111111111', 'paired',
   encode(extensions.digest('gate-token-b', 'sha256'), 'hex'),
   'Room display', clock_timestamp() + interval '1 hour'),
  ('92111111-6666-4333-9211-111111111114', '92111111-0000-4000-8000-000000000001',
   '92111111-4444-4333-9211-111111111114', '92111111-5555-4333-9211-111111111114',
   '92111111-1111-4111-9211-111111111111', 'paired',
   encode(extensions.digest('gate-token-d', 'sha256'), 'hex'),
   'Room display', clock_timestamp() + interval '1 hour'),
  ('92111111-6666-4333-9211-111111111113', '92111111-0000-4000-8000-000000000002',
   '92111111-4444-4333-9211-111111111113', '92111111-5555-4333-9211-111111111113',
   '92111111-1111-4111-9211-111111111111', 'paired',
   encode(extensions.digest('gate-token-c', 'sha256'), 'hex'),
   'Beta display', clock_timestamp() + interval '1 hour');
select set_config('graftvision.consultation_controlled', 'off', true);

-- ---------------------------------------------------------------------------
-- Behaviour: negative content never leaves the boundary
-- ---------------------------------------------------------------------------

select ok(
  (select (graftvision_private.read_patient_safe_display(
     '92111111-6666-4333-9211-111111111111',
     encode(extensions.digest('gate-token-a', 'sha256'), 'hex')
   )::text) not like all (array['%internal_note%', '%ai_proposal_id%', '%contact_phone%', '%approval_id%', '%patient_id%', '%clinic_id%'])),
  'smuggled internal keys (notes, AI ids, contacts, internal ids) never reach the display payload'
);

select throws_like(
  format($sql$select graftvision_private.read_patient_safe_display('92111111-6666-4333-9211-111111111112', %L)$sql$,
         encode(extensions.digest('gate-token-b', 'sha256'), 'hex')),
  '%PRESENTATION_DISPLAY_DENIED%',
  'an unknown item kind fails closed instead of rendering'
);

select throws_like(
  format($sql$select graftvision_private.read_patient_safe_display('92111111-6666-4333-9211-111111111114', %L)$sql$,
         encode(extensions.digest('gate-token-d', 'sha256'), 'hex')),
  '%PRESENTATION_DISPLAY_DENIED%',
  'a label-less item fails closed instead of rendering'
);

-- ---------------------------------------------------------------------------
-- Behaviour: shared display isolation across tenants
-- ---------------------------------------------------------------------------

select throws_like(
  format($sql$select graftvision_private.read_patient_safe_display('92111111-6666-4333-9211-111111111113', %L)$sql$,
         encode(extensions.digest('gate-token-a', 'sha256'), 'hex')),
  '%PRESENTATION_DISPLAY_DENIED%',
  'clinic Alpha token cannot read the clinic Beta display session'
);

select is(
  (select graftvision_private.read_patient_safe_display(
     '92111111-6666-4333-9211-111111111113',
     encode(extensions.digest('gate-token-c', 'sha256'), 'hex')
   ) -> 'items' -> 0 ->> 'label'),
  'Clinic Beta measurement',
  'the Beta display resolves only its own tenant content'
);

select ok(
  (select bool_and(key = any(array['display_state','session_id','session_status','display_label','expires_at','manifest_version_number','items']))
   from jsonb_each(graftvision_private.read_patient_safe_display(
     '92111111-6666-4333-9211-111111111111',
     encode(extensions.digest('gate-token-a', 'sha256'), 'hex')
   ))),
  'the slides payload exposes exactly the patient-safe top-level key set'
);

select * from finish();

rollback;
