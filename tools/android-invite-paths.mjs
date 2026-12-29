// Writes the addresses of short invite links (…/CODE) into the Android manifest: every address of 3 or more small
// letters and digits, or of capitals and digits, except the site's own pages (RESERVED_PATHS in server/app-links.mjs).
// Android can't leave addresses out of an intent filter, so this spells out what is left: for each beginning of a
// page's name, the ones that go on differently. Run it after changing that list:
//   node tools/android-invite-paths.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { RESERVED_PATHS } from '../server/app-links.mjs';

const LETTERS = 'abcdefghijklmnopqrstuvwxyz0123456789';
const MANIFEST = new URL('../app/android/app/src/main/AndroidManifest.xml', import.meta.url);
const START = '<!-- short links: tools/android-invite-paths.mjs -->\n';
const END = '                <!-- end of short links -->';

// "acdef9" as a set: "[ac-f9]".
function setOf(letters) {
  const runs = [];
  for (const letter of letters) {
    const run = runs.at(-1);
    if (run && letter.charCodeAt(0) === run.at(-1).charCodeAt(0) + 1) run.push(letter); else runs.push([letter]);
  }
  return `[${runs.map(run => run.length > 2 ? `${run[0]}-${run.at(-1)}` : run.join('')).join('')}]`;
}

/** The Android path patterns (android:pathAdvancedPattern) that together match every short link and no page. */
export function invitePaths(reserved = RESERVED_PATHS) {
  const words = [...reserved];
  const beginnings = new Set(words.flatMap(word => [...word].map((_letter, i) => word.slice(0, i)).concat(word)));
  const paths = ['/[A-Z0-9]{3,32}'];
  for (const start of [...beginnings].sort()) {
    if (start.length >= 3 && !reserved.has(start)) paths.push(`/${start}`);
    const others = [...LETTERS].filter(letter => !beginnings.has(start + letter));
    paths.push(`/${start}${setOf(others)}[a-z0-9]${start.length < 2 ? `{${2 - start.length},31}` : '*'}`);
  }
  return paths;
}

export function withInvitePaths(manifest) {
  const from = manifest.indexOf(START), to = manifest.indexOf(END);
  if (from < 0 || to < 0) throw new Error('The short links’ place is missing in AndroidManifest.xml.');
  return manifest.slice(0, from + START.length)
    + invitePaths().map(path => `                <data android:pathAdvancedPattern="${path}" />\n`).join('') + manifest.slice(to);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  writeFileSync(MANIFEST, withInvitePaths(readFileSync(MANIFEST, 'utf8')));
}
