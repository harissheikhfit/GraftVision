-- Migration: SCAN-004 realtime scan session/capture event contract.
--
-- Adds the tenant-scoped scan realtime event outbox plus the connection
-- acknowledgement ledger. The contract is the product-owned event envelope
-- (API_SPEC §36, SYSTEM_ARCHITECTURE §19, ADR-004): scoped channels
-- `scan.{clinicId}.{scanSessionId}` (never global broadcasts), opaque event
-- IDs, monotonic per-session sequence numbers, and a join-time connection
-- acknowledgement with outbox reconciliation on reconnect.
--
-- Realtime is the selected MVP transport but is NOT active in the local
-- stack: this migration delivers the contract and the server-side emission
-- path. The managed transport (or the outbox polling transport used by the
-- capture screen) fans envelopes out from `public.scan_realtime_event`;
-- `pg_notify('scan_realtime', ...)` on publish is the hook the publisher
-- listens on. Realtime is never the authority for state.

create table public.scan_realtime_event (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  scan_session_id uuid not null references public.scan_session(id) on delete cascade,
  sequence_number bigint not null check (sequence_number > 0),
  event_type text not null check (event_type in (
    'scan.session.created', 'scan.session.paired', 'scan.session.completed',
    'scan.session.expired', 'scan.session.revoked',
    'scan.capture.step_completed', 'scan.capture.step_retaken',
    'scan.capture.review_ready', 'scan.capture.completed',
    'scan.upload.authorized', 'scan.upload.progress', 'scan.upload.completed',
    'scan.quality.saved', 'scan.quality.retake_requested', 'scan.quality.overridden'
  )),
  resource_type text not null check (resource_type in (
    'scan_session', 'scan_capture_step', 'scan_capture_asset'
  )),
  resource_id uuid not null,
  actor_class text not null check (actor_class in ('laptop', 'device', 'system')),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object'),
  occurred_at timestamptz not null default clock_timestamp(),
  unique (scan_session_id, sequence_number)
);

create table public.scan_realtime_idempotency (
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  actor_platform_user_id uuid not null references public.platform_user(id) on delete restrict,
  request_family text not null check (request_family = 'publish'),
  idempotency_key uuid not null,
  result_event_id uuid not null references public.scan_realtime_event(id) on delete cascade,
  result_sequence bigint not null check (result_sequence > 0),
  created_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, actor_platform_user_id, request_family, idempotency_key)
);

create table public.scan_realtime_ack (
  clinic_id uuid not null references public.clinic(id) on delete restrict,
  scan_session_id uuid not null references public.scan_session(id) on delete cascade,
  device_role text not null check (device_role in ('laptop', 'device')),
  connection_id uuid not null,
  last_seen_sequence bigint not null default 0 check (last_seen_sequence >= 0),
  acknowledged_at timestamptz not null default clock_timestamp(),
  primary key (clinic_id, scan_session_id, device_role)
);

create index scan_realtime_event_session_seq_idx
  on public.scan_realtime_event (scan_session_id, sequence_number);
create index scan_realtime_event_clinic_idx
  on public.scan_realtime_event (clinic_id, occurred_at desc);

alter table public.scan_realtime_event enable row level security;
alter table public.scan_realtime_event force row level security;
alter table public.scan_realtime_idempotency enable row level security;
alter table public.scan_realtime_idempotency force row level security;
alter table public.scan_realtime_ack enable row level security;
alter table public.scan_realtime_ack force row level security;

revoke all on table public.scan_realtime_event, public.scan_realtime_idempotency, public.scan_realtime_ack
  from public, anon, authenticated;

create trigger scan_realtime_event_controlled
before insert or update or delete on public.scan_realtime_event
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger scan_realtime_idempotency_controlled
before insert or update or delete on public.scan_realtime_idempotency
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create trigger scan_realtime_ack_controlled
before insert or update or delete on public.scan_realtime_ack
for each row execute function graftvision_private.enforce_controlled_scan_mutation();

create policy scan_realtime_event_select on public.scan_realtime_event
  for select to authenticated using (
    clinic_id = graftvision_private.current_clinic_id()
    and graftvision_private.has_permission(
      graftvision_private.current_platform_user_id(), graftvision_private.current_clinic_id(), 'CLINICAL-PERM-002'
    )
  );
