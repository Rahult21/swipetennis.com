import {nightHub,nightAction,linkSeriesRematch,pairs} from './club-nights.mjs';
import {preferences} from './club-alerts.mjs';
import {digest,randomToken} from './apple-auth.mjs';
import {cupError,tournamentFormat} from './cup-rules.mjs';
import {publicPlayerName} from './rules.mjs';
import {shown} from './st-rating-policy.mjs';

const day = 86400000;
const minimumMatches = 5;
const ok = {ok: true};
const first = (db, sql, ...args) => db.prepare(sql).bind(...args).first();
const rows = async (db, sql, ...args) => (await db.prepare(sql).bind(...args).all()).results;
const field = (value, label) => {
  const clean = typeof value === 'string' ? value.trim().normalize('NFC') : '';
  if (!clean || [...clean].length > 60 || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(clean)) {
    throw cupError(400, label + ' must contain 1 to 60 characters.');
  }
  return clean;
};
const personName = row => row.displayName ?? publicPlayerName(row.alias);
const clubFields = 'c.id,c.name,c.city,c.state,c.country,c.visibility,c.admin_id AS adminID';
const personFields = 'u.id,p.display_name AS displayName,u.email_mask AS alias';

function weekStart(now) {
  const midnight = Math.floor(now / day) * day;
  return midnight - ((new Date(midnight).getUTCDay() + 6) % 7) * day;
}
function quarter(now) {
  const date = new Date(now);
  return Date.UTC(date.getUTCFullYear(), 3 * Math.floor(date.getUTCMonth() / 3), 1);
}
async function member(db, club, id) {
  const found = await first(db, `SELECT ${clubFields} FROM clubs c JOIN club_members m
    ON m.club_id=c.id WHERE c.id=? AND m.user_id=?`, club, id);
  if (!found) throw cupError(404, 'Club membership required.');
  return found;
}
const grace = 30 * 60000;
async function plans(db, id, now) {
  return rows(db,`SELECT s.id,c.id clubID,c.name clubName,s.surface,s.starts_at startsAt,
      s.proposer proposer,s.accepted,u.id opponent,COALESCE(p.display_name,'Club member') opponentName
    FROM club_plans s JOIN clubs c ON c.id=s.club_id
    JOIN users u ON u.id=CASE WHEN s.a=?1 THEN s.b ELSE s.a END
    LEFT JOIN player_profiles p ON p.user_id=u.id
    WHERE (s.a=?1 OR s.b=?1) AND s.starts_at>?2 ORDER BY s.starts_at`,id,now-grace);
}
async function schedule(db, club, actor, data, now, room) {
  const {action,startsAt,surface} = data ?? {};
  const changed = () => cupError(409,'This challenge changed or expired. Refresh your clubs.');
  if (action==='propose' || action==='counter') {
    if (!Number.isSafeInteger(startsAt) || startsAt<=now || startsAt>now+30*day)
      throw cupError(400,'Choose a future time within 30 days.');
    if (!['hard','grass','clay'].includes(surface)) throw cupError(400,'Choose a court surface.');
  }
  if (action==='propose') {
    const other = field(data.opponent,'Opponent');
    if (other===actor) throw cupError(400,'Choose another player.');
    await member(db,club.id,other);
    const [a,b] = [actor,other].sort();
    const result = await db.batch([
      db.prepare('DELETE FROM club_plans WHERE starts_at<=?').bind(now-grace),
      db.prepare(`INSERT OR IGNORE INTO club_plans(id,club_id,a,b,proposer,starts_at,surface)
        VALUES(?,?,?,?,?,?,?)`).bind(crypto.randomUUID(),club.id,a,b,actor,startsAt,surface)
    ]);
    if (!result[1].meta.changes) throw cupError(409,'You already have a match planned together. Check My Clubs.');
    return ok;
  }
  const id = field(data?.id,'Challenge');
  const plan = await first(db,`SELECT * FROM club_plans WHERE id=? AND club_id=?
    AND ? IN (a,b) AND starts_at>?`,id,club.id,actor,now-grace);
  if (!plan) throw cupError(404,'This challenge is unavailable.');
  let result;
  if (action==='cancel') {
    result = await db.prepare('DELETE FROM club_plans WHERE id=? AND opener IS NULL').bind(id).run();
  } else if (action==='counter' && plan.proposer!==actor) {
    result = await db.prepare(`UPDATE club_plans SET id=?,proposer=?,starts_at=?,surface=?
      WHERE id=? AND accepted=0`).bind(crypto.randomUUID(),actor,startsAt,surface,id).run();
  } else if (action==='accept' && plan.proposer!==actor) {
    result = await db.prepare('UPDATE club_plans SET accepted=1 WHERE id=? AND accepted=0').bind(id).run();
  } else if (action==='open' && plan.accepted) {
    if (now<plan.starts_at-10*60000) throw cupError(409,'The court opens 10 minutes before your match.');
    // Only the first player creates the court. A retry uses the same draw key.
    const claim = await db.prepare(`UPDATE club_plans SET opener=? WHERE id=? AND accepted=1
      AND (opener IS NULL OR opener=?)`).bind(actor,id,actor).run();
    if (!claim.meta.changes) throw changed();
    const opponent = actor===plan.a ? plan.b : plan.a;
    const cup = await openDraw(db,club,actor,{requestID:id,opponent,surface:plan.surface,avatar:data.avatar},now,room);
    await db.prepare('DELETE FROM club_plans WHERE id=?').bind(id).run();
    return {code:cup.code};
  } else throw changed();
  if (!result.meta.changes) throw changed();
  return ok;
}

