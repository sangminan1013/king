-- A legacy room is its own first agenda. Later agendas retain distinct ids
-- so submissions, decisions, drafts and generation leases stay isolated.
alter table public.rooms
  alter column invite_code drop not null,
  add column root_room_id uuid references public.rooms(id) on delete cascade,
  add column previous_room_id uuid unique references public.rooms(id) on delete set null,
  add column agenda_number integer not null default 1,
  add column series_code text,
  add constraint rooms_agenda_shape check (
    (root_room_id is null and agenda_number = 1 and invite_code is not null and series_code is null)
    or (root_room_id is not null and agenda_number > 1 and invite_code is null and series_code is not null)
  );

create unique index king_agenda_sequence on public.rooms(root_room_id, agenda_number)
where root_room_id is not null;
create unique index king_agenda_one_active on public.rooms(root_room_id)
where root_room_id is not null and status = 'collecting';

create function public.start_king_next_agenda(previous_id uuid, actor_id uuid, new_topic text)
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
  select id into latest_id from public.rooms
    where root_room_id = anchor.id order by agenda_number desc limit 1;
  if coalesce(latest_id, anchor.id) <> previous_id then
    -- A repeated request for the same agenda returns its existing successor.
    select id into next_id from public.rooms
      where previous_room_id = previous_id and owner_id = actor_id
        and status = 'collecting' and id = latest_id and topic = trim(new_topic);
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
    predecessor.king_personality, predecessor.verdict_language,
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

revoke all on function public.start_king_next_agenda(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.start_king_next_agenda(uuid, uuid, text) to service_role;

create or replace function public.join_room_by_code(requested_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_room public.rooms;
  anchor_id uuid;
  latest_id uuid;
  current_members integer;
  normalized_code text := trim(requested_code);
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if normalized_code ~* '^KING-[A-Z0-9]{3}$' then
    normalized_code := upper(normalized_code);
  elsif normalized_code ~* '^[a-z0-9]{4}$' then
    normalized_code := lower(normalized_code);
  end if;

  select *
  into target_room
  from public.rooms
  where invite_code = normalized_code
  for update;

  if target_room.id is null then
    raise exception 'Room not found' using errcode = 'P0002';
  end if;

  anchor_id := target_room.id;
  select id into latest_id from public.rooms
    where root_room_id = anchor_id order by agenda_number desc limit 1;
  if latest_id is not null then
    select * into target_room from public.rooms where id = latest_id for update;
  end if;

  if exists (
    select 1
    from public.room_members
    where room_id = target_room.id
      and user_id = auth.uid()
  ) then
    return target_room.id;
  end if;

  if target_room.status <> 'collecting' then
    raise exception 'Room is closed' using errcode = 'P0001';
  end if;

  select count(*)
  into current_members
  from public.room_members
  where room_id = target_room.id;

  if current_members >= target_room.member_limit then
    raise exception 'Room is full' using errcode = 'P0001';
  end if;

  insert into public.room_members (room_id, user_id, role)
  values (target_room.id, auth.uid(), 'member');

  return target_room.id;
end;
$$;

revoke all on function public.join_room_by_code(text) from public;
grant execute on function public.join_room_by_code(text) to authenticated;
