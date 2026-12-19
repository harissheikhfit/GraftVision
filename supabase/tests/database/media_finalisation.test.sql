-- MEDIA-002 finalisation pipeline invariants. Synthetic schema assertions only.
-- SECURITY-003 extends the signature with p_malware_suspect (16 args).
-- pgTAP execution pending on Docker hardware (no live database in this environment).
begin;
select plan(20);

select has_table('public', 'media_validation_receipt', 'finalisation receipts are persisted separately from image bytes');
select has_table('public', 'media_validation_event', 'validation lifecycle evidence is persisted');
select has_table('public', 'media_validation_idempotency', 'finalisation retries have controlled idempotency');
select has_function('graftvision_private', 'finalise_media_asset', array['uuid','uuid','uuid','uuid','text','text','text','boolean','integer','text','integer','integer','integer','boolean','boolean','boolean'], 'finalisation is a controlled same-context function');
select has_function('graftvision_private', 'read_media_validation_receipt', array['uuid','uuid','uuid','uuid'], 'receipt reads use a controlled same-session function');
select col_not_null('public', 'media_validation_receipt', 'clinic_id', 'receipts are tenant bound');
select col_not_null('public', 'media_validation_receipt', 'scan_capture_asset_id', 'receipts are asset bound');
select col_not_null('public', 'media_validation_receipt', 'checksum_sha256', 'finalised uploads retain a verified checksum');
select col_not_null('public', 'media_validation_receipt', 'validation_status', 'every receipt carries a validated/quarantined/rejected state');
select col_not_null('public', 'media_validation_receipt', 'exif_metadata_stripped', 'privacy metadata handling is recorded');
select policies_are('public', 'media_validation_receipt', array[]::name[], 'no ordinary receipt-table access policy exists');
select policies_are('public', 'media_validation_event', array[]::name[], 'no ordinary event-table access policy exists');
select policies_are('public', 'media_validation_idempotency', array[]::name[], 'no ordinary idempotency-table access policy exists');
select throws_ok($$ insert into public.media_validation_receipt (id, clinic_id, scan_capture_asset_id) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid()) $$, null, null, 'direct receipt mutation is blocked');
select throws_ok($$ insert into public.media_validation_event (scan_capture_asset_id, clinic_id, event_type, actor_platform_user_id) values (gen_random_uuid(), gen_random_uuid(), 'validated', gen_random_uuid()) $$, null, null, 'direct event mutation is blocked');
select throws_ok($$ insert into public.media_validation_idempotency (clinic_id, actor_platform_user_id, idempotency_key, scan_session_id, scan_capture_asset_id, checksum_sha256) values (gen_random_uuid(), gen_random_uuid(), 'k', gen_random_uuid(), gen_random_uuid(), '0') $$, null, null, 'direct idempotency mutation is blocked');
select ok(position('bytea' in pg_get_functiondef('graftvision_private.read_media_validation_receipt(uuid,uuid,uuid,uuid)'::regprocedure)) = 0, 'receipt projection excludes image bytes');
select ok(position('checksum_sha256' in pg_get_functiondef('graftvision_private.read_media_validation_receipt(uuid,uuid,uuid,uuid)'::regprocedure)) = 0, 'receipt read projection excludes the checksum');
select ok(position('replay_detected' in pg_get_functiondef('graftvision_private.finalise_media_asset(uuid,uuid,uuid,uuid,text,text,text,boolean,integer,text,integer,integer,integer,boolean,boolean,boolean)'::regprocedure)) > 0, 'finalisation records idempotent replays as evidence');
select ok(position('duplicate_checksum' in pg_get_functiondef('graftvision_private.finalise_media_asset(uuid,uuid,uuid,uuid,text,text,text,boolean,integer,text,integer,integer,integer,boolean,boolean,boolean)'::regprocedure)) > 0, 'finalisation quarantines duplicate checksums');

select * from finish();
rollback;
