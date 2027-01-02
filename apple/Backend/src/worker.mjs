import {backup,pilotSteps} from './career-backup.mjs';
import {latestSQL} from './str-window.mjs';
import {alertFeed,registerDevice} from './club-alerts.mjs';
import {verifyAppleToken, randomToken, digest} from './apple-auth.mjs';
import {maskEmail, publicPlayerName, validatePoint, validateSequence, demoEntries} from './rules.mjs';
import {career, findDraw, playerJournal, rematchDraw} from './tour.mjs';
import {clubRoute, clubInviteLink, checkClubDrawAccess, registerRematch} from './clubs.mjs';
import {validCode, matchSocket} from './cup-rules.mjs';
import {botProfiles, settleLocalMatches} from './bot-profiles.mjs';
import {avatarBotProfiles} from './avatar-bots.mjs';
import {ratingFor, ratingAlgorithm} from './st-ratings.mjs';
import {avatarLevels, avatarMatchesPerLevel, avatarTentativeSQL, shown} from './st-rating-policy.mjs';
const json = (value, status = 200) => Response.json(value, {status, headers: {'Cache-Control': 'no-store','X-Content-Type-Options': 'nosniff'}});
const fail = (status, message) => Object.assign(new Error(message), {status});
async function body(request,limit=256000) {
  if (Number(request.headers.get('content-length') ?? 0) > limit) throw fail(413, 'Request too large');
  const reader = request.body?.getReader();
  if (!reader) throw fail(400, 'Missing JSON');
  const chunks = []; let size = 0;
  while (true) {
    const {done, value} = await reader.read();
    if (done) break;
    size += value.length;
    if (size > limit) { await reader.cancel(); throw fail(413, 'Request too large'); }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size); let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  const text = new TextDecoder().decode(bytes);
  try { return JSON.parse(text); } catch { throw fail(400, 'Invalid JSON'); }
}
async function user(request, env) {
  const auth = request.headers.get('Authorization') ?? '';
  if (!/^Bearer [a-f0-9]{64}$/.test(auth)) throw fail(401, 'Sign in with Apple to continue');
  const row = await env.DB.prepare('SELECT u.id,u.email_mask,p.first_name,p.last_name,p.city,p.state,p.country,p.display_name FROM auth_sessions s JOIN users u ON u.id=s.user_id LEFT JOIN player_profiles p ON p.user_id=u.id WHERE s.token_hash=? AND s.expires_at>?')
    .bind(await digest(auth.slice(7)), Date.now()).first();
  if (!row) throw fail(401, 'Please sign in with Apple again');
  return row;
}
function profileFields(account) {
  return account.first_name ? {profile: {firstName: account.first_name, lastName: account.last_name, city: account.city, state: account.state, country: account.country}} : {};
}
// Fetch headers use a byte string. Escape Unicode in the internal room identity.
function cupUserHeader({id, email_mask, display_name, stRating}) {
  return JSON.stringify({id, email_mask, display_name, stRating})
    .replace(/[^\x20-\x7E]/g, c => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'));
}
function profilePart(value, required = false) {
  const text = typeof value === 'string' ? value.trim().normalize('NFC') : '';
  if ((required && !text) || (value != null && typeof value !== 'string') || [...text].length > 60 || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(text)) {
    throw fail(400, 'Enter a first name. Each profile field can contain up to 60 characters.');
  }
  return text;
}
function fromRow(row, format) {
  return validatePoint({id: row.id, sessionID: row.session_id, pointIndex: row.point_index,
    gameIndex: row.game_index, winner: row.winner, format, events: JSON.parse(row.events),
    gameCompleted: !!row.game_complete, setCompleted: !!row.set_complete});
}
export default {
  async fetch(request, env) {
    try {
      const url = new URL(request.url), path = url.pathname;
      if (env.API_LIMITER && request.method !== 'GET') {
        const key = request.headers.get('Authorization')?.startsWith('Bearer ')
          ? await digest(request.headers.get('Authorization'))
          : 'signin:' + (request.headers.get('CF-Connecting-IP') ?? 'local');
        if (!(await env.API_LIMITER.limit({key})).success) throw fail(429, 'Please wait a minute and retry');
      }
      if (path === '/health' && request.method === 'GET') {
        const health = {ok: true, rulesVersion: 3, clubsVersion: 3, journalVersion: 1};
        if (url.searchParams.get('check') === '5a') {
          try {
            await env.DB.prepare('SELECT b.revision,g.remaining,l.expires_at,f.vote1,t.starts,i.player,p.stage FROM career_backups b,club_groups g,club_public_links l,club_four f,fixture_times t,draw_invites i,pilot_steps p LIMIT 0').all();
            return json({ok:true,careerBackup:1,clubSeries:1,pilot:1});
          } catch { return json({ok:false},503); }
        }
        if (url.searchParams.get('check') === 'str') {
          try {
            await env.DB.prepare(`SELECT w.rating,b.algorithm_version FROM (${latestSQL('NULL')}) w,
              st_bot_results b LIMIT 0`).all();
            return json({ok:true,stRatingAlgorithm:ratingAlgorithm});
          } catch {
            return json({ok:false,stRatingAlgorithm:null},503);
          }
        }
        if (url.searchParams.get('check') !== 'tour') return json(health);
        // Resolve the columns from migrations 0018 and 0019 without loading any member data.
        try {
          await env.DB.prepare(`SELECT n.roster, f.slot, w.starts, r.remind, c.completed, h.reported,
              t.event, t.user_id, t.id, t.score0, t.score1, t.opponent, t.played_at
            FROM club_nights n, club_fixtures f, club_weekly w, club_rsvp r,
              club_champions c, club_cheers h, tour_journal t LIMIT 0`).all();
          return json({...health, tourReady:true, expressJournal:true, fullTourJournal:true});
        } catch {
          return json({ok:false, tourReady:false},503);
        }
      }
      if (path === '/cups/bots' && request.method === 'GET') return json(await botProfiles(env.DB));
      if (path === '/cups/avatars' && request.method === 'GET') return json(await avatarBotProfiles(env.DB));
      if (path === '/cups/capabilities' && request.method === 'GET') return json({version: 2, players: 4, drawSizes: [2,4,8], liveInvites: true, fourPlayerFormats: ['elimination', 'roundRobin'],
        clubSpectating: true, stRankings: true, stTentativeMatches: avatarLevels.length * avatarMatchesPerLevel,
        stAvatarLevels: avatarLevels, stAvatarMatchesPerLevel: avatarMatchesPerLevel, stRatingAlgorithm: ratingAlgorithm});
      if (path === '/club-alerts' && request.method === 'GET') {
        const after = url.searchParams.get('after');
        return json(await alertFeed(env.DB,(await user(request,env)).id,after===null?null:Number(after)));
      }
      if (path === '/club-alert-device' && request.method === 'POST') {
        await user(request,env);
        return json(await registerDevice(env.DB,request.headers.get('Authorization'),(await body(request)).token));
      }
      if (request.method === 'POST' && ((env.PAUSE_CAREER_WRITES==='true' && path==='/me/career-backup') ||
          (env.PAUSE_PILOT==='true' && path==='/me/pilot') ||
          (env.PAUSE_CLUB_EVENTS==='true' && /^\/clubs\/[^/]+\/(group-link|nights)$/.test(path))))
        throw fail(503,'Temporarily paused. Please try again later.');
      if (path === '/me/career-backup') return json(await backup(env.DB,(await user(request,env)).id,request.method,()=>body(request,1650000)));
      if (path === '/me/pilot' && request.method==='POST') return json(await pilotSteps(env.DB,(await user(request,env)).id,await body(request)));
      if (path === '/career' && request.method === 'GET') return json(await career(env.DB, (await user(request,env)).id));
      if (path === '/journal' && request.method === 'GET') return json(await playerJournal(env.DB, (await user(request,env)).id));
      const link = path.match(/^\/club-invites\/([a-f0-9]{64})$/);
      if (link) {
        if (!['GET','POST'].includes(request.method)) throw fail(405,'Method not allowed');
        const actor = request.method === 'POST' || request.headers.has('Authorization') ? await user(request,env) : null;
        return json(await clubInviteLink(env.DB,link[1],actor?.id,request.method,() => body(request)));
      }
      if (path === '/club' && request.method === 'POST') throw fail(410, 'Update SwipeTennis to use Clubs.');
      if (path === '/clubs' || path.startsWith('/clubs/') || path === '/cups' || path.startsWith('/cups/')) {
        const account = await user(request, env);
        account.stRating = await ratingFor(env.DB, account.id);
        const roomRequest = (code, action, payload) => {
          const headers = {'X-Cup-User': cupUserHeader(account)};
          if (request.headers.get('Upgrade')) headers.Upgrade = request.headers.get('Upgrade');
          if (request.headers.get('X-Cup-Net') === '1') headers['X-Cup-Net'] = '1';
          if (payload !== undefined) headers['Content-Type'] = 'application/json';
          return env.CUPS.get(env.CUPS.idFromName(code)).fetch(new Request(`https://cup${action}`, {
            method: payload === undefined ? 'GET' : 'POST', headers,
            body: payload === undefined ? undefined : JSON.stringify(payload)}));
        };
        const doubles = path.match(/^\/clubs\/([^/]+)\/(doubles(?:\/[a-f0-9-]{36}(?:\/(?:enter|swap|confirm|withdraw|remove|start|(?:court|concede)\/(?:semi-[12]|final)))?)?)$/i);
        if (doubles) {
          const [,clubID,route] = doubles;
          const isMember = id => env.DB.prepare('SELECT 1 FROM club_members WHERE club_id=? AND user_id=?').bind(clubID,id).first();
          if (!await isMember(account.id)) throw fail(403,'Club membership required.');
          if (!['GET','POST'].includes(request.method)) throw fail(405,'Method not allowed.');
          const payload = request.method === 'POST' ? await body(request) : undefined;
          if (payload && (route === 'doubles' || route.endsWith('/enter') || route.endsWith('/swap'))) {
            if (typeof payload.partner !== 'string' || !await isMember(payload.partner)) throw fail(400,'Choose a current club member.');
          }
          if (payload) payload.clubID = clubID;
          if (payload) payload.avatar = typeof payload.avatar === 'string' ? payload.avatar.slice(0,24) : null;
          return roomRequest('club-doubles:'+clubID,'/'+route,payload);
        }
        if (path === '/clubs' || path.startsWith('/clubs/')) {
          return json(await clubRoute(env.DB, account, url, request.method, () => body(request), roomRequest));
        }
        const modern = request.headers.get('X-Cup-Version') === '3';
        const index = code => env.DB.prepare('INSERT OR IGNORE INTO cup_memberships VALUES(?,?,?)').bind(account.id, code, Date.now()).run();
        if (path === '/cups/find' && request.method === 'POST') {
          const data = await body(request);
          const cup = await findDraw(env.DB, account, roomRequest, data);
          await index(cup.code);
          return json(cup);
        }
        if (path === '/cups/rematch' && request.method === 'POST') {
          const cup = await rematchDraw(account, roomRequest, await body(request), (source, match, code) => registerRematch(env.DB, account.id, source, match, code));
          await index(cup.code);
          return json(cup);
        }
        if (path === '/cups' && request.method === 'GET') {
          const rows = await env.DB.prepare(`SELECT i.cup_code FROM cup_memberships i
            LEFT JOIN club_draws d ON d.code=i.cup_code
            WHERE i.user_id=? AND (d.code IS NULL OR EXISTS(
              SELECT 1 FROM club_members m WHERE m.club_id=d.club_id AND m.user_id=i.user_id))
            ORDER BY i.joined_at DESC LIMIT 20`).bind(account.id).all();
          const cups = await Promise.all(rows.results.map(async row => {
            const response = await roomRequest(row.cup_code, '/');
            return response.ok ? response.json() : null;
          }));
          return json({cups: cups.filter(cup => cup && (modern || (cup.size ?? 4) === 4))});
        }
        if (path === '/cups' && request.method === 'POST') {
          const data = await body(request);
          if (!/^[a-f0-9-]{36}$/i.test(data.requestID ?? '')) throw fail(400, 'Missing cup request ID.');
          const seed = await digest(account.id + ':' + data.requestID);
          const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
          const code = Array.from({length: 8}, (_, i) => alphabet[parseInt(seed.slice(i * 2, i * 2 + 2), 16) % alphabet.length]).join('');
          const count = await env.DB.prepare('SELECT COUNT(*) AS n FROM cup_memberships WHERE user_id=? AND joined_at>?').bind(account.id, Date.now() - 86400000).first();
          if (count.n >= 20) throw fail(429, 'You have joined twenty cups today. Try again tomorrow.');
          const rankedAvatar = modern && data.rankedAvatar === true;
          const response = await roomRequest(code, '/create', {level:data.level, surface:data.surface,
            title:rankedAvatar ? 'Ranked avatar match' : data.title, name:data.name,
            format:rankedAvatar ? undefined : data.format, avatar:data.avatar,
            size:rankedAvatar ? 2 : modern && data.size === 8 ? 8 : 4,
            adaptive:!rankedAvatar && data.adaptive === true,
            avatarBots:rankedAvatar || (modern && data.avatarBots === true), rankedAvatar, code});
          if (response.ok) await env.DB.prepare('INSERT OR IGNORE INTO cup_memberships VALUES(?,?,?)').bind(account.id, code, Date.now()).run();
          return response;
        }
        const route = path.match(/^\/cups\/([A-Z2-9]{8})(\/.*)?$/);
        if (!route || !validCode(route[1])) throw fail(404, 'Check the eight-character invite code.');
        const action = route[2] ?? '/';
        const write = ['/join', '/ready', '/start', '/leave'].includes(action);
        if (!write && action !== '/' && !matchSocket.test(action)) throw fail(404, 'Not found');
        if ((write && request.method !== 'POST') || (!write && request.method !== 'GET')) throw fail(405, 'Method not allowed');
        const isClubDraw = await checkClubDrawAccess(env.DB, route[1], account.id);
        const response = await roomRequest(route[1], action, write ? {...await body(request),clientVersion:modern ? 3 : 2} : undefined);
        if (response.ok && action === '/join') {
          await env.DB.prepare('INSERT OR IGNORE INTO cup_memberships VALUES(?,?,?)').bind(account.id, route[1], Date.now()).run();
        }
        if (response.ok && isClubDraw && action === '/leave') {
          await env.DB.prepare('DELETE FROM cup_memberships WHERE user_id=? AND cup_code=?').bind(account.id,route[1]).run();
        }
        return response;
      }
      if (path === '/auth/challenge' && request.method === 'POST') {
        const id = crypto.randomUUID(), nonce = randomToken();
        await env.DB.batch([
          env.DB.prepare('DELETE FROM auth_challenges WHERE expires_at<?').bind(Date.now()),
          env.DB.prepare('INSERT INTO auth_challenges VALUES(?,?,?)').bind(id, nonce, Date.now() + 300000)
        ]);
        return json({id, nonce});
      }
      if (path === '/auth/apple' && request.method === 'POST') {
        const data = await body(request);
        const challenge = await env.DB.prepare('SELECT * FROM auth_challenges WHERE id=? AND expires_at>?').bind(String(data.challengeId), Date.now()).first();
        if (!challenge) throw fail(401, 'Sign-in expired. Please try again.');
        let claims;
        try { claims = await verifyAppleToken(data.identityToken, {audience: env.APPLE_CLIENT_ID, nonce: challenge.nonce}); }
        catch { throw fail(401, 'Apple identity could not be verified'); }
        const used = await env.DB.prepare('DELETE FROM auth_challenges WHERE id=?').bind(challenge.id).run();
        if (used.meta.changes !== 1) throw fail(401, 'Sign-in was already used');
        const id = crypto.randomUUID(), emailMask = maskEmail(claims.email);
        await env.DB.prepare('INSERT INTO users VALUES(?,?,?,?) ON CONFLICT(apple_sub) DO UPDATE SET email_mask=excluded.email_mask')
          .bind(id, claims.sub, emailMask, Date.now()).run();
        const account = await env.DB.prepare('SELECT u.id,u.email_mask,p.first_name,p.last_name,p.city,p.state,p.country FROM users u LEFT JOIN player_profiles p ON p.user_id=u.id WHERE apple_sub=?').bind(claims.sub).first();
        const token = randomToken();
        await env.DB.prepare('INSERT INTO auth_sessions VALUES(?,?,?)').bind(await digest(token), account.id, Date.now() + 30 * 86400000).run();
        return json({token, userID: account.id, emailMask: account.email_mask, ...profileFields(account), stRating: await ratingFor(env.DB, account.id)});
      }
      if (path === '/me' && request.method === 'GET') {
        const account = await user(request, env);
        return json({tourJournal:true, expressJournal:true, fullTourJournal:true, userID: account.id, emailMask: account.email_mask, ...profileFields(account), stRating: await ratingFor(env.DB, account.id)});
      }
      if (path === '/me/match-results' && request.method === 'POST') {
        const account = await user(request, env), data = await body(request);
        return json({accepted:await settleLocalMatches(env.DB,account.id,data?.matches)});
      }
      if (path === '/me/profile' && request.method === 'PUT') {
        const account = await user(request, env), data = await body(request);
        const firstName = profilePart(data?.firstName, true), lastName = profilePart(data?.lastName);
        const city = profilePart(data?.city), state = profilePart(data?.state), country = profilePart(data?.country);
        await env.DB.prepare(`INSERT INTO player_profiles(user_id,first_name,last_name,city,state,country) VALUES(?,?,?,?,?,?)
          ON CONFLICT(user_id) DO UPDATE SET first_name=excluded.first_name,last_name=excluded.last_name,
            city=COALESCE(?,player_profiles.city),state=COALESCE(?,player_profiles.state),country=COALESCE(?,player_profiles.country)`)
          .bind(account.id, firstName, lastName, city, state, country,
            data.city == null ? null : city, data.state == null ? null : state, data.country == null ? null : country).run();
        return json(profileFields(await env.DB.prepare('SELECT * FROM player_profiles WHERE user_id=?').bind(account.id).first()).profile);
      }
      if (path === '/me' && request.method === 'DELETE') {
        const account = await user(request, env);
        const blocked = await env.DB.prepare(`SELECT 1 FROM clubs c
          WHERE c.admin_id=? AND EXISTS(SELECT 1 FROM club_members m WHERE m.club_id=c.id AND m.user_id<>c.admin_id)
          AND NOT EXISTS(SELECT 1 FROM club_members m WHERE m.club_id=c.id AND m.user_id<>c.admin_id
            AND NOT EXISTS(SELECT 1 FROM clubs other WHERE other.admin_id=m.user_id))`).bind(account.id).first();
        if (blocked) throw fail(409,'Transfer your club to an eligible member before deleting this account.');
        const cups = await env.DB.prepare('SELECT cup_code FROM cup_memberships WHERE user_id=?').bind(account.id).all();
        for (const row of cups.results) {
          const response = await env.CUPS.get(env.CUPS.idFromName(row.cup_code)).fetch(new Request('https://cup/delete-account', {
            method: 'POST', headers: {'X-Cup-User': cupUserHeader(account), 'Content-Type': 'application/json'}, body: '{}'}));
          if (!response.ok && ![403, 404].includes(response.status)) throw fail(503, 'Could not remove your cup profile. Please retry.');
        }
        await env.DB.prepare('DELETE FROM users WHERE id=?').bind(account.id).run();
        return json({deleted: true});
      }
      if (path === '/auth/logout' && request.method === 'POST') {
        await user(request, env);
        await env.DB.prepare('DELETE FROM auth_sessions WHERE token_hash=?').bind(await digest(request.headers.get('Authorization').slice(7))).run();
        return json({ok: true});
      }
      if (path === '/points' && request.method === 'POST') {
        const account = await user(request, env), data = await body(request);
        if (!Array.isArray(data.points) || data.points.length < 1 || data.points.length > 50) throw fail(400, 'Send 1 to 50 completed points');
        let points;
        try { points = data.points.map(validatePoint); } catch (error) { throw fail(400, error.message); }
        const statements = [];
        for (const sessionID of new Set(points.map(p => p.sessionID))) {
          const incoming = points.filter(p => p.sessionID === sessionID).sort((a, b) => a.pointIndex - b.pointIndex);
          const session = await env.DB.prepare('SELECT * FROM play_sessions WHERE id=?').bind(sessionID).first();
          if (session && (session.user_id !== account.id || session.format !== incoming[0].format)) throw fail(409, 'Session does not match this account');
          const rows = await env.DB.prepare('SELECT * FROM coach_points WHERE session_id=? ORDER BY point_index').bind(sessionID).all();
          const existing = rows.results.map(row => fromRow(row, session?.format ?? incoming[0].format));
          const all = [...existing];
          for (const point of incoming) {
            const old = all.find(p => p.pointIndex === point.pointIndex || p.id === point.id);
            if (old) {
              if (JSON.stringify(old) !== JSON.stringify(point)) throw fail(409, 'A completed point cannot be changed');
            } else all.push(point);
          }
          all.sort((a, b) => a.pointIndex - b.pointIndex);
          try { validateSequence(all); } catch (error) { throw fail(409, error.message); }
          if (!session) statements.push(env.DB.prepare('INSERT INTO play_sessions VALUES(?,?,?)').bind(sessionID, account.id, incoming[0].format));
          for (const point of all.filter(p => !existing.some(old => old.id === p.id))) {
            statements.push(env.DB.prepare('INSERT INTO coach_points VALUES(?,?,?,?,?,?,?,?,?,?,?)')
              .bind(point.id, account.id, sessionID, point.pointIndex, point.gameIndex, point.winner,
                point.cp, JSON.stringify(point.events), +point.gameCompleted, +point.setCompleted, Date.now()));
          }
        }
        if (statements.length) await env.DB.batch(statements);
        return json({accepted: points.map(p => p.id)});
      }
      if (path === '/stats' && request.method === 'GET') {
        const scope = url.searchParams.get('scope') ?? 'world';
        const metric = url.searchParams.get('metric') ?? 'rating';
        if (!['world','city','club'].includes(scope) || !['rating','cp','wins'].includes(metric)) {
          throw fail(400, 'Unknown standings filter');
        }
        const account = scope !== 'world' || request.headers.has('Authorization') ? await user(request, env) : null;
        const bindings = [account?.id ?? ''];
        let filter = '';
        if (scope === 'city') {
          if (!account.city) throw fail(422, 'Add your city in Player Profile to see local standings.');
          filter = 'WHERE lower(p.city)=lower(?) AND lower(p.state)=lower(?) AND lower(p.country)=lower(?)';
          bindings.push(account.city, account.state, account.country);
        } else if (scope === 'club') {
          const club = url.searchParams.get('club') ?? '';
          const membership = await env.DB.prepare('SELECT 1 FROM club_members WHERE club_id=? AND user_id=?')
            .bind(club, account.id).first();
          if (!membership) throw fail(404, 'Club membership required.');
          filter = 'WHERE EXISTS (SELECT 1 FROM club_members m WHERE m.club_id=? AND m.user_id=u.id)';
          bindings.push(club);
        }
        const stat = metric === 'cp'
          ? 'SELECT c.user_id,SUM(c.cp) AS score FROM coach_points c JOIN eligible e ON e.id=c.user_id GROUP BY c.user_id'
          : `SELECT r.user_id,${metric === 'rating' ? shown('r.points','r.practice_offset') : 'r.wins'} AS score,
             r.human_matches AS matches,r.wins,
             ${metric === 'rating' ? avatarTentativeSQL('r.user_id') : 'NULL'} AS tentative
             FROM st_ratings r JOIN eligible e ON e.id=r.user_id
             WHERE r.human_matches>0 ${metric === 'rating' ? `OR NOT ${avatarTentativeSQL('r.user_id')}` : ''}`;
        const {results} = await env.DB.prepare(`
          WITH viewer(id) AS (VALUES (?)), eligible AS (
            SELECT u.id,COALESCE(p.display_name,'Player') AS name
            FROM users u LEFT JOIN player_profiles p ON p.user_id=u.id ${filter}
          ), standings AS (
            SELECT e.id,e.name,s.score,RANK() OVER (ORDER BY s.score DESC) AS rank,
              ROW_NUMBER() OVER (ORDER BY s.score DESC,e.id) AS position
              ${metric === 'cp' ? '' : ',s.matches,s.wins,s.tentative'}
            FROM (${stat}) s JOIN eligible e ON e.id=s.user_id
          )
          SELECT standings.*,standings.id=viewer.id AS own
          FROM standings CROSS JOIN viewer
          WHERE position<=10 OR standings.id=viewer.id ORDER BY position`).bind(...bindings).all();
        const entries = results.map(({own,tentative,...entry}) => ({
          ...entry, own:!!own, ...(tentative == null ? {} : {tentative:!!tentative})
        }));
        return json({entries:entries.slice(0,10), player:entries.find(entry => entry.own) ?? null});
      }
      if (path === '/leaderboard' && request.method === 'GET') {
        const metric = url.searchParams.get('metric') ?? 'point';
        if (!['point','game','set'].includes(metric)) throw fail(400, 'Unknown leaderboard');
        const scoreQuery = metric === 'point' ? 'SELECT user_id,cp AS score FROM coach_points'
          : metric === 'game' ? 'SELECT user_id,SUM(cp) AS score FROM coach_points GROUP BY session_id,game_index,user_id HAVING MAX(game_complete)=1'
          : 'SELECT user_id,SUM(cp) AS score FROM coach_points GROUP BY session_id,user_id HAVING MAX(set_complete)=1';
        const rows = await env.DB.prepare(`SELECT u.id,u.email_mask AS emailMask,p.display_name AS displayName,MAX(s.score) AS score FROM (${scoreQuery}) s JOIN users u ON u.id=s.user_id LEFT JOIN player_profiles p ON p.user_id=u.id GROUP BY u.id ORDER BY score DESC,u.id ASC LIMIT 10`).all();
        const count = await env.DB.prepare('SELECT COUNT(*) AS n FROM coach_points').first();
        const isDemo = count.n === 0;
        return json({metric, isDemo, entries: isDemo ? demoEntries(metric)
          : rows.results.map(({id,score,emailMask,displayName}) => ({id,score,emailMask: displayName ?? publicPlayerName(emailMask), ...(displayName ? {displayName} : {})}))});
      }
      return json({error: 'Not found'}, 404);
    } catch (error) {
      return json({error: error.status ? error.message : 'Service unavailable. Please retry.'}, error.status ?? 503);
    }
  }
};
