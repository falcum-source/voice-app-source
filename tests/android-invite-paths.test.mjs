// The addresses that open the Android app (tools/android-invite-paths.mjs).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { RESERVED_PATHS } from '../server/app-links.mjs';
import { invitePaths, withInvitePaths } from '../tools/android-invite-paths.mjs';

// Android's pattern has to match the whole path; the parts used here mean the same in a regular expression.
const opens = path => invitePaths().some(pattern => new RegExp(`^${pattern}$`).test(path));

test('the manifest has the current paths', () => {
  const manifest = readFileSync(new URL('../app/android/app/src/main/AndroidManifest.xml', import.meta.url), 'utf8');
  assert.equal(withInvitePaths(manifest), manifest, 'run node tools/android-invite-paths.mjs');
});

test('short invite links open the app, the site’s pages stay in the browser', () => {
  for (const page of RESERVED_PATHS) {
    assert.equal(opens(`/${page}`), false, page);
    // Everything around a page's name is a code.
    for (const code of [`${page}s`, `${page}1`, `x${page}`, page.slice(0, -1), page.slice(0, -1) + '7']) {
      if (code.length >= 3) assert.equal(opens(`/${code}`), !RESERVED_PATHS.has(code), code);
    }
  }
  for (const code of ['ABCD2345', 'COM', 'com', 'myserver', 'a1b', '123', 'zzz']) assert.equal(opens(`/${code}`), true, code);
  for (const path of ['/', '/ab', '/s', '/site.css', '/spotify-auth', '/downloads/x', '/api/me']) assert.equal(opens(path), false, path);
});
