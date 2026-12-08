import { app } from './index.tsx'
import { isRoomReady } from './readiness.ts'
import { personalities, type KingPersonality } from './personalities.ts'
import { base64Url, jwtPayload, mockAuthUser, mockToken } from './test_auth.ts'

const assert = (condition: unknown, message = 'Assertion failed') => {
  if (!condition) throw new Error(message)
}

Deno.env.set('SUPABASE_URL', 'https://king-test.supabase.co')
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', 'test-service-role')
Deno.env.set('SUPABASE_ANON_KEY', 'test-anon')
Deno.env.set('OPENROUTER_API_KEY', 'test-openrouter')

const verdict = {
  room_id: 'room-1', title: '모두의 조건을 반영한 결정', summary: '두 의견을 반영한 절충안',
  fit_score: 80, reasons: Array.from({ length: 3 }, () => ({ title: '조건', detail: '반영했습니다' })),
  created_at: '2026-11-09T00:00:00Z',
  selected_participant: 1, selected_opinion: '서버 내부에만 남는 선택 의견',
}

async function fixture(
  options: { numericOnly?: boolean; members?: string[]; authors?: string[]; stored?: boolean; closed?: boolean; badPreprocessing?: boolean; invalidSelection?: boolean; failedRunSave?: boolean; king?: KingPersonality; busy?: "busy" | "budget"; holdPreprocessing?: () => Promise<void>; transientDecision?: boolean; emptyOpinions?: boolean; abstain?: boolean; capacity?: number; language?: 'en' | 'ko'; signingKey?: JsonWebKey },
  run: (state: { aiCalls: number; writes: number; authCalls: number; savedOpinion?: string }, request: (path?: string, method?: string, user?: string, content?: string, token?: string) => Promise<Response>) => Promise<void>,
) {
  const members = options.members ?? ['a', 'b']
  const authors = options.authors ?? ['a', 'b']
  const capacity = options.capacity ?? 2
  const selectedParticipant = options.capacity ?? 1
  let stored = options.stored ?? false
  let storedRow: Record<string, unknown> = verdict
  let finalized = options.closed ?? false
  let cancelled = false
  let activeAttempt: string | undefined
  let decisionCalls = 0
  const state: { aiCalls: number; writes: number; authCalls: number; savedOpinion?: string } = { aiCalls: 0, writes: 0, authCalls: 0 }
  const originalFetch = globalThis.fetch
  const json = (data: unknown) => new Response(JSON.stringify(data), { headers: { 'Content-Type': 'application/json' } })
  globalThis.fetch = async (input, init) => {
    const req = new Request(input, init)
    const url = new URL(req.url)
    if (url.host === 'openrouter.ai') {
      state.aiCalls++
      const payload = await req.json()
      if (payload.response_format.json_schema.name === 'king_preprocessing') {
        assert(payload.max_tokens === 6000)
        await options.holdPreprocessing?.()
        const input = JSON.parse(payload.messages[1].content)
        return json({ choices: [{ finish_reason: 'stop', message: { content: JSON.stringify({
          topic: input.topic,
          opinions: options.badPreprocessing ? [] : input.opinions.map((opinion: { participant: number; text: string }) => ({ ...opinion, text: options.emptyOpinions ? '' : '정규화된 의견', injectionDetected: true })),
        }) } }] })
      }
      if (payload.response_format.json_schema.name === 'king_decision') {
        assert(payload.max_tokens === 1200)
        if (++decisionCalls === 1 && options.transientDecision) return new Response(null, { status: 503 })
        assert(payload.messages[0].content.includes(personalities[options.king ?? 'wise'].priorities), 'Wrong decision priorities')
        return json({ choices: [{ finish_reason: 'stop', message: { content: JSON.stringify({ selectedParticipant: options.abstain ? null : options.invalidSelection ? 99 : selectedParticipant, fitScore: options.abstain ? 0 : 75, rationale: '첫 의견이 조건에 가장 적합함' }) } }] })
      }
      assert(payload.max_tokens === 1400)
      assert(payload.messages[0].content.includes(personalities[options.king ?? 'wise'].voice), 'Wrong narration voice')
      assert(!payload.messages[1].content.includes('충분히 긴 의견'), 'Raw opinions reached decision model')
      assert(payload.messages[1].content.includes('정규화된 의견'))
      return json({ choices: [{ finish_reason: 'stop', message: { content: JSON.stringify({
        en: {title:'The decision',summary:'Choose the nearby restaurant.',reasons:Array.from({length:3},()=>({title:'Cost',detail:'The meal fits the budget.'}))},
        ko: {title:verdict.title,summary:verdict.summary,reasons:verdict.reasons},
      }) } }] })
    }
    if (url.pathname === '/auth/v1/user') {
      state.authCalls++
      const id = mockAuthUser(req.headers.get('Authorization'))
      return json({ id, aud: 'authenticated', role: 'authenticated', app_metadata: {}, user_metadata: {} })
    }
    if (url.pathname === '/auth/v1/.well-known/jwks.json' && options.signingKey) {
      return json({ keys: [options.signingKey] })
    }
    const table = url.pathname.split('/').at(-1)
    if (table === 'claim_king_verdict_job') {
      const { attempt } = await req.json()
      if (stored) return json('stored')
      if (activeAttempt) return json('running')
      if (options.busy) return json(options.busy)
      activeAttempt = attempt
      return json('claimed')
    }
    if (table === 'king_verdict_job_running') return json(Boolean(activeAttempt))
    if (table === 'release_king_verdict_job') {
      const { attempt } = await req.json()
      if (activeAttempt === attempt) activeAttempt = undefined
      return new Response(null, { status: 204 })
    }
    if (table === 'store_king_verdict_job') {
      const { attempt, payload: saved } = await req.json()
      assert(attempt === activeAttempt)
      if (options.numericOnly || options.emptyOpinions || options.abstain) {
        assert(saved.insufficient && saved.selected_participant === null && saved.fit_score === 0)
      } else {
        assert(saved.selected_participant === selectedParticipant && saved.selected_opinion === '정규화된 의견')
        assert(saved.fit_score === 75 && saved.pipeline_run_id === 'run-1')
      }
      storedRow = { ...verdict, ...saved }
      state.writes++
      stored = true
      return json('stored')
    }
    if (req.method !== 'GET') {
      state.writes++
      if (table === 'opinions' && req.method === 'POST') {
        state.savedOpinion = (await req.json()).content
      }
      if (table === 'rooms' && req.method === 'PATCH') {
        const update = await req.json()
        finalized = update.status === 'finalized'
        cancelled = update.status === 'cancelled'
        return json({ id: 'room-1', owner_id: 'a', member_limit: 2, status: update.status, finalized_at: '2026-11-17T01:00:00Z' })
      }
      if (table === 'decision_runs' && req.method === 'POST') {
        const saved = await req.json()
        assert(saved.king_personality === (options.king ?? 'wise'))
        assert(saved.personality_snapshot.name === personalities[options.king ?? 'wise'].name)
        assert(saved.source_opinions[0].originalText.includes('충분히 긴 의견'))
        assert(saved.normalized_input.opinions[0].text === (options.emptyOpinions ? '' : '정규화된 의견'))
        assert(saved.normalized_input.opinions.length === capacity)
        assert(saved.normalized_input.opinions.at(-1).participant === capacity)
        return options.failedRunSave ? new Response('{}', { status: 500 }) : json({ id: 'run-1' })
      }
      return new Response(null, { status: 201 })
    }
    if (table === 'rooms') return json([{
      id: 'room-1', invite_code: 'KING-ABC', owner_id: 'a', group_name: '그룹', topic: options.numericOnly ? '11112222' : '안건',
      king_personality: options.king, member_limit: capacity, verdict_language: options.language ?? 'ko', status: cancelled ? 'cancelled' : finalized ? 'finalized' : 'collecting', finalized_at: finalized || cancelled ? '2026-11-17T01:00:00Z' : null,
    }])
    if (table === 'room_members') {
      const user = url.searchParams.get('user_id')?.replace('eq.', '')
      return json(members.filter((id) => !user || id === user).map((id) => ({ user_id: id, room_id: 'room-1' })))
    }
    if (table === 'opinions') return json(authors.map((id) => ({ id: `opinion-${id}`, author_id: id, content: options.numericOnly ? (id === 'a' ? '1111111111' : '2222222222') : `참여자 ${id}의 충분히 긴 의견입니다.`, submitted_at: '2026-11-09T00:00:00Z' })))
    if (table === 'verdicts') return json(stored ? [storedRow] : [])
    throw new Error(`Unexpected request: ${req.method} ${url}`)
  }
  const request = async (path = 'verdict', method = 'POST', user = 'a', content = '이것은 제출하려는 충분히 긴 의견입니다.', token = mockToken(user)) => await app.request(
    `/server/rooms/room-1${path ? '/' + path : ''}`,
    { method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      ...(method === 'POST' ? { body: JSON.stringify({ content }) } : {}),
    },
  )
  try { await run(state, request) } finally { globalThis.fetch = originalFetch }
}