async function rivalry(db, club, params, now) {
  const left = field(params.get('left'),'First player'), right = field(params.get('right'),'Second player');
  const period = params.get('period') ?? 'all';
  const offset = Number(params.get('offset') ?? 0);
  if (left===right || !['all','season'].includes(period) || !Number.isSafeInteger(offset) || offset<0)
    throw cupError(400,'Choose two members and a valid period and page.');
  const people = await rows(db,`SELECT ${personFields} FROM club_members m JOIN users u ON u.id=m.user_id
    LEFT JOIN player_profiles p ON p.user_id=u.id WHERE m.club_id=? AND m.user_id IN (?,?)`,club,left,right);
  if (people.length!==2) throw cupError(404,'Both players must be current members.');
  const args = [left,right,club,period==='season'?quarter(now):0,now];
  const games = `WITH games AS (
    SELECT h.code,h.match_id matchID,h.completed_at completedAt,c.surface,
      CASE WHEN h.player0=?1 THEN score0 ELSE score1 END l,
      CASE WHEN h.player0=?1 THEN score1 ELSE score0 END r,
      ((winner=0 AND player0=?1) OR (winner=1 AND player1=?1)) won
    FROM club_human_results h LEFT JOIN club_courts c ON c.code=h.code
    WHERE ((player0=?1 AND player1=?2) OR (player0=?2 AND player1=?1))
      AND club_id=?3 AND completed_at BETWEEN ?4 AND ?5)`;
  const order = 'completedAt DESC,code,matchID';
  // Read summary and page from the same snapshot, even while a result arrives.
  const [summary,page,courts] = await db.batch([
    db.prepare(games+`, ranked AS (SELECT *,ROW_NUMBER() OVER (ORDER BY ${order}) n,
      FIRST_VALUE(won) OVER (ORDER BY ${order}) latest FROM games)
      SELECT COUNT(*) matches,TOTAL(won) leftWins,TOTAL(l) leftPoints,TOTAL(r) rightPoints,
        COALESCE(MIN(CASE WHEN won<>latest THEN n-1 END),COUNT(*)) streak,
        (SELECT l||'–'||r FROM games ORDER BY abs(l-r),l+r DESC,${order} LIMIT 1) closest
      FROM ranked`).bind(...args),
    db.prepare(games+` SELECT * FROM games ORDER BY ${order} LIMIT 21 OFFSET ?6`).bind(...args,offset),
    db.prepare(games+` SELECT surface, SUM(won) wins,COUNT(*) matches FROM games
      WHERE surface IS NOT NULL GROUP BY surface ORDER BY surface`).bind(...args)
  ]);
  const name = key=>personName(people.find(p=>p.id===key));
  return {...summary.results[0],courts:courts.results,leftName:name(left),rightName:name(right),
    games:page.results.slice(0,20),more:page.results.length>20};
}

