create function public.start_king_next_agenda(previous_id uuid, actor_id uuid, new_topic text, new_king text)
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  predecessor public.rooms;
  anchor public.rooms;
  latest_id uuid;
  next_id uuid;
  participant_count integer;
  selected_king text;
begin
  select * into predecessor from public.rooms where id = previous_id;
  if not found then raise exception 'Agenda not found' using errcode = 'P0002'; end if;
  select * into anchor from public.rooms
    where id = coalesce(predecessor.root_room_id, predecessor.id) for update;
  if not found then raise exception 'Agenda not found' using errcode = 'P0002'; end if;
  select * into predecessor from public.rooms where id = previous_id for update;
  if not found then raise exception 'Agenda not found' using errcode = 'P0002'; end if;
  if predecessor.owner_id <> actor_id then
    raise exception 'Only the host may start the next agenda' using errcode = '42501';
  end if;
  selected_king := coalesce(new_king, predecessor.king_personality);
  select id into latest_id from public.rooms
    where root_room_id = anchor.id order by agenda_number desc limit 1;
  if coalesce(latest_id, anchor.id) <> previous_id then
    -- A repeated request for the same agenda returns its existing successor.
    select id into next_id from public.rooms
      where previous_room_id = previous_id and owner_id = actor_id
        and status = 'collecting' and id = latest_id and topic = trim(new_topic)
        and king_personality = selected_king;
    if next_id is not null then return next_id; end if;
    raise exception 'A newer agenda already exists' using errcode = 'P0001';
  end if;
  if predecessor.status = 'collecting' then
    raise exception 'Finish the current agenda first' using errcode = 'P0001';
  end if;

  select count(*) into participant_count from public.room_members where room_id = previous_id;
  insert into public.rooms (
    owner_id, group_name, topic, member_limit, king_personality, verdict_language,
    root_room_id, previous_room_id, agenda_number, series_code
  ) values (
    actor_id, predecessor.group_name, trim(new_topic), greatest(2, participant_count),
    selected_king, predecessor.verdict_language,
    anchor.id, previous_id, predecessor.agenda_number + 1, anchor.invite_code
  ) returning id into next_id;

  insert into public.room_members (room_id, user_id, role)
    select next_id, user_id, 'member' from public.room_members
    where room_id = previous_id and user_id <> actor_id;
  insert into public.room_owner_recovery (room_id, token_hash)
    select next_id, token_hash from public.room_owner_recovery where room_id = previous_id;
  return next_id;
end;
$$;

revoke all on function public.start_king_next_agenda(uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.start_king_next_agenda(uuid, uuid, text, text) to service_role;

create or replace function public.start_king_next_agenda(previous_id uuid, actor_id uuid, new_topic text)
returns uuid
language sql
set search_path = ''
as $$
  select public.start_king_next_agenda(previous_id, actor_id, new_topic, null::text);
$$;