create policy scan_realtime_ack_select on public.scan_realtime_ack
  for select to authenticated using (
    clinic_id = graftvision_private.current_clinic_id()
    and graftvision_private.has_permission(
      graftvision_private.current_platform_user_id(), graftvision_private.current_clinic_id(), 'CLINICAL-PERM-002'
    )
  );

-- Payload key allowlist: events carry operational references and counters
-- only. This mirrors SCAN_REALTIME_PAYLOAD_KEYS in the TypeScript contract;
-- no diagnosis, patient list, medical history, or other clinical content can
-- ever be published through this contract.
create function graftvision_private.scan_realtime_payload_key_allowed(candidate text)
returns boolean language sql immutable set search_path = '' as $$
  select candidate in (
    'status', 'step_code', 'asset_id', 'capture_revision', 'capture_status',
    'progress_percentage', 'progress_stage', 'quality_state', 'reason_code',
    'retake_count', 'completed_step_count', 'connection_id'
  );
$$;
revoke all on function graftvision_private.scan_realtime_payload_key_allowed(text)
  from public, anon, authenticated;

-- Enforced by trigger rather than CHECK: PostgreSQL forbids subqueries in
-- CHECK constraints (SQLSTATE 0A000). The trigger raises 23514
-- (check_violation) so the contract tests keep their expected SQLSTATE.
create function graftvision_private.enforce_scan_realtime_payload_keys()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if exists (
    select 1 from jsonb_object_keys(new.payload) as key
    where not graftvision_private.scan_realtime_payload_key_allowed(key)
  ) then
    raise exception using errcode = '23514', message = 'SCAN_REALTIME_PAYLOAD_KEY_DISALLOWED';
  end if;
  return new;
end;
$$;
revoke all on function graftvision_private.enforce_scan_realtime_payload_keys()
  from public, anon, authenticated;

create trigger scan_realtime_event_payload_keys_trg
before insert or update on public.scan_realtime_event
for each row execute function graftvision_private.enforce_scan_realtime_payload_keys();

-- The channel name is derived server-side at join time; clients never guess
-- or construct channel names themselves.
create function graftvision_private.scan_realtime_channel(p_clinic_id uuid, p_scan_session_id uuid)
returns text language sql immutable set search_path = '' as $$
  select 'scan.' || p_clinic_id::text || '.' || p_scan_session_id::text;
$$;
revoke all on function graftvision_private.scan_realtime_channel(uuid, uuid)
  from public, anon, authenticated;