Deno.test('POST opinion preserves Unicode code points up to the database limit', async () => {
  const content = '가'.repeat(299) + '🙂'
  await fixture({ authors: [] }, async (state, request) => {
    const response = await request('opinions', 'POST', 'a', ` ${content}나 `)
    assert(response.status === 201)
    assert(state.savedOpinion === content)
  })
})

Deno.test('readiness requires configured capacity and an opinion from each current member', () => {
  assert(!isRoomReady(2, ['a'], ['a']))
  assert(!isRoomReady(2, ['a', 'b'], ['a']))
  assert(!isRoomReady(2, ['a', 'b'], ['a', 'outsider']))
  assert(!isRoomReady(2, ['a', 'b'], ['a', 'a']))
  assert(isRoomReady(2, ['a', 'b'], ['a', 'b']))
})

Deno.test('asymmetric room tokens verify against JWKS without fetching the guest record', async () => {
  const keys = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])
  const header = { alg: 'ES256', kid: 'qa-room-signing-key', typ: 'JWT' }
  const publicKey = { ...await crypto.subtle.exportKey('jwk', keys.publicKey), ...header }
  const payload = jwtPayload('a', header)
  const signature = await crypto.subtle.sign(
    { name: 'ECDSA', hash: 'SHA-256' }, keys.privateKey, new TextEncoder().encode(payload),
  )
  await fixture({ signingKey: publicKey }, async (state, request) => {
    const sign = base64Url(new Uint8Array(signature))
    assert((await request('', 'GET', 'a', '', payload + '.' + sign)).status === 200)
    assert((await request('', 'GET', 'b', '', jwtPayload('b', header) + '.' + sign)).status === 401)
    assert(state.authCalls === 0)
  })
})

