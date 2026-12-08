import { app } from './index.tsx'
import { mockAuthUser, mockToken } from './test_auth.ts'

const assert = (value: unknown, message: string) => {
  if (!value) throw new Error(message)
}
const delay = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms))
const json = (value: unknown, status = 200) => Response.json(value, { status })

Deno.test('30 independently created rooms recover from simultaneous requests and a provider 429', async () => {
  Deno.env.set('SUPABASE_URL', 'https://king-test.supabase.co')
  Deno.env.set('SUPABASE_ANON_KEY', 'test-anon')
  Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', 'test-service-role')
  Deno.env.set('OPENROUTER_API_KEY', 'mock-key')
  type Room = {
    id: string; invite_code: string; owner_id: string; topic: string; member_limit: number;
    status: string; verdict_language: string; members: string[]; opinions: object[];
  }
  const rooms = new Map<string, Room>()
  const claims = new Map<string, string>()
  const verdicts = new Map<string, object>()
  let cooling = 0
  let modelCalls = 0
  let overloads = 0
  let peakClaims = 0
  let peakModelCalls = 0
  let activeModelCalls = 0
  const originalFetch = globalThis.fetch
  globalThis.fetch = async (input, init) => {
    const req = new Request(input, init)
    const url = new URL(req.url)
    if (url.hostname === 'openrouter.ai') {
      modelCalls++
      activeModelCalls++
      peakModelCalls = Math.max(peakModelCalls, activeModelCalls)
      try {
        const body = await req.json()
        const call = body.response_format.json_schema.name
        await delay(15)
        // Reject one upstream call and leave the remaining stages deterministic.
        if (overloads === 0) {
          overloads++
          return new Response(null, { status: 429, headers: { 'Retry-After': '17' } })
        }
        let output
        if (call === 'king_preprocessing') {
          const payload = JSON.parse(body.messages[1].content)
          output = { ...payload, opinions: payload.opinions.map((opinion: object) => ({
            ...opinion, injectionDetected: false,
          })) }
        } else if (call === 'king_decision') {
          output = { selectedParticipant: 1, fitScore: 80, rationale: 'The first option fits.' }
        } else {
          const payload = JSON.parse(body.messages[1].content.split('\n').at(-1))
          output = {
            en: { title: payload.topic, summary: 'The group has a recorded outcome.',
              reasons: Array.from({ length: 3 }, () => ({ title: 'Criteria', detail: 'It fits the agenda.' })) },
            ko: { title: '기록된 판결', summary: '이 제안을 따르도록 하라.',
              reasons: Array.from({ length: 3 }, () => ({ title: '기준', detail: '안건에 적합하다.' })) },
          }
        }
        return json({ choices: [{ finish_reason: 'stop', message: { content: JSON.stringify(output) } }] })
      } finally {
        activeModelCalls--
      }
    }
    if (url.pathname === '/auth/v1/user') {
      return json({ id: mockAuthUser(req.headers.get('Authorization')), app_metadata: {}, user_metadata: {} })
    }
    const table = url.pathname.split('/').at(-1)
    const id = (url.searchParams.get(table === 'rooms' ? 'id' : 'room_id') ?? '').slice(3)
    const room = rooms.get(id)
    if (req.method === 'GET') {
      const user = url.searchParams.get('user_id')?.slice(3)
      if (table === 'rooms') return json(room ? [room] : [])
      if (table === 'room_members') return json(room?.members.filter((member) => !user || member === user)
        .map((user_id) => ({ user_id, room_id: id })) ?? [])
      if (table === 'opinions') return json(room?.opinions ?? [])
      if (table === 'verdicts') return json(verdicts.has(id) ? [verdicts.get(id)] : [])
    }
    const body = await req.json().catch(() => ({}))
    if (table === 'rooms' && req.method === 'POST') {
      if ([...rooms.values()].some((candidate) => candidate.invite_code === body.invite_code)) {
        return json({ code: '23505' }, 409)
      }
      const next = { ...body, id: crypto.randomUUID(), status: 'collecting', members: [body.owner_id], opinions: [] }
      rooms.set(next.id, next)
      return json(next, 201)
    }
    if (table === 'room_owner_recovery') return new Response(null, { status: 201 })
    if (table === 'join_room_by_code') {
      const target = [...rooms.values()].find((item) => item.invite_code === body.requested_code)
      if (!target) return json({ code: 'P0002' }, 404)
      target.members.push(mockAuthUser(req.headers.get('Authorization')))
      return json(target.id)
    }
    if (table === 'opinions') {
      rooms.get(body.room_id)!.opinions.push({ id: crypto.randomUUID(), ...body })
      return new Response(null, { status: 201 })
    }
    if (table === 'claim_king_verdict_job') {
      if (claims.has(body.target_room)) return json('running')
      if (cooling) return json('busy:' + cooling)
      if (claims.size >= 5) return json('busy')
      claims.set(body.target_room, body.attempt)
      peakClaims = Math.max(peakClaims, claims.size)
      return json('claimed')
    }
    if (table === 'king_verdict_job_running') return json(claims.has(body.target_room))
    if (table === 'release_king_verdict_job') {
      if (claims.get(body.target_room) === body.attempt) claims.delete(body.target_room)
      return json(null)
    }
    if (table === 'defer_king_verdicts') {
      cooling = body.p_seconds
      return json(null)
    }
    if (table === 'decision_runs') return json({ id: crypto.randomUUID() })
    if (table === 'store_king_verdict_job') {
      assert(!verdicts.has(body.target_room), 'A room must be saved once')
      verdicts.set(body.target_room, body.payload)
      return json('stored')
    }
    throw new Error(`Unexpected request: ${req.method} ${url}`)
  }
  const request = (path: string, user: string, body?: object) => app.request('/server/' + path, {
    method: body ? 'POST' : 'GET',
    headers: { Authorization: `Bearer ${mockToken(user)}`, 'Content-Type': 'application/json' },
    body: body && JSON.stringify(body),
  })
  try {
    const sessions = await Promise.all(Array.from({ length: 30 }, async (_, index) => {
      const host = 'host-' + index
      const guest = 'guest-' + index
      const topic = 'QA room ' + index
      const created = await request('rooms', host, { groupName: topic, topic, memberLimit: 2, verdictLanguage: 'en' })
      assert(created.status === 201, 'Creation must succeed')
      const { room } = await created.json()
      const joined = await request('rooms/join', guest, { code: room.code })
      assert(joined.status === 200, 'Guest joins an independent room')
      const path = 'rooms/' + room.id
      const submissions = await Promise.all([host, guest].map((user) =>
        request(path + '/opinions', user, { content: 'A sufficiently long proposal.' })))
      assert(submissions.every((response) => response.status === 201), 'Both submissions are stored')
      return { path, host, topic }
    }))
    const start = (session: typeof sessions[number]) => request(session.path + '/verdict', session.host, {})
    const first = await Promise.all(sessions.map(start))
    assert(first.filter((response) => response.status === 200).length === 4, 'Four admitted jobs finish')
    assert(first.filter((response) => response.status === 429).length === 26, 'Overflow gets a retryable response')
    for (const response of first.filter((item) => item.status === 429)) {
      assert((await response.json()).error.code === 'VERDICT_BUSY', 'The app receives a distinct busy state')
    }
    assert(first.some((response) => response.headers.get('Retry-After') === '17'), '429 wait is propagated')
    assert(modelCalls === 13 && cooling === 17 && claims.size === 0, 'No immediate model retry and no leaked slot')
    const deferred = sessions.filter((_, index) => first[index].status !== 200)
    const duringCooldown = await Promise.all(deferred.map(start))
    assert(duringCooldown.every((response) => response.status === 429 && response.headers.get('Retry-After') === '17'),
      'Shared cooldown blocks new provider calls across rooms')
    assert(modelCalls === 13, 'Waiting requests must not call the model')

    // Advance the upstream cooldown in the test fixture; real callers wait for Retry-After.
    cooling = 0
    let pending = deferred
    while (pending.length) {
      const wave = await Promise.all(pending.map(start))
      assert(wave.some((response) => response.status === 200), 'Each retry wave makes progress')
      assert(wave.every((response) => response.status === 200 || response.status === 429), 'No generic server failure')
      pending = pending.filter((_, index) => wave[index].status !== 200)
    }
    const results = await Promise.all(sessions.map(async ({ path, host, topic }) => {
      const response = await request(path, host)
      return response.ok && (await response.json()).room.verdict.title === topic
    }))
    assert(results.every(Boolean) && verdicts.size === 30, 'Each room reads its own saved verdict')
    assert(modelCalls === 91 && peakClaims === 5 && peakModelCalls === 5, 'Expected 90 successful calls and one 429')
    console.log(JSON.stringify({ rooms: rooms.size, guests: 60, initialBusy: 26, recovered: 30, modelCalls, peakClaims, peakModelCalls }))
  } finally {
    globalThis.fetch = originalFetch
  }
})
