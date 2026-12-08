import { createServer } from 'node:http';
import { createReadStream, existsSync, statSync } from 'node:fs';
import { resolve, extname, sep } from 'node:path';
import { randomUUID } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';

// Local QA fixture. Tokens and data are synthetic and reset on server restart.
const root = resolve(process.argv[2] ?? '.runtime/flutter/build/web');
const rooms = new Map();
const tokens = new Map();
const events = [];
let fault;
const types = { '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.png': 'image/png', '.svg': 'image/svg', '.ttf': 'font/ttf' };

function response(res, status, value) {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(value));
}

function failure(res, status, code) {
  response(res, status, { error: { code, message: code } });
}

function view(room, user) {
  const { opinions, members, owner, ...state } = room;
  return { ...state, memberCount: members.size, submittedCount: opinions.size,
    hasSubmitted: opinions.has(user), isOwner: owner === user, opinions: [] };
}

function guest() {
  const now = Math.floor(Date.now() / 1000);
  const user = { id: randomUUID(), aud: 'authenticated', role: 'authenticated',
    is_anonymous: true, app_metadata: {}, user_metadata: {},
    created_at: new Date().toISOString() };
  const payload = Buffer.from(JSON.stringify({ sub: user.id, exp: now + 3600, iat: now })).toString('base64url');
  const access_token = 'eyJhbGciOiJIUzI1NiJ9.' + payload + '.cWE';
  tokens.set(access_token, user.id);
  return { user, access_token, refresh_token: randomUUID(), token_type: 'bearer',
    expires_in: 3600, expires_at: now + 3600 };
}

createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://localhost');
    const method = req.method;
    const path = url.pathname;
    const user = tokens.get(req.headers.authorization?.replace(/^Bearer /, ''));
    if (path === '/__qa/events') return response(res, 200, events);
    let input = '';
    for await (const chunk of req) input += chunk;
    const body = input ? JSON.parse(input) : {};
    if (path === '/__qa/fault' && method === 'POST') {
      fault = body;
      return response(res, 200, { configured: true });
    }
    if (path === '/auth/v1/signup') {
      const session = guest();
      events.push({ method, path, user: session.user.id });
      return response(res, 200, session);
    }
    if (path === '/auth/v1/logout') {
      res.writeHead(204).end();
      return;
    }
    if (path === '/rest/v1/rooms') {
      events.push({ method, path, user });
      return response(res, 200, [...rooms.values()].reverse().filter(r => r.members.has(user)).map(r => ({
        id: r.id, invite_code: r.code, group_name: r.groupName, topic: r.topic,
        status: r.status, owner_id: r.owner, created_at: r.createdAt, finalized_at: r.finalizedAt,
      })));
    }
    if (!path.startsWith('/functions/v1/server/')) {
      const file = resolve(root, '.' + (path === '/' ? '/index.html' : path));
      if (!file.startsWith(root + sep) || !existsSync(file) || !statSync(file).isFile()) {
        return response(res, 404, { error: 'File not found' });
      }
      res.writeHead(200, { 'Content-Type': types[extname(file)] ?? 'application/octet-stream' });
      return createReadStream(file).pipe(res);
    }
    const route = path.replace('/functions/v1/server', '');
    events.push({ method, path: route, user,
      ...(body.content != null ? { opinionLength: body.content.length } : {}),
      ...(body.topic != null ? { topicLength: body.topic.length } : {}) });
    if (!user) return failure(res, 401, 'UNAUTHORIZED');
    if (fault?.method === method && route.endsWith(fault.suffix)) {
      const active = fault;
      fault = undefined;
      await delay(active.delayMs ?? 0);
      if (active.disconnect) return res.destroy();
      if (active.code) return failure(res, active.status ?? 503, active.code);
    }
    if (route === '/rooms' && method === 'POST') {
      const room = { id: randomUUID(), code: 'qa' + String(100 + rooms.size).slice(-2),
        groupName: body.groupName, topic: body.topic, memberLimit: body.memberLimit,
        kingPersonality: body.kingPersonality, status: 'collecting',
        owner: user, members: new Set([user]), opinions: new Map(), createdAt: new Date().toISOString() };
      rooms.set(room.id, room);
      return response(res, 201, { room: view(room, user), ownerToken: randomUUID() });
    }
    if (route === '/rooms/join' && method === 'POST') {
      const room = [...rooms.values()].find(r => r.code === body.code);
      if (!room) return failure(res, 404, 'ROOM_NOT_FOUND');
      if (!room.members.has(user) && room.status !== 'collecting') return failure(res, 409, 'ROOM_CLOSED');
      if (!room.members.has(user) && room.members.size >= room.memberLimit) return failure(res, 409, 'ROOM_FULL');
      room.members.add(user);
      return response(res, 200, { room: view(room, user) });
    }
    const [, , id, action] = route.split('/');
    const room = rooms.get(id);
    if (!room) return failure(res, 404, 'ROOM_NOT_FOUND');
    if (!room.members.has(user)) return failure(res, 403, 'FORBIDDEN');
    if (action === 'opinions' && method === 'POST') {
      if (room.status !== 'collecting') return failure(res, 409, 'ROOM_CLOSED');
      if (!room.opinions.has(user)) room.opinions.set(user, body.content);
    } else if (action === 'verdict' && method === 'POST') {
      if (room.opinions.size < room.memberLimit) return failure(res, 409, 'WAITING_FOR_OPINIONS');
      room.verdict ??= { title: 'QA fixture verdict', summary: 'A decision from the local fixture.',
        fitScore: 87, selectedParticipant: 1, selectedOpinion: [...room.opinions.values()][0],
        reasons: [{ title: 'QA reason', detail: 'The fixture used both synthetic petitions.' }] };
    } else if (action === 'finalize' || action === 'cancel') {
      if (room.owner !== user) return failure(res, 403, 'FORBIDDEN');
      if (action === 'finalize' && !room.verdict) return failure(res, 409, 'NO_VERDICT');
      room.status = action === 'finalize' ? 'finalized' : 'cancelled';
      room.finalizedAt = new Date().toISOString();
    } else if (action || method !== 'GET') {
      return failure(res, 404, 'UNKNOWN_ROUTE');
    }
    return response(res, 200, { room: view(room, user) });
  } catch (error) {
    console.error(error.message);
    response(res, 500, { error: { code: 'FIXTURE_ERROR' } });
  }
}).listen(6785, '127.0.0.1', () => console.log('KING QA fixture listening on 127.0.0.1:6785'));
