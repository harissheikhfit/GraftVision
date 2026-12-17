-- Migration: MEDIA-004 resumable failure recovery and review.
-- Append-only upload attempt ledger, idempotent reconciliation, and guarded
-- draft deletion. Validated clinical assets can never be deleted through this
-- path ("no permanent clinical deletion").

create table public.media_upload_attempt (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  scan_session_id uuid not null references public.scan_session(id) on delete restrict,
  scan_capture_asset_id uuid references public.scan_capture_asset(id) on delete restrict,
  idempotency_key text not null,
  attempt_number integer not null check (attempt_number > 0),
  stage text not null check (stage in ('authorise','upload','register','finalise')),
  outcome text not null check (outcome in ('started','succeeded','failed','timeout')),
  error_code text,
  actor_platform_user_id uuid not null references public.platform_user(id) on delete restrict,
  attempted_at timestamptz not null default clock_timestamp(),
  unique (clinic_id, idempotency_key, attempt_number)
);
create index media_upload_attempt_key_idx on public.media_upload_attempt(clinic_id, idempotency_key, attempt_number desc);

alter table public.media_upload_attempt enable row level security;
alter table public.media_upload_attempt force row level security;
revoke all on table public.media_upload_attempt from public, anon, authenticated;
create trigger media_upload_attempt_controlled before insert or update or delete on public.media_upload_attempt for each row execute function graftvision_private.enforce_controlled_scan_mutation();

-- Append-only attempt record. The attempt number is derived server-side so
-- clients cannot rewrite history.
create function graftvision_private.record_media_upload_attempt(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid,
  p_asset_id uuid, p_idempotency_key text, p_stage text, p_outcome text, p_error_code text
) returns integer
language plpgsql security definer set search_path = '' as $$
declare v_context record; v_attempt integer;
begin
  if p_stage not in ('authorise','upload','register','finalise')
    or p_outcome not in ('started','succeeded','failed','timeout')
    or p_idempotency_key !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    or (p_asset_id is not null and p_asset_id::text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
  then raise exception using errcode='22023', message='MEDIA_ATTEMPT_INVALID'; end if;
  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);
  if p_asset_id is not null and not exists (
    select 1 from public.scan_capture_asset a
    where a.id = p_asset_id and a.clinic_id = v_context.clinic_id and a.scan_session_id = p_scan_session_id
  ) then raise exception using errcode='42501', message='MEDIA_ATTEMPT_DENIED'; end if;
  select coalesce(max(attempt_number), 0) + 1 into v_attempt
  from public.media_upload_attempt
  where clinic_id = v_context.clinic_id and idempotency_key = p_idempotency_key;
  perform set_config('graftvision.scan_controlled','on',true);
  insert into public.media_upload_attempt(clinic_id,scan_session_id,scan_capture_asset_id,idempotency_key,attempt_number,stage,outcome,error_code,actor_platform_user_id)
  values (v_context.clinic_id,p_scan_session_id,p_asset_id,p_idempotency_key,v_attempt,p_stage,p_outcome,p_error_code,v_context.actor_id);
  perform set_config('graftvision.scan_controlled','off',true);
  return v_attempt;
end; $$;
revoke all on function graftvision_private.record_media_upload_attempt(uuid,uuid,uuid,uuid,text,text,text,text) from public, anon, authenticated;

-- Reconciliation: given an idempotency key, report exactly where the upload
-- stands and what the client should do next. Idempotent and read-only.
create function graftvision_private.reconcile_media_upload(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid, p_idempotency_key text
) returns table (phase text, asset_id uuid, validation_status text, next_action text)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_idem public.scan_capture_upload_idempotency%rowtype;
  v_receipt public.media_validation_receipt%rowtype;
  v_last public.media_upload_attempt%rowtype;
