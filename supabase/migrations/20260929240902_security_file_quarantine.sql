-- Migration: SECURITY-003 file malware hardening and quarantine capability.
-- Created UTC: 20260929240902
-- Ordering: runs after 20260929240901_security_signals.sql.
--
-- graftvision:dangerous-sql-reason Controlled quarantine release: the single UPDATE flips released_at/release_note on one hold row inside the security-definer release_file_quarantine() function after strict validation (mandatory release note, clinic match, not already released); the hold record is retained for audit and every release writes an audit event. RLS is forced on the ledger and ordinary roles are revoked.
-- graftvision:dangerous-sql-approved task=SECURITY-003
-- graftvision:corrective-plan Forward-fix through an additive migration; quarantine hold and audit history preserved.
--
-- 1. Extends the media validation pipeline with a malware verdict:
--    `finalise_media_asset` gains `p_malware_suspect`; a threat from the
--    baseline screen quarantines the asset with reason `malware_suspect`
--    (event `malware_detected`). Receipt reason/event enumerations extended.
-- 2. Adds the `security_file_quarantine` hold ledger for vendor async scans
--    and manual analyst holds, with a controlled release workflow.
-- 3. Clinical completion (`read_media_capture_completion`) now excludes
--    assets under an open quarantine hold: quarantined assets are
--    unavailable to clinical workflows (SECURITY §51).

-- 1a. Extend the receipt reason enumeration.
alter table public.media_validation_receipt
  drop constraint media_validation_receipt_reason_code_check;
alter table public.media_validation_receipt
  add constraint media_validation_receipt_reason_code_check
  check (reason_code in (
    'signature_mismatch','checksum_mismatch','oversized_or_size_mismatch','truncated_stream',
    'invalid_dimensions','invalid_orientation','duplicate_checksum','orphan_object_missing',
    'superseded_asset','malware_suspect'
  ));

-- 1b. Extend the validation event enumeration.
alter table public.media_validation_event
  drop constraint media_validation_event_event_type_check;
alter table public.media_validation_event
  add constraint media_validation_event_event_type_check
  check (event_type in (
    'validated','quarantined','rejected','replay_detected','duplicate_detected',
    'orphan_detected','malware_detected'
  ));

-- 1c. Replace finalise_media_asset with the malware-aware 16-argument form.
drop function if exists graftvision_private.finalise_media_asset(uuid,uuid,uuid,uuid,text,text,text,boolean,integer,text,integer,integer,integer,boolean,boolean);

