// Hardening fixes from the Dec 2026 privacy audit: recorded scrypt cost with upgrade-on-login, and purging a deleted
// account's crash reports (which have no cascading foreign key). The sign-up enumeration fix is covered in email.test.mjs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { scryptSync, randomBytes } from 'node:crypto';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function start(options = {}) {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 1000, ...options }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const response = await fetch(base + path, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }),
    });
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  const person = async username => {
    const { body } = await api('POST', '/api/signup', { body: { email: `${username}@example.com`, username, password: 'password123' } });
    return { token: body.token, id: body.user.id };
  };
  const passwordOf = id => db.prepare('SELECT password FROM users WHERE id = ?').get(id).password;
  return { db, api, person, passwordOf, stop: () => { server.closeAllConnections(); server.close(); } };
}

// A pre-upgrade hash: scrypt at Node's default cost with no recorded cost (the old 3-part "scrypt$salt$key" shape).
const legacyHash = password => {
  const salt = randomBytes(16);
  return `scrypt$${salt.toString('base64url')}$${scryptSync(password, salt, 64).toString('base64url')}`;
};

test('new password hashes record the scrypt cost (4-part) and still verify on login', async () => {
  const { person, passwordOf, api, stop } = await start();
  try {
    const ana = await person('hana');
    assert.match(passwordOf(ana.id), /^scrypt\$15\$[\w-]{22}\$[\w-]{86}$/);
    assert.equal((await api('POST', '/api/login', { body: { login: 'hana', password: 'password123' } })).status, 200);
    assert.equal((await api('POST', '/api/login', { body: { login: 'hana', password: 'wrong' } })).status, 401);
  } finally { stop(); }
});

test('a legacy default-cost (3-part) hash still logs in and is upgraded to the current cost', async () => {
  const { db, person, passwordOf, api, stop } = await start();
  try {
    const ana = await person('lana');
    db.prepare('UPDATE users SET password = ? WHERE id = ?').run(legacyHash('password123'), ana.id);
    assert.equal(passwordOf(ana.id).split('$').length, 3);
    // Wrong password is still rejected against the legacy hash, and a failed login must not upgrade it.
    assert.equal((await api('POST', '/api/login', { body: { login: 'lana', password: 'nope' } })).status, 401);
    assert.equal(passwordOf(ana.id).split('$').length, 3);
    // The right password works and quietly upgrades the stored hash to the current 4-part cost.
    assert.equal((await api('POST', '/api/login', { body: { login: 'lana', password: 'password123' } })).status, 200);
    assert.match(passwordOf(ana.id), /^scrypt\$15\$/);
    // Still logs in after the upgrade.
    assert.equal((await api('POST', '/api/login', { body: { login: 'lana', password: 'password123' } })).status, 200);
  } finally { stop(); }
});

test('deleting an account purges its crash reports (no cascading foreign key covers them)', async () => {
  const { db, person, api, stop } = await start({ accountGraceMs: 100, deletionCheckMs: 50 });
  try {
    const ana = await person('cana');
    await api('POST', '/api/crash-reports', { token: ana.token, body: { platform: 'android', reports: [{ reason: 'CRASH', description: 'boom' }] } });
    assert.equal(db.prepare('SELECT COUNT(*) AS n FROM crash_reports WHERE user_id = ?').get(ana.id).n, 1);
    assert.equal((await api('DELETE', '/api/me', { token: ana.token, body: { password: 'password123' } })).status, 200);
    // Wait out the grace window and a purge tick.
    for (let i = 0; i < 20 && db.prepare('SELECT COUNT(*) AS n FROM crash_reports WHERE user_id = ?').get(ana.id).n > 0; i++) {
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    assert.equal(db.prepare('SELECT COUNT(*) AS n FROM crash_reports WHERE user_id = ?').get(ana.id).n, 0);
  } finally { stop(); }
});
