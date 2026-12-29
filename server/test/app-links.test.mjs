// The files that let invite and friend links open the apps: Android's assetlinks.json and the iPhone's
// apple-app-site-association.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createApp } from '../app.mjs';
import { fingerprintOf, IOS_SHORT_LINKS_BUILD, RESERVED_PATHS } from '../app-links.mjs';
import { openDatabase } from '../db.mjs';
import { liveKit } from '../livekit.mjs';

const servers = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });

async function start(options = {}) {
  const server = createApp({ db: openDatabase(':memory:'), liveKit: liveKit({}), ...options }).listen(0);
  await new Promise(resolve => server.once('listening', resolve));
  servers.push(server);
  return `http://127.0.0.1:${server.address().port}`;
}

const CERT = 'ab:CD:ef:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:ab:cd:ef:01:23:45:67:89:ab:cd:ef:01:23:45:67:89';
const CERT_UPPER = CERT.toUpperCase();

test('fingerprints are written the way Android wants them', () => {
  assert.equal(fingerprintOf(CERT), CERT_UPPER);
  assert.equal(fingerprintOf(CERT.replace(/:/g, '').toLowerCase()), CERT_UPPER);
  assert.equal(fingerprintOf('not a fingerprint'), null);
  assert.equal(fingerprintOf(''), null);
});

test('assetlinks.json lists both Android apps with the signing key', async () => {
  const base = await start({ androidCerts: [CERT, 'junk'] });
  const response = await fetch(`${base}/.well-known/assetlinks.json`);
  assert.equal(response.status, 200);
  assert.match(response.headers.get('content-type'), /application\/json/);
  const body = await response.json();
  assert.deepEqual(body.map(e => e.target.package_name), ['com.destinovacall.app', 'com.destinovacall.app.test', 'com.falcum.destinova', 'com.falcum.destinova.test']);
  for (const entry of body) {
    assert.deepEqual(entry.relation, ['delegate_permission/common.handle_all_urls']);
    assert.equal(entry.target.namespace, 'android_app');
    assert.deepEqual(entry.target.sha256_cert_fingerprints, [CERT_UPPER]);
  }
});

test('assetlinks.json is empty without a key, and reads the one the Android build left next to the APK', async () => {
  assert.deepEqual(await (await fetch(`${await start()}/.well-known/assetlinks.json`)).json(), []);

  const webDir = mkdtempSync(join(tmpdir(), 'destinova-web-'));
  try {
    mkdirSync(join(webDir, 'downloads'));
    writeFileSync(join(webDir, 'index.html'), '<html></html>');
    const base = await start({ webDir });
    assert.deepEqual(await (await fetch(`${base}/.well-known/assetlinks.json`)).json(), []);
    // Written by a new app build while the server runs: picked up at once.
    writeFileSync(join(webDir, 'downloads', 'android-cert-sha256.txt'), CERT.replace(/:/g, '') + '\n');
    const body = await (await fetch(`${base}/.well-known/assetlinks.json`)).json();
    assert.equal(body.length, 4);
    assert.deepEqual(body[0].target.sha256_cert_fingerprints, [CERT_UPPER]);
  } finally {
    rmSync(webDir, { recursive: true, force: true });
  }
});

test('apple-app-site-association names the iPhone app and its invite and friend links', async () => {
  const base = await start({ appleTeamId: 'a1b2c3d4e5' });
  for (const path of ['/.well-known/apple-app-site-association', '/apple-app-site-association']) {
    const response = await fetch(base + path, { redirect: 'manual' });
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type'), /application\/json/);
    const { applinks } = await response.json();
    assert.deepEqual(applinks.apps, []);
    assert.equal(applinks.details.length, 1);
    const [details] = applinks.details;
    assert.equal(details.appID, 'A1B2C3D4E5.com.destinovacall.app');
    assert.deepEqual(details.appIDs, ['A1B2C3D4E5.com.destinovacall.app']);
    assert.deepEqual(details.paths, ['/invite/*', '/add/*']);
    assert.deepEqual(details.components, [{ '/': '/invite/*' }, { '/': '/add/*' }]);
  }
});

test('short links open the iPhone app only once a build that knows them is out for everyone', async () => {
  const components = async notes => {
    const base = await start({ appleTeamId: 'A1B2C3D4E5', updateNotes: () => [{ id: 'i', version: '1', text: 'x', platform: 'ios', ...notes }] });
    return (await (await fetch(`${base}/.well-known/apple-app-site-association`)).json()).applinks.details[0].components;
  };
  const old = [{ '/': '/invite/*' }, { '/': '/add/*' }];
  assert.deepEqual(await components({ build: IOS_SHORT_LINKS_BUILD - 1 }), old);
  assert.deepEqual(await components({ build: IOS_SHORT_LINKS_BUILD, held: true }), old);
  const now = await components({ build: IOS_SHORT_LINKS_BUILD });
  assert.deepEqual(now.slice(0, 2), old);
  // As iPhones read them: the first that matches the address decides.
  const opens = path => {
    const hit = now.find(c => new RegExp('^' + c['/'].replace(/[.]/g, '\\.').replace(/[*]/g, '.*').replace(/[?]/g, '.') + '$',
      c.caseSensitive === false ? 'i' : '').test(path));
    return Boolean(hit && !hit.exclude);
  };
  for (const path of ['/invite/ABC', '/add/ABCD', '/ABCD2345', '/myserver', '/com', '/shops']) assert.equal(opens(path), true, path);
  for (const path of ['/', '/ab', '/shop', '/Shop', '/site.css', '/spotify-auth', '/downloads/x', ...[...RESERVED_PATHS].map(p => `/${p}`)])
    assert.equal(opens(path), false, path);
});

test('apple-app-site-association has no app without a valid team ID', async () => {
  for (const appleTeamId of [null, 'nope']) {
    const base = await start({ appleTeamId });
    const { applinks } = await (await fetch(`${base}/.well-known/apple-app-site-association`)).json();
    assert.deepEqual(applinks.details, []);
  }
});

test('the apps and the server agree on which addresses are pages, not short invite links', () => {
  const dart = readFileSync(new URL('../../app/lib/incoming_links.dart', import.meta.url), 'utf8');
  const list = /const reservedPaths = \{([^}]*)\}/.exec(dart)[1];
  assert.deepEqual([...list.matchAll(/'([^']+)'/g)].map(m => m[1]), [...RESERVED_PATHS]);
});
