-- Replace a recovered guest seat without increasing capacity or deleting records.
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
  old_joined_at timestamptz;
begin
  select owner_id
  into current_owner_id
  from public.rooms
  where id = target_room_id
  for update;

  if current_owner_id is null then
    return false;
  end if;

  if not exists (
    select 1
    from public.room_owner_recovery
    where room_id = target_room_id
      and token_hash = supplied_hash
  ) then
    return false;
  end if;


  if new_owner_id <> current_owner_id then
    if not exists (
      select 1 from public.room_members
      where room_id = target_room_id and user_id = new_owner_id
    ) then
      -- A new guest replaces the old owner's seat; content/IDs/timestamps stay.
      select joined_at into old_joined_at from public.room_members
      where room_id = target_room_id and user_id = current_owner_id;
      update public.opinions set author_id = new_owner_id
      where room_id = target_room_id and author_id = current_owner_id;
      delete from public.room_members
      where room_id = target_room_id and user_id = current_owner_id;
      insert into public.room_members(room_id, user_id, role, joined_at)
      values(target_room_id, new_owner_id, 'owner', coalesce(old_joined_at, now()));
    end if;
  end if;

  -- An existing member takes ownership without losing either member's opinion.
  update public.room_members set role = case
    when user_id = new_owner_id then 'owner' else 'member' end
  where room_id = target_room_id;

  update public.rooms
  set owner_id = new_owner_id
  where id = target_room_id;

  return true;
end;
$$;

revoke all on function public.reclaim_room_ownership(uuid, uuid, text)
from public, anon, authenticated;
grant execute on function public.reclaim_room_ownership(uuid, uuid, text)
to service_role;
