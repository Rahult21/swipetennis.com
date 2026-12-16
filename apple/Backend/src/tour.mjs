import {latestSQL} from './str-window.mjs';
import {cupError, division, eliminationTournament, validCode} from './cup-rules.mjs';
import {publicPlayerName} from './rules.mjs';
import {digest} from './apple-auth.mjs';

const day = 86400000;
function weekStart(now) {
  const midnight = Math.floor(now/day)*day;
  return midnight - ((new Date(midnight).getUTCDay()+6)%7)*day;
}
async function codeFor(seed) {
  const hash = await digest(seed);
  return Array.from({length:8}, (_, i) => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[parseInt(hash.slice(2*i,2*i+2),16)%32]).join('');
}
async function read(response) {
  const value = await response.json();
  if (!response.ok) throw cupError(response.status,value.error || 'Draw unavailable.');
  return value;
}
export async function findDraw(db, account, room, data) {
  const now = Date.now(), weekly = data.mode === 'weekly';
  const band = division(account.stRating.points), week = weekStart(now);
  const pool = [weekly ? week : 'duel',band].join('/');
  const size = weekly ? 8 : 2;
  // Publish only initialized rooms. A conditional insert elects one lobby when
  // multiple entrants arrive together. Unlisted candidate rooms expire normally.
  let candidate;
  for (let attempt=0; attempt<4; attempt++) {
    const row = await db.prepare('SELECT * FROM tour_draws WHERE pool=?').bind(pool).first();
    if (row && row.expires > now) {
      const response = await room(row.code,'/join',{name:data.name,clientVersion:3});
      if (response.ok) {
        const existing = await read(response);
        if (['playing','lobby'].includes(existing.status)) return existing;
      }
      if (!response.ok && ![404,409].includes(response.status)) return read(response);
    }
    if (row) await db.prepare('DELETE FROM tour_draws WHERE pool=? AND code=?').bind(pool,row.code).run();
    if (!candidate) {
      const code = await codeFor(crypto.randomUUID());
      candidate = await read(await room(code,'/create',{code,size,divisionLocked:true, adaptive:true, level:'medium',surface:weekly ? ['grass','clay','hard'][Math.floor(week/(7*day))%3] : 'hard',
        eventWeek:weekly ? week : undefined, name:data.name,title:weekly ? band+' Weekly Open' : band+' Match'}));
    }
    const result = await db.prepare('INSERT OR IGNORE INTO tour_draws VALUES(?,?,?)').bind(pool,candidate.code,candidate.expiresAt).run();
    if (result.meta.changes) return candidate;
  }
  throw cupError(409,'The draw just filled. Find another opponent.');
}
export async function rematchDraw(account,room,data,register = async () => {}) {
  if (!validCode(data.code)) throw cupError(400,'Unknown draw.');
  const source = await read(await room(data.code,'/'));
  if (eliminationTournament(source)) throw cupError(403, 'Elimination matches do not offer rematches.');
  const match = source.matches.find(m => m.id === data.match && m.status === 'complete' && m.playerIDs.includes(account.id));
  if (!match || !match.playerIDs.every(id => source.participants.some(p=>p.id===id && p.kind==='human'))) throw cupError(403,'Choose a completed human match.');
  const code = await codeFor('rematch/'+source.code+'/'+match.id);
  await register(source,match,code);
  const response = await room(code,'/create',{code,size:2,clubID:source.clubID,title:'Rematch',surface:source.surface,level:source.level,
    adaptive:true,restrictedTo:match.playerIDs,name:source.participants.find(p=>p.id===account.id).name});
  const cup = response.status === 409
    ? await read(await room(code,'/join',{clientVersion:3}))
    : await read(response);
  await read(await room(source.code,'/rematch-offer',{match:match.id}));
  return cup;
}
export async function career(db,id,now=Date.now()) {
  const rows = async (sql,...args) => (await db.prepare(sql).bind(...args).all()).results;
  const history = `WITH mine AS (SELECT created_at,CASE WHEN player0=?1 THEN player1 ELSE player0 END opponent,
    CASE WHEN (player0=?1 AND winner=0) OR (player1=?1 AND winner=1) THEN 1 ELSE 0 END win,
    CASE WHEN player0=?1 THEN after0 ELSE after1 END rating FROM st_results WHERE applied=1 AND (player0=?1 OR player1=?1)) `;
  const date = new Date(now), quarter = Math.floor(date.getUTCMonth()/3);
  const seasonStart = Date.UTC(date.getUTCFullYear(),3*quarter,1);
  const [trophies,rivals,trend,summary] = await Promise.all([
    rows('SELECT code,title,division,size,won_at AS wonAt FROM tour_trophies WHERE owner=? ORDER BY won_at DESC',id),
    rows(history+'SELECT opponent AS id,u.email_mask AS name,p.display_name AS displayName, SUM(win) wins,COUNT(*)-SUM(win) losses FROM mine JOIN users u ON u.id=opponent LEFT JOIN player_profiles p ON p.user_id=u.id GROUP BY opponent ORDER BY COUNT(*) DESC,opponent',id),
    rows(`SELECT created_at AS time,rating FROM (${latestSQL('?1')}) ORDER BY created_at DESC,id DESC`,id),
    db.prepare(history+`SELECT COUNT(*) matches, COUNT(DISTINCT CAST(created_at/86400000 AS INTEGER)) activeDays,
      COUNT(CASE WHEN created_at>=?2 THEN 1 END) seasonMatches, COALESCE(SUM(CASE WHEN created_at>=?2 THEN win ELSE 0 END),0) seasonWins FROM mine`).bind(id,seasonStart).first()
  ]);
  for (const player of rivals) player.name = player.displayName ?? publicPlayerName(player.name);
  return {trophies,rivals,trend:trend.reverse(),summary,club:null,ladder:[],season:date.getUTCFullYear()+' · Season '+(quarter+1)};
}

