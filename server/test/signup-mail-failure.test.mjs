import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

test('a sign-up with a taken email survives a mail failure and reveals nothing', async t => {
  const db = openDatabase(':memory:');
  let down = false, code;
  const mail = { ready: true, send: async ({ subject }) => {
    if (down) throw new Error('mail is down');
    code = subject.match(/\d{6}/)?.[0] ?? code;
  } };
  const server = createApp({ db, mail, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  const rejections = [];
  const seen = error => rejections.push(error);
  process.on('unhandledRejection', seen);
  t.after(() => process.off('unhandledRejection', seen));
  const post = async (path, body) => {
    const r = await fetch(`http://127.0.0.1:${server.address().port}${path}`,
      { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  };
  const person = { username: 'ana', email: 'ana@example.com', password: 'correct horse battery 1' };
  assert.equal((await post('/api/signup', person)).body.verify, true);
  const made = await post('/api/signup/verify', { email: person.email, code });
  assert.ok(made.body.token, JSON.stringify(made));
  down = true;
  const again = await post('/api/signup', { ...person, username: 'other' });
  assert.deepEqual(again, { status: 200, body: { verify: true, email: person.email } });
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.deepEqual(rejections, []);
});
