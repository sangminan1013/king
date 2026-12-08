import assert from 'node:assert/strict'

const base = new URL(process.env.KING_LOCAL_SUPABASE_URL ?? 'http://127.0.0.1:54321')
const anonKey = process.env.SUPABASE_ANON_KEY
if (!['localhost', '127.0.0.1', '[::1]'].includes(base.hostname)) {
  throw new Error('This smoke test only creates records in a local Supabase instance.')
}
if (!anonKey) throw new Error('Set SUPABASE_ANON_KEY to the local anon or publishable key.')

async function request(path, { token, body, expected = 200 } = {}) {
  const headers = { apikey: anonKey, 'Content-Type': 'application/json' }
  if (token) headers.Authorization = `Bearer ${token}`
  const response = await fetch(new URL(path, base), {
    method: body === undefined ? 'GET' : 'POST',
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(20_000),
  })
  const data = await response.json()
  assert.equal(response.status, expected, `${path}: ${JSON.stringify(data.error ?? data.code ?? '')}`)
  return data
}

async function signIn() {
  const session = await request('/auth/v1/signup', { body: {} })
  assert.ok(session.access_token, 'Anonymous login returned no access token')
  return session.access_token
}

const host = await signIn()
const guest = await signIn()
const rooms = '/functions/v1/server/rooms'
const created = await request(rooms, {
  token: host,
  body: { groupName: 'Agenda smoke test', topic: 'Choose lunch', memberLimit: 2 },
  expected: 201,
})
const code = created.room.code
const first = `${rooms}/${created.room.id}`
const joined = await request(`${rooms}/join`, { token: guest, body: { code } })
assert.equal(joined.room.id, created.room.id)
assert.equal(joined.room.memberCount, 2)
await request(`${first}/opinions`, {
  token: guest, body: { content: 'A nearby cafeteria would save time.' }, expected: 201,
})
await request(`${first}/next-agenda`, { token: host, body: { topic: 'Choose presentation order' }, expected: 409 })
await request(`${first}/cancel`, { token: host, body: {} })
await request(`${first}/next-agenda`, { token: guest, body: { topic: 'Choose presentation order' }, expected: 403 })

const firstAttempt = await request(`${first}/next-agenda`, { token: host, body: { topic: 'Choose presentation order' } })
const repeated = await request(`${first}/next-agenda`, { token: host, body: { topic: 'Choose presentation order' } })
assert.equal(firstAttempt.room.id, repeated.room.id)
assert.notEqual(firstAttempt.room.id, created.room.id)
assert.equal(firstAttempt.room.code, code)
assert.equal(firstAttempt.room.agendaNumber, 2)
assert.equal(firstAttempt.room.memberCount, 2)
assert.equal(firstAttempt.room.submittedCount, 0)

const latest = await request(`${first}/current-agenda`, { token: guest })
const rejoined = await request(`${rooms}/join`, { token: guest, body: { code: code.toUpperCase() } })
assert.equal(latest.room.id, firstAttempt.room.id)
assert.equal(rejoined.room.id, firstAttempt.room.id)
const old = await request(first, { token: guest })
assert.equal(old.room.status, 'cancelled')
assert.equal(old.room.submittedCount, 1)
await request(`${first}/opinions`, {
  token: host, body: { content: 'This request refers to the old agenda.' }, expected: 409,
})
const next = `${rooms}/${latest.room.id}`
const opinion = await request(`${next}/opinions`, {
  token: guest, body: { content: 'Let the volunteer present first.' }, expected: 201,
})
assert.equal(opinion.room.submittedCount, 1)
assert.equal(opinion.room.hasSubmitted, true)

console.log('Passed: two anonymous sessions, stable invite, host-only continuation, repeat safety, and independent submissions.')