create function graftvision_private.publish_scan_realtime_event(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_scan_session_id uuid,
  p_event_type text,
  p_resource_type text,
  p_resource_id uuid,
  p_actor_class text,
  p_payload jsonb,
  p_idempotency_key uuid
)
returns table (event_id uuid, sequence_number bigint, is_new boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
  v_session public.scan_session%rowtype;
  v_existing public.scan_realtime_idempotency%rowtype;
  v_next_sequence bigint;
  v_event_id uuid;
begin
  select s.clinic_id, s.platform_user_id into strict v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id
    and s.platform_user_id = p_provider_identity_id
    and s.authority_scope = 'clinic';

  if not graftvision_private.has_permission(v_actor_id, v_clinic_id, 'CLINICAL-PERM-002') then
    raise exception using errcode = '42501', message = 'INSUFFICIENT_CLINICAL_PERMISSION';
  end if;

  select * into v_session
  from public.scan_session
  where id = p_scan_session_id
  for update;
  if not found then
    raise exception using errcode = '02000', message = 'SCAN_SESSION_UNKNOWN';
  end if;
  -- Cross-tenant isolation: the session must belong to the caller's clinic.
  if v_session.clinic_id <> v_clinic_id then
    raise exception using errcode = '42501', message = 'SCAN_REALTIME_CROSS_TENANT_DENIED';
  end if;

  select * into v_existing from public.scan_realtime_idempotency
  where clinic_id = v_clinic_id
    and actor_platform_user_id = v_actor_id
    and request_family = 'publish'
    and idempotency_key = p_idempotency_key;
  if found then
    -- Replay: return the original event and sequence without a duplicate.
    return query select v_existing.result_event_id, v_existing.result_sequence, false;
    return;
  end if;

  select coalesce(max(sequence_number), 0) + 1 into strict v_next_sequence
  from public.scan_realtime_event
  where scan_session_id = p_scan_session_id;

  perform set_config('graftvision.scan_controlled', 'on', true);

  insert into public.scan_realtime_event (
    clinic_id, scan_session_id, sequence_number, event_type,
    resource_type, resource_id, actor_class, payload
  ) values (
    v_clinic_id, p_scan_session_id, v_next_sequence, p_event_type,
    p_resource_type, p_resource_id, p_actor_class, coalesce(p_payload, '{}'::jsonb)
  ) returning id into v_event_id;

  insert into public.scan_realtime_idempotency (
    clinic_id, actor_platform_user_id, request_family, idempotency_key,
    result_event_id, result_sequence
  ) values (
    v_clinic_id, v_actor_id, 'publish', p_idempotency_key, v_event_id, v_next_sequence
  );

  -- Transport hook: the realtime publisher listens on this channel and fans
  -- the envelope out. Realtime is notification-only, never authoritative.
  perform pg_notify('scan_realtime', json_build_object(
    'clinic_id', v_clinic_id,
    'scan_session_id', p_scan_session_id,
    'event_id', v_event_id,
    'sequence_number', v_next_sequence,
    'event_type', p_event_type,
    'channel', graftvision_private.scan_realtime_channel(v_clinic_id, p_scan_session_id)
  )::text);

  return query select v_event_id, v_next_sequence, true;
end;
$$;
revoke all on function graftvision_private.publish_scan_realtime_event(uuid, uuid, uuid, text, text, uuid, text, jsonb, uuid)
  from public, anon, authenticated;

create function graftvision_private.acknowledge_scan_realtime_session(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_scan_session_id uuid,
  p_device_role text,
  p_connection_id uuid,
  p_last_seen_sequence bigint
)
returns table (scan_session_id uuid, acknowledged_sequence bigint, current_sequence bigint)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
  v_session public.scan_session%rowtype;
  v_head bigint;
  v_acknowledged bigint;
begin
  if p_device_role not in ('laptop', 'device') then
    raise exception using errcode = '22023', message = 'SCAN_REALTIME_DEVICE_ROLE_INVALID';
  end if;
  if p_last_seen_sequence is null or p_last_seen_sequence < 0 then
    raise exception using errcode = '22023', message = 'SCAN_REALTIME_SEQUENCE_INVALID';
  end if;

  select s.clinic_id, s.platform_user_id into strict v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id
    and s.platform_user_id = p_provider_identity_id
    and s.authority_scope = 'clinic';

  if not graftvision_private.has_permission(v_actor_id, v_clinic_id, 'CLINICAL-PERM-002') then
    raise exception using errcode = '42501', message = 'INSUFFICIENT_CLINICAL_PERMISSION';
  end if;

  select * into v_session
  from public.scan_session
  where id = p_scan_session_id;
  if not found then
    raise exception using errcode = '02000', message = 'SCAN_SESSION_UNKNOWN';
  end if;
  if v_session.clinic_id <> v_clinic_id then
    raise exception using errcode = '42501', message = 'SCAN_REALTIME_CROSS_TENANT_DENIED';
  end if;

  select coalesce(max(sequence_number), 0) into strict v_head
  from public.scan_realtime_event
  where scan_session_id = p_scan_session_id;

  if p_last_seen_sequence > v_head then
    raise exception using errcode = '22023', message = 'SCAN_REALTIME_ACK_BEYOND_HEAD';
  end if;

  perform set_config('graftvision.scan_controlled', 'on', true);

  insert into public.scan_realtime_ack (
    clinic_id, scan_session_id, device_role, connection_id, last_seen_sequence
  ) values (
    v_clinic_id, p_scan_session_id, p_device_role, p_connection_id, p_last_seen_sequence
  )
  on conflict (clinic_id, scan_session_id, device_role) do update
    set connection_id = excluded.connection_id,
        -- Monotonic: an acknowledgement never moves the consumed marker back.
        last_seen_sequence = greatest(public.scan_realtime_ack.last_seen_sequence, excluded.last_seen_sequence),
        acknowledged_at = clock_timestamp()
  returning last_seen_sequence into v_acknowledged;

  return query select p_scan_session_id, v_acknowledged, v_head;
end;
$$;
revoke all on function graftvision_private.acknowledge_scan_realtime_session(uuid, uuid, uuid, text, uuid, bigint)
  from public, anon, authenticated;

create function graftvision_private.read_scan_realtime_outbox(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_scan_session_id uuid,
  p_from_sequence bigint,
  p_limit integer
)
returns table (
  channel text,
  clinic_id uuid,
  scan_session_id uuid,
  event_id uuid,
  event_type text,
  sequence_number bigint,
  resource_type text,
  resource_id uuid,
  actor_class text,
  payload jsonb,
  occurred_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
  v_session public.scan_session%rowtype;
  v_limit integer;
begin
  if p_from_sequence is null or p_from_sequence < 0 then
    raise exception using errcode = '22023', message = 'SCAN_REALTIME_SEQUENCE_INVALID';
  end if;
  v_limit := least(greatest(coalesce(p_limit, 100), 1), 200);

  select s.clinic_id, s.platform_user_id into strict v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id
    and s.platform_user_id = p_provider_identity_id
    and s.authority_scope = 'clinic';

  if not graftvision_private.has_permission(v_actor_id, v_clinic_id, 'CLINICAL-PERM-002') then
    raise exception using errcode = '42501', message = 'INSUFFICIENT_CLINICAL_PERMISSION';
  end if;

  select * into v_session
  from public.scan_session
  where id = p_scan_session_id;
  if not found then
    raise exception using errcode = '02000', message = 'SCAN_SESSION_UNKNOWN';
  end if;
  if v_session.clinic_id <> v_clinic_id then
    raise exception using errcode = '42501', message = 'SCAN_REALTIME_CROSS_TENANT_DENIED';
  end if;

  -- Reconnect reconciliation: events after the client's last seen sequence,
  -- in order. Reconnect revalidates access and never replays content outside
  -- the current session scope.
  return query
  select
    graftvision_private.scan_realtime_channel(e.clinic_id, e.scan_session_id),
    e.clinic_id, e.scan_session_id, e.id, e.event_type, e.sequence_number,
    e.resource_type, e.resource_id, e.actor_class, e.payload, e.occurred_at
  from public.scan_realtime_event e
  where e.scan_session_id = p_scan_session_id
    and e.sequence_number > p_from_sequence
  order by e.sequence_number asc
  limit v_limit;
end;
$$;
revoke all on function graftvision_private.read_scan_realtime_outbox(uuid, uuid, uuid, bigint, integer)
  from public, anon, authenticated;

create function graftvision_private.authorise_scan_realtime_channel(
  p_session_id uuid,
  p_provider_identity_id uuid,
  p_scan_session_id uuid
)
returns table (
  clinic_id uuid,
  scan_session_id uuid,
  channel text,
  current_sequence bigint
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clinic_id uuid;
  v_actor_id uuid;
  v_session public.scan_session%rowtype;
  v_head bigint;
begin
  select s.clinic_id, s.platform_user_id into strict v_clinic_id, v_actor_id
  from public.application_session s
  where s.id = p_session_id
    and s.platform_user_id = p_provider_identity_id
    and s.authority_scope = 'clinic';

  if not graftvision_private.has_permission(v_actor_id, v_clinic_id, 'CLINICAL-PERM-002') then
    raise exception using errcode = '42501', message = 'INSUFFICIENT_CLINICAL_PERMISSION';
  end if;

  select * into v_session
  from public.scan_session
  where id = p_scan_session_id;
  if not found then
    raise exception using errcode = '02000', message = 'SCAN_SESSION_UNKNOWN';
  end if;
  if v_session.clinic_id <> v_clinic_id then
    raise exception using errcode = '42501', message = 'SCAN_REALTIME_CROSS_TENANT_DENIED';
  end if;

  select coalesce(max(sequence_number), 0) into strict v_head
  from public.scan_realtime_event
  where scan_session_id = p_scan_session_id;

  -- Join-time connection acknowledgement: the server names the exact scoped
  -- channel (clients never guess it) and hands the client the head sequence
  -- so it can reconcile any gap from the outbox on reconnect.
  return query select
    v_clinic_id,
    p_scan_session_id,
    graftvision_private.scan_realtime_channel(v_clinic_id, p_scan_session_id),
    v_head;
end;
$$;
revoke all on function graftvision_private.authorise_scan_realtime_channel(uuid, uuid, uuid)
  from public, anon, authenticated;
