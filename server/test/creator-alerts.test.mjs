import { test } from 'node:test';
import assert from 'node:assert/strict';
import { setTimeout as wait } from 'node:timers/promises';
import { mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const event = (message, enabled = true) => ({ enabled, message });
const youtube = () => ({ platform: 'youtube', source: 'https://www.youtube.com/@Cool/shorts',
  events: { live: event('{channel} on {platform} {title} {url}'), videos: event('New {title} {url}'), shorts: event('Short {url}') } });
const twitch = () => ({ platform: 'twitch', source: 'https://twitch.tv/Speedy', events: { live: event('Watch {channel} {url}') } });
const upload = id => ({ id, title: id, url: 'https://www.youtube.com/watch?v=' + id });

async function setup(t, dir = ':memory:') {
  const db = openDatabase(dir);
  const sites = { twitch: { live: false }, youtube: { live: false }, videos: [upload('old')], shorts: [] };
  const calls = [];
  const liveChannels = {
    check: async (platform, source) => { calls.push([platform, source]); return sites[platform]; },
    uploads: async (source, kind) => { calls.push([kind, source]); return sites[kind]; },
  };
  const options = { liveKit: liveKit({}), attemptsPerMinute: 1000, liveChannels, liveTickMs: 10, liveCheckMs: 600000,
    mail: { ready: false, trustTestOwners: true }, adminEmails: dir === ':memory:' ? ['boss@example.com'] : [] };
  const server = createApp({ ...options, db }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); db.close(); });
  let owner;
  async function api(method, path, body, token = owner?.token, status = 200) {
    const response = await fetch('http://127.0.0.1:' + server.address().port + '/api/' + path, { method,
      headers: { 'content-type': 'application/json', authorization: 'Bearer ' + token },
      ...(body && { body: JSON.stringify(body) }) });
    const data = await response.json();
    assert.equal(response.status, status, method + ' ' + path + ' ' + data.error);
    return data;
  }
  const signup = username => api('POST', 'signup', { username, email: username + '@example.com', password: 'aLongPassword123', acceptedTerms: true });
  owner = await signup('boss');
  const member = await signup('member');
  const { group } = await api('POST', 'groups', { name: 'Streamers' });
  await api('POST', 'groups/join', { code: group.inviteCode }, member.token);
  const channel = group.channels[0].id;
  const path = 'channels/' + channel + '/creator-alerts';
  const messages = async token => (await api('GET', 'channels/' + channel + '/messages', null, token)).messages;
  const poll = async () => {
    db.exec('UPDATE creator_alerts SET due=0 WHERE due IS NOT NULL');
    for (let i = 0; i < 200; i++) {
      if (!db.prepare('SELECT 1 FROM creator_alerts WHERE due=0').get()) return;
      await wait(10);
    }
    assert.fail('poll did not finish');
  };
  return { owner, member, group, channel, path, api, messages, sites, calls, poll, db, options };
}