async function directory(db, id, now) {
  const [clubs, invitations, requests, challenges, scheduled, reminders, fixtures, alerts] = await Promise.all([
    rows(db, `SELECT ${clubFields},
      COUNT(CASE WHEN h.completed_at>=? THEN 1 END) AS activity, MAX(h.completed_at) AS latestMatch
      FROM club_members m JOIN clubs c ON c.id=m.club_id
      LEFT JOIN club_draws d ON d.club_id=c.id
      LEFT JOIN club_matches h ON h.code=d.code AND h.reason IN ('played','simulated')
      WHERE m.user_id=? GROUP BY c.id ORDER BY m.joined_at DESC,activity DESC,latestMatch DESC,c.name,c.id`, now - 30 * day, id),
    rows(db, `SELECT ${clubFields} FROM clubs c JOIN club_admissions a ON a.club_id=c.id
      WHERE a.user_id=? AND a.kind='invite' ORDER BY a.created_at DESC`, id),
    rows(db, "SELECT club_id AS id FROM club_admissions WHERE user_id=? AND kind='request'", id),
    rows(db, `SELECT d.code,c.name AS clubName,c.id AS clubID,d.title,
      COALESCE(p.display_name,'Club member') AS challenger FROM club_draws d
      JOIN clubs c ON c.id=d.club_id JOIN club_members m ON m.club_id=c.id AND m.user_id=?
      LEFT JOIN player_profiles p ON p.user_id=d.host_id WHERE ((d.kind='challenge' AND d.opponent_id=?) OR
        (d.kind='tournament' AND EXISTS(SELECT 1 FROM draw_invites i WHERE i.code=d.code AND i.player=m.user_id)
          AND NOT EXISTS(SELECT 1 FROM cup_memberships b WHERE b.cup_code=d.code AND b.user_id=m.user_id))) AND d.status='lobby' AND d.expires_at>? ORDER BY d.created_at DESC`, id, id, now),
    plans(db,id,now),
    rows(db,`SELECT r.club_id clubID,r.starts FROM club_rsvp r JOIN club_weekly w ON w.club_id=r.club_id
      WHERE r.user_id=? AND r.remind=1 AND r.starts BETWEEN ? AND ?`,id,now,now+1800000),
    rows(db,`SELECT n.club_id clubID,n.roster,t.night,t.slot,t.starts,t.accepted,t.proposer
      FROM fixture_times t JOIN club_nights n ON n.id=t.night JOIN club_members m ON m.club_id=n.club_id
      LEFT JOIN club_fixtures f ON f.night=n.id AND f.slot=t.slot
      WHERE m.user_id=? AND n.closed=0 AND t.starts>=? AND f.code IS NULL
      AND EXISTS(SELECT 1 FROM json_each(n.roster) WHERE value=m.user_id) ORDER BY t.starts LIMIT 25`,id,now-3600000),
    first(db,'SELECT 1 FROM club_alert_preferences WHERE user_id=? LIMIT 1',id)
  ]);
  return {hasAlerts:!!alerts, clubs, invitations, requests: requests.map(r => r.id), challenges, scheduled, reminders,
    fixtures:fixtures.flatMap(({roster,...fixture})=>{
      const players=JSON.parse(roster), pair=players.length===2?players:pairs(players)[fixture.slot];
      return pair?.includes(id)?[fixture]:[];
    })};
}
async function search(db, query) {
  if (!query.trim()) return [];
  const term = field(query, 'Search');
  return rows(db, `SELECT id,name,city,state,country,visibility FROM clubs
    WHERE visibility='public' AND instr(search_key,?)
    ORDER BY name,id LIMIT 40`, term.toLowerCase());
}
function clubSettings(data) {
  const name = field(data?.name, 'Club name');
  const location = (value,label) => data.visibility==='private' &&
    (value==null || (typeof value==='string' && !value.trim())) ? '' : field(value,label);
  const city = location(data.city,'City');
  const state = location(data.state, 'State'), country = location(data.country, 'Country');
  if (!['public','private'].includes(data.visibility)) throw cupError(400, 'Choose Public or Private.');
  return {name,city,state,country,visibility:data.visibility,searchKey:[name,city,state,country].join('\n').toLowerCase()};
}
async function create(db, id, data, now) {
  const {name,city,state,country,visibility,searchKey}=clubSettings(data);
  const club = crypto.randomUUID();
  const result = await db.prepare('INSERT OR IGNORE INTO clubs VALUES(?,?,?,?,?,?,?,?,?)')
    .bind(club, name, city, state, country, visibility, id, now, searchKey).run();
  if (!result.meta.changes) throw cupError(409, 'Transfer your current club before creating another.');
  return {id: club};
}
async function admit(db, club, actor, target, kind, accept, now) {
  // The selection and write share a transaction. For requests the current
  // administrator must still be the actor when the decision is committed.
  const predicate = `club_id=? AND user_id=? AND kind=? AND
    (?=user_id OR EXISTS(SELECT 1 FROM clubs WHERE id=club_id AND admin_id=?))`;
  const args = [club, target, kind, actor, kind === 'request' ? actor : ''];
  const statements = [];
  if (accept) statements.push(db.prepare(`INSERT OR IGNORE INTO club_members
    SELECT club_id,user_id,? FROM club_admissions WHERE ${predicate}`).bind(now, ...args));
  statements.push(db.prepare(`DELETE FROM club_admissions WHERE ${predicate}`).bind(...args));
  const results = await db.batch(statements);
  if (!results.at(-1).meta.changes
    && !(accept && await first(db, 'SELECT 1 FROM club_members WHERE club_id=? AND user_id=?', club, target))) {
    throw cupError(404, 'This invitation or request is no longer available.');
  }
  return ok;
}
async function makeInviteLink(db, club, actor, now) {
  const token = randomToken();
  const expiresAt = now + day;
  const results = await db.batch([
    db.prepare('DELETE FROM club_invite_links WHERE expires_at<=?').bind(now),
    db.prepare(`INSERT INTO club_invite_links(token_hash,club_id,issued_by,expires_at)
      SELECT ?,id,admin_id,? FROM clubs WHERE id=? AND admin_id=?`)
      .bind(await digest(token),expiresAt,club,actor)
  ]);
  if (!results[1].meta.changes) throw cupError(403,'Only the club admin can send an invitation link.');
  return {token,expiresAt};
}

async function inviteLinkPreview(db, hash, actor, now) {
  const row = await first(db, `SELECT ${clubFields},l.expires_at AS expiresAt,l.decided_by AS decidedBy,l.decision,
    p.display_name AS displayName,u.email_mask AS alias,
    (SELECT COUNT(*) FROM club_members WHERE club_id=c.id) AS memberCount,
    EXISTS(SELECT 1 FROM club_members WHERE club_id=c.id AND user_id=?) AS isMember
    FROM club_invite_links l JOIN clubs c ON c.id=l.club_id
    JOIN users u ON u.id=c.admin_id LEFT JOIN player_profiles p ON p.user_id=c.admin_id
    WHERE l.token_hash=?`,actor ?? null,hash);
  if (!row || (row.decision && row.decidedBy!==actor) || (row.expiresAt<=now && !row.decision)) {
    throw cupError(404,'This club invitation has expired or is no longer available.');
  }
  const {expiresAt,decision,isMember,memberCount,displayName,alias,decidedBy,...club} = row;
  return {club,expiresAt,memberCount,adminName:personName({displayName,alias}),status:isMember?'member':(decision ?? 'pending')};
}

