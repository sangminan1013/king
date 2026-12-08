alter table public.verdicts
  add column localized_text jsonb,
  add column insufficient boolean not null default false,
  add constraint verdict_localized_text_check check (
    localized_text is null or (
      jsonb_typeof(localized_text) = 'object'
      and localized_text ?& array['en', 'ko']
      and jsonb_typeof(localized_text->'en') = 'object'
      and jsonb_typeof(localized_text->'ko') = 'object'
    )
  ),
  add constraint insufficient_verdict_has_no_selection check (
    not insufficient or (fit_score = 0 and selected_participant is null)
  );

create or replace function public.store_king_verdict_job(target_room uuid, attempt uuid, payload jsonb)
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
    selected_participant, selected_opinion, prompt_version, localized_text, insufficient
  ) values (
    target_room, payload->>'title', payload->>'summary',
    (payload->>'fit_score')::integer, payload->'reasons', payload->>'model',
    (payload->>'pipeline_run_id')::uuid, (payload->>'selected_participant')::integer,
    payload->>'selected_opinion', payload->>'prompt_version',
    payload->'localized_text', coalesce((payload->>'insufficient')::boolean, false)
  ) on conflict (room_id) do nothing;
  return 'stored';
end;
$$;