export async function playerJournal(db,id) {
  const rows = async (sql,...args) => (await db.prepare(sql).bind(...args).all()).results;
  const [matches,point,match,rules] = await Promise.all([
    rows(`WITH played AS (
      SELECT id,created_at,player1 AS opponent,score0 AS ownScore,score1 AS otherScore,winner=0 AS won,before0 AS before,after0 AS after
        FROM st_results WHERE player0=?1 AND applied=1
      UNION ALL
      SELECT id,created_at,player0,score1,score0,winner=1,before1,after1 FROM st_results WHERE player1=?1 AND applied=1
    ) SELECT m.id AS id,m.created_at AS playedAt,m.ownScore,m.otherScore,m.won,m.before,m.after,
      u.email_mask AS name,p.display_name AS displayName,NULL AS source,NULL AS displayScore,NULL AS eventID
      FROM played m JOIN users u ON u.id=m.opponent LEFT JOIN player_profiles p ON p.user_id=m.opponent
      UNION ALL
      SELECT CASE WHEN b.local_source IS NULL THEN b.id ELSE 'practice:'||SUBSTR(b.id,-36) END,
        b.created_at,b.score_human,b.score_bot,COALESCE(b.local_won,b.score_human>b.score_bot),b.before,b.after,
        NULL,COALESCE(b.local_name,a.name,b.level||' avatar'),b.local_source,b.local_score,NULL
        FROM st_bot_results b LEFT JOIN avatar_bot_profiles a ON a.avatar=b.avatar
        WHERE b.user_id=?1 AND b.applied=1
      UNION ALL
      SELECT 'practice:'||id,played_at,score0,score1,score0>score1,0,0,NULL,opponent,'Tour',score0||'–'||score1,event
        FROM tour_journal WHERE user_id=?1
      ORDER BY playedAt DESC,id`,id),
    db.prepare('SELECT MAX(cp) AS best FROM coach_points WHERE user_id=?').bind(id).first(),
    db.prepare(`SELECT MAX(total) AS best FROM (
      SELECT SUM(c.cp) AS total FROM coach_points c JOIN play_sessions p ON p.id=c.session_id
      WHERE c.user_id=? GROUP BY c.session_id,p.format
      HAVING MAX(c.set_complete)=1 OR (p.format='tiebreak'
        AND MAX(SUM(c.winner=0),SUM(c.winner=1))>=7
        AND ABS(SUM(c.winner=0)-SUM(c.winner=1))>=2)
    )`).bind(id).first(),
    rows(`SELECT json_extract(event.value,'$.rule') AS rule,
      SUM(json_extract(event.value,'$.success')=1) AS followed,
      SUM(json_extract(event.value,'$.success')=0) AS missed
      FROM coach_points c,json_each(c.events) event WHERE c.user_id=? GROUP BY rule`,id)
  ]);
  for (const result of matches) {
    result.opponent = result.displayName ?? publicPlayerName(result.name);
    result.won = Boolean(result.won);
    delete result.displayName;
    delete result.name;
  }
  return {matches,coachability:{highestPoint:point.best,highestMatch:match.best,rules}};
}
