import {test} from 'node:test';
import assert from 'node:assert/strict';
import {shouldMigrate} from '../scripts/migrate-ci.mjs';
import site from '../src/site-worker.mjs';

test('only Cloudflare production builds apply remote migrations', () => {
  assert.equal(shouldMigrate({WORKERS_CI: '1', WORKERS_CI_BRANCH: 'main'}), true);
  for (const env of [{}, {CI: 'true'}, {WORKERS_CI: '1'}, {WORKERS_CI_BRANCH: 'main'},
    {WORKERS_CI: '1', WORKERS_CI_BRANCH: 'codex/preview'}, {WORKERS_CI: '0', WORKERS_CI_BRANCH: 'main'}]) {
    assert.equal(shouldMigrate(env), false);
  }
});

test('API routing leaves website assets intact', async () => {
  const env = {ASSETS: {fetch: request => new Response(`asset:${new URL(request.url).pathname}`)}};
  assert.deepEqual(await (await site.fetch(new Request('https://swipetennis.com/api/health'), env)).json(),
    {ok: true, rulesVersion: 3, clubsVersion: 3, journalVersion: 1});
  assert.equal(await (await site.fetch(new Request('https://swipetennis.com/'), env)).text(), 'asset:/');
  assert.equal(await (await site.fetch(new Request('https://swipetennis.com/assets/site.css'), env)).text(), 'asset:/assets/site.css');
});

test('club links support the installed app and an optional App Store fallback', async () => {
  const env = {ASSETS:{fetch:()=>new Response('Invite page')},APP_STORE_ID:'1234567890'};
  const root = 'https://swipetennis.com', token = 'a'.repeat(64);
  const association = await site.fetch(new Request(root+'/.well-known/apple-app-site-association'),env);
  assert.equal(association.status,200);
  assert.deepEqual((await association.json()).applinks.details[0].components,[{'/':'/club/invite/*'}]);
  const invite = new Request(root+'/club/invite/'+token,{headers:{'User-Agent':'iPhone'}});
  const page = await site.fetch(invite,env);
  assert.equal(await page.text(),'Invite page');
  assert.equal(page.headers.get('Referrer-Policy'),'no-referrer');
  const future = await site.fetch(invite,{...env,CLUB_UNIVERSAL_LINKS_ENABLED:'true'});
  assert.equal(future.headers.get('Location'),'https://apps.apple.com/app/id1234567890');
  const download = new Request(root+'/club/download/'+token);
  assert.equal((await site.fetch(download,env)).headers.get('Location'),'https://apps.apple.com/app/id1234567890');
  assert.equal((await site.fetch(download,{ASSETS:env.ASSETS,TESTFLIGHT_JOIN_CODE:'aB12cD34'})).headers.get('Location'),
    'https://testflight.apple.com/join/aB12cD34');
  assert.equal((await site.fetch(download,{ASSETS:env.ASSETS})).headers.get('Location'),
    '/club/invite/'+token+'?browser=1&store=unavailable');
});
