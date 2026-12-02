-- Share the room row lock with owner recovery, joining and verdict completion.
-- A request authorized before an owner handover cannot insert an orphan opinion.
create or replace function public.submit_room_opinion(
  target_room_id uuid, submitting_user_id uuid, opinion_content text
) returns text language plpgsql security definer set search_path = '' as $$
declare room_status text; affected integer;
begin
  select status into room_status from public.rooms where id=target_room_id for update;
  if not found then return 'ROOM_NOT_FOUND'; end if;
  if not exists(select 1 from public.room_members where room_id=target_room_id and user_id=submitting_user_id) then return 'NOT_A_MEMBER'; end if;
  if room_status <> 'collecting' then return 'ROOM_CLOSED'; end if;
  if exists(select 1 from public.verdicts where room_id=target_room_id) then return 'VERDICT_EXISTS'; end if;
  if opinion_content is null or char_length(trim(opinion_content)) not between 10 and 300 then return 'INVALID_OPINION'; end if;
  insert into public.opinions(room_id,author_id,content)
  values(target_room_id,submitting_user_id,trim(opinion_content))
  on conflict(room_id,author_id) do nothing;
  get diagnostics affected = row_count;
  return case when affected=1 then 'SAVED' else 'ALREADY_SUBMITTED' end;
end;
$$;
revoke all on function public.submit_room_opinion(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.submit_room_opinion(uuid,uuid,text) to service_role;
