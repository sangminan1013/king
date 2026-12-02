-- Run only in a disposable/test database after migrations. Everything rolls back.
begin;
insert into auth.users(id) values
 ('20000000-0000-4000-8000-000000000001'),
 ('20000000-0000-4000-8000-000000000002'),
 ('20000000-0000-4000-8000-000000000003');
insert into public.rooms(id,invite_code,owner_id,group_name,topic,member_limit)
values
 ('10000000-0000-4000-8000-000000000001','KING-TST','20000000-0000-4000-8000-000000000001','Test','Topic',2),
 ('10000000-0000-4000-8000-000000000002','KING-TS2','20000000-0000-4000-8000-000000000001','Test','Topic',2);
insert into public.room_members(room_id,user_id) values
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002');
insert into public.opinions(id,room_id,author_id,content,submitted_at) values
 ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','original owner opinion','2026-12-01T00:00:00Z'),
 ('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000002','member opinion','2026-12-01T00:00:00Z'),
 ('30000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','original owner opinion','2026-12-01T00:00:00Z'),
 ('30000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','member opinion','2026-12-01T00:00:00Z');
insert into public.room_owner_recovery(room_id,token_hash) values
 ('10000000-0000-4000-8000-000000000001',repeat('a',64)),
 ('10000000-0000-4000-8000-000000000002',repeat('a',64));

do $$
declare
 r uuid := '10000000-0000-4000-8000-000000000001';
 r2 uuid := '10000000-0000-4000-8000-000000000002';
 old_owner uuid := '20000000-0000-4000-8000-000000000001';
 member_id uuid := '20000000-0000-4000-8000-000000000002';
 new_owner uuid := '20000000-0000-4000-8000-000000000003';
 token_a uuid := '40000000-0000-4000-8000-000000000001';
 token_b uuid := '40000000-0000-4000-8000-000000000002';
 result jsonb := '{"title":"Decision","summary":"Summary","fit_score":80,"reasons":[{},{},{}],"model":"test","prompt_version":"test"}';
begin
 if public.reclaim_room_ownership(r,new_owner,repeat('b',64)) then raise exception 'Wrong recovery token accepted'; end if;
 if not public.reclaim_room_ownership(r,new_owner,repeat('a',64)) then raise exception 'Recovery failed'; end if;
 if (select count(*) from public.room_members where room_id=r) <> 2 then raise exception 'Recovery changed member count'; end if;
 if exists(select 1 from public.room_members where room_id=r and user_id=old_owner) then raise exception 'Old seat retained'; end if;
 if not exists(select 1 from public.opinions where id='30000000-0000-4000-8000-000000000001' and author_id=new_owner and content='original owner opinion' and submitted_at='2026-12-01T00:00:00Z') then raise exception 'Original opinion lost'; end if;
 if public.submit_room_opinion(r,old_owner,'Late owner opinion after recovery') <> 'NOT_A_MEMBER' then raise exception 'Stale owner inserted opinion'; end if;
 if public.submit_room_opinion(r,new_owner,'A retry must not replace the saved opinion') <> 'ALREADY_SUBMITTED' then raise exception 'Retry overwrote opinion'; end if;
 if (select count(*) from public.opinions where room_id=r) <> 2 then raise exception 'Opinions lost'; end if;
 if not public.reclaim_room_ownership(r2,member_id,repeat('a',64)) then raise exception 'Existing-member recovery failed'; end if;
 if (select count(*) from public.room_members where room_id=r2) <> 2 or (select count(*) from public.opinions where room_id=r2) <> 2 then raise exception 'Existing members lost'; end if;
 if not exists(select 1 from public.opinions where room_id=r2 and author_id=old_owner) then raise exception 'Existing owner opinion changed'; end if;
 if not public.claim_verdict_generation(r,token_a) then raise exception 'First claim failed'; end if;
 if public.claim_verdict_generation(r,token_b) then raise exception 'Duplicate claim accepted'; end if;
 if public.release_verdict_generation(r,token_b) then raise exception 'Wrong token released lock'; end if;
 update public.verdict_generation_locks set expires_at=clock_timestamp()-interval '1 second' where room_id=r;
 if not public.claim_verdict_generation(r,token_b) then raise exception 'Expired lease not recoverable'; end if;
 if public.complete_verdict_generation(r,token_a,result) then raise exception 'Stale worker published'; end if;
 if public.release_verdict_generation(r,token_a) then raise exception 'Stale worker released new lock'; end if;
 if not public.complete_verdict_generation(r,token_b,result) then raise exception 'Current worker failed'; end if;
 if (select count(*) from public.verdicts where room_id=r)<>1 then raise exception 'Duplicate verdict'; end if;
 if public.claim_verdict_generation(r,token_a) then raise exception 'Regenerated saved verdict'; end if;
 if not public.claim_verdict_generation(r2,token_a) then raise exception 'Retry room claim failed'; end if;
 if not public.release_verdict_generation(r2,token_a) then raise exception 'Failure cleanup failed'; end if;
 if not public.claim_verdict_generation(r2,token_b) then raise exception 'Retry after cleanup failed'; end if;
 if has_function_privilege('anon','public.claim_verdict_generation(uuid,uuid)','EXECUTE') or has_function_privilege('authenticated','public.complete_verdict_generation(uuid,uuid,jsonb)','EXECUTE') then raise exception 'Client can execute server RPC'; end if;
end;
$$;
rollback;
