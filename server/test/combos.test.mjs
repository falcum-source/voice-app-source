import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

async function setup(t) {
  const db = openDatabase(':memory:');
  const app = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000, messagesPer10s: 500,
    mail: { ready: false, trustTestOwners: true }, adminEmails: ['boss@example.com'] });
  const server = app.listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  async function api(actor, method, path, body, expected = 200) {
    const binary = Buffer.isBuffer(body);
    const response = await fetch('http://127.0.0.1:' + server.address().port + '/api' + path, { method, headers: {
      'content-type': binary ? 'application/octet-stream' : 'application/json',
      ...(actor && { authorization: 'Bearer ' + actor.token }) },
    body: binary ? body : JSON.stringify(body) });
    const data = await response.json().catch(() => null);
    assert.equal(response.status, expected, method + ' ' + path + ' ' + JSON.stringify(data));
    return data;
  }
  const register = username => api(null, 'POST', '/signup', { username, email: username + '@example.com', password: 'password123' });
  const boss = await register('boss'), host = await register('hosting'), member = await register('someone');
  const { group } = await api(host, 'POST', '/groups', { name: 'Skin Club' });
  await api(member, 'POST', '/groups/join', { code: group.inviteCode });
  const grant = (actor, enabled, code) => api(actor, 'PUT', '/admin/combos/' + group.id, { enabled }, code);
  const create = (actor, code) => api(actor, 'POST', '/groups/' + group.id + '/channels', { name: 'Combos', kind: 'combos' }, code);
  return { db, api, boss, host, member, group, grant, create };
}

test('only site owners grant servers access, even admins and local owners cannot bypass it', async t => {
  const { db, api, boss, host, member, group, grant, create } = await setup(t);
  await create(host, 403);
  await grant(host, true, 403);
  await api(member, 'GET', '/admin/combos', undefined, 403);
  db.prepare('UPDATE users SET site_admin=1 WHERE id=?').run(host.user.id);
  await grant(host, true, 403);
  await create(host, 403);
  await grant(boss, 'yes', 400);
  await grant(boss, true);
  const listed = await api(boss, 'GET', '/admin/combos?q=skin');
  assert.equal(listed.servers[0].id, group.id);
  assert.ok(listed.servers[0].grantedAt);
  const get = async actor => (await api(actor, 'GET', '/groups/' + group.id)).group;
  assert.equal((await get(host)).canCreateCombos, true);
  assert.equal((await get(member)).canCreateCombos, undefined);
  await create(member, 403);
  const other = (await api(host, 'POST', '/groups', { name: 'Not approved' })).group;
  await api(host, 'POST', '/groups/' + other.id + '/channels', { kind: 'combos', name: 'other' }, 403);
  const { channel } = await create(host);
  const path = '/channels/' + channel.id;
  assert.equal((await get(member)).channels.find(c => c.id === channel.id).kind, 'combos');
  await api(host, 'POST', path + '/messages', { text: 'not ordinary chat' }, 400);
  await api(host, 'PATCH', path, { viewRoles: [] });
  await api(member, 'GET', path + '/combos', undefined, 404);
  await api(host, 'PATCH', path, { viewRoles: null, sendRoles: [] });
  await api(member, 'POST', path + '/combos', {}, 403);
  await api(host, 'POST', path + '/combos', pair);
  await grant(boss, false);
  await create(host, 403);
  assert.ok(!(await get(host)).channels.some(c => c.id === channel.id));
  await api(host, 'GET', path + '/combos', undefined, 404);
  await grant(boss, true);
  assert.equal((await api(host, 'GET', path + '/combos')).count, 1);
});

