import {digest} from './apple-auth.mjs';
import {cupError} from './cup-rules.mjs';

const kinds = ['created','started','live','challenge'];
const latest = 'COALESCE((SELECT MAX(id) FROM club_alert_events),0)';

export async function preferences(db,club,user,change) {
  if (change) {
    const {kind,enabled} = change;
    if (!kinds.includes(kind) || typeof enabled !== 'boolean') throw cupError(400,'Invalid club alert.');
    if (enabled) await db.prepare(`INSERT OR IGNORE INTO club_alert_preferences VALUES(?,?,?,${latest})`).bind(club,user,kind).run();
    else await db.prepare('DELETE FROM club_alert_preferences WHERE club_id=? AND user_id=? AND kind=?').bind(club,user,kind).run();
  }
  const rows = await db.prepare('SELECT kind FROM club_alert_preferences WHERE club_id=? AND user_id=?').bind(club,user).all();
  return {enabled:rows.results.map(r=>r.kind)};
}

export async function registerDevice(db,auth,token) {
  if (typeof token!=='string' || !/^[a-f0-9]{64,200}$/.test(token)) throw cupError(400,'Invalid device token.');
  const session = await digest(auth.slice(7));
  await db.prepare(`INSERT INTO club_alert_devices(token,session_hash,cursor) VALUES(?,?,${latest})
    ON CONFLICT(token) DO UPDATE SET session_hash=excluded.session_hash,cursor=excluded.cursor
    WHERE session_hash<>excluded.session_hash`).bind(token,session).run();
  return {ok:true};
}

export async function alertFeed(db,user,after) {
  const {cursor} = await db.prepare(`SELECT ${latest} AS cursor`).first();
  if (after===null) return {cursor,events:[]};
  if (!Number.isSafeInteger(after) || after<0) throw cupError(400,'Invalid alert cursor.');
  const now = Date.now();
  const {results} = await db.prepare(`SELECT e.id,d.club_id AS clubID,c.name AS clubName,d.title,e.code,e.kind,e.match_id AS matchID,
    m.name0,m.name1 FROM club_alert_events e JOIN club_draws d ON d.code=e.code JOIN clubs c ON c.id=d.club_id
    JOIN club_alert_preferences p ON p.club_id=d.club_id AND p.kind=e.kind AND p.user_id=?1 AND e.id>p.after_id
    LEFT JOIN club_matches m ON m.code=e.code AND m.match_id=e.match_id
    WHERE e.id>?2 AND e.id<=?3 AND d.expires_at>?4 AND e.created_at>?5 AND
    ((e.kind='challenge' AND d.status='lobby' AND d.opponent_id=?1) OR
     (e.kind='created' AND d.status='lobby') OR (e.kind='started' AND d.status='playing') OR
     (e.kind='live' AND d.status='playing' AND m.status='live' AND ?1 IS NOT m.player0 AND ?1 IS NOT m.player1))
    ORDER BY e.id LIMIT 32`).bind(user,after,cursor,now,now-3600000).all();
  return {cursor:results.length===32 ? results.at(-1).id : cursor,events:results};
}

let cached;
const encode = bytes => btoa(String.fromCharCode(...bytes)).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
async function bearer(env) {
  const now = Math.floor(Date.now()/1000);
  if (cached && cached.until>now) return cached.token;
  const part = value=>encode(new TextEncoder().encode(JSON.stringify(value)));
  const input = part({alg:'ES256',kid:env.APNS_KEY_ID})+'.'+part({iss:env.APNS_TEAM_ID,iat:now});
  const der = atob(env.APNS_PRIVATE_KEY.replace(/-----[^-]+-----|\s/g,''));
  const key = await crypto.subtle.importKey('pkcs8',Uint8Array.from(der,c=>c.charCodeAt(0)),{name:'ECDSA',namedCurve:'P-256'},false,['sign']);
  const sig = await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},key,new TextEncoder().encode(input));
  const token = input+'.'+encode(new Uint8Array(sig));
  cached = {until:now+3000,token};
  return token;
}

export async function sendClubPushes(env) {
  if (!env.APNS_PRIVATE_KEY || !env.APNS_KEY_ID || !env.APNS_TEAM_ID) return;
  const db = env.DB;
  const devices = await db.prepare(`SELECT d.*,s.user_id FROM club_alert_devices d JOIN auth_sessions s ON s.token_hash=d.session_hash
    WHERE s.expires_at>? AND d.cursor<${latest} ORDER BY d.cursor LIMIT 30`).bind(Date.now()).all();
  for (const device of devices.results) {
    const feed = await alertFeed(db,device.user_id,device.cursor);
    let cursor = device.cursor, sandbox = device.sandbox;
    for (let index = 0; index < feed.events.length; index++) {
      const event = feed.events[index];
      const group = [event];
      while (event.kind==='live' && group.length<3 && feed.events[index+1]?.kind==='live' &&
             feed.events[index+1].clubID===event.clubID) group.push(feed.events[++index]);
      const live = event.kind==='live';
      const message = event.kind==='challenge' ? 'You have a new singles challenge.' : group.length>1 ? group.length+' matches are live.' : live ? event.name0+' vs '+event.name1+' is live.' : event.title+(event.kind==='started'?' starts now.':' is open.');
      const payload = JSON.stringify({aps:{alert:{title:event.clubName,body:message},sound:'default',
        category:live?'CLUB_MATCH':'CLUB_DRAW','thread-id':event.clubID},events:group.map(({name0,name1,...item})=>({...item,name0:name0?.slice(0,40),name1:name1?.slice(0,40)})),owner:device.user_id});
      const send = async test => fetch('https://api.'+(test?'sandbox.':'')+'push.apple.com/3/device/'+device.token,{
        method:'POST',headers:{authorization:'bearer '+await bearer(env),'apns-topic':env.APPLE_CLIENT_ID,
          'apns-push-type':'alert','apns-expiration':String(Math.floor(Date.now()/1000)+300),
          'apns-collapse-id':'club-alert-'+event.id},body:payload});
      let response = await send(sandbox);
      if (response.status===400 && (await response.clone().json()).reason==='BadDeviceToken') {
        sandbox = 1-sandbox;
        response = await send(sandbox);
      }
      if (!response.ok) {
        const reason = (await response.json()).reason;
        if (response.status===410 || reason==='BadDeviceToken') await db.prepare('DELETE FROM club_alert_devices WHERE token=? AND session_hash=?').bind(device.token,device.session_hash).run();
        else console.error('Club push failed',response.status,reason);
        break;
      }
      cursor=group.at(-1).id;
    }
    if (!feed.events.length || cursor===feed.events.at(-1).id) cursor=feed.cursor;
    await db.prepare('UPDATE club_alert_devices SET cursor=?,sandbox=? WHERE token=? AND session_hash=? AND cursor=?')
      .bind(cursor,sandbox,device.token,device.session_hash,device.cursor).run();
  }
}
