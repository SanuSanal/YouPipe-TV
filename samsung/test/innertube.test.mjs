// InnerTube's 403 recovery (app/js/yt/innertube.js) and Net's errors, with a fake fetch.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const read = (f) => readFileSync(new URL('../app/js/' + f, import.meta.url), 'utf8');

function app(reply) {
  const store = { visitorData: 'old' };
  const sent = [];
  const ctx = {
    Store: { get: (k, d) => store[k] ?? d, set: (k, v) => (store[k] = v) },
    Settings: { get: () => ({ hl: 'en', gl: 'US' }) },
    Log: { add() {} },
    Parse: { search: (r) => r, nav: () => null, bestImage: () => null, thumbOf: () => '' },
    Storyboard: { parse: () => null },
    location: { protocol: 'file:', hostname: '' },
    AbortController, setTimeout, clearTimeout,
    fetch: async (u, o) => {
      const call = { endpoint: u.split('/').pop().split('?')[0], visitor: JSON.parse(o.body).context.client.visitorData };
      if (call.endpoint === 'player') call.client = JSON.parse(o.body).context.client.clientName;
      sent.push(call);
      const [status, body] = reply(call);
      return new Response(body, { status });
    },
  };
  vm.runInNewContext(read('core/net.js') + read('yt/innertube.js') + '\nthis.InnerTube = InnerTube;', ctx);
  return { yt: ctx.InnerTube, sent, store };
}
const VISITOR = JSON.stringify({ responseContext: { visitorData: 'new' } });

test('a 403 is retried with a new, stored visitorData', async () => {
  const { yt, sent, store } = app((c) => (c.endpoint === 'visitor_id' ? [200, VISITOR] : c.visitor === 'new' ? [200, '{}'] : [403, '']));
  await yt.search('cat');
  assert.deepEqual(sent, [
    { endpoint: 'search', visitor: 'old' },
    { endpoint: 'visitor_id', visitor: undefined },
    { endpoint: 'search', visitor: 'new' },
  ]);
  assert.equal(store.visitorData, 'new');
});

test('a blocked TV asks for one visitorData, and the message says so', async () => {
  const { yt, sent } = app(() => [403, 'may be sending automated queries']);
  for (let i = 0; i < 2; i++) await assert.rejects(yt.search('cat'), (e) => /blocking requests/.test(yt.explain(e)));
  assert.deepEqual(sent.map((c) => c.endpoint), ['search', 'visitor_id', 'search']);
});

test('no answer at all reads as offline; other errors are not retried', async () => {
  const off = app(() => { throw new TypeError('Failed to fetch'); });
  await assert.rejects(off.yt.search('cat'), (e) => /internet connection/.test(off.yt.explain(e)));
  const down = app(() => [500, '']);
  await assert.rejects(down.yt.search('cat'), (e) => /error \(500\)/.test(down.yt.explain(e)));
  assert.equal(down.sent.length, 1);
});

test('a video VISIONOS refuses is taken from IOS_PRODUCER', async () => {
  const { yt, sent } = app((c) => [
    200,
    JSON.stringify({ playabilityStatus: { status: c.client === 'IOS_PRODUCER' ? 'OK' : 'UNPLAYABLE' }, streamingData: { adaptiveFormats: [{ url: 'u' }] } }),
  ]);
  const info = await yt.player('kids');
  assert.deepEqual([info.status, info.client, info.formats.length], ['OK', 'IOS_PRODUCER', 1]);
  assert.deepEqual(sent.map((c) => c.client), ['VISIONOS', 'IOS_PRODUCER']);
});