create function graftvision_private.finalise_media_asset(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid,
  p_asset_id uuid, p_idempotency_key text,
  p_declared_mime text, p_detected_mime text, p_signature_ok boolean,
  p_byte_size integer, p_checksum text,
  p_width integer, p_height integer, p_orientation integer,
  p_exif_stripped boolean, p_object_bytes_present boolean,
  p_malware_suspect boolean
) returns table (receipt_id uuid, validation_status text, reason_code text, is_replay boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_asset public.scan_capture_asset%rowtype;
  v_existing public.media_validation_idempotency%rowtype;
  v_receipt public.media_validation_receipt%rowtype;
  v_status text;
  v_reason text;
  v_event text;
  v_duplicate_of uuid;
begin
  if p_idempotency_key !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    or p_declared_mime not in ('image/jpeg','image/png','image/webp')
    or (p_detected_mime is not null and p_detected_mime not in ('image/jpeg','image/png','image/webp'))
    or p_byte_size < 1 or p_byte_size > 10485760
    or p_checksum !~ '^[0-9a-f]{64}$'
    or p_orientation not in (1,3,6,8)
    or p_malware_suspect is null
  then raise exception using errcode='22023', message='MEDIA_VALIDATION_INVALID'; end if;

  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);

  -- Replay protection: same key + same asset + same checksum returns the original receipt.
  select * into v_existing from public.media_validation_idempotency
  where clinic_id = v_context.clinic_id
    and actor_platform_user_id = v_context.actor_id
    and idempotency_key = p_idempotency_key;
  if found then
    if v_existing.scan_capture_asset_id <> p_asset_id or v_existing.checksum_sha256 <> p_checksum then
      raise exception using errcode='40001', message='MEDIA_VALIDATION_IDEMPOTENCY_MISMATCH';
    end if;
    select * into strict v_receipt from public.media_validation_receipt
    where scan_capture_asset_id = v_existing.scan_capture_asset_id;
    perform set_config('graftvision.scan_controlled','on',true);
    insert into public.media_validation_event(clinic_id,scan_capture_asset_id,event_type,actor_platform_user_id)
    values (v_context.clinic_id,p_asset_id,'replay_detected',v_context.actor_id);
    perform set_config('graftvision.scan_controlled','off',true);
    return query select v_receipt.id, v_receipt.validation_status, v_receipt.reason_code, true;
    return;
  end if;

  select * into strict v_asset from public.scan_capture_asset
  where id = p_asset_id and clinic_id = v_context.clinic_id and scan_session_id = p_scan_session_id
  for update;

  perform set_config('graftvision.scan_controlled','on',true);

  -- Decision ladder: integrity first, then hygiene (incl. malware), then duplication.
  if v_asset.upload_status = 'superseded' then
    v_status := 'rejected'; v_reason := 'superseded_asset'; v_event := 'orphan_detected';
  elsif not p_object_bytes_present then
    v_status := 'rejected'; v_reason := 'orphan_object_missing'; v_event := 'orphan_detected';
  elsif v_asset.checksum <> p_checksum or v_asset.byte_size <> p_byte_size or v_asset.mime_type <> p_declared_mime then
    v_status := 'rejected'; v_reason := 'checksum_mismatch'; v_event := 'rejected';
  elsif not p_signature_ok or p_detected_mime is null or p_detected_mime <> p_declared_mime then
    v_status := 'rejected'; v_reason := 'signature_mismatch'; v_event := 'rejected';
  elsif p_width is null or p_height is null or p_width < 32 or p_height < 32 or p_width > 12000 or p_height > 12000 then
    v_status := 'rejected'; v_reason := 'invalid_dimensions'; v_event := 'rejected';
  elsif p_malware_suspect then
    -- SECURITY-003: baseline/vendor malware threat. Quarantined, never
    -- auto-deleted; unavailable to clinical workflows.
    v_status := 'quarantined'; v_reason := 'malware_suspect'; v_event := 'malware_detected';
  else
    select r.scan_capture_asset_id into v_duplicate_of
    from public.media_validation_receipt r
    join public.scan_capture_asset a on a.id = r.scan_capture_asset_id
    where a.clinic_id = v_context.clinic_id
      and r.checksum_sha256 = p_checksum
      and r.scan_capture_asset_id <> p_asset_id
      and r.validation_status in ('validated','quarantined')
    order by r.validated_at asc
    limit 1;
    if found then
      v_status := 'quarantined'; v_reason := 'duplicate_checksum'; v_event := 'duplicate_detected';
    else
      v_status := 'validated'; v_reason := null; v_event := 'validated';
    end if;
  end if;

  insert into public.media_validation_receipt(
    clinic_id,scan_capture_asset_id,declared_mime,detected_mime,signature_verdict,
    checksum_sha256,byte_size,width_px,height_px,orientation_code,exif_metadata_stripped,
    duplicate_of_asset_id,validation_status,reason_code,validated_by
  ) values (
    v_context.clinic_id,p_asset_id,p_declared_mime,p_detected_mime,
    case when p_signature_ok then 'ok' else 'mismatch' end,
    p_checksum,p_byte_size,p_width,p_height,p_orientation,p_exif_stripped,
    v_duplicate_of,v_status,v_reason,v_context.actor_id
  ) returning * into v_receipt;

  insert into public.media_validation_idempotency(
    clinic_id,actor_platform_user_id,idempotency_key,scan_session_id,scan_capture_asset_id,checksum_sha256
  ) values (v_context.clinic_id,v_context.actor_id,p_idempotency_key,p_scan_session_id,p_asset_id,p_checksum);

  insert into public.media_validation_event(clinic_id,scan_capture_asset_id,event_type,actor_platform_user_id)
  values (v_context.clinic_id,p_asset_id,v_event,v_context.actor_id);

  -- Audit carries metadata only: status, reason, dimensions. Never bytes, checksums or keys.
  insert into public.audit_event (audit_scope,clinic_id,actor_platform_user_id,actor_type,action,resource_type,resource_id,outcome,request_id,source_application,metadata)
  values ('clinic',v_context.clinic_id,v_context.actor_id,'user','media.validation_finalised','scan_capture_asset',p_asset_id,
    case when v_status = 'validated' then 'success' else 'denied' end,
    p_idempotency_key::uuid,'database',
    jsonb_build_object('validation_status',v_status,'reason_code',v_reason,'declared_mime',p_declared_mime,
      'width_px',p_width,'height_px',p_height,'exif_stripped',p_exif_stripped,
      'malware_suspect',p_malware_suspect));

  perform set_config('graftvision.scan_controlled','off',true);
  return query select v_receipt.id, v_status, v_reason, false;