export async function clubInviteLink(db, token, actor, method, read, now=Date.now()) {
  const hash = await digest(token);
  // A public link never consumes an approval slot. Recheck the hash and
  // expiry at insertion so a replacement or revocation wins over a stale preview.
  const group=await first(db,`SELECT ${clubFields},g.expires expiresAt,g.remaining,g.direct,
    p.display_name displayName,u.email_mask alias,
    (SELECT COUNT(*) FROM club_members WHERE club_id=c.id) memberCount,
    EXISTS(SELECT 1 FROM club_members WHERE club_id=c.id AND user_id=?1) joined,
    EXISTS(SELECT 1 FROM club_admissions WHERE club_id=c.id AND user_id=?1 AND kind='request') requested
    FROM (
      SELECT club_id,expires,remaining,0 direct FROM club_groups WHERE hash=?2 AND expires>?3
      UNION ALL
      SELECT club_id,expires_at,NULL,1 FROM club_public_links WHERE token_hash=?2 AND expires_at>?3
    ) g JOIN clubs c ON c.id=g.club_id JOIN users u ON u.id=c.admin_id
    LEFT JOIN player_profiles p ON p.user_id=u.id`,actor ?? null,hash,now);
  if (group) {
    const {expiresAt,remaining,direct,displayName,alias,memberCount,joined,requested,...club}=group;
    const result={club,expiresAt,memberCount,adminName:personName({displayName,alias}),
      ...(direct ? {publicLink:true} : {group:true})};
    if (direct) {
      if (joined || method==='GET') return {...result,status:joined?'member':'pending'};
      const accept=(await read())?.accept;
      if (accept===false) return {...result,status:'declined'};
      if (!actor || accept!==true) throw cupError(400,'Choose whether to join the club.');
      const [, , membership]=await db.batch([
        db.prepare(`INSERT OR IGNORE INTO club_members(club_id,user_id,joined_at)
          SELECT club_id,?,? FROM club_public_links WHERE token_hash=? AND expires_at>?`).bind(actor,now,hash,now),
        db.prepare(`DELETE FROM club_admissions WHERE club_id=?1 AND user_id=?2
          AND EXISTS(SELECT 1 FROM club_members WHERE club_id=?1 AND user_id=?2)`).bind(club.id,actor),
        db.prepare(`SELECT COUNT(*) total FROM club_members WHERE club_id=?1
          HAVING MAX(user_id=?2)=1`).bind(club.id,actor)
      ]);
      if (!membership.results.length) throw cupError(404,'This public link is no longer available.');
      return {...result,status:'member',memberCount:membership.results[0].total};
    }
    if(joined || requested) return {...result,status:joined?'member':'requested'};
    if(!remaining) throw cupError(410,'Ask the administrator for a new group link.');
    if(method==='GET') return {...result,status:'pending'};
    const accept=(await read())?.accept;
    if(accept===false) return {...result,status:'declined'};
    if(accept!==true || !actor) throw cupError(400,'Choose whether to request access.');
    const [added]=await db.batch([
      db.prepare(`INSERT OR IGNORE INTO club_admissions SELECT club_id,?1,'request',?2 FROM club_groups
        WHERE hash=?3 AND expires>?2 AND remaining>0 AND NOT EXISTS
          (SELECT 1 FROM club_members m WHERE m.club_id=club_groups.club_id AND user_id=?1)`).bind(actor,now,hash),
      db.prepare('UPDATE club_groups SET remaining=remaining-1 WHERE hash=? AND changes()=1').bind(hash)
    ]);
    if(!added.meta.changes) throw cupError(409,'Refresh this invitation or check My Clubs.');
    return {...result,status:'requested'};
  }
  if (method==='GET') return inviteLinkPreview(db,hash,actor,now);
  if (method!=='POST') throw cupError(405,'Method not allowed.');
  const body = await read();
  if (typeof body?.accept!=='boolean') throw cupError(400,'Choose whether to accept or decline.');
  const decision = body.accept ? 'accepted' : 'declined';
  await db.prepare(`UPDATE club_invite_links SET decision=?,decided_by=?,decided_at=?
    WHERE token_hash=? AND decision IS NULL AND expires_at>?
    AND EXISTS(SELECT 1 FROM clubs WHERE id=club_id AND admin_id=issued_by)
    AND NOT EXISTS(SELECT 1 FROM club_members WHERE club_id=club_invite_links.club_id AND user_id=?)`)
    .bind(decision,actor,now,hash,now,actor).run();
  const reply = await inviteLinkPreview(db,hash,actor,now);
  if (reply.status !== 'member' && reply.status !== decision) throw cupError(409,'This invitation already has a response.');
  return reply;
}