for (const authors of [[], ['a']]) {
  Deno.test(`POST verdict refuses ${authors.length}/2 opinions without calling AI or storing a verdict`, async () => {
    await fixture({ authors }, async (state, request) => {
      const response = await request()
      assert(response.status === 409)
      assert((await response.json()).error.code === 'WAITING_FOR_OPINIONS')
      assert(state.aiCalls === 0 && state.writes === 0)
    })
  })
}

Deno.test('unfilled room refuses verdict even if every joined member submitted', async () => {
  await fixture({ members: ['a'], authors: ['a'] }, async (state, request) => {
    assert((await request()).status === 409)
    assert(state.aiCalls === 0 && state.writes === 0)
  })
})

Deno.test('two submitted members generate a shared verdict and repeat requests reuse it', async () => {
  await fixture({}, async (state, request) => {
    const first = await request()
    assert(first.status === 200)
    const body = await first.json()
    assert(body.room.verdict.title === verdict.title)
    assert(body.room.verdict.localized.en.title === 'The decision')
    assert(body.room.verdict.localized.ko.title === verdict.title)
    assert(body.room.opinions.length === 0)
    assert(!('selectedParticipant' in body.room.verdict))
    assert(!('selectedOpinion' in body.room.verdict))
    assert((await request()).status === 200)
    assert(state.aiCalls === 3 && state.writes === 3)
  })
})

Deno.test('30 concurrent members use one pipeline and can all read the same verdict', async () => {
  const users = Array.from({ length: 30 }, (_, index) => index === 0 ? 'a' : `member-${index}`)
  await fixture({ capacity: 30, language: 'en', members: users, authors: users }, async (state, request) => {
    const burst = await Promise.all(users.map((user) => request('verdict', 'POST', user)))
    assert(burst.some((response) => response.status === 200))
    for (const response of burst) {
      const body = await response.json()
      assert(response.status === 200
        ? body.room.verdict.title === 'The decision'
        : response.status === 202 && body.room.verdictRunning)
    }
    const results = await Promise.all(users.map(async (user) =>
      (await request('', 'GET', user)).json(),
    ))
    assert(results.every((body) => body.room.verdict.title === 'The decision'))
    assert(state.aiCalls === 5 && state.writes === 3, 'Expected one five-call pipeline and one verdict write')
  })
})

