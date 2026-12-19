import {sendClubPushes} from './club-alerts.mjs';
import api from './worker.mjs';
export {CupRoom} from './cup-room.mjs';

const appID = 'A3KSBKJ4G9.com.swipetennis.app';
const invitePage = /^\/club\/invite\/([a-f0-9]{64})$/;
const storePage = /^\/club\/download\/([a-f0-9]{64})$/;
const privateHeaders = {'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Robots-Tag':'noindex, nofollow'};

async function appStoreURL(env, country) {
  // Optional override for an unlisted or newly published app.
  if (/^\d{6,15}$/.test(env.APP_STORE_ID ?? '')) return 'https://apps.apple.com/app/id' + env.APP_STORE_ID;
  const bundle = env.APPLE_CLIENT_ID;
  const storefront = /^[A-Z]{2}$/.test(country ?? '') ? country.toLowerCase() : 'us';
  if (!bundle) return null;
  try {
    const lookup = new URL('https://itunes.apple.com/lookup');
    lookup.search = new URLSearchParams({bundleId:bundle,country:storefront,entity:'software',limit:'1'});
    const response = await fetch(lookup,{signal:AbortSignal.timeout(2500)});
    if (!response.ok) return null;
    const data = await response.json();
    const match = data.results?.find(r => r.bundleId===bundle && Number.isSafeInteger(r.trackId) && r.trackId>0);
    return match ? 'https://apps.apple.com/app/id' + match.trackId : null;
  } catch { return null; }
}

function inviteRedirect(location) {
  return new Response(null, {status:302,headers:{...privateHeaders,Location:location}});
}

// Only link to a matching public listing. The website offers a store search until launch.
async function publicListings(request, env) {
  const id = env.GOOGLE_PLAY_PACKAGE_ID;
  const android = /^[a-zA-Z]\w*(?:\.[a-zA-Z]\w*)+$/.test(id ?? '')
    ? 'https://play.google.com/store/apps/details?id=' + id
    : null;
  const ios = await appStoreURL(env, request.cf?.country);
  return Response.json({ios, android}, {headers:{'Cache-Control':'private, max-age=300'}});
}

async function clubLanding(request, env, url) {
  const download = url.pathname.match(storePage);
  const invite = url.pathname.match(invitePage);
  const isiOS = /iPhone|iPad|iPod/i.test(request.headers.get('User-Agent') ?? '');
  if (request.method==='GET' && (download || (env.CLUB_UNIVERSAL_LINKS_ENABLED === 'true' && invite && isiOS && !url.searchParams.has('browser')))) {
    const beta = /^[A-Za-z0-9]{8}$/.test(env.TESTFLIGHT_JOIN_CODE ?? '') ? 'https://testflight.apple.com/join/' + env.TESTFLIGHT_JOIN_CODE : null;
    const store = await appStoreURL(env,request.cf?.country) ?? beta;
    if (store) return inviteRedirect(store);
    if (download) return inviteRedirect('/club/invite/' + download[1] + '?browser=1&store=unavailable');
  }
  const asset = await env.ASSETS.fetch(request);
  const headers = new Headers(asset.headers);
  for (const [key,value] of Object.entries(privateHeaders)) headers.set(key,value);
  return new Response(asset.body,{status:asset.status,statusText:asset.statusText,headers});
}

// The existing Git-connected Worker serves the website and the native app's JSON API.
export default {
  async scheduled(event, env) {
    if (new Date(event.scheduledTime).getUTCMinutes()===0) {
      await env.DB.prepare('DELETE FROM pilot_steps WHERE stamp<?').bind(event.scheduledTime-90*86400000).run();
    }
    await sendClubPushes(env);
  },
  fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.pathname.startsWith('/api/')) {
      url.pathname = url.pathname.slice(4);
      return api.fetch(new Request(url, request), env, ctx);
    }
    if (url.pathname === '/.well-known/apple-app-site-association') {
      return Response.json({applinks:{details:[{appIDs:[appID],components:[{'/':'/club/invite/*'}]}]}},
        {headers:{'Cache-Control':'public, max-age=3600'}});
    }
    if (url.pathname === '/download/links' && request.method === 'GET') return publicListings(request, env);
    if (url.pathname.startsWith('/club/invite/') || storePage.test(url.pathname)) return clubLanding(request,env,url);
    return env.ASSETS.fetch(request);
  }
};