const pair = { model: 'Remix', knife: 'Hot Rod', glove: 'Lime Light', color: '#87ac02', price: 2275 };
test('unique per-channel pairs, shared cutouts, private saves, sections, replies, permissions and cleanup', async t => {
  const { db, api, boss, host, member, grant, create } = await setup(t);
  await grant(boss, true);
  const path = '/channels/' + (await create(host)).channel.id;
  const other = '/channels/' + (await create(host)).channel.id;
  const lib = path + '/combos';
  const picture = async (target, user) => (await api(user, 'POST', target + '/pictures?width=1&height=1',
    Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=', 'base64'))).picture.id;
  const art = await picture(path, member), shot = await picture(path, member);
  await api(host, 'POST', lib, { ...pair, screenshot: shot }, 400);
  await api(member, 'POST', other + '/combos', { ...pair, screenshot: shot }, 400);
  await api(member, 'POST', lib, { ...pair, color: 'x' }, 400);
  await api(member, 'POST', lib, { ...pair, price: -1 }, 400);
  await api(member, 'POST', lib, { ...pair, gloveArt: art, knifeArt: art }, 400);
  const { id } = await api(member, 'POST', lib, { ...pair, gloveArt: art, screenshot: shot });
  await api(host, "GET", "/pictures/" + art);
  await grant(boss, false);
  await api(host, "GET", "/pictures/" + art, undefined, 404);
  await grant(boss, true);
  await api(member, 'POST', lib, { ...pair, glove: 'lime   LIGHT' }, 409);
  await api(member, 'POST', lib, { ...pair, knife: 'Wrapped', screenshot: shot }, 400);
  const second = await api(host, 'POST', lib, { ...pair, knife: 'Wrapped', price: 0 });
  await api(host, 'POST', lib, { ...pair, glove: 'Full Combo', price: null });
  await api(member, 'PUT', lib + '/' + second.id, pair, 403);
  await api(member, 'DELETE', lib + '/' + second.id, undefined, 403);
  const all = await api(member, 'GET', lib + '?sort=low');
  assert.equal(all.count, 3);
  assert.equal(all.entries[0].gloveArt.id, art);
  assert.equal(all.entries[1].screenshot.id, shot);
  assert.equal((await api(host, 'GET', lib + '?pairs=1')).count, 4);
  await api(member, 'PUT', lib + '/' + id + '/favorite', { saved: true });
  assert.equal((await api(member, 'GET', lib + '?saved=1')).count, 1);
  assert.equal((await api(host, 'GET', lib + '?saved=1')).count, 0);
  const filter = { name: 'Flames', color: '#aabbcc', field: 'knife', value: 'Hot Rod' };
  await api(member, 'POST', lib + '/sections', filter, 403);
  const section = await api(host, 'POST', lib + '/sections', filter);
  assert.equal((await api(member, 'GET', lib + '?section=' + section.id)).count, 2);
  for (const target of [section.id, id]) {
    const url = '/combos/threads/' + target;
    await api(host, 'POST', other + url, { body: 'wrong channel' }, 404);
    await api(member, 'POST', path + url, { body: 'hello' });
    assert.equal((await api(host, 'GET', path + url)).replies[0].body, 'hello');
  }
  await api(member, 'PUT', lib + '/' + id, { ...pair, screenshot: null, price: 999 });
  assert.equal((await api(host, 'GET', lib + '?shots=1')).count, 0);
  await api(host, 'DELETE', lib + '/' + id);
  assert.ok(db.prepare('SELECT id FROM pictures WHERE id=?').get(art));
  await api(host, 'DELETE', path);
  for (const table of ['combo_sections','combo_replies','combo_favorites','combo_items','combos','pictures']) {
    assert.equal(db.prepare('SELECT COUNT(*) AS n FROM ' + table).get().n, 0);
  }
});

test('all pairs pages over 201 × 201 without storing empty combinations', async t => {
  const { db, api, boss, host, grant, create } = await setup(t);
  await grant(boss, true);
  const channel = (await create(host)).channel.id;
  const path = '/channels/' + channel + '/combos';
  await api(host, 'POST', path, pair);
  const insert = db.prepare('INSERT INTO combo_items(id,channel_id,model,skin,lookup) VALUES(?,?,?,?,?)');
  for (let i = 0; i < 200; i++) {
    insert.run('g' + i, channel, '', 'Gloves ' + i, 'g' + i);
    insert.run('k' + i, channel, 'Knife', 'Kyanite ' + i, 'k' + i);
  }
  const first = await api(host, 'GET', path + '?pairs=1');
  assert.equal(first.count, 40401);
  assert.equal(first.entries.length, 24);
  assert.ok(first.entries[0].id);
  assert.equal(first.entries[1].id, null);
  const last = await api(host, 'GET', path + '?pairs=1&offset=40392');
  assert.equal(last.entries.length, 9);
  assert.ok(last.entries.every(r => r.id === null && r.knife !== 'Hot Rod'));
  const one = await api(host, 'GET', path + '?pairs=1&q=remix');
  assert.equal(one.count, 201);
  assert.equal(one.entries.length, 24);
  assert.equal((await api(host, 'GET', path + '?pairs=1&q=lime&offset=192')).entries.length, 9);
  assert.equal((await api(host, 'GET', path + '?pairs=1&color=%2387ac02')).count, 1);
  assert.equal((await api(host, 'GET', path + '/items?field=knife&q=hot')).items[0].model, 'Remix');
  assert.equal(db.prepare('SELECT COUNT(*) n FROM combos').get().n, 1);
});
