-- Cross-instance generation lease. RPCs are server-only; clients cannot claim it.
create table public.verdict_generation_locks (
  room_id uuid primary key references public.rooms(id) on delete cascade,
  token uuid not null,
  expires_at timestamptz not null
);
alter table public.verdict_generation_locks enable row level security;
revoke all on public.verdict_generation_locks from public, anon, authenticated;

create or replace function public.claim_verdict_generation(target_room_id uuid, claim_token uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare affected integer;
begin
  perform 1 from public.rooms where id = target_room_id for update;
  if not found then return false; end if;
  if exists(select 1 from public.verdicts where room_id = target_room_id) then return false; end if;
  insert into public.verdict_generation_locks(room_id, token, expires_at)
  values(target_room_id, claim_token, clock_timestamp() + interval '5 minutes')
  on conflict(room_id) do update
  set token = excluded.token, expires_at = excluded.expires_at
  where verdict_generation_locks.expires_at <= clock_timestamp();
  get diagnostics affected = row_count;
  return affected = 1;
end;
$$;

create or replace function public.release_verdict_generation(target_room_id uuid, claim_token uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare affected integer;
begin
  delete from public.verdict_generation_locks where room_id = target_room_id and token = claim_token;
  get diagnostics affected = row_count;
  return affected = 1;
end;
$$;

create or replace function public.complete_verdict_generation(target_room_id uuid, claim_token uuid, verdict_data jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.rooms where id = target_room_id for update;
  perform 1 from public.verdict_generation_locks
  where room_id = target_room_id and token = claim_token and expires_at > clock_timestamp()
  for update;
  if not found then return false; end if;
  insert into public.verdicts(
    room_id, title, summary, fit_score, reasons, model, prompt_version,
    pipeline_run_id, selected_participant, selected_opinion
  ) values (
    target_room_id, verdict_data->>'title', verdict_data->>'summary',
    (verdict_data->>'fit_score')::integer, verdict_data->'reasons',
    verdict_data->>'model', verdict_data->>'prompt_version',
    (verdict_data->>'pipeline_run_id')::uuid,
    (verdict_data->>'selected_participant')::integer, verdict_data->>'selected_opinion'
  ) on conflict(room_id) do nothing;
  delete from public.verdict_generation_locks where room_id = target_room_id and token = claim_token;
  return true;
end;
$$;

revoke all on function public.claim_verdict_generation(uuid,uuid) from public, anon, authenticated;
revoke all on function public.release_verdict_generation(uuid,uuid) from public, anon, authenticated;
revoke all on function public.complete_verdict_generation(uuid,uuid,jsonb) from public, anon, authenticated;
grant execute on function public.claim_verdict_generation(uuid,uuid) to service_role;
grant execute on function public.release_verdict_generation(uuid,uuid) to service_role;
grant execute on function public.complete_verdict_generation(uuid,uuid,jsonb) to service_role;
