create table king_private.verdict_cooldown (
  singleton boolean primary key default true check (singleton),
  until_at timestamptz not null
);

create function public.reserve_king_verdict(p_room_id uuid, p_claim_id uuid, p_max_active integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  checked_at timestamptz;
  cooling_until timestamptz;
begin
  -- Serialize admission across Edge workers. The transaction ends before any model call.
  perform pg_catalog.pg_advisory_xact_lock(721041, 1);
  checked_at := clock_timestamp();
  if not exists (select 1 from public.rooms where id = p_room_id and status = 'collecting') then
    return jsonb_build_object('status', 'closed');
  end if;
  if exists (select 1 from king_private.verdict_generation
    where room_id = p_room_id and expires_at > checked_at) then
    return jsonb_build_object('status', 'in_progress');
  end if;
  select until_at into cooling_until from king_private.verdict_cooldown where singleton;
  if cooling_until > checked_at then
    return jsonb_build_object('status', 'busy', 'retry_after',
      ceil(extract(epoch from cooling_until - checked_at))::integer);
  end if;
  if (select count(*) from king_private.verdict_generation where expires_at > checked_at)
      >= greatest(1, least(30, p_max_active)) then
    return jsonb_build_object('status', 'busy', 'retry_after', 10);
  end if;
  insert into king_private.verdict_generation (room_id, claim_id, expires_at)
  values (p_room_id, p_claim_id, checked_at + interval '5 minutes')
  on conflict (room_id) do update
    set claim_id = excluded.claim_id, expires_at = excluded.expires_at;
  return jsonb_build_object('status', 'claimed');
end;
$$;

create function public.defer_king_verdicts(p_seconds integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(721041, 1);
  insert into king_private.verdict_cooldown as cooldown (until_at)
  values (clock_timestamp() + make_interval(secs => greatest(1, least(3600, p_seconds))))
  on conflict (singleton) do update set until_at = greatest(cooldown.until_at, excluded.until_at);
end;
$$;

revoke all on function public.reserve_king_verdict(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.defer_king_verdicts(integer) from public, anon, authenticated;
grant execute on function public.reserve_king_verdict(uuid, uuid, integer) to service_role;
grant execute on function public.defer_king_verdicts(integer) to service_role;