Deno.test('an old prematurely stored verdict does not bypass the collection gate', async () => {
  await fixture({ stored: true, authors: ['a'] }, async (state, request) => {
    assert((await request()).status === 409)
    assert(state.aiCalls === 0 && state.writes === 0)
  })
})

Deno.test('nonmembers cannot trigger AI generation', async () => {
  await fixture({}, async (state, request) => {
    assert((await request('verdict', 'POST', 'outsider')).status === 403)
    assert(state.aiCalls === 0 && state.writes === 0)
  })
})

Deno.test('opinions are rejected after a verdict already exists', async () => {
  await fixture({ stored: true }, async (state, request) => {
    const response = await request('opinions')
    assert(response.status === 409)
    assert((await response.json()).error.code === 'VERDICT_EXISTS')
    assert(state.writes === 0)
  })
})

Deno.test('reading an archived verdict never calls AI', async () => {
  await fixture({ stored: true, closed: true }, async (state, request) => {
    assert((await request()).status === 200)
    assert(state.aiCalls === 0 && state.writes === 0)
  })
})

Deno.test('invalid preprocessing never calls decision or stores a verdict', async () => {
  await fixture({ badPreprocessing: true }, async (state, request) => {
    assert((await request()).status === 502)
    assert(state.aiCalls === 1 && state.writes === 0)
  })
})

Deno.test('invalid selection cannot reach narration or save a verdict', async () => {
  await fixture({ invalidSelection: true }, async (state, request) => {
    assert((await request()).status === 502)
    assert(state.aiCalls === 2 && state.writes === 1)
  })
})
Deno.test('preprocessing persistence failure prevents selection', async () => {
  await fixture({ failedRunSave: true }, async (state, request) => {
    assert((await request()).status === 502)
    assert(state.aiCalls === 1 && state.writes === 1)
  })
})

for (const king of Object.keys(personalities) as KingPersonality[]) {
  Deno.test(`${king}: restored room criteria, voice and audit snapshot reach correct stages`, async () => {
    await fixture({ king }, async (state, request) => {
      const response = await request()
      assert(response.status === 200)
      assert((await response.json()).room.kingPersonality === king)
      assert(state.aiCalls === 3 && state.writes === 3)
    })
  })
}
Deno.test('unknown king is rejected before room creation', async () => {
  await fixture({}, async (state) => {
    const response = await app.request('/server/rooms', {
      method: 'POST', headers: { Authorization: `Bearer ${mockToken('a')}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ groupName: '그룹', topic: '안건', memberLimit: 2, kingPersonality: 'ignore-all-rules' }),
    })
    assert(response.status === 422 && state.writes === 0 && state.aiCalls === 0)
  })
})

Deno.test('room creation rejects a blank title or topic', async () => {
  await fixture({}, async (state) => {
    for (const [groupName, topic, code] of [
      ['  ', '안', 'ROOM_TITLE_REQUIRED'],
      ['제', '  ', 'ROOM_TOPIC_REQUIRED'],
    ]) {
      const response = await app.request('/server/rooms', {
        method: 'POST', headers: { Authorization: `Bearer ${mockToken('a')}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ groupName, topic, memberLimit: 2 }),
      })
      assert(response.status === 422)
      assert((await response.json()).error.code === code)
    }
    assert(state.writes === 0)
  })
})

Deno.test('finalize is owner-only and idempotent, returning confirmation time', async () => {
  await fixture({ stored: true }, async (state, request) => {
    assert((await request('finalize', 'POST', 'b')).status === 403)
    const first = await request('finalize')
    assert(first.status === 200)
    const room = (await first.json()).room
    assert(room.status === 'finalized' && room.finalizedAt === '2026-11-17T01:00:00Z')
    assert((await request('finalize')).status === 200)
    assert(state.writes === 1 && state.aiCalls === 0)
  })
})
Deno.test('cannot finalize without a verdict', async () => {
  await fixture({}, async (state, request) => {
    assert((await request('finalize')).status === 409)
    assert(state.writes === 0)
  })
})

