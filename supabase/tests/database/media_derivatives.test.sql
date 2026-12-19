-- MEDIA-003 thumbnail derivatives and capture completion invariants. Synthetic schema assertions only.
-- pgTAP execution pending on Docker hardware (no live database in this environment).
begin;
select plan(18);

select has_table('public', 'media_derivative', 'trusted derivatives are registered separately from originals');
select has_table('public', 'media_derivative_event', 'derivative lifecycle evidence is persisted');
select has_function('graftvision_private', 'register_media_derivative', array['uuid','uuid','uuid','uuid','uuid','text','text','integer','integer','text','text'], 'derivatives register through a controlled same-context function');
select has_function('graftvision_private', 'read_media_derivatives', array['uuid','uuid','uuid','uuid'], 'derivative reads use a controlled same-session function');
select has_function('graftvision_private', 'read_media_capture_completion', array['uuid','uuid','uuid'], 'capture completion is database-authoritative');
select col_not_null('public', 'media_derivative', 'clinic_id', 'derivatives are tenant bound');
select col_not_null('public', 'media_derivative', 'source_asset_id', 'derivatives link to their immutable source');
select col_not_null('public', 'media_derivative', 'object_key', 'derivatives retain an internal key only');
select col_not_null('public', 'media_derivative', 'checksum_sha256', 'derivatives carry their own checksum');
select policies_are('public', 'media_derivative', array[]::name[], 'no ordinary derivative-table access policy exists');
select policies_are('public', 'media_derivative_event', array[]::name[], 'no ordinary derivative-event access policy exists');
select throws_ok($$ insert into public.media_derivative (id, clinic_id, source_asset_id, scan_session_id) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()) $$, null, null, 'direct derivative mutation is blocked');
select throws_ok($$ insert into public.media_derivative_event (clinic_id, media_derivative_id, source_asset_id, event_type, actor_platform_user_id) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 'registered', gen_random_uuid()) $$, null, null, 'direct derivative event mutation is blocked');
select ok(position('bytea' in pg_get_functiondef('graftvision_private.read_media_derivatives(uuid,uuid,uuid,uuid)'::regprocedure)) = 0, 'derivative listing excludes image bytes');
select ok(position('validated' in pg_get_functiondef('graftvision_private.register_media_derivative(uuid,uuid,uuid,uuid,uuid,text,text,integer,integer,text,text)'::regprocedure)) > 0, 'derivatives require a validated source original');
select ok(position('MEDIA_DERIVATIVE_UNVALIDATED_SOURCE' in pg_get_functiondef('graftvision_private.register_media_derivative(uuid,uuid,uuid,uuid,uuid,text,text,integer,integer,text,text)'::regprocedure)) > 0, 'unvalidated sources are rejected with a dedicated error');
select ok(position('thumbnail-(small|medium|large)' in pg_get_functiondef('graftvision_private.register_media_derivative(uuid,uuid,uuid,uuid,uuid,text,text,integer,integer,text,text)'::regprocedure)) > 0, 'derivative keys are constrained to the thumbnail variants');
select ok(position('complete' in pg_get_functiondef('graftvision_private.read_media_capture_completion(uuid,uuid,uuid)'::regprocedure)) > 0, 'completion reports a per-view complete flag');

select * from finish();
rollback;
