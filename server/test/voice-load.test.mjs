// Voice changes wake multiple people at once. Check who is queried and who sees what.
import { test } from 'node:test';
import { once } from 'node:events';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function setup(t) {
  const db = openDatabase(':memory:');
  const rooms = new Map(), asked = [];
  const voice = {
    ...liveKit({}), ready: true, known: () => true,
    webhook: (_, body) => JSON.parse(body),
    occupants: async names => {
      asked.push(...names);
      return new Map(names.map(name => [name, rooms.get(name) ?? []]));
    },
  };
  let directories = 0;
  const prepare = db.prepare.bind(db);
  db.prepare = sql => {
    const query = prepare(sql);
    if (sql.includes('u.id, u.username, u.status FROM members')) {
      const read = query.all.bind(query);
      query.all = (...args) => { directories++; return read(...args); };
    }
    return query;
  };
  const server = createApp({ db, liveKit: voice, attemptsPerMinute: 1000 }).listen(0, '127.0.0.1');
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  await once(server, 'listening');
  async function api(user, path, body, method = body ? 'POST' : 'GET') {
    const response = await fetch('http://127.0.0.1:' + server.address().port + '/api/' + path, {
      method, headers: { authorization: 'Bearer ' + user?.token,
        'content-type': path === 'livekit/webhook' ? 'application/webhook+json' : 'application/json' },
      body: JSON.stringify(body),
    });
    const data = await response.json();
    assert.equal(response.status, 200, path + ': ' + data.error);
    return data;
  }
  async function signUp(username) {
    const { user, token } = await api(null, 'signup', { username, email: username + '@example.com', password: 'password123' });
    return { ...user, token };
  }
  async function call(a, b) {
    await api(a, 'friends', { username: b.username });
    await api(b, 'friends/' + a.id + '/accept', {});
    const { dm } = await api(a, 'dms', { userIds: [b.id] });
    const name = 'call_' + dm.id;
    rooms.set(name, [a.id]);
    await api(a, 'dms/' + dm.id + '/call/joined', {});
    rooms.set(name, [a.id, b.id]);
    await api(b, 'dms/' + dm.id + '/call/joined', {});
    return { ...dm, name };
  }
  return { api, server, voice, rooms, asked, signUp, call, directories: () => directories };
}

test('one directory read for simultaneous voice updates, with separate presence and private rooms', async t => {
  const { api, server, rooms, signUp, directories } = await setup(t);
  const owner = await signUp('owner'), hidden = await signUp('hidden'), other = await signUp('other');
  const { group } = await api(owner, 'groups', { name: 'Team' });
  const path = 'groups/' + group.id;
  for (const user of [hidden, other]) await api(user, 'groups/join', { code: group.inviteCode });
  const room = group.rooms[0];
  const second = (await api(owner, path + '/rooms', { name: 'Private' })).group.rooms[1];
  await api(owner, 'rooms/' + second.id, { viewRoles: [] }, 'PATCH');
  await api(owner, 'me/streaming', { room: second.id }, 'PUT');
  await api(other, 'me/custom-status', { text: 'Ready' }, 'PUT');
  await api(other, 'restricts/' + hidden.id, {});
  await api(hidden, 'me/display-name', { displayName: 'Player' }, 'PUT');
  rooms.set('room_' + room.id, [other.id]);
  const { mark } = await api(owner, path);
  const before = directories();
  // Wait until Express has registered all three polls before changing voice.
  const ready = Promise.withResolvers();
  let requests = 0;
  server.on('request', req => {
    if (req.url.includes('?mark=') && ++requests === 3) ready.resolve();
  });
  const waits = [owner, hidden, other].map(user => api(user, path + '?mark=' + mark));
  await ready.promise;
  await api(other, 'rooms/' + room.id + '/state', { micOff: true });
  const [a, b, c] = await Promise.all(waits);
  assert.ok(directories() - before <= 1, 'at most one read (none when nothing was written since the last one)');
  for (const { group: result, mark: next } of [a, b, c]) {
    assert.notEqual(next, mark);
    assert.equal(result.rooms[0].inVoice[0].muted, true);
    assert.equal(result.members.find(m => m.id === hidden.id).displayName, 'Player');
  }
  const member = (view, user) => view.group.members.find(m => m.id === user.id);
  assert.equal(a.group.rooms.length, 2);
  assert.equal(member(a, owner).streaming.room, second.id);
  for (const view of [b, c]) {
    assert.equal(view.group.rooms.length, 1);
    assert.equal(member(view, owner).streaming, undefined);
  }
  assert.equal(member(b, other).status, 'offline');
  assert.equal(member(b, other).customStatus, undefined);
  assert.equal(member(a, other).customStatus.text, 'Ready');
  assert.equal(member(c, other).customStatus.text, 'Ready');
  await api(other, 'me/custom-status', { text: 'Changed' }, 'PUT');
  assert.equal(member(await api(owner, path), other).customStatus.text, 'Changed');
});