async function stats(db, club, now, start, week) {
  const seasonEnd = start == null ? now + 1 : new Date(start).setUTCMonth(new Date(start).getUTCMonth() + 3);
  const bounds = [club, start ?? 0, seasonEnd];
  const [records, head, weeks, seasons] = await Promise.all([
    rows(db, `WITH games AS (SELECT * FROM club_human_results WHERE club_id=? AND completed_at>=? AND completed_at<?),
        sides AS (SELECT player0 id,winner=0 won FROM games UNION ALL SELECT player1,winner=1 FROM games)
      SELECT ${personFields},COUNT(*) matches,SUM(won) wins FROM sides s JOIN users u ON u.id=s.id
      LEFT JOIN player_profiles p ON p.user_id=u.id GROUP BY u.id ORDER BY wins DESC,matches,u.id`, ...bounds),
    rows(db, `SELECT min(player0,player1) AS leftID,max(player0,player1) AS rightID,
      SUM((winner=0 AND player0<player1) OR (winner=1 AND player1<player0)) AS leftWins,COUNT(*) AS matches
      FROM club_human_results h WHERE club_id=? AND completed_at>=? AND completed_at<?
        AND player0 IN (SELECT user_id FROM club_members WHERE club_id=h.club_id)
        AND player1 IN (SELECT user_id FROM club_members WHERE club_id=h.club_id)
      GROUP BY leftID,rightID ORDER BY matches DESC,leftID,rightID`, ...bounds),
    rows(db, `WITH games AS (
      SELECT *, ROW_NUMBER() OVER(PARTITION BY CASE winner WHEN 0 THEN player0 ELSE player1 END
        ORDER BY completed_at,code,match_id) AS winNumber,
        SUM(CASE WHEN (winner=0 AND player0<player1) OR (winner=1 AND player1<player0) THEN 1 ELSE -1 END)
          OVER(PARTITION BY min(player0,player1),max(player0,player1) ORDER BY completed_at,code,match_id
               ROWS UNBOUNDED PRECEDING) AS lead
      FROM club_human_results WHERE club_id=?1 AND completed_at<?3)
      SELECT h.winNumber,h.lead,h.code,h.match_id AS matchID,h.score0,h.score1,h.player0,h.player1,h.winner,h.completed_at,
      COALESCE(p.display_name,h.name0) name0,COALESCE(q.display_name,h.name1) name1,
      CASE h.winner WHEN 0 THEN rank1-rank0 ELSE rank0-rank1 END AS upset
      FROM games h LEFT JOIN player_profiles p ON p.user_id=h.player0
      LEFT JOIN player_profiles q ON q.user_id=h.player1
      WHERE completed_at>=?2 ORDER BY completed_at DESC,h.code,h.match_id`, club, week, week + 7 * day),
    rows(db, `SELECT DISTINCT strftime('%Y',completed_at/1000,'unixepoch') AS year,
      ((CAST(strftime('%m',completed_at/1000,'unixepoch') AS INTEGER)-1)/3)*3 AS month
      FROM club_human_results WHERE club_id=? ORDER BY year DESC,month DESC`, club)
  ]);
  const leaders = records.map(r => ({id:r.id,name:personName(r),wins:r.wins,losses:r.matches-r.wins,matches:r.matches}));
  const ratio = leaders.filter(p=>p.matches>=minimumMatches).sort((a,b)=>
    b.wins * a.matches - a.wins * b.matches || b.matches - a.matches || a.id.localeCompare(b.id));
  const upsets = weeks.filter(r=>r.upset > 0).sort((a,b)=>b.upset-a.upset);
  const earned = new Map();
  for (const win of upsets) {
    const id = win['player'+win.winner];
    const player = earned.get(id) ?? {id,name:win['name'+win.winner],points:0,upsetWins:0};
    player.points += Math.round(win.upset*100)**2;
    player.upsetWins++;
    earned.set(id,player);
  }
  const awarded = [...earned.values()].sort((a,b)=>b.points-a.points || b.upsetWins-a.upsetWins || a.id.localeCompare(b.id))[0];
  const card = match => match ? {ids:[match.player0,match.player1],completedAt:match.completed_at,players:[match.name0,match.name1],score:[match.score0,match.score1],winner:match.winner,
    upset: match.upset > 0 ? Math.round(match.upset*100)/100 : null} : null;
  const firstWin=weeks.find(r=>r.winNumber===1);
  const tied=weeks.find(r=>r.lead===0);
  const closest = weeks.sort((a,b)=>Math.abs(a.score0-a.score1)/(a.score0+a.score1)-Math.abs(b.score0-b.score1)/(b.score0+b.score1))[0];
  return {wins:leaders.filter(p=>p.wins>0).slice(0,10),ratio,head,minimumMatches,
    season: quarter(now), seasons: [...new Set([quarter(now),...seasons.map(r=>Date.UTC(Number(r.year),r.month,1))])],
    recap:{week,firstWin:card(firstWin),tied:card(tied),biggest:card(upsets[0]),closest:card(closest),player:awarded ?? null}};
}
async function history(db, id, offset, liveAt = null) {
  const result = await rows(db, `SELECT h.code,h.match_id AS matchID,h.player0,h.player1,h.bot0,h.bot1,h.score0,h.score1,
    h.winner,h.status,h.reason,h.completed_at AS completedAt,d.title,d.kind,d.status AS drawStatus,
    (d.kind='challenge' OR EXISTS (SELECT 1 FROM club_matches r WHERE r.code=d.code AND r.match_id LIKE 'round-%')) AS rematchAllowed,
    COALESCE(p.display_name,CASE WHEN h.bot0=1 THEN h.name0 WHEN h.player0 IS NULL THEN 'Deleted player' ELSE h.name0 END) name0,
    COALESCE(q.display_name,CASE WHEN h.bot1=1 THEN h.name1 WHEN h.player1 IS NULL THEN 'Deleted player' ELSE h.name1 END) name1
    FROM club_matches h JOIN club_draws d ON h.code=d.code LEFT JOIN player_profiles p ON p.user_id=h.player0
    LEFT JOIN player_profiles q ON q.user_id=h.player1 WHERE d.club_id=?1 AND
      (CASE WHEN ?2 IS NULL THEN (h.completed_at IS NOT NULL OR d.status='playing')
        ELSE h.status='live' AND d.status='playing' AND d.expires_at>?2 AND d.kind='tournament' END)
    ORDER BY (h.completed_at IS NULL AND d.status='playing') DESC,
      (h.completed_at IS NULL) ASC,h.completed_at DESC,h.started_at DESC,d.created_at DESC,h.code,h.match_id
    LIMIT 31 OFFSET ?3`, id, liveAt, offset);
  return {matches:result.slice(0,30).map(m=>({...m,rematchAllowed:!!m.rematchAllowed,id:m.code+':'+m.matchID})), more:result.length>30};
}
async function detail(db, club, actor, now, start, week) {
  const [people, requests, draws, board, matches, live] = await Promise.all([
    rows(db,`SELECT ${personFields},COALESCE(${shown('r.points','r.practice_offset')},4) AS rank,
      NOT EXISTS(SELECT 1 FROM clubs WHERE admin_id=u.id) AS canAdmin
      FROM club_members m JOIN users u ON u.id=m.user_id LEFT JOIN player_profiles p ON p.user_id=u.id
      LEFT JOIN st_ratings r ON r.user_id=u.id WHERE m.club_id=? ORDER BY p.display_name,u.id`,club.id),
    actor === club.adminID ? rows(db,`SELECT ${personFields} FROM club_admissions a JOIN users u ON u.id=a.user_id
      LEFT JOIN player_profiles p ON p.user_id=u.id WHERE a.club_id=? AND a.kind='request' ORDER BY a.created_at,u.id`,club.id) : [],
    rows(db,`SELECT code,title,kind,status,created_at AS createdAt,
      (SELECT created_at FROM club_alert_events WHERE code=d.code AND kind='started') AS startedAt,host_id AS hostID,opponent_id AS opponentID,
      EXISTS(SELECT 1 FROM cup_memberships m WHERE m.cup_code=d.code AND m.user_id=?) AS enrolled
      FROM club_draws d WHERE club_id=? AND ((expires_at>? AND status IN ('lobby','playing'))
        OR (expires_at>? AND status='abandoned'))
      AND (kind='tournament' OR host_id=? OR opponent_id=?) ORDER BY created_at DESC`,actor,club.id,now,now-7*day,actor,actor),
    stats(db,club.id,now,start,week),
    history(db,club.id,0), history(db,club.id,0,now)
  ]);
  const peopleDTO = ({id,rank,canAdmin,...p}) => ({id,name:personName(p),rank,canAdmin:!!canAdmin});
  return {club, members:people.map(peopleDTO), requests:requests.map(peopleDTO),
    draws:draws.map(draw=>({...draw,enrolled:!!draw.enrolled})), board, history:matches, liveMatches:live.matches};
}
async function registerDraw(db, {code, clubID, host, opponent, kind, title, now}) {
  await db.prepare(`INSERT OR IGNORE INTO club_draws VALUES(?,?,?,?,?,?,'creating',?,?)`)
    .bind(code,clubID,host,opponent,kind,title,now,now+day).run();
  const draw = await first(db, 'SELECT club_id,kind,opponent_id,host_id FROM club_draws WHERE code=?',code);
  if (draw?.club_id !== clubID || draw.kind !== kind || (kind==='tournament' && draw.host_id!==host) ||
      (opponent && ![draw.host_id,draw.opponent_id].includes(opponent))) {
    throw cupError(409,'Draw code unavailable. Create a new draw.');
  }
}
async function openDraw(db, club, actor, data, now, room) {
  const challenge = data?.opponent != null;
  const opponent = challenge ? field(data.opponent,'Player ID') : null;
  if (challenge) {
    if (opponent === actor) throw cupError(400, 'Choose another club member.');
    await member(db,club.id,opponent);
  }
  if (!/^[a-f0-9-]{36}$/i.test(data?.requestID ?? '')) throw cupError(400, 'Missing draw request ID.');
  const title = challenge ? 'Club challenge' : field(data.title,'Tournament name');
  const hex = await digest(JSON.stringify(['club',club.id,actor,data.requestID,opponent,title]));
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const code = Array.from({length:8},(_,i)=>alphabet[parseInt(hex.slice(i*2,i*2+2),16)%32]).join('');
  const size = challenge ? 2 : (data.size === 8 ? 8 : 4);
  const invited=data.invited ?? [];
  if (!Array.isArray(invited) || invited.length>=size || new Set(invited).size!==invited.length ||
      invited.some(p=>typeof p!=='string'||p===actor) || (challenge && invited.length))
    throw cupError(400,'Invalid invitation list.');
  for(const player of invited) await member(db,club.id,player);
  const format = tournamentFormat(size, data.format);
  const surface = data.surface ?? 'hard';
  if (!['hard','clay','grass'].includes(surface)) throw cupError(400,'Choose a court surface.');
  await registerDraw(db,{code,clubID:club.id,host:actor,opponent,kind:challenge?'challenge':'tournament',title,now});
  const response = await room(code,'/create',{code,clubID:club.id,title,size,format,avatar:data.avatar,surface,level:'medium',adaptive:true,
    restrictedTo:challenge ? [actor,opponent] : undefined});
  const cup = await response.json();
  if (!response.ok) throw cupError(response.status,cup.error ?? 'Could not open the draw.');
  if (invited.length) await db.batch(invited.map(player=>db.prepare(`INSERT OR IGNORE INTO draw_invites
    SELECT ?,user_id FROM club_members WHERE club_id=? AND user_id=?`).bind(code,club.id,player)));
  await db.prepare('INSERT OR IGNORE INTO cup_memberships VALUES(?,?,?)').bind(actor,code,now).run();
  return cup;
}
export async function checkClubDrawAccess(db, code, id) {
  const draw = await first(db, 'SELECT * FROM club_draws WHERE code=?',code);
  if (!draw) return false;
  await member(db,draw.club_id,id);
  if (draw.kind==='challenge' && id!==draw.host_id && id!==draw.opponent_id) {
    throw cupError(404,'This challenge is reserved for its players.');
  }
  return true;
}
export async function registerRematch(db, actor, source, match, code) {
  if (!source.clubID) return;
  const opponent = match.playerIDs.find(id=>id!==actor);
  await Promise.all(match.playerIDs.map(id=>member(db,source.clubID,id)));
  await registerDraw(db,{code,clubID:source.clubID,host:actor,opponent,kind:'challenge',title:'Club rematch',now:Date.now()});
  if (match.reason==='played') await linkSeriesRematch(db,source.clubID,source.code,code,actor);
}
export async function writeClubMatches(db, cup) {
  const commands = [db.prepare('UPDATE club_draws SET status=?,expires_at=? WHERE code=? AND club_id=?')
    .bind(cup.status,cup.expiresAt,cup.code,cup.clubID)];
  if (['hard','clay','grass'].includes(cup.surface)) {
    commands.push(db.prepare(`INSERT OR IGNORE INTO club_courts SELECT code,? FROM club_draws
      WHERE code=? AND club_id=?`).bind(cup.surface,cup.code,cup.clubID));
  }
  for (const game of cup.matches) {
    const players = game.playerIDs.map(id=>cup.participants.find(p=>p.id===id));
    commands.push(db.prepare(`INSERT INTO club_matches
      SELECT ?,?,(SELECT id FROM users WHERE id=?),(SELECT id FROM users WHERE id=?),?,?,?,?,?,?,?,?,?,?,?,?,?,?
      WHERE EXISTS(SELECT 1 FROM club_draws WHERE code=? AND club_id=?)
      ON CONFLICT(code, match_id) DO UPDATE SET score0=excluded.score0,score1=excluded.score1,
        winner=excluded.winner,status=excluded.status,reason=excluded.reason,started_at=excluded.started_at,
        completed_at=excluded.completed_at,rank0=excluded.rank0,rank1=excluded.rank1`)
      .bind(cup.code,game.id,...players.map(p=>p.kind==='human'?p.id:null),
        ...players.map(p=>p.name),...players.map(p=>Number(p.kind==='bot')),...game.score,
        game.winnerID ? game.playerIDs.indexOf(game.winnerID) : null,game.status,game.reason,
        game.startedAt ?? null,game.completedAt ?? null,game.clubRanks?.[0] ?? null,game.clubRanks?.[1] ?? null,
        Date.now(),cup.code,cup.clubID));
  }
  const final=cup.matches.find(g=>g.id==='final');
  if (cup.status==='complete' && cup.participants.length>=4 && cup.participants.every(p=>p.kind==='human')
      && final?.reason==='played' && final.winnerID && final.completedAt) {
    commands.push(db.prepare(`INSERT OR IGNORE INTO club_champions
      SELECT d.code,u.id,? FROM club_draws d JOIN users u ON u.id=?
      WHERE d.code=? AND d.club_id=? AND d.kind='tournament'`)
      .bind(final.completedAt,final.winnerID,cup.code,cup.clubID));
  }
  await db.batch(commands);
}
async function guardDoubles(room,club,player) {
  const response=await room('club-doubles:'+club,'/doubles');
  if (!response.ok) throw cupError(409,'Could not verify active doubles. Try again.');
  const events=await response.json();
  if (events.some(e=>e.status==='playing' && (!player || e.teams.some(t=>t.players.includes(player)))))
    throw cupError(409,'Finish active doubles before changing membership.');
}

