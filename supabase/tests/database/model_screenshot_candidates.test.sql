-- MODEL-003 screenshot candidate invariants. Synthetic schema assertions only.
-- pgTAP execution pending on Docker hardware.
begin;
select plan(27);

select has_table('public', 'model_screenshot_candidate', 'screenshot candidates are persisted');
select has_column('public', 'model_screenshot_candidate', 'clinic_id', 'candidates are tenant bound');
select has_column('public', 'model_screenshot_candidate', 'patient_id', 'candidates are patient bound');
select has_column('public', 'model_screenshot_candidate', 'consultation_id', 'candidates are consultation bound');
select has_column('public', 'model_screenshot_candidate', 'model_package_id', 'candidates reference a model package');
select has_column('public', 'model_screenshot_candidate', 'bound_model_package_version', 'candidates bind the package version');
select has_column('public', 'model_screenshot_candidate', 'bound_geometry_revision', 'candidates bind the geometry revision');
select has_column('public', 'model_screenshot_candidate', 'view_preset', 'candidates record the captured view');
select has_column('public', 'model_screenshot_candidate', 'screenshot_object_key', 'candidates retain an internal object key');
select has_column('public', 'model_screenshot_candidate', 'patient_safe', 'candidates carry the patient-safe flag');
select has_column('public', 'model_screenshot_candidate', 'status', 'candidates track the decision lifecycle');
select has_column('public', 'model_screenshot_candidate', 'decided_by', 'decisions record the deciding doctor');
select ok(exists(select 1 from pg_constraint c join pg_class t on t.oid = c.conrelid join pg_namespace n on n.oid = t.relnamespace where n.nspname = 'public' and t.relname = 'model_screenshot_candidate' and c.conname = 'model_screenshot_candidate_view_preset_check'), 'view presets are bounded to the named clinical views');
select ok(exists(select 1 from pg_constraint c join pg_class t on t.oid = c.conrelid join pg_namespace n on n.oid = t.relnamespace where n.nspname = 'public' and t.relname = 'model_screenshot_candidate' and c.conname = 'model_screenshot_candidate_status_check'), 'candidate status is bounded');
select ok(exists(select 1 from pg_constraint c join pg_class t on t.oid = c.conrelid join pg_namespace n on n.oid = t.relnamespace where n.nspname = 'public' and t.relname = 'model_screenshot_candidate' and c.conname = 'model_screenshot_candidate_decision_coherence_check'), 'decided rows always carry a decider and timestamp');
select hasnt_column('public', 'model_screenshot_candidate', 'annotation_package_id', 'internal annotation overlays cannot be stored on a screenshot');
select hasnt_column('public', 'model_screenshot_candidate', 'ai_proposal_id', 'AI proposal overlays cannot be stored on a screenshot');

select has_function('graftvision_private', 'request_model_screenshot_candidate', array['uuid','uuid','uuid','uuid','text','boolean','text','text','integer'], 'doctor-gated screenshot request exists');
select has_function('graftvision_private', 'decide_model_screenshot_candidate', array['uuid','uuid','uuid','text','text'], 'doctor-gated screenshot decision exists');
select has_function('graftvision_private', 'list_model_screenshot_candidates', array['uuid','uuid','uuid'], 'doctor-gated clinical candidate listing exists');
select has_function('graftvision_private', 'list_patient_safe_model_screenshots', array['uuid','uuid','uuid'], 'doctor-gated patient-safe projection exists');
select has_function_privilege('anon', 'graftvision_private.request_model_screenshot_candidate(uuid,uuid,uuid,uuid,text,boolean,text,text,integer)', 'execute') = false as anon_denied;
select has_function_privilege('authenticated', 'graftvision_private.request_model_screenshot_candidate(uuid,uuid,uuid,uuid,text,boolean,text,text,integer)', 'execute') = false as authenticated_denied;

select is((select relrowsecurity and relforcerowsecurity from pg_class where oid='public.model_screenshot_candidate'::regclass), true, 'forced RLS');
select is_empty('select * from information_schema.role_table_grants where table_schema=''public'' and table_name=''model_screenshot_candidate'' and grantee in (''anon'',''authenticated'')', 'browser denied');
select throws_ok($$ insert into public.model_screenshot_candidate (id) values (gen_random_uuid()) $$, null, null, 'direct candidate mutation is blocked');
select ok(position('decided_by' in pg_get_functiondef('graftvision_private.list_patient_safe_model_screenshots(uuid,uuid,uuid)'::regprocedure)) = 0, 'patient-safe projection excludes decision audit columns');

select * from finish();
rollback;