begin
  if p_idempotency_key !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
  then raise exception using errcode='22023', message='MEDIA_RECONCILE_INVALID'; end if;
  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);

  -- The registration idempotency record is the source of truth for "did the
  -- upload complete server-side" (covers timeout-after-upload: bytes stored,
  -- response lost).
  select * into v_idem from public.scan_capture_upload_idempotency
  where clinic_id = v_context.clinic_id and actor_platform_user_id = v_context.actor_id
    and idempotency_key = p_idempotency_key and scan_session_id = p_scan_session_id;
  if found then
    select * into v_receipt from public.media_validation_receipt
    where scan_capture_asset_id = v_idem.scan_capture_asset_id;
    if not found then
      return query select 'register'::text, v_idem.scan_capture_asset_id, null::text, 'resume_finalise'::text;
      return;
    end if;
    if v_receipt.validation_status = 'rejected' then
      return query select 'finalise'::text, v_idem.scan_capture_asset_id, v_receipt.validation_status, 'retake_required'::text;
    else
      return query select 'finalise'::text, v_idem.scan_capture_asset_id, v_receipt.validation_status, 'complete'::text;
    end if;
  end if;

  -- No registration: resume from the last recorded attempt.
  select * into v_last from public.media_upload_attempt
  where clinic_id = v_context.clinic_id and idempotency_key = p_idempotency_key
  order by attempt_number desc limit 1;
  if not found then
    return query select 'none'::text, null::uuid, null::text, 'resume_authorise'::text;
    return;
  end if;
  return query select v_last.stage::text, v_last.scan_capture_asset_id, null::text,
    case
      when v_last.outcome in ('failed','timeout') or v_last.outcome = 'started' then
        case v_last.stage
          when 'authorise' then 'resume_authorise'
          when 'upload' then 'resume_upload'
          when 'register' then 'resume_register'
          else 'resume_finalise'
        end
      else 'resume_finalise'
    end::text;
end; $$;
revoke all on function graftvision_private.reconcile_media_upload(uuid,uuid,uuid,text) from public, anon, authenticated;

-- Draft deletion: removes an upload that never reached a validation verdict.
-- Anything with a validation receipt (validated, quarantined OR rejected) is a
-- clinical record and can never be deleted here.
-- graftvision:dangerous-sql-approved task=MEDIA-004
-- graftvision:dangerous-sql-reason Draft deletion removes only unvalidated upload drafts (never validated/quarantined/rejected clinical records); the guarded receipt check precedes every delete.
-- graftvision:corrective-plan Forward-fix through an additive migration; deletion is scoped to draft rows plus their ledger entries, audited as media.draft_deleted.
create function graftvision_private.delete_draft_media_asset(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid, p_asset_id uuid
) returns table (deleted boolean, storage_cleanup_required boolean)
language plpgsql security definer set search_path = '' as $$
declare v_context record; v_asset public.scan_capture_asset%rowtype;
begin
  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);
  select * into strict v_asset from public.scan_capture_asset
  where id = p_asset_id and clinic_id = v_context.clinic_id and scan_session_id = p_scan_session_id
  for update;
  if exists (select 1 from public.media_validation_receipt r where r.scan_capture_asset_id = p_asset_id) then
    raise exception using errcode='42501', message='MEDIA_DRAFT_DELETE_DENIED';
  end if;
  perform set_config('graftvision.scan_controlled','on',true);
  delete from public.media_upload_attempt where scan_capture_asset_id = p_asset_id;
  delete from public.scan_capture_upload_idempotency where scan_capture_asset_id = p_asset_id;
  delete from public.media_derivative where source_asset_id = p_asset_id;
  delete from public.scan_capture_asset where id = p_asset_id;
  insert into public.audit_event (audit_scope,clinic_id,actor_platform_user_id,actor_type,action,resource_type,resource_id,outcome,source_application,metadata)
  values ('clinic',v_context.clinic_id,v_context.actor_id,'user','media.draft_deleted','scan_capture_asset',p_asset_id,'success','database',
    jsonb_build_object('capture_step',v_asset.capture_step,'storage_cleanup_required',true));
  perform set_config('graftvision.scan_controlled','off',true);
  -- The private object itself must be removed through the storage API by the
  -- server caller; the database cannot reach object storage.
  return query select true, true;
end; $$;
revoke all on function graftvision_private.delete_draft_media_asset(uuid,uuid,uuid,uuid) from public, anon, authenticated;