async function adminChange(db,club,user,action,data,room,now) {
  if (action==='edit') {
    const {name,city,state,country,visibility,searchKey}=clubSettings(data);
    const result=await db.prepare(`UPDATE clubs SET name=?,city=?,state=?,country=?,visibility=?,search_key=?
      WHERE id=? AND admin_id=?`).bind(name,city,state,country,visibility,searchKey,club.id,user).run();
    if (!result.meta.changes) throw cupError(403,'Only the current admin can edit this club.');
  } else if (action==='remove') {
    const player=field(data?.player,'Player ID');
    if (player===user) throw cupError(409,'Transfer administration before leaving.');
    await guardDoubles(room,club.id,player);
    const result=await db.prepare(`DELETE FROM club_members WHERE club_id=?1 AND user_id=?2
      AND EXISTS(SELECT 1 FROM clubs WHERE id=?1 AND admin_id=?3)
      AND NOT EXISTS(SELECT 1 FROM club_draws d LEFT JOIN cup_memberships m ON m.cup_code=d.code
        WHERE d.club_id=?1 AND d.status IN ('creating','lobby','playing') AND d.expires_at>?4
        AND (d.host_id=?2 OR d.opponent_id=?2 OR m.user_id=?2))`).bind(club.id,player,user,now).run();
    if (!result.meta.changes) throw cupError(409,'Check membership and finish or leave active draws before removal.');
  } else {
    if (data?.confirm!==club.name) throw cupError(400,'Enter the current club name to confirm deletion.');
    await guardDoubles(room,club.id,null);
    const result=await db.prepare(`DELETE FROM clubs WHERE id=? AND admin_id=? AND name=?
      AND NOT EXISTS(SELECT 1 FROM club_draws WHERE club_id=? AND status IN ('creating','lobby','playing') AND expires_at>?)`)
      .bind(club.id,user,club.name,club.id,now).run();
    if (!result.meta.changes) throw cupError(409,'Refresh your club and finish or cancel active draws before deleting.');
  }
  return ok;
}