end; $$;
revoke all on function graftvision_private.finalise_media_asset(uuid,uuid,uuid,uuid,text,text,text,boolean,integer,text,integer,integer,integer,boolean,boolean,boolean) from public, anon, authenticated;

-- 2. Quarantine hold ledger for vendor async scans and manual analyst holds.
--    Only metadata is persisted; file bytes never enter the database.
create table public.security_file_quarantine (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  scan_capture_asset_id uuid not null references public.scan_capture_asset(id) on delete restrict,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  verdict text not null check (verdict in ('held','confirmed_threat','cleared')),
  scanner text not null check (char_length(scanner) between 1 and 80),
  signals text[] not null default '{}',
  held_by uuid not null references public.platform_user(id) on delete restrict,
  held_at timestamptz not null default clock_timestamp(),
  released_at timestamptz,
  release_note text check (release_note is null or char_length(release_note) between 1 and 2000),
  constraint security_file_quarantine_release_consistency
    check ((released_at is null and release_note is null) or (released_at is not null))
);
-- One open hold per asset: a second hold requires releasing the first.
create unique index security_file_quarantine_open_hold_idx
  on public.security_file_quarantine (scan_capture_asset_id)
  where released_at is null;
create index security_file_quarantine_clinic_time_idx
  on public.security_file_quarantine (clinic_id, held_at desc);

alter table public.security_file_quarantine enable row level security;
alter table public.security_file_quarantine force row level security;
revoke all on table public.security_file_quarantine from public, anon, authenticated;

-- Clinical read-path predicate: true while any hold is open.
create function graftvision_private.is_asset_quarantined(p_asset_id uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1 from public.security_file_quarantine
    where scan_capture_asset_id = p_asset_id and released_at is null
  );
$$;
revoke all on function graftvision_private.is_asset_quarantined(uuid)
  from public, anon, authenticated;

