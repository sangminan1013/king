grant select on king_private.verdict_cooldown to service_role;

create or replace function public.claim_king_verdict_job(target_room uuid, attempt uuid)
returns text
language plpgsql
set search_path = ''
as $$
declare
  now_at timestamptz;
  cooling_until timestamptz;
begin
  -- A transaction-scoped lock makes capacity checks and admission one operation.
  perform pg_catalog.pg_advisory_xact_lock(916042, 1);
  now_at := pg_catalog.clock_timestamp();

  if exists (
    select 1 from public.verdicts where room_id = target_room
  ) then
    return 'stored';
  end if;
  if not exists (
    select 1 from public.rooms where id = target_room and status = 'collecting'
  ) then
    return 'closed';
  end if;

  delete from king_private.verdict_jobs where expires_at <= now_at;
  if exists (select 1 from king_private.verdict_jobs where room_id = target_room) then
    return 'running';
  end if;
  select until_at into cooling_until from king_private.verdict_cooldown where singleton;
  if cooling_until > now_at then
    return 'busy:' || ceil(extract(epoch from cooling_until - now_at))::integer;
  end if;
  if (select count(*) from king_private.verdict_jobs) >= 5 then
    return 'busy';
  end if;

  insert into king_private.verdict_jobs (room_id, attempt_id, expires_at)
  values (target_room, attempt, now_at + interval '150 seconds');
  return 'claimed';
end;
$$;

create or replace function public.defer_king_verdicts(p_seconds integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(916042, 1);
  insert into king_private.verdict_cooldown as cooldown (until_at)
  values (clock_timestamp() + make_interval(secs => greatest(1, least(3600, p_seconds))))
  on conflict (singleton) do update set until_at = greatest(cooldown.until_at, excluded.until_at);
end;
$$;
