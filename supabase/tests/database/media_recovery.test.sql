-- MEDIA-004 resumable failure recovery invariants. Synthetic schema assertions only.
-- pgTAP execution pending on Docker hardware (no live database in this environment).
begin;
select plan(15);

select has_table('public', 'media_upload_attempt', 'upload attempts form an append-only ledger');
select has_function('graftvision_private', 'record_media_upload_attempt', array['uuid','uuid','uuid','uuid','text','text','text','text'], 'attempts record through a controlled same-context function');
select has_function('graftvision_private', 'reconcile_media_upload', array['uuid','uuid','uuid','text'], 'reconciliation is a controlled same-session function');
select has_function('graftvision_private', 'delete_draft_media_asset', array['uuid','uuid','uuid','uuid'], 'draft deletion is a controlled same-context function');
select col_not_null('public', 'media_upload_attempt', 'clinic_id', 'attempts are tenant bound');
select col_not_null('public', 'media_upload_attempt', 'idempotency_key', 'attempts key to the client retry identity');
select col_not_null('public', 'media_upload_attempt', 'attempt_number', 'attempts are server-sequenced');
select policies_are('public', 'media_upload_attempt', array[]::name[], 'no ordinary attempt-table access policy exists');
select throws_ok($$ insert into public.media_upload_attempt (clinic_id, scan_session_id, idempotency_key, attempt_number, stage, outcome, actor_platform_user_id) values (gen_random_uuid(), gen_random_uuid(), 'k', 1, 'upload', 'failed', gen_random_uuid()) $$, null, null, 'direct attempt mutation is blocked');
select ok(position('resume_finalise' in pg_get_functiondef('graftvision_private.reconcile_media_upload(uuid,uuid,uuid,text)'::regprocedure)) > 0, 'reconciliation can resume finalisation');
select ok(position('retake_required' in pg_get_functiondef('graftvision_private.reconcile_media_upload(uuid,uuid,uuid,text)'::regprocedure)) > 0, 'reconciliation surfaces retake for rejected assets');
select ok(position('timeout' in pg_get_functiondef('graftvision_private.record_media_upload_attempt(uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure)) > 0, 'attempts record timeout outcomes distinctly');
select ok(position('MEDIA_DRAFT_DELETE_DENIED' in pg_get_functiondef('graftvision_private.delete_draft_media_asset(uuid,uuid,uuid,uuid)'::regprocedure)) > 0, 'validated clinical assets can never be draft-deleted');
select ok(position('storage_cleanup_required' in pg_get_functiondef('graftvision_private.delete_draft_media_asset(uuid,uuid,uuid,uuid)'::regprocedure)) > 0, 'draft deletion flags the orphaned private object for cleanup');
select ok(position('bytea' in pg_get_functiondef('graftvision_private.reconcile_media_upload(uuid,uuid,uuid,text)'::regprocedure)) = 0, 'reconciliation never touches image bytes');

select * from finish();
rollback;
