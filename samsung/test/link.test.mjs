// Link (app/js/player/link.js): what a phone may ask for, and what the TV answers.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const src = readFileSync(new URL('../app/js/player/link.js', import.meta.url), 'utf8');
const ctx = { btoa };
vm.runInNewContext(src + '\nthis.Link = Link;', ctx);
const plain = (o) => JSON.parse(JSON.stringify(o));
const parse = (d) => plain(ctx.Link.parse(d));

test('a play command needs a video id; a bad start becomes 0', () => {
  const c = { cmd: 'play', id: 'aqz-KE-bpKQ', start: 60, token: 'a1', title: 'T', channel: 'C' };
  assert.deepEqual(parse(c), c);
  assert.equal(parse({ ...c, start: -5 }).start, 0);
  assert.equal(parse({ cmd: 'play', id: 'x"><img>' }), null);
  assert.equal(parse({ cmd: 'play' }), null);
});

test('only known commands, keys and sane numbers get through', () => {
  assert.deepEqual(parse({ cmd: 'key', key: 'ok' }), { cmd: 'key', key: 'ENTER' });
  assert.equal(parse({ cmd: 'key', key: 'constructor' }), null);
  assert.equal(parse({ cmd: 'eval', code: '1' }), null);
  assert.equal(parse({ cmd: 'seek', t: 'NaN' }), null);
  assert.equal(parse({ cmd: 'volume', volume: 40 }), null);
  assert.equal(parse(null), null);
});

test('the status follows the player', () => {
  const video = { currentTime: 12, duration: 100, paused: false, ended: false, readyState: 4 };
  const state = { item: { id: 'aqz-KE-bpKQ', title: 'T' }, loaded: true };
  const of = (s, v) => ctx.Link.status(s && { ...state, ...s }, { ...video, ...v });
  assert.equal(of(null).state, 'idle');
  assert.equal(of({}).state, 'playing');
  assert.equal(of({}).t, 12);
  assert.equal(of({}, { paused: true }).state, 'paused');
  assert.equal(of({}, { readyState: 1 }).state, 'loading');
  assert.equal(of({ loaded: false, start: 60 }).state, 'loading');
  assert.equal(of({ failed: true }).state, 'error');
  assert.equal(of({ handedOver: true }, { ended: true, paused: true }).state, 'ended');
  assert.equal(of({ handedOver: true }).state, 'playing');
  assert.equal('d' in of({}, { duration: Infinity }), false);
});
