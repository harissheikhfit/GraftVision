-- Migration: SECURITY-002 rate, brute-force and abuse signal ledger.
-- Created UTC: 20260929240901
-- Ordering: runs after 20260929240805_comparison_candidate.sql.
--
-- Append-only security signal log for RATE-SEC-001 controls: rate-limit
-- denials, suspected brute force, enumeration/probing and abuse signals.
-- Raw client IPs are never persisted — only truncated SHA-256 hashes
-- ('unknown' when no trustworthy address is available). Signals may be
-- pre-authentication, so clinic_id is nullable; the ledger is service-only
-- (RLS forced, no direct role access) and written through the strict
-- SECURITY DEFINER recorder below.

create table public.security_signal (
  id uuid primary key default gen_random_uuid(),
  clinic_id uuid references public.clinic(id) on delete restrict,
  signal_type text not null check (signal_type in (
    'rate_limit_exceeded',
    'brute_force_suspected',
    'account_enumeration_suspected',
    'share_token_probing',
    'invitation_spam_suspected',
    'bulk_export_suspected',
    'lockout_denial_attempt'
  )),
  actor_key text not null check (char_length(actor_key) between 1 and 200),
  ip_hash text not null check (ip_hash = 'unknown' or ip_hash = 'withheld' or ip_hash ~ '^[0-9a-f]{32}$'),
  action text not null check (char_length(action) between 1 and 120),
  detail jsonb not null default '{}'::jsonb,
  constraint security_signal_detail_object check (jsonb_typeof(detail) = 'object'),
  occurred_at timestamptz not null default clock_timestamp()
);
create index security_signal_type_time_idx
  on public.security_signal (signal_type, occurred_at desc);
create index security_signal_actor_time_idx
  on public.security_signal (actor_key, occurred_at desc);

alter table public.security_signal enable row level security;
alter table public.security_signal force row level security;
revoke all on table public.security_signal from public, anon, authenticated;

-- Append-only: signals are evidence and can never be edited or removed
-- through ordinary access.
create function graftvision_private.enforce_security_signal_immutable()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception using errcode = '55000', message = 'SECURITY_SIGNAL_IMMUTABLE';
  return null;
end;
$$;

revoke all on function graftvision_private.enforce_security_signal_immutable()
  from public, anon, authenticated;

create trigger security_signal_immutable
  before update or delete on public.security_signal
  for each row execute function graftvision_private.enforce_security_signal_immutable();

-- Strict recorder: the only write path. Rejects unknown signal types,
-- oversized keys and non-object detail payloads.
create function graftvision_private.record_security_signal(
  p_clinic_id uuid,
  p_signal_type text,
  p_actor_key text,
  p_ip_hash text,
  p_action text,
  p_detail jsonb
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_signal_type not in (
    'rate_limit_exceeded',
    'brute_force_suspected',
    'account_enumeration_suspected',
    'share_token_probing',
    'invitation_spam_suspected',
    'bulk_export_suspected',
    'lockout_denial_attempt'
  ) then
    raise exception using errcode = '22023', message = 'SECURITY_SIGNAL_INVALID_TYPE';
  end if;
  if p_actor_key is null or char_length(p_actor_key) < 1 or char_length(p_actor_key) > 200 then
    raise exception using errcode = '22023', message = 'SECURITY_SIGNAL_INVALID_ACTOR';
  end if;
  if p_ip_hash is null
     or not (p_ip_hash in ('unknown', 'withheld') or p_ip_hash ~ '^[0-9a-f]{32}$') then
    raise exception using errcode = '22023', message = 'SECURITY_SIGNAL_INVALID_IP_HASH';
  end if;
  if p_action is null or char_length(p_action) < 1 or char_length(p_action) > 120 then
    raise exception using errcode = '22023', message = 'SECURITY_SIGNAL_INVALID_ACTION';
  end if;
  if p_detail is null or jsonb_typeof(p_detail) <> 'object' then
    raise exception using errcode = '22023', message = 'SECURITY_SIGNAL_INVALID_DETAIL';
  end if;
  if p_clinic_id is not null
     and not exists (select 1 from public.clinic where id = p_clinic_id) then
    raise exception using errcode = '22023', message = 'SECURITY_SIGNAL_UNKNOWN_CLINIC';
  end if;

  insert into public.security_signal (clinic_id, signal_type, actor_key, ip_hash, action, detail)
  values (p_clinic_id, p_signal_type, p_actor_key, p_ip_hash, p_action, p_detail)
  returning id into v_id;
  return v_id;
end;
$$;

revoke all on function graftvision_private.record_security_signal(uuid, text, text, text, text, jsonb)
  from public, anon, authenticated;