test('only the enabled server owner can configure alerts, scoped to normal and announcement channels', async t => {
  const { api, group, member, path, poll, sites, messages } = await setup(t);
  const own = (await api('POST', 'groups', { name: 'Other' }, member.token)).group;
  await api('GET', 'channels/' + own.channels[0].id + '/creator-alerts', null, member.token, 403);
  const { group: updated } = await api('POST', 'groups/' + group.id + '/roles', { name: 'Manager', permissions: ['manage_channels'] });
  const roleIds = [updated.roles.find(r => r.name === 'Manager').id];
  await api('PUT', 'groups/' + group.id + '/members/' + member.user.id + '/roles', { roleIds });
  await api('POST', 'admin/features/creator-alerts/people', { name: member.user.username });
  await api('GET', path, null, member.token, 403);
  await api('POST', path, youtube(), member.token, 403);
  const make = async kind => (await api('POST', 'groups/' + group.id + '/channels', { name: kind, kind })).channel.id;
  await api('POST', 'channels/' + await make('tickets') + '/creator-alerts', twitch(), undefined, 400);
  const announcement = 'channels/' + await make('announcement') + '/creator-alerts';
  const { alerts: [alert] } = await api('POST', announcement, twitch());
  assert.equal(alert.source, 'speedy');
  await api('PUT', path + '/' + alert.id, twitch(), undefined, 404);
  await api('DELETE', announcement + '/' + alert.id, null, member.token, 403);
  await api('POST', announcement, { ...twitch(), source: 'SPEEDY' }, undefined, 409);
  await api('POST', path, { ...youtube(), source: 'https://example.com/@fake' }, undefined, 400);
  await api('POST', path, { ...youtube(), source: 'https://www.youtube.com/watch?v=123' }, undefined, 400);
  await api('POST', path, { ...twitch(), events: youtube().events }, undefined, 422);
  await api('POST', path, { ...twitch(), events: { live: event('  ') } }, undefined, 422);
  await api('POST', path, twitch());
  await poll();
  await api('PUT', 'admin/features/creator-alerts', { state: 'off' });
  sites.twitch = { live: true, url: 'https://www.twitch.tv/speedy' };
  await poll();
  assert.deepEqual(await messages(), []);
});

test('YouTube live, videos and Shorts use separate templates and ordinary editable owner messages without replays', async t => {
  const { api, owner, member, path, messages, sites, poll, db } = await setup(t);
  const { alerts: [alert] } = await api('POST', path, youtube());
  assert.equal(alert.source, '@Cool');
  await poll();
  assert.deepEqual(await messages(), []);
  sites.youtube = { live: true, url: 'https://www.youtube.com/watch?v=12345678901', title: 'Hi @everyone' };
  sites.videos = [upload('second'), upload('first'), upload('old')];
  sites.shorts = [{ id: 'one', url: 'https://www.youtube.com/shorts/12345678901' }];
  await poll();
  const posts = await messages();
  assert.deepEqual(posts.map(m => m.text), [
    'Cool on YouTube Hi ＠everyone ' + sites.youtube.url,
    'New first ' + upload('first').url, 'New second ' + upload('second').url, 'Short ' + sites.shorts[0].url,
  ]);
  assert.ok(posts.every(m => m.mine && !m.kind && m.userId === owner.user.id));
  assert.ok((await messages(member.token)).every(m => !m.mine && !m.pingedMe));
  assert.equal(db.prepare('SELECT count(*) AS n FROM channel_reads WHERE user_id=? AND seq>0').get(owner.user.id).n, 0);
  const first = 'messages/' + posts[0].id;
  await api('PATCH', first, { text: 'Oops' }, member.token, 403);
  await api('PATCH', first, { text: 'Edited' });
  await api('DELETE', 'messages/' + posts[1].id);
  sites.videos = null;
  await poll();
  assert.equal((await api('GET', path)).alerts[0].problem, 'unavailable');
  sites.videos = [upload('second'), upload('first'), upload('old')];
  sites.youtube.title = 'New title';
  await poll();
  const after = await messages();
  assert.equal(after.length, 3);
  assert.equal(after[0].text, 'Edited');
  assert.ok(after.every(m => m.id !== posts[1].id));
  sites.youtube.url = 'https://www.youtube.com/watch?v=12345678902';
  await poll();
  assert.equal((await messages()).length, 4);
});

test('disabled events stay quiet, re-enabling skips the backlog and edits preserve the other cursors', async t => {
  const { api, path, messages, sites, calls, poll } = await setup(t);
  const config = youtube();
  config.events.videos.enabled = false;
  const { alerts: [alert] } = await api('POST', path, config);
  await poll();
  assert.ok(!calls.some(([kind]) => kind === 'videos'));
  sites.videos = [upload('skipped')];
  sites.shorts = [upload('first')];
  config.events.shorts.message = 'See {title}';
  config.events.live.enabled = false;
  config.events.videos.enabled = true;
  await api('PUT', path + '/' + alert.id, config);
  await poll();
  assert.deepEqual((await messages()).map(m => m.text), ['See first']);
  sites.youtube = { live: true, url: 'https://www.youtube.com/watch?v=12345678901' };
  sites.videos.unshift(upload('new'));
  await poll();
  assert.equal((await messages()).length, 2);
  config.events.shorts.enabled = config.events.videos.enabled = false;
  await api('PUT', path + '/' + alert.id, config);
  calls.length = 0;
  await poll();
  assert.equal(calls.length, 0);
  assert.deepEqual((await api('GET', path)).alerts[0].events, config.events);
  assert.deepEqual((await api('DELETE', path + '/' + alert.id)).alerts, []);
});

