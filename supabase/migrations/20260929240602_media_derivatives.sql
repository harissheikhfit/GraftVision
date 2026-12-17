-- Migration: MEDIA-003 thumbnails, categories and capture completion.
-- Trusted server-generated derivatives of validated originals only.
-- The original upload is immutable: derivatives never modify it.
-- Derivative object keys are opaque and private; only signed URLs are minted.

create table public.media_derivative (
  id uuid primary key,
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  source_asset_id uuid not null references public.scan_capture_asset(id) on delete restrict,
  scan_session_id uuid not null references public.scan_session(id) on delete restrict,
  derivative_kind text not null check (derivative_kind = 'thumbnail'),
  variant text not null check (variant in ('small','medium','large')),
  object_key text not null unique check (object_key ~ '^clinics/[0-9a-f-]{36}/patients/[0-9a-f-]{36}/consultations/[0-9a-f-]{36}/clinical-image-derivative/(front|left_profile|right_profile|crown|donor_rear|donor_left|donor_right)/[0-9a-f-]{36}/v[0-9]{4}/thumbnail-(small|medium|large)\.jpeg$'),
  width_px integer not null check (width_px between 1 and 1280),
  height_px integer not null check (height_px between 1 and 1280),
  checksum_sha256 text not null check (checksum_sha256 ~ '^[0-9a-f]{64}$'),
  trusted boolean not null default true,
  generation_version text not null default 'media-derivative.v1',
  registered_by uuid not null references public.platform_user(id) on delete restrict,
  created_at timestamptz not null default clock_timestamp(),
  unique (source_asset_id, derivative_kind, variant)
);

create table public.media_derivative_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  media_derivative_id uuid not null references public.media_derivative(id) on delete restrict,
  source_asset_id uuid not null references public.scan_capture_asset(id) on delete restrict,
  event_type text not null check (event_type in ('registered','replay_detected')),
  actor_platform_user_id uuid not null references public.platform_user(id) on delete restrict,
  occurred_at timestamptz not null default clock_timestamp()
);

alter table public.media_derivative enable row level security;
alter table public.media_derivative force row level security;
alter table public.media_derivative_event enable row level security;
alter table public.media_derivative_event force row level security;
revoke all on table public.media_derivative, public.media_derivative_event from public, anon, authenticated;
create trigger media_derivative_controlled before insert or update or delete on public.media_derivative for each row execute function graftvision_private.enforce_controlled_scan_mutation();
create trigger media_derivative_event_controlled before insert or update or delete on public.media_derivative_event for each row execute function graftvision_private.enforce_controlled_scan_mutation();

