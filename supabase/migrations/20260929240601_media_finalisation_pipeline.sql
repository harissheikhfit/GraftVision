-- Migration: MEDIA-002 media finalisation, checksum and validation pipeline.
-- Post-upload validation receipts with validated / quarantined / rejected states,
-- checksum verification, magic-byte signature checks, dimension/orientation probing,
-- EXIF-privacy metadata, duplicate quarantine and idempotent replay protection.
-- Image bytes never enter the database; only the receipt metadata is persisted.

create table public.media_validation_receipt (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  scan_capture_asset_id uuid not null unique references public.scan_capture_asset(id) on delete restrict,
  validation_version text not null default 'media-validation.v1',
  declared_mime text not null check (declared_mime in ('image/jpeg','image/png','image/webp')),
  detected_mime text check (detected_mime in ('image/jpeg','image/png','image/webp')),
  signature_verdict text not null check (signature_verdict in ('ok','mismatch')),
  checksum_sha256 text not null check (checksum_sha256 ~ '^[0-9a-f]{64}$'),
  byte_size integer not null check (byte_size between 1 and 10485760),
  width_px integer check (width_px is null or width_px between 1 and 12000),
  height_px integer check (height_px is null or height_px between 1 and 12000),
  orientation_code integer check (orientation_code in (1,3,6,8)),
  exif_metadata_stripped boolean not null,
  duplicate_of_asset_id uuid references public.scan_capture_asset(id) on delete restrict,
  validation_status text not null check (validation_status in ('validated','quarantined','rejected')),
  reason_code text check (reason_code in (
    'signature_mismatch','checksum_mismatch','oversized_or_size_mismatch','truncated_stream',
    'invalid_dimensions','invalid_orientation','duplicate_checksum','orphan_object_missing','superseded_asset'
  )),
  validated_by uuid not null references public.platform_user(id) on delete restrict,
  validated_at timestamptz not null default clock_timestamp(),
  constraint media_validation_receipt_duplicate_fk
    check (duplicate_of_asset_id is null or validation_status = 'quarantined')
);

create table public.media_validation_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  scan_capture_asset_id uuid not null references public.scan_capture_asset(id) on delete restrict,
  event_type text not null check (event_type in (
    'validated','quarantined','rejected','replay_detected','duplicate_detected','orphan_detected'
  )),
  actor_platform_user_id uuid not null references public.platform_user(id) on delete restrict,
  occurred_at timestamptz not null default clock_timestamp()
);

create table public.media_validation_idempotency (
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  actor_platform_user_id uuid not null references public.platform_user(id) on delete restrict,
  idempotency_key text not null,
  scan_session_id uuid not null references public.scan_session(id) on delete restrict,
  scan_capture_asset_id uuid not null references public.scan_capture_asset(id) on delete restrict,
  checksum_sha256 text not null check (checksum_sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, idempotency_key)
);

alter table public.media_validation_receipt enable row level security;
alter table public.media_validation_receipt force row level security;
alter table public.media_validation_event enable row level security;
alter table public.media_validation_event force row level security;
alter table public.media_validation_idempotency enable row level security;
alter table public.media_validation_idempotency force row level security;
revoke all on table public.media_validation_receipt, public.media_validation_event, public.media_validation_idempotency from public, anon, authenticated;
create trigger media_validation_receipt_controlled before insert or update or delete on public.media_validation_receipt for each row execute function graftvision_private.enforce_controlled_scan_mutation();
create trigger media_validation_event_controlled before insert or update or delete on public.media_validation_event for each row execute function graftvision_private.enforce_controlled_scan_mutation();
create trigger media_validation_idempotency_controlled before insert or update or delete on public.media_validation_idempotency for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create function graftvision_private.finalise_media_asset(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid,
  p_asset_id uuid, p_idempotency_key text,
  p_declared_mime text, p_detected_mime text, p_signature_ok boolean,
  p_byte_size integer, p_checksum text,
  p_width integer, p_height integer, p_orientation integer,
  p_exif_stripped boolean, p_object_bytes_present boolean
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

  -- Decision ladder: integrity first, then hygiene, then duplication.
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
      'width_px',p_width,'height_px',p_height,'exif_stripped',p_exif_stripped));

  perform set_config('graftvision.scan_controlled','off',true);
  return query select v_receipt.id, v_status, v_reason, false;
end; $$;
revoke all on function graftvision_private.finalise_media_asset(uuid,uuid,uuid,uuid,text,text,text,boolean,integer,text,integer,integer,integer,boolean,boolean) from public, anon, authenticated;

-- Receipt projection for review UX. The checksum stays server-side: only the
-- verdict and dimensions cross the boundary, never integrity material.
create function graftvision_private.read_media_validation_receipt(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid, p_asset_id uuid
) returns table (
  receipt_id uuid, validation_status text, reason_code text, declared_mime text,
  detected_mime text, byte_size integer, width_px integer, height_px integer,
  orientation_code integer, exif_metadata_stripped boolean,
  validation_version text, validated_at timestamptz
)
language plpgsql security definer set search_path = '' as $$
declare v_context record;
begin
  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);
  return query select r.id, r.validation_status, r.reason_code, r.declared_mime, r.detected_mime,
    r.byte_size, r.width_px, r.height_px, r.orientation_code, r.exif_metadata_stripped,
    r.validation_version, r.validated_at
  from public.media_validation_receipt r
  join public.scan_capture_asset a on a.id = r.scan_capture_asset_id
  where r.scan_capture_asset_id = p_asset_id and a.clinic_id = v_context.clinic_id;
end; $$;
revoke all on function graftvision_private.read_media_validation_receipt(uuid,uuid,uuid,uuid) from public, anon, authenticated;