-- Controlled hold placement. Fails when the asset is unknown to the clinic
-- or already under an open hold.
create function graftvision_private.record_file_quarantine(
  p_clinic_id uuid,
  p_asset_id uuid,
  p_sha256 text,
  p_verdict text,
  p_scanner text,
  p_signals text[],
  p_held_by uuid,
  p_note text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_verdict not in ('held','confirmed_threat','cleared') then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_INVALID_VERDICT';
  end if;
  if p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_INVALID_CHECKSUM';
  end if;
  if p_scanner is null or char_length(p_scanner) < 1 or char_length(p_scanner) > 80 then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_INVALID_SCANNER';
  end if;
  if not exists (select 1 from public.clinic where id = p_clinic_id) then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_UNKNOWN_CLINIC';
  end if;
  if not exists (
    select 1 from public.scan_capture_asset where id = p_asset_id and clinic_id = p_clinic_id
  ) then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_UNKNOWN_ASSET';
  end if;
  if not exists (select 1 from public.platform_user where id = p_held_by) then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_UNKNOWN_ACTOR';
  end if;

  insert into public.security_file_quarantine
    (clinic_id, scan_capture_asset_id, sha256, verdict, scanner, signals, held_by)
  values (p_clinic_id, p_asset_id, p_sha256, p_verdict, p_scanner, coalesce(p_signals, '{}'), p_held_by)
  returning id into v_id;

  insert into public.audit_event (audit_scope,clinic_id,actor_platform_user_id,actor_type,action,resource_type,resource_id,outcome,source_application,metadata)
  values ('clinic',p_clinic_id,p_held_by,'user','security.file_quarantined','scan_capture_asset',p_asset_id,
    'denied','database',
    jsonb_build_object('verdict',p_verdict,'scanner',p_scanner,'signals',coalesce(p_signals,'{}'),'note',p_note));

  return v_id;
exception
  when unique_violation then
    raise exception using errcode = '40001', message = 'FILE_QUARANTINE_ALREADY_HELD';
end;
$$;
revoke all on function graftvision_private.record_file_quarantine(uuid,uuid,text,text,text,text[],uuid,text)
  from public, anon, authenticated;

-- Controlled release. A release note is mandatory for the audit trail;
-- releasing does not delete the hold record.
create function graftvision_private.release_file_quarantine(
  p_hold_id uuid,
  p_clinic_id uuid,
  p_released_by uuid,
  p_release_note text
) returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hold public.security_file_quarantine%rowtype;
begin
  if p_release_note is null or char_length(p_release_note) < 1 or char_length(p_release_note) > 2000 then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_INVALID_RELEASE_NOTE';
  end if;
  select * into strict v_hold from public.security_file_quarantine where id = p_hold_id;
  if v_hold.clinic_id <> p_clinic_id then
    raise exception using errcode = '22023', message = 'FILE_QUARANTINE_CLINIC_MISMATCH';
  end if;
  if v_hold.released_at is not null then
    raise exception using errcode = '40001', message = 'FILE_QUARANTINE_ALREADY_RELEASED';
  end if;

  update public.security_file_quarantine
  set released_at = clock_timestamp(), release_note = p_release_note
  where id = p_hold_id;

  insert into public.audit_event (audit_scope,clinic_id,actor_platform_user_id,actor_type,action,resource_type,resource_id,outcome,source_application,metadata)
  values ('clinic',p_clinic_id,p_released_by,'user','security.file_quarantine_released','scan_capture_asset',v_hold.scan_capture_asset_id,
    'success','database',
    jsonb_build_object('hold_id',p_hold_id,'verdict',v_hold.verdict,'release_note',p_release_note));

  return true;
end;
$$;
revoke all on function graftvision_private.release_file_quarantine(uuid,uuid,uuid,text)
  from public, anon, authenticated;

-- 3. Clinical completion excludes assets under an open quarantine hold.
create or replace function graftvision_private.read_media_capture_completion(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid
) returns table (capture_step text, asset_id uuid, validation_status text, reason_code text, complete boolean)
language plpgsql security definer set search_path = '' as $$
declare v_context record;
begin
  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);
  return query
  with steps(step) as (
    values ('front'),('left_profile'),('right_profile'),('crown'),('donor_rear'),('donor_left'),('donor_right')
  ),
  current_assets as (
    select distinct on (a.capture_step) a.capture_step, a.id as asset_id
    from public.scan_capture_asset a
    where a.scan_session_id = p_scan_session_id and a.clinic_id = v_context.clinic_id and a.upload_status = 'uploaded'
      -- SECURITY-003: quarantined assets are unavailable to clinical workflows.
      and not graftvision_private.is_asset_quarantined(a.id)
    order by a.capture_step, a.created_at desc
  )
  select s.step::text, ca.asset_id, r.validation_status, r.reason_code,
    (r.validation_status = 'validated') as complete
  from steps s
  left join current_assets ca on ca.capture_step = s.step
  left join public.media_validation_receipt r on r.scan_capture_asset_id = ca.asset_id
  order by array_position(array['front','left_profile','right_profile','crown','donor_rear','donor_left','donor_right'], s.step);
end; $$;
revoke all on function graftvision_private.read_media_capture_completion(uuid,uuid,uuid) from public, anon, authenticated;
