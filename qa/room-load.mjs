import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import { performance } from 'node:perf_hooks';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const db = new PGlite({ extensions: { pgcrypto } });
const migrations = new URL('../supabase/migrations/', import.meta.url);
const log = [];

try {
  await db.exec(`
    create role anon;
    create role authenticated;
    create role service_role bypassrls;
    create schema auth;
    create table auth.users (id uuid primary key);
    create function auth.uid() returns uuid language sql stable
    as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  `);
  for (const file of (await readdir(migrations)).filter(file => file.endsWith('.sql')).sort()) {
    await db.exec(await readFile(new URL(file, migrations), 'utf8'));
  }
  assert.equal((await db.query(
    "select has_function_privilege('authenticated', 'public.claim_king_verdict(uuid,uuid)', 'EXECUTE') as allowed",
  )).rows[0].allowed, false);

  for (const [size, invite] of [[2, 'qa22'], [12, 'qa29'], [30, 'qa39']]) {
    const started = performance.now();
    const users = Array.from({ length: size + 1 }, () => randomUUID());
    await db.query('insert into auth.users select unnest($1::uuid[])', [users]);
    const { rows: [{ id: room }] } = await db.query(`
      insert into rooms (invite_code, owner_id, group_name, topic, member_limit, verdict_language)
      values ($1, $2, 'QA load', 'Concurrent tests', $3, 'en') returning id
    `, [invite, users[0], size]);
    const join = (user) => db.transaction(async (tx) => {
      await tx.exec('set local role authenticated');
      await tx.query("select set_config('request.jwt.claim.sub', $1, true)", [user]);
      return tx.query('select public.join_room_by_code($1) as id', [invite.toUpperCase()]);
    });
    const joined = await Promise.allSettled(users.slice(1).map(join));
    assert.equal(joined.filter(result => result.status === 'fulfilled').length, size - 1);
    const rejected = joined.filter(result => result.status === 'rejected');
    assert.equal(rejected.length, 1);
    assert.match(rejected[0].reason.message, /Room is full/);
    assert.equal((await join(users[0])).rows[0].id, room);
    const { rows: members } = await db.query('select user_id from room_members where room_id = $1', [room]);
    assert.equal(members.length, size);

    const submit = (user) => db.query(
      'insert into opinions (room_id, author_id, content) values ($1, $2, $3)',
      [room, user, '가'.repeat(300)],
    );
    const submitted = await Promise.allSettled(members.flatMap(({ user_id }) => [submit(user_id), submit(user_id)]));
    assert.equal(submitted.filter(result => result.status === 'fulfilled').length, size);
    const duplicates = submitted.filter(result => result.status === 'rejected');
    assert.equal(duplicates.length, size);
    assert(duplicates.every(result => result.reason.code === '23505'));

    const claimIds = members.map(() => randomUUID());
    const claim = async (id) => (await db.query(
      'select public.claim_king_verdict($1, $2) as claimed', [room, id],
    )).rows[0].claimed;
    const winners = (await Promise.all(claimIds.map(claim))).flatMap((won, index) => won ? [claimIds[index]] : []);
    assert.equal(winners.length, 1);
    const release = (id) => db.query('select public.release_king_verdict($1, $2)', [room, id]);
    await release(randomUUID());
    assert.equal(await claim(randomUUID()), false);
    await db.query("update king_private.verdict_generation set expires_at = now() - interval '1 second' where room_id = $1", [room]);
    const replacement = randomUUID();
    assert.equal(await claim(replacement), true);
    await release(winners[0]);
    assert.equal(await claim(randomUUID()), false);

    const { rows: [{ id: run }] } = await db.query(`
      insert into decision_runs (room_id, original_topic, source_opinions, normalized_input,
        preprocessing_model, decision_model, narration_model, prompt_version)
      values ($1, 'QA', '[]', '{}', 'qa', 'qa', 'qa', 'qa') returning id
    `, [room]);
    const insertVerdict = (claimId) => db.query(`
      insert into verdicts (room_id, title, summary, fit_score, reasons, pipeline_run_id,
        selected_participant, selected_opinion, generation_claim_id)
      values ($1, 'QA verdict', 'Synthetic decision', 80, '[{},{},{}]', $2, $3, 'Test petition', $4)
    `, [room, run, size, claimId]);
    await assert.rejects(insertVerdict(winners[0]), { code: '40001' });
    await insertVerdict(replacement);
    await release(replacement);
    await db.query("update rooms set status = 'finalized', finalized_at = now() where id = $1", [room]);
    const result = await db.query('select selected_participant from verdicts where room_id = $1', [room]);
    assert.equal(result.rows[0].selected_participant, size);
    assert.equal(await claim(randomUUID()), false);
    log.push({ participants: size, members: members.length, overCapacityRejected: rejected.length,
      duplicateOpinionsRejected: duplicates.length, winners: winners.length,
      verdictSelectedParticipant: size, elapsedMs: Math.round(performance.now() - started) });
  }
  console.table(log);
  await mkdir(new URL('artifacts/', import.meta.url), { recursive: true });
  await writeFile(new URL('artifacts/postgres-room-load.json', import.meta.url), JSON.stringify(log, null, 2));

  const host = randomUUID();
  await db.query('insert into auth.users (id) values ($1)', [host]);
  const competingRooms = await Promise.all(Array.from({ length: 30 }, async (_, index) => {
    const code = 'm' + (index + 100).toString(36).padStart(3, 'a');
    const { rows: [{ id }] } = await db.query(`
      insert into rooms (invite_code, owner_id, group_name, topic, member_limit)
      values ($1, $2, 'QA concurrency', 'Same-time verdict demand', 2) returning id
    `, [code, host]);
    return { id, key: randomUUID() };
  }));
  const reserve = async ({ id, key }) => (await db.query(
    'select public.reserve_king_verdict($1, $2, 2) as result', [id, key],
  )).rows[0].result;
  const firstWave = await Promise.all(competingRooms.map(reserve));
  const winners = competingRooms.filter((_, index) => firstWave[index].status === 'claimed');
  const deferred = competingRooms.filter((_, index) => firstWave[index].status === 'busy');
  assert.equal(winners.length, 2);
  assert.equal(deferred.length, 28);
  assert.equal((await reserve(winners[0])).status, 'in_progress');
  await db.query('select public.defer_king_verdicts($1)', [17]);
  for (const { id, key } of winners) await db.query('select public.release_king_verdict($1, $2)', [id, key]);
  const blocked = await reserve(deferred[0]);
  assert.equal(blocked.status, 'busy');
  assert(blocked.retry_after > 0 && blocked.retry_after <= 17);
  await db.exec("update king_private.verdict_cooldown set until_at = clock_timestamp() - interval '1 second'");
  assert.equal((await reserve(deferred[0])).status, 'claimed');
  const competingResult = { rooms: competingRooms.length, admitted: winners.length, deferred: deferred.length,
    cooldownSeconds: blocked.retry_after, admittedAfterCooldown: true };
  console.log(JSON.stringify(competingResult));
  await writeFile(new URL('artifacts/postgres-multi-room-load.json', import.meta.url), JSON.stringify(competingResult, null, 2));
} finally {
  await db.close();
}
