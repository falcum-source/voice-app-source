import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../app.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';
import { createSpamGuard, sameWords, SPAM, SPAM_MUTES } from '../spam-guard.mjs';

function guard() {
  let t = 1e12;
  const g = createSpamGuard({ now: () => t });
  return { g, wait: ms => { t += ms; }, say: (words, channel = 'a', options) => g.sending('s', 'u', channel, words, options) };
}

test('copies of the same words are caught, also with a counter, and mutes get longer', () => {
  assert.equal(sameWords('Join NOW!! 17'), sameWords('join now 18'));
  const { say, wait } = guard();
  for (const minutes of [...SPAM_MUTES, SPAM_MUTES.at(-1)]) {
    for (let i = 1; i < SPAM.copies; i++) { assert.equal(say(`Buy cheap skins here ${i}`), 0); wait(3000); }
    assert.equal(say('BUY cheap skins here!'), minutes);
    wait(11 * 60e3);
  }
  wait(8 * 864e5); // a week later it starts over
  for (let i = 1; i < SPAM.copies; i++) say('Buy cheap skins here');
  assert.equal(say('Buy cheap skins here'), SPAM_MUTES[0]);
});

test('the same words over several channels are caught sooner', () => {
  const { say } = guard();
  assert.deepEqual(['a', 'b', 'c', 'd'].map(c => say('everyone look at this', c)), [0, 0, 0, SPAM_MUTES[0]]);
});

test('different words without a break are caught, sooner for a new account', () => {
  for (const [isNew, most] of [[false, SPAM.sustained], [true, SPAM.sustainedNew]]) {
    const { say, wait } = guard();
    let sent = 0;
    while (!say('x'.repeat(8) + 'abcdefghij'[sent % 10] + 'klmnopqrst'[Math.floor(sent / 10) % 10] + 'uvwxyz'[Math.floor(sent / 100)], 'a', { isNew })) {
      sent++;
      wait(3000);
    }
    assert.equal(sent, most);
  }
});

test('lively people are left alone', () => {
  const { say, wait, g } = guard();
  // Two hours of a message every 6 seconds, with "gg" and laughter among them, and sometimes too quick.
  for (let i = 0; i < 1200; i++) {
    const words = i % 4 === 0 ? 'gg' : i % 7 === 0 ? '😂😂' : `that was round ${'abcdefghijklm'[i % 13]} of ${'nopqrstuvwx'[i % 11]}`;
    assert.equal(say(words, 'ab'[i % 2]), 0, `${i}: ${words}`);
    if (i % 5 === 0) assert.equal(g.refused('s', 'u'), 0);
    wait(6000);
  }
  // Pictures without words aren't copies of each other.
  for (let i = 0; i < 15; i++) assert.equal(say(''), 0);
});

async function site(t) {
  const db = openDatabase(':memory:');
  const server = createApp({ db, liveKit: liveKit({}), attemptsPerMinute: 1000 }).listen(0, '127.0.0.1');
  await new Promise(resolve => server.once('listening', resolve));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const call = async (method, path, token, body) => {
    const response = await fetch(`http://127.0.0.1:${server.address().port}/api/${path}`, {
      method, headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
      ...(body && { body: JSON.stringify(body) }) });
    return { status: response.status, body: await response.json().catch(() => ({})) };
  };
  const signup = async username => (await call('POST', 'signup', null, { username, email: username + '@example.com', password: 'password123' })).body;
  const owner = await signup('guardowner'), script = await signup('guardscript'), other = await signup('guardother');
  const group = (await call('POST', 'groups', owner.token, { name: 'Busy place' })).body.group;
  const channel = group.channels[0].id;
  for (const who of [script, other]) assert.equal((await call('POST', 'groups/join', who.token, { code: group.inviteCode })).status, 200);
  return { db, call, owner, script, other, group, channel };
}

test('a script that waits out every limit is muted in that server; others, the owner and other servers are not', async t => {
  const { db, call, owner, script, other, group, channel } = await site(t);
  const say = (who, text, id = channel) => call('POST', `channels/${id}/messages`, who.token, { text });
  const answers = [];
  for (let i = 0; i < 8; i++) {
    answers.push(await say(script, `free stuff at my place ${i}`));
    db.prepare('UPDATE messages SET created_at = created_at - 11000').run(); // it waits, as the limits ask
  }
  assert.deepEqual(answers.map(a => a.status), [200, 200, 200, 200, 200, 403, 403, 403]);
  assert.match(answers[5].body.error, /muted for 10 minutes/);
  assert.equal(db.prepare("SELECT COUNT(*) AS n FROM messages WHERE text LIKE 'free stuff%'").get().n, 5);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM mutes WHERE group_id = ?').get(group.id).n, 1);
  assert.equal((await say(other, 'hello there')).status, 200);
  for (let i = 0; i < 8; i++) {
    assert.equal((await say(owner, 'the rules are pinned above')).status, 200);
    db.prepare('UPDATE messages SET created_at = created_at - 11000').run();
  }
  const own = (await call('POST', 'groups', script.token, { name: 'Elsewhere' })).body.group;
  assert.equal((await say(script, 'hi', own.channels[0].id)).status, 200);
});

test('a script that keeps knocking after "Too many messages" is muted', async t => {
  const { call, script, channel, db } = await site(t);
  const statuses = [];
  for (let i = 0; i < 40 && statuses.at(-1) !== 403; i++) {
    statuses.push((await call('POST', `channels/${channel}/messages`, script.token, { text: 'abcdefghijklmnopqrstuvwxyz'.slice(i % 20, 20) + 'word' })).status);
    if (i === 18) await new Promise(resolve => setTimeout(resolve, 10100)); // the limit on all requests is its own
  }
  assert.equal(statuses.filter(s => s === 200).length, 12); // six in each ten seconds
  assert.equal(statuses.at(-1), 403);
  assert.equal(db.prepare('SELECT COUNT(*) AS n FROM mutes').get().n, 1);
});

test('tickets and their replies have limits of their own', async t => {
  const { call, owner, script, group } = await site(t);
  const made = await call('POST', `groups/${group.id}/channels`, owner.token, { name: 'help', kind: 'tickets' });
  assert.equal(made.status, 200, made.body.error);
  const id = made.body.channel.id;
  const words = ['apple', 'bridge', 'candle', 'dragon', 'engine', 'forest', 'garden', 'hammer', 'island', 'jungle', 'kettle', 'ladder'];
  const tickets = [];
  for (const w of words) tickets.push(await call('POST', `channels/${id}/tickets`, script.token, { kind: 'bug', title: `The ${w} is broken`, body: `My ${w} fell over` }));
  assert.deepEqual(tickets.map(x => x.status), [...Array(10).fill(200), 429, 429]);
});