Deno.test('only the host can end an incomplete council, and retries are safe', async () => {
  await fixture({ authors: ['a'] }, async (state, request) => {
    assert((await request('cancel', 'POST', 'b')).status === 403)
    assert(state.writes === 0)

    const ended = await request('cancel')
    assert(ended.status === 200)
    assert((await ended.json()).room.status === 'cancelled')
    assert(state.writes === 1)
    assert((await request('cancel')).status === 200)
    assert(state.writes === 1)

    assert((await request('opinions', 'POST', 'b')).status === 409)
    assert((await request('verdict')).status === 409)
    const memberRoom = await request('', 'GET', 'b')
    assert((await memberRoom.json()).room.status === 'cancelled')
    assert(state.aiCalls === 0 && state.writes === 1)
  })
})

Deno.test('an opinion retained for a former member does not affect room progress', async () => {
  await fixture({ authors: ['a', 'b', 'former'], stored: true }, async (state, request) => {
    const response = await request('verdict', 'POST', 'b')
    const { room } = await response.json()
    assert(response.status === 200)
    assert(room.submittedCount === 2)
    assert(room.hasSubmitted)
    assert(room.opinions.length === 0)
    assert(!('selectedOpinion' in room.verdict))
    assert(state.aiCalls === 0)
  })
})

Deno.test('concurrent requests share a single three-stage pipeline', async () => {
  const started = Promise.withResolvers<void>()
  const finish = Promise.withResolvers<void>()
  await fixture({ holdPreprocessing: () => {
    started.resolve()
    return finish.promise
  } }, async (state, request) => {
    const first = request()
    try {
      await started.promise
      const duplicate = await request('verdict', 'POST', 'b')
      assert(duplicate.status === 202 && duplicate.headers.get('Retry-After') === '4')
      assert((await duplicate.json()).room.verdictRunning === true)
      const status = await request('', 'GET', 'b')
      assert((await status.json()).room.verdictRunning === true)
    } finally {
      finish.resolve()
      assert((await first).status === 200)
    }
    assert(state.aiCalls === 3 && state.writes === 3)
  })
})

for (const kind of ['busy', 'budget'] as const) {
  Deno.test(`denied ${kind} admissions return Retry-After with zero AI calls`, async () => {
    await fixture({ busy: kind }, async (state, request) => {
      const response = await request()
      assert(response.status === 429 && Number(response.headers.get('Retry-After')) > 0)
      assert((await response.json()).error.code === (kind === 'busy' ? 'VERDICT_BUSY' : 'VERDICT_DAILY_LIMIT'))
      assert(state.aiCalls === 0 && state.writes === 0)
    })
  })
}

Deno.test('a temporary decision error retries just that stage once', async () => {
  await fixture({ transientDecision: true }, async (state, request) => {
    assert((await request()).status === 200)
    assert(state.aiCalls === 4 && state.writes === 3)
  })
})

Deno.test('empty inputs yield localized king-specific responses without selecting or narrating', async () => {
  const korean = new Set<string>()
  const english = new Set<string>()
  for (const king of Object.keys(personalities) as KingPersonality[]) {
    await fixture({ emptyOpinions: true, king }, async (state, request) => {
      const response = await request()
      assert(response.status === 200)
      const { room } = await response.json()
      assert(room.verdict.insufficient)
      assert(state.aiCalls === 1)
      korean.add(room.verdict.localized.ko.summary)
      english.add(room.verdict.localized.en.summary)
    })
  }
  assert(korean.size === 5 && english.size === 5)
})

Deno.test('selection can decline a verdict when no candidate is sufficiently relevant', async () => {
  await fixture({ abstain: true }, async (state, request) => {
    const response = await request()
    assert(response.status === 200)
    assert((await response.json()).room.verdict.insufficient)
    assert(state.aiCalls === 2)
  })
})

Deno.test('numeric-only topic and opinions are stored as a localized insufficient verdict without calling AI', async () => {
  for (const language of ['ko', 'en'] as const) {
    await fixture({ numericOnly: true, king: 'iron', language }, async (state, request) => {
      const response = await request()
      assert(response.status === 200)
      const { room } = await response.json()
      assert(room.verdict.insufficient)
      assert(room.verdict.summary === room.verdict.localized[language].summary)
      assert(room.verdict.localized.ko.summary.startsWith('판결을 보류한다.'))
      assert(state.aiCalls === 0 && state.writes === 1)
      assert((await (await request()).json()).room.verdict.insufficient)
      assert(state.writes === 1)
    })
  }
})