-- Registers a trusted derivative. The source original must already be validated;
-- rejected or quarantined sources can never gain derivatives.
create function graftvision_private.register_media_derivative(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid,
  p_derivative_id uuid, p_asset_id uuid, p_variant text,
  p_object_key text, p_width integer, p_height integer, p_checksum text,
  p_idempotency_key text
) returns table (derivative_id uuid, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_context record;
  v_asset public.scan_capture_asset%rowtype;
  v_session public.scan_session%rowtype;
  v_existing public.media_derivative%rowtype;
begin
  if p_variant not in ('small','medium','large')
    or p_object_key !~ '^clinics/[0-9a-f-]{36}/patients/[0-9a-f-]{36}/consultations/[0-9a-f-]{36}/clinical-image-derivative/(front|left_profile|right_profile|crown|donor_rear|donor_left|donor_right)/[0-9a-f-]{36}/v[0-9]{4}/thumbnail-(small|medium|large)\.jpeg$'
    or p_width < 1 or p_width > 1280 or p_height < 1 or p_height > 1280
    or p_checksum !~ '^[0-9a-f]{64}$'
    or p_idempotency_key !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
  then raise exception using errcode='22023', message='MEDIA_DERIVATIVE_INVALID'; end if;

  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);
  select * into strict v_session from public.scan_session where id = p_scan_session_id and clinic_id = v_context.clinic_id;
  select * into strict v_asset from public.scan_capture_asset
  where id = p_asset_id and clinic_id = v_context.clinic_id and scan_session_id = p_scan_session_id;

  -- Natural idempotency: one derivative per (source, kind, variant).
  select * into v_existing from public.media_derivative
  where source_asset_id = p_asset_id and derivative_kind = 'thumbnail' and variant = p_variant;
  if found then
    if v_existing.object_key <> p_object_key or v_existing.checksum_sha256 <> p_checksum then
      raise exception using errcode='40001', message='MEDIA_DERIVATIVE_CONFLICT';
    end if;
    perform set_config('graftvision.scan_controlled','on',true);
    insert into public.media_derivative_event(clinic_id,media_derivative_id,source_asset_id,event_type,actor_platform_user_id)
    values (v_context.clinic_id,v_existing.id,p_asset_id,'replay_detected',v_context.actor_id);
    perform set_config('graftvision.scan_controlled','off',true);
    return query select v_existing.id, false;
    return;
  end if;

  -- Trusted derivatives only from validated originals. The original is never modified.
  if v_asset.upload_status <> 'uploaded' then
    raise exception using errcode='42501', message='MEDIA_DERIVATIVE_DENIED';
  end if;
  if not exists (
    select 1 from public.media_validation_receipt r
    where r.scan_capture_asset_id = p_asset_id and r.validation_status = 'validated'
  ) then
    raise exception using errcode='42501', message='MEDIA_DERIVATIVE_UNVALIDATED_SOURCE';
  end if;
  if p_object_key !~ ('^clinics/' || v_context.clinic_id::text || '/patients/' || v_session.patient_id::text
    || '/consultations/' || v_session.consultation_id::text || '/clinical-image-derivative/'
    || v_asset.capture_step || '/' || p_asset_id::text || '/v0001/thumbnail-' || p_variant || '\.jpeg$')
  then raise exception using errcode='42501', message='MEDIA_DERIVATIVE_DENIED'; end if;

  perform set_config('graftvision.scan_controlled','on',true);
  insert into public.media_derivative(id,clinic_id,source_asset_id,scan_session_id,derivative_kind,variant,object_key,width_px,height_px,checksum_sha256,trusted,registered_by)
  values (p_derivative_id,v_context.clinic_id,p_asset_id,p_scan_session_id,'thumbnail',p_variant,p_object_key,p_width,p_height,p_checksum,true,v_context.actor_id);
  insert into public.media_derivative_event(clinic_id,media_derivative_id,source_asset_id,event_type,actor_platform_user_id)
  values (v_context.clinic_id,p_derivative_id,p_asset_id,'registered',v_context.actor_id);
  insert into public.audit_event (audit_scope,clinic_id,actor_platform_user_id,actor_type,action,resource_type,resource_id,outcome,request_id,source_application,metadata)
  values ('clinic',v_context.clinic_id,v_context.actor_id,'user','media.derivative_registered','media_derivative',p_derivative_id,'success',p_idempotency_key::uuid,'database',
    jsonb_build_object('source_asset_id',p_asset_id,'variant',p_variant));
  perform set_config('graftvision.scan_controlled','off',true);
  return query select p_derivative_id, true;
end; $$;
revoke all on function graftvision_private.register_media_derivative(uuid,uuid,uuid,uuid,uuid,text,text,integer,integer,text,text) from public, anon, authenticated;

-- Server-side derivative listing. The object key stays server-side; callers mint
-- short-lived signed URLs per derivative, never exposing keys to the client.
create function graftvision_private.read_media_derivatives(
  p_session_id uuid, p_provider_identity_id uuid, p_scan_session_id uuid, p_asset_id uuid
) returns table (derivative_id uuid, variant text, width_px integer, height_px integer, object_key text, trusted boolean)
language plpgsql security definer set search_path = '' as $$
declare v_context record;
begin
  select * into strict v_context
  from graftvision_private.require_scan_capture_context(p_session_id, p_provider_identity_id, p_scan_session_id);
  return query select d.id, d.variant, d.width_px, d.height_px, d.object_key, d.trusted
  from public.media_derivative d
  where d.source_asset_id = p_asset_id and d.scan_session_id = p_scan_session_id and d.clinic_id = v_context.clinic_id
  order by case d.variant when 'small' then 1 when 'medium' then 2 else 3 end;
end; $$;
revoke all on function graftvision_private.read_media_derivatives(uuid,uuid,uuid,uuid) from public, anon, authenticated;

-- Required-view capture completion: one row per protocol view, linked to the
-- current validated asset. A view is complete only when its asset is validated.
create function graftvision_private.read_media_capture_completion(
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
