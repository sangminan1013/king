create table king_private.verdict_jobs (
  room_id uuid primary key references public.rooms(id) on delete cascade,
  attempt_id uuid not null,
  expires_at timestamptz not null
);

create table king_private.verdict_daily_admissions (
  utc_day date primary key,
  admissions integer not null check (admissions between 0 and 20)
);

grant usage on schema king_private to service_role;
grant select, insert, update, delete on king_private.verdict_jobs to service_role;
grant select, insert, update on king_private.verdict_daily_admissions to service_role;

create function public.claim_king_verdict_job(target_room uuid, attempt uuid)
returns text
language plpgsql
set search_path = ''
as $$
declare
  now_at timestamptz;
  today date;
begin
  -- A transaction-scoped lock makes capacity checks and admission one operation.
  perform pg_catalog.pg_advisory_xact_lock(916042, 1);
  now_at := pg_catalog.clock_timestamp();
  today := (now_at at time zone 'UTC')::date;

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
  if (select count(*) from king_private.verdict_jobs) >= 2 then
    return 'busy';
  end if;

  insert into king_private.verdict_daily_admissions as daily (utc_day, admissions)
  values (today, 1)
  on conflict (utc_day) do update set admissions = daily.admissions + 1
    where daily.admissions < 20;
  if not found then
    return 'budget';
  end if;

  insert into king_private.verdict_jobs (room_id, attempt_id, expires_at)
  values (target_room, attempt, now_at + interval '150 seconds');
  return 'claimed';
end;
$$;

create function public.king_verdict_job_running(target_room uuid)
returns boolean
language sql
set search_path = ''
as $$
  select exists (
    select 1 from king_private.verdict_jobs
    where room_id = target_room and expires_at > pg_catalog.clock_timestamp()
  );
$$;

create function public.release_king_verdict_job(target_room uuid, attempt uuid)
returns void
language sql
set search_path = ''
as $$
  delete from king_private.verdict_jobs
  where room_id = target_room and attempt_id = attempt;
$$;

create function public.store_king_verdict_job(target_room uuid, attempt uuid, payload jsonb)
returns text
language plpgsql
set search_path = ''
as $$
begin
  -- Prevent an expired worker from saving over a newer attempt.
  perform 1 from king_private.verdict_jobs
  where room_id = target_room and attempt_id = attempt
    and expires_at > pg_catalog.clock_timestamp()
  for update;
  if not found then
    return 'lost';
  end if;

  perform 1 from public.rooms
  where id = target_room and status = 'collecting' for share;
  if not found then
    return 'closed';
  end if;

  insert into public.verdicts (
    room_id, title, summary, fit_score, reasons, model, pipeline_run_id,
    selected_participant, selected_opinion, prompt_version
  ) values (
    target_room, payload->>'title', payload->>'summary',
    (payload->>'fit_score')::integer, payload->'reasons', payload->>'model',
    (payload->>'pipeline_run_id')::uuid, (payload->>'selected_participant')::integer,
    payload->>'selected_opinion', payload->>'prompt_version'
  ) on conflict (room_id) do nothing;
  return 'stored';
end;
$$;

revoke all on function public.claim_king_verdict_job(uuid, uuid),
  public.king_verdict_job_running(uuid),
  public.release_king_verdict_job(uuid, uuid),
  public.store_king_verdict_job(uuid, uuid, jsonb)
from public, anon, authenticated;
grant execute on function public.claim_king_verdict_job(uuid, uuid),
  public.king_verdict_job_running(uuid),
  public.release_king_verdict_job(uuid, uuid),
  public.store_king_verdict_job(uuid, uuid, jsonb)
to service_role;
