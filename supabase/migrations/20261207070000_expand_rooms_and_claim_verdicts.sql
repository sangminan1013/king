alter table public.rooms
  drop constraint rooms_member_limit_check,
  add constraint rooms_member_limit_check check (member_limit between 2 and 30),
  add column verdict_language text not null default 'ko'
    check (verdict_language in ('en', 'ko'));

alter table public.verdicts
  drop constraint verdicts_selected_participant_check,
  add constraint verdicts_selected_participant_check
    check (selected_participant between 1 and 30),
  add column generation_claim_id uuid;

create table king_private.verdict_generation (
  room_id uuid primary key references public.rooms(id) on delete cascade,
  claim_id uuid not null,
  expires_at timestamptz not null
);

create function king_private.guard_verdict_generation_claim()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.generation_claim_id is not null then
    perform 1 from king_private.verdict_generation
    where room_id = new.room_id and claim_id = new.generation_claim_id
      and expires_at > now()
    for share;
    if not found then
      raise exception 'Verdict generation claim expired' using errcode = '40001';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function king_private.guard_verdict_generation_claim() from public, anon, authenticated;
create trigger guard_verdict_generation_claim
before insert on public.verdicts
for each row execute function king_private.guard_verdict_generation_claim();

create function public.claim_king_verdict(p_room_id uuid, p_claim_id uuid)
returns boolean
language sql
security definer
set search_path = ''
as $$
  with claimed as (
    insert into king_private.verdict_generation as generation (room_id, claim_id, expires_at)
    select id, p_claim_id, now() + interval '5 minutes'
    from public.rooms where id = p_room_id and status = 'collecting'
    on conflict (room_id) do update
    set claim_id = excluded.claim_id, expires_at = excluded.expires_at
    where generation.expires_at <= now()
    returning room_id
  )
  select exists (select from claimed);
$$;

create function public.release_king_verdict(p_room_id uuid, p_claim_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from king_private.verdict_generation
  where room_id = p_room_id and claim_id = p_claim_id;
$$;

revoke all on function public.claim_king_verdict(uuid, uuid) from public, anon, authenticated;
revoke all on function public.release_king_verdict(uuid, uuid) from public, anon, authenticated;
grant execute on function public.claim_king_verdict(uuid, uuid) to service_role;
grant execute on function public.release_king_verdict(uuid, uuid) to service_role;