test('a DM hangup clears only the departed share and refreshes the friends list without a webhook', async t => {
  const { api, rooms, asked, signUp, call } = await setup(t);
  const a = await signUp('alice'), b = await signUp('ben');
  const dm = await call(a, b);
  const share = who => api(who, 'me/streaming', { call: dm.id }, 'PUT');
  const marker = async () => (await api(b, 'calls')).friends;
  const before = await marker();
  await share(a);
  const live = await marker();
  assert.notEqual(live, before);
  await share(a);
  assert.equal(await marker(), live, 'a heartbeat does not refresh the list');
  await share(b);
  const leave = async who => api(who, 'dms/' + dm.id + '/call/left', { device: 'device-12345' });
  rooms.set(dm.name, [b.id]);
  asked.length = 0;
  await leave(a);
  assert.deepEqual(asked, [dm.name]);
  assert.notEqual(await marker(), live);
  assert.equal((await api(b, 'friends')).friends[0].streaming, undefined);
  assert.equal((await api(a, 'friends')).friends[0].streaming.call, dm.id);
  rooms.delete(dm.name);
  await leave(b);
  assert.equal((await api(a, 'friends')).friends[0].streaming, undefined);
});

test('a late DM roster cannot clear a share reported after the hangup', async t => {
  const { api, voice, signUp, call } = await setup(t);
  const a = await signUp('alice'), b = await signUp('ben');
  const dm = await call(a, b);
  await api(a, 'me/streaming', { call: dm.id }, 'PUT');
  const reading = Promise.withResolvers(), answer = Promise.withResolvers();
  voice.occupants = async () => { reading.resolve(); return answer.promise; };
  const leaving = api(a, 'dms/' + dm.id + '/call/left', { device: 'device-12345' });
  await Promise.race([reading.promise, leaving.then(() => assert.fail('hangup skipped the voice lookup'))]);
  await api(a, 'me/streaming', {}, 'PUT');
  await api(a, 'me/streaming', { call: dm.id }, 'PUT');
  answer.resolve(new Map([[dm.name, [b.id]]]));
  await leaving;
  assert.equal((await api(b, 'friends')).friends[0].streaming.call, dm.id);
});

test('one voice event, hangup or device cleanup never polls unrelated calls', async t => {
  const { api, voice, rooms, asked, signUp, call } = await setup(t);
  const a = await signUp('alice'), b = await signUp('ben');
  const first = await call(a, b);
  const second = await call(await signUp('cam'), await signUp('dee'));
  const line = async () => (await api(a, 'channels/' + first.channelId + '/messages')).messages.at(-1).text;
  const leave = 'dms/' + first.id + '/call/left';
  const event = { event: 'participant_left', room: { name: first.name } };
  await api(a, 'me/streaming', { call: first.id }, 'PUT');
  for (const path of ['voice/leave', leave]) {
    asked.length = 0;
    await api(a, path, { device: 'device-12345' });
    assert.deepEqual(asked, [first.name]);
  }
  rooms.delete(first.name);
  voice.known = () => false;
  await api(a, leave, { device: 'device-12345' });
  await api(null, 'livekit/webhook', event);
  assert.equal(await line(), 'started a call', 'a failed read does not end a call');
  const streaming = async () => (await api(b, 'users/' + a.id)).user.streaming;
  assert.equal((await streaming()).call, first.id);
  voice.known = () => true;
  asked.length = 0;
  await api(null, 'livekit/webhook', event);
  assert.deepEqual(asked, [first.name], 'the call and screen share use the same answer');
  assert.match(await line(), /lasted/);
  assert.equal(await streaming(), undefined);
  assert.ok(!asked.includes(second.name));
});
