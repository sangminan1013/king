-- The Edge Function is the public interface for room mutations and verdicts.
revoke insert, update on public.rooms from public, anon, authenticated;
revoke select on public.opinions, public.verdicts from public, anon, authenticated;
drop policy rooms_insert_for_owner on public.rooms;
drop policy rooms_update_for_owner on public.rooms;
drop policy opinions_select_after_verdict on public.opinions;
drop policy verdicts_select_for_members on public.verdicts;

-- Keep old records and their timestamps, but stop presenting incomplete
-- records as completed decisions.
update public.rooms as room
set status = 'cancelled'
where room.status = 'finalized'
  and not exists (select 1 from public.verdicts where room_id = room.id);

create function king_private.require_verdict_for_finalization()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status = 'finalized'
      and not exists (select 1 from public.verdicts where room_id = new.id) then
    raise exception 'King room requires a verdict' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke execute on function king_private.require_verdict_for_finalization()
from public, anon, authenticated;

create trigger require_verdict_for_finalization
before insert or update of status on public.rooms
for each row execute function king_private.require_verdict_for_finalization();

create or replace function public.reclaim_room_ownership(
  target_room_id uuid,
  new_owner_id uuid,
  supplied_hash text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_owner_id uuid;
  current_status text;
begin
  if not exists (
    select 1 from public.room_owner_recovery
    where room_id = target_room_id and token_hash = supplied_hash
  ) then
    return false;
  end if;

  select owner_id, status into current_owner_id, current_status
  from public.rooms where id = target_room_id for update;

  if current_owner_id is null or current_status = 'cancelled' then
    return false;
  end if;

  if current_owner_id = new_owner_id then
    return true;
  end if;

  -- Replace the lost identity. The previous host's slot is reused.
  delete from public.room_members
  where room_id = target_room_id and user_id = current_owner_id;

  insert into public.room_members (room_id, user_id, role)
  values (target_room_id, new_owner_id, 'owner')
  on conflict (room_id, user_id) do update set role = excluded.role;

  update public.opinions as old_opinion
  set author_id = new_owner_id
  where old_opinion.room_id = target_room_id
    and old_opinion.author_id = current_owner_id
    and not exists (
      select 1 from public.opinions
      where room_id = target_room_id and author_id = new_owner_id
    );

  update public.rooms set owner_id = new_owner_id where id = target_room_id;
  return true;
end;
$$;

revoke all on function public.reclaim_room_ownership(uuid, uuid, text)
from public, anon, authenticated;
grant execute on function public.reclaim_room_ownership(uuid, uuid, text)
to service_role;

create or replace function king_private.guard_cancelled_room()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  room_status text;
begin
  select status into room_status from public.rooms
    where id = new.room_id for share;

  if room_status = 'cancelled' then
    raise exception 'King room cancelled' using errcode = 'P0001';
  end if;

  if tg_table_name = 'opinions' then
    if not exists (
      select 1 from public.room_members
      where room_id = new.room_id and user_id = new.author_id
    ) then
      raise exception 'King room member required' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;