export async function clubRoute(db, account, url, method, read, room, now=Date.now()) {
  const [, , clubID, action, extra] = url.pathname.split('/');
  if (extra != null) throw cupError(404,'Club action not found.');
  const id = account.id;
  if (method==='GET' && !clubID) return directory(db,id,now);
  if (method==='GET' && clubID==='search') return search(db,url.searchParams.get('q') ?? '');
  if (method==='POST' && !clubID) return create(db,id,await read(),now);
  if (method==='POST' && action==='request') {
    await db.prepare(`INSERT OR IGNORE INTO club_admissions SELECT id,?,'request',? FROM clubs
      WHERE id=? AND visibility='public' AND NOT EXISTS(SELECT 1 FROM club_members WHERE club_id=? AND user_id=?)`)
      .bind(id,now,clubID,clubID,id).run();
    if (!await first(db,"SELECT 1 FROM clubs WHERE id=? AND visibility='public'",clubID)) throw cupError(404,'Public club not found.');
    return ok;
  }
  if (method==='POST' && action==='invitation') {
    return admit(db,clubID,id,id,'invite',(await read())?.accept===true,now);
  }
  const club = await member(db,clubID,id);
  if (action==='nights' && method==='GET') return nightHub(db,club,id,now);
  if (action==='nights' && method==='POST') return nightAction(db,club,id,await read(),now,
    fields=>openDraw(db,club,id,fields,now,room));
  if (method==='GET' && action==='rivalry') return rivalry(db,clubID,url.searchParams,now);
  if (method==='POST' && action==='schedule') return schedule(db,club,id,await read(),now,room);
  if (action==='alerts' && ['GET','POST'].includes(method)) return preferences(db,clubID,id,method==='POST'?await read():null);
  if (method==='GET' && !action) {
    const param = url.searchParams.get('season');
    const start = param == null ? null : Number(param);
    if (start != null && (!Number.isSafeInteger(start) || quarter(start)!==start || start>quarter(now))) throw cupError(400,'Choose a season.');
    return detail(db,club,id,now,start,weekStart(now)-(url.searchParams.get('week')==='previous'?7*day:0));
  }
  if (method==='GET' && action==='history') {
    const offset = Number(url.searchParams.get('offset') ?? 0);
    if (!Number.isSafeInteger(offset) || offset<0) throw cupError(400,'Invalid match page.');
    return history(db,clubID,offset);
  }
  if (method==='POST' && action==='draw') return openDraw(db,club,id,await read(),now,room);
  if (method==='POST' && action==='leave') {
    if (club.adminID===id) throw cupError(409,'Transfer club administration before leaving.');
    await guardDoubles(room,clubID,id);
    const result = await db.prepare(`DELETE FROM club_members WHERE club_id=? AND user_id=?
      AND NOT EXISTS(SELECT 1 FROM club_draws d JOIN cup_memberships c ON c.cup_code=d.code
        WHERE d.club_id=? AND c.user_id=? AND d.expires_at>? AND d.status IN ('lobby','playing'))`)
      .bind(clubID,id,clubID,id,now).run();
    if (!result.meta.changes) throw cupError(409,'Leave or finish your active draws before leaving the club.');
    return ok;
  }
  if (club.adminID!==id) throw cupError(403,'Only the club admin can do that.');
  if (method==='POST' && ['edit','remove','delete'].includes(action))
    return adminChange(db,club,id,action,await read(),room,now);
  if (method==='POST' && (action==='group-link' || action==='public-link')) {
    const direct = action==='public-link';
    if ((await read())?.revoke===true) {
      const table = direct ? 'club_public_links' : 'club_groups';
      await db.prepare(`DELETE FROM ${table} WHERE club_id=?1 AND EXISTS
        (SELECT 1 FROM clubs WHERE id=?1 AND admin_id=?2)`).bind(clubID,id).run();
      return ok;
    }
    const token=randomToken(), expiresAt=now+day;
    const result=await db.prepare(direct
      ? 'INSERT OR REPLACE INTO club_public_links SELECT id,?,? FROM clubs WHERE id=? AND admin_id=?'
      : 'INSERT OR REPLACE INTO club_groups SELECT id,?,?,20 FROM clubs WHERE id=? AND admin_id=?')
      .bind(await digest(token),expiresAt,clubID,id).run();
    if (!result.meta.changes) throw cupError(403,'Admin only.');
    return {token,expiresAt};
  }
  if (method==='POST' && action==='invite-link') return makeInviteLink(db,clubID,id,now);
  if (method==='GET' && action==='players') {
    const term = field(url.searchParams.get('q'),'Search');
    const found = await rows(db,`SELECT ${personFields} FROM users u LEFT JOIN player_profiles p ON u.id=p.user_id
      WHERE (instr(lower(p.display_name),lower(?1)) OR u.id=?1)
        AND NOT EXISTS(SELECT 1 FROM club_members WHERE club_id=?2 AND user_id=u.id)
      ORDER BY p.display_name,u.id LIMIT 30`,term,clubID);
    return found.map(p=>({id:p.id,name:personName(p)}));
  }
  if (method==='POST' && ['invite','decision','transfer'].includes(action)) {
    const data = await read(), target = field(data?.player,'Player ID');
    if (action==='decision') return admit(db,clubID,id,target,'request',data.accept===true,now);
    if (action==='invite') {
      const result = await db.prepare(`INSERT INTO club_admissions
        SELECT c.id,u.id,'invite',? FROM clubs c JOIN users u ON u.id=?
        WHERE c.id=? AND c.admin_id=? AND NOT EXISTS(SELECT 1 FROM club_members m WHERE m.club_id=c.id AND m.user_id=u.id)
        ON CONFLICT(club_id,user_id) DO UPDATE SET kind='invite',created_at=excluded.created_at`)
        .bind(now,target,clubID,id).run();
      if (!result.meta.changes) throw cupError(409,'This player already belongs to the club or cannot be invited.');
      return ok;
    }
    const result = await db.prepare(`UPDATE clubs SET admin_id=?1 WHERE id=?2 AND admin_id=?3 AND ?1<>?3
      AND EXISTS(SELECT 1 FROM club_members WHERE club_id=?2 AND user_id=?1)
      AND NOT EXISTS(SELECT 1 FROM clubs WHERE admin_id=?1)`).bind(target,clubID,id).run();
    if (!result.meta.changes) throw cupError(409,'Choose a current member who does not administer a club.');
    return ok;
  }
  throw cupError(404,'Club action not found.');
}
