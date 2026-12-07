alter table public.rooms
  drop constraint rooms_status_check,
  drop constraint rooms_check,
  add constraint rooms_status_check
    check (status in ('collecting', 'finalized', 'cancelled')),
  add constraint rooms_check check (
    (status = 'collecting' and finalized_at is null)
    or (status in ('finalized', 'cancelled') and finalized_at is not null)
  );

create schema if not exists king_private;

create function king_private.guard_cancelled_room()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  room_status text;
begin
  -- Serialize new submissions and verdict writes with cancellation.
  select status into room_status from public.rooms
    where id = new.room_id for share;

  if room_status = 'cancelled' then
    raise exception 'King room cancelled' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

revoke execute on function king_private.guard_cancelled_room() from public, anon, authenticated;

create trigger prevent_opinions_after_cancellation
before insert on public.opinions
for each row execute function king_private.guard_cancelled_room();

create trigger prevent_verdicts_after_cancellation
before insert on public.verdicts
for each row execute function king_private.guard_cancelled_room();

create function king_private.keep_cancelled_room_closed()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.status = 'cancelled' and new.status <> old.status then
    raise exception 'King room cancelled' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

revoke execute on function king_private.keep_cancelled_room_closed() from public, anon, authenticated;

create trigger keep_cancelled_room_closed
before update of status on public.rooms
for each row execute function king_private.keep_cancelled_room_closed();
