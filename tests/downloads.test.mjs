import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import site from '../apple/Backend/src/site-worker.mjs';

const config = JSON.parse(readFileSync(new URL('../wrangler.jsonc', import.meta.url)));
async function listings(env) {
  const request = new Request('https://swipetennis.com/download/links');
  const response = await site.fetch(request, env);
  assert.equal(response.status, 200);
  return response.json();
}

test('store listing requests reach the worker before the SPA fallback', () => {
  assert.ok(config.assets.run_worker_first.includes('/download/links'));
});

test('configured IDs return direct store listings', async () => {
  const env = {APP_STORE_ID: '1234567890', GOOGLE_PLAY_PACKAGE_ID: 'com.example.tennis'};
  assert.deepEqual(await listings(env), {
    ios:'https://apps.apple.com/app/id1234567890',
    android:'https://play.google.com/store/apps/details?id=com.example.tennis',
  });
});

test('Apple lookup checks the bundle before offering a product page', async t => {
  const env = {APPLE_CLIENT_ID: 'com.swipetennis.app'};
  const results = [{bundleId:'other', trackId:1234567}];
  const lookup = t.mock.method(globalThis, 'fetch', async () => Response.json({results}));
  assert.equal((await listings(env)).ios, null);
  assert.equal(lookup.mock.calls[0].arguments[0].searchParams.get('bundleId'), env.APPLE_CLIENT_ID);
  results.push({bundleId:env.APPLE_CLIENT_ID, trackId:7654321});
  assert.equal((await listings(env)).ios, 'https://apps.apple.com/app/id7654321');
  lookup.mock.mockImplementation(() => { throw new Error('offline'); });
  assert.equal((await listings(env)).ios, null);
});

test('unpublished listings never send the public to a beta or malformed URL', async () => {
  for (const id of [undefined, 'x', 'com.example&other=1']) {
    const env = {APP_STORE_ID:'invalid', GOOGLE_PLAY_PACKAGE_ID:id, TESTFLIGHT_JOIN_CODE:'aB12cD34'};
    assert.deepEqual(await listings(env), {ios:null, android:null});
  }
});
