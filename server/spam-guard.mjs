// Stops scripts that fill a server's channels while staying just inside the message limits (chat.mjs checkSendRate):
// those make everyone wait, but never end it. Someone who repeats the same words over and over, writes without a
// break for ten minutes, or keeps sending after being told to wait is muted in that server, longer each time.
// Kept in memory: only hashes of the words and times, for ten minutes, and how often someone was muted for a week.
import { createHash } from 'node:crypto';

const MINUTE = 60e3;
const TEN_MINUTES = 10 * MINUTE;
const WEEK = 7 * 864e5;
/** Minutes of each mute: the first, the second within a week, and every one after. */
export const SPAM_MUTES = [10, 60, 24 * 60];
export const SPAM = {
  copies: 6, // the same words within a minute
  spreadCopies: 4, // the same words within a minute, in three channels or more
  shortCopies: 12, // the same few letters ("gg", "W") within a minute: people do that together
  sustained: 150, // messages in ten minutes (the limits allow 400)
  sustainedNew: 80, // the same, for an account of less than a day old
  refused: 20, // tries within a minute after "Too many messages": apps and people wait
};

/** The words as a script's copies have them in common: no capitals, numbers, spaces or signs (emoji stay). */
export function sameWords(words) {
  const plain = String(words ?? '').normalize('NFKC').toLowerCase().replace(/[\p{N}\p{P}\p{Z}\p{C}]+/gu, '');
  return plain || String(words ?? '').trim();
}

export function createSpamGuard({ now }) {
  const people = new Map(); // group:user → { sends: [{ at, channel, words }], refused: [at], strikes: [at] }
  let sweepAt = 0;
  function of(groupId, userId) {
    const at = now();
    if (at >= sweepAt) {
      sweepAt = at + TEN_MINUTES;
      for (const [key, p] of people) {
        p.strikes = p.strikes.filter(s => s > at - WEEK);
        if (!p.strikes.length && !(p.sends.at(-1)?.at > at - TEN_MINUTES) && !(p.refused.at(-1) > at - MINUTE)) people.delete(key);
      }
    }
    const key = groupId + ':' + userId;
    let p = people.get(key);
    if (!p) people.set(key, p = { sends: [], refused: [], strikes: [] });
    return p;
  }
  // Muted: starts counting afresh, and says for how many minutes.
  function strike(p) {
    const at = now();
    p.strikes = [...p.strikes.filter(s => s > at - WEEK), at];
    p.sends = [];
    p.refused = [];
    return SPAM_MUTES[Math.min(p.strikes.length, SPAM_MUTES.length) - 1];
  }
  return {
    /// Someone is about to send [words]: minutes to mute them for, or 0.
    sending(groupId, userId, channelId, words, { isNew = false } = {}) {
      const p = of(groupId, userId), at = now(), same = sameWords(words);
      p.sends = p.sends.filter(s => s.at > at - TEN_MINUTES);
      const hash = same && createHash('sha256').update(same).digest('base64url');
      p.sends.push({ at, channel: channelId, words: hash });
      if (p.sends.length > (isNew ? SPAM.sustainedNew : SPAM.sustained)) return strike(p);
      if (!hash) return 0; // only a picture
      const copies = p.sends.filter(s => s.words === hash && s.at > at - MINUTE);
      const short = [...same].length < 8;
      if (copies.length >= (short ? SPAM.shortCopies : SPAM.copies)
        || (!short && copies.length >= SPAM.spreadCopies && new Set(copies.map(s => s.channel)).size >= 3)) return strike(p);
      return 0;
    },
    /// Someone was told to wait ("Too many messages"): minutes to mute them for, or 0.
    refused(groupId, userId) {
      const p = of(groupId, userId), at = now();
      p.refused = [...p.refused.filter(r => r > at - MINUTE), at];
      return p.refused.length >= SPAM.refused ? strike(p) : 0;
    },
  };
}