test('Twitch announcements survive unknown status, repeat only for a new session and stop on removal during a check', async t => {
  const { api, path, messages, sites, poll, calls, db } = await setup(t);
  const { alerts: [alert] } = await api('POST', path, twitch());
  await poll();
  const live = { live: true, url: 'https://www.twitch.tv/speedy', since: 123 };
  sites.twitch = live;
  await poll();
  sites.twitch = null;
  await poll();
  sites.twitch = live;
  await poll();
  assert.deepEqual((await messages()).map(m => m.text), ['Watch speedy ' + live.url]);
  sites.twitch = { ...live, since: 456 };
  await poll();
  assert.equal((await messages()).length, 2);
  const deferred = Promise.withResolvers();
  sites.twitch = deferred.promise;
  calls.length = 0;
  db.exec('UPDATE creator_alerts SET due=0');
  for (let i = 0; i < 200 && calls.length === 0; i++) await wait(10);
  assert.deepEqual(calls, [['twitch', 'speedy']]);
  await api('DELETE', path + '/' + alert.id);
  deferred.resolve({ ...live, since: 789 });
  await wait(30);
  assert.equal((await messages()).length, 2);
});

test('two servers sharing a database post only once while the owner is signed out, including the intended ping', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'alerts-'));
  const { api, owner, member, path, sites, messages, calls, poll, db, options } = await setup(t, dir);
  db.prepare('INSERT INTO feature_flag_people(key,user_id) VALUES (?,?)').run('creator-alerts', owner.user.id);
  const config = twitch();
  config.events.live.message = '@everyone watch {channel} {url}';
  await api('POST', path, config);
  await poll();
  await api('POST', 'logout');
  const second = openDatabase(dir);
  createApp({ ...options, db: second });
  t.after(() => {
    second.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const held = Promise.withResolvers();
  sites.twitch = held.promise;
  calls.length = 0;
  db.exec('UPDATE creator_alerts SET due=0');
  for (let i = 0; i < 200 && calls.length < 2; i++) await wait(10);
  assert.equal(calls.length, 2);
  held.resolve({ live: true, url: 'https://www.twitch.tv/speedy' });
  await wait(30);
  const posts = await messages(member.token);
  assert.equal(posts.length, 1);
  assert.equal(posts[0].userId, owner.user.id);
  assert.equal(posts[0].pingedMe, true);
});

test('burst limits defer extra uploads, and deleting the channel removes the subscription', async t => {
  const { api, group, sites, poll, db } = await setup(t);
  const { channel } = await api('POST', 'groups/' + group.id + '/channels', { name: 'announcements', kind: 'announcement' });
  const destination = 'channels/' + channel.id;
  await api('POST', destination + '/creator-alerts', youtube());
  await poll();
  sites.videos.unshift(...Array.from({ length: 8 }, (_, i) => upload('post-' + i)));
  await poll();
  const posts = async () => (await api('GET', destination + '/messages')).messages;
  assert.equal((await posts()).length, 6);
  db.prepare('UPDATE messages SET created_at=created_at-61000 WHERE channel_id=?').run(channel.id);
  await poll();
  assert.equal(new Set((await posts()).map(m => m.text)).size, 8);
  assert.equal((await posts()).length, 8);
  await api('DELETE', destination);
  assert.equal(db.prepare('SELECT count(*) AS n FROM creator_alerts').get().n, 0);
});
