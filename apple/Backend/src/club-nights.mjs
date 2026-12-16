import {cupError} from './cup-rules.mjs';

const first = (db, sql, ...args) => db.prepare(sql).bind(...args).first();
const rows = async (db, sql, ...args) => (await db.prepare(sql).bind(...args).all()).results;
const week = 7*86400000;
const ok = {ok:true};
const conflict = message => cupError(409,message);
const validID = id => typeof id==='string' && /^[a-f0-9-]{36}$/i.test(id);

function pairs(players) {
  if (players.length===2) return [players,players,players];
  // Circle rotation with a bye for odd numbers. Disjoint matches can run together.
  const ring=[...players], result=[];
  if (ring.length%2) ring.push(null);
  for (let round=1;round<ring.length;round++) {
    for (let i=0;i<ring.length/2;i++) {
      const pair=[ring[i],ring[ring.length-1-i]];
      if (!pair.includes(null)) result.push(pair);
    }
    ring.splice(1,0,ring.pop());
  }
  return result;
}

export function nightCard(night, links, now) {
  const players=JSON.parse(night.roster), series=players.length===2;
  const table=players.map(id=>({id,wins:0,played:0,points:0,difference:0}));
  let finished=0;
  const fixtures=pairs(players).map(([a,b],slot)=>{
    const link=links.find(r=>r.slot===slot);
    const game={a,b,slot};
    if (link?.winner!=null) {
      const left=link.player0===a;
      game.score=left ? [link.score0,link.score1] : [link.score1,link.score0];
      game.winner=link.winner===0 ? link.player0 : link.player1;
      for (const [side,id] of [a,b].entries()) {
        const row=table.find(r=>r.id===id);
        row.wins+=Number(game.winner===id);
        row.played++;
        row.points+=game.score[side];
        row.difference+=game.score[side]-game.score[1-side];
      }
      finished++;
    } else if (link?.expires_at>now && ['lobby','playing'].includes(link.status)) {
      game.code=link.code;
    }
    return game;
  });
  const compare=(a,b)=>b.wins-a.wins || b.difference-a.difference || b.points-a.points;
  table.sort(compare);
  const complete=series ? table[0].wins===2 : finished===fixtures.length;
  const leaders=complete ? table.filter(r=>compare(r,table[0])===0).map(r=>r.id) : [];
  return {id:night.id,host:night.host,surface:night.surface,created:night.created,table,leaders,
    fixtures:series ? fixtures.slice(0,finished+Number(!complete)) : fixtures};
}

const scores=`SELECT f.*,d.status,d.expires_at,h.winner,h.score0,h.score1,h.player0,h.player1
 FROM club_fixtures f LEFT JOIN club_draws d ON d.code=f.code
 LEFT JOIN club_human_results h ON h.code=f.code AND h.match_id='final'`;
async function nextTime(db,club,now) {
  const saved=await first(db,'SELECT starts FROM club_weekly WHERE club_id=?',club);
  if (!saved) return null;
  return saved.starts+week*Math.max(0,Math.ceil((now-saved.starts)/week));
}
export async function nightHub(db,club,user,now) {
  const starts=await nextTime(db,club.id,now);
  const [available,nights,links,champions,reports]=await Promise.all([
    rows(db,'SELECT user_id id,remind FROM club_rsvp WHERE club_id=? AND starts=?',club.id,starts),
    rows(db,'SELECT * FROM club_nights WHERE club_id=? AND closed=0 ORDER BY created DESC',club.id),
    rows(db,scores+' JOIN club_nights n ON n.id=f.night WHERE n.club_id=? AND n.closed=0',club.id),
    rows(db,`SELECT c.code,c.player,c.completed,d.title FROM club_champions c JOIN club_draws d ON d.code=c.code
      WHERE d.club_id=? ORDER BY c.completed DESC`,club.id),
    club.adminID===user ? rows(db,`SELECT c.id,c.author,c.message FROM club_cheers c JOIN club_draws d ON d.code=c.code
      WHERE d.club_id=? AND c.reported=1 ORDER BY c.created DESC LIMIT 30`,club.id) : []
  ]);
  return {starts,available:available.map(p=>p.id),remind:available.some(p=>p.id===user && p.remind===1),
    nights:nights.map(n=>nightCard(n,links.filter(l=>l.night===n.id),now)),champions,reports};
}

export async function nightAction(db,club,user,data,now,open) {
  const {action,id,starts,players,surface,slot}=data ?? {};
  if (action==='weekly') {
    if (club.adminID!==user) throw cupError(403,'Only the admin sets the weekly time.');
    if (starts!==null && (!Number.isSafeInteger(starts) || starts<=now || starts>now+week))
      throw cupError(400,'Pick the first meeting within the next seven days.');
    const changed=await db.batch([
      db.prepare('DELETE FROM club_rsvp WHERE club_id=? AND EXISTS(SELECT 1 FROM clubs WHERE id=? AND admin_id=?)').bind(club.id,club.id,user),
      starts===null ? db.prepare('DELETE FROM club_weekly WHERE club_id=? AND EXISTS(SELECT 1 FROM clubs WHERE id=? AND admin_id=?)').bind(club.id,club.id,user)
        : db.prepare('INSERT OR REPLACE INTO club_weekly SELECT id,? FROM clubs WHERE id=? AND admin_id=?').bind(starts,club.id,user)
    ]);
    if (!changed[1].meta.changes) throw conflict('Refresh this club.');
    return ok;
  }
  if (action==='rsvp') {
    if (typeof data.available!=='boolean' || !starts || starts!==await nextTime(db,club.id,now)) throw conflict('The weekly time changed. Refresh this club.');
    if (data.available===true) await db.prepare('INSERT OR REPLACE INTO club_rsvp VALUES(?,?,?,?)')
      .bind(club.id,user,starts,Number(data.remind===true)).run();
    else await db.prepare('DELETE FROM club_rsvp WHERE club_id=? AND user_id=?').bind(club.id,user).run();
    return ok;
  }
  if (!validID(id)) throw cupError(400,'Invalid event ID.');
  if (action==='report' || action==='dismiss') {
    const dismiss=action==='dismiss';
    if (dismiss && user!==club.adminID) throw cupError(403,'Only the admin can resolve reports.');
    const result=await db.prepare(`UPDATE club_cheers SET reported=? WHERE id=? AND reported<>2 AND code IN
      (SELECT d.code FROM club_draws d JOIN clubs c ON c.id=d.club_id WHERE c.id=? AND (?=0 OR c.admin_id=?))`)
      .bind(dismiss?2:1,id,club.id,Number(dismiss),user).run();
    if (!result.meta.changes) throw cupError(404,'Cheer unavailable.');
    return ok;
  }
  if (action==='create') {
    if (!Array.isArray(players) || players.length<2 || players.length>8 || new Set(players).size!==players.length ||
        !players.includes(user) || players.some(p=>typeof p!=='string') || !['hard','clay','grass'].includes(surface))
      throw cupError(400,'Choose yourself and up to seven different club members.');
    const roster=JSON.stringify(players);
    await db.prepare(`INSERT OR IGNORE INTO club_nights(id,club_id,host,surface,created,roster)
      SELECT ?,?,?,?,?,? WHERE (SELECT COUNT(*) FROM club_members WHERE club_id=?
        AND user_id IN (SELECT value FROM json_each(?)))=?`).bind(id,club.id,user,surface,now,roster,club.id,roster,players.length).run();
    if (!await first(db,'SELECT 1 FROM club_nights WHERE id=? AND club_id=? AND host=? AND roster=? AND surface=?',id,club.id,user,roster,surface))
      throw conflict('Check the roster and try again.');
    return ok;
  }
  const night=await first(db,'SELECT * FROM club_nights WHERE id=? AND club_id=? AND closed=0',id,club.id);
  if (!night) throw cupError(404,'This event is no longer available.');
  if (action==='close' && user===night.host) {
    await db.prepare('UPDATE club_nights SET closed=1 WHERE id=?').bind(id).run();
    return ok;
  }
  if (action!=='open' || !Number.isSafeInteger(slot)) throw cupError(400,'Choose a fixture.');
  const links=await rows(db,scores+' WHERE f.night=?',id);
  const game=nightCard(night,links,now).fixtures[slot];
  if (!game || ![game.a,game.b].includes(user)) throw cupError(403,'Only the scheduled players can open this match.');
  if (game.winner) throw conflict('This match is already complete.');
  if (game.code) return {code:game.code};
  // A claim survives network retries. Only an expired or unplayed draw can be replaced.
  const prior=links.find(r=>r.slot===slot);
  if (prior?.code) await db.prepare(`DELETE FROM club_fixtures WHERE night=? AND slot=? AND code=?
    AND NOT EXISTS(SELECT 1 FROM club_human_results WHERE code=?)`).bind(id,slot,prior.code,prior.code).run();
  await db.prepare('INSERT OR IGNORE INTO club_fixtures(night,slot,opener,request) VALUES(?,?,?,?)')
    .bind(id,slot,user,crypto.randomUUID()).run();
  const claim=await first(db,'SELECT * FROM club_fixtures WHERE night=? AND slot=?',id,slot);
  if (claim?.opener!==user) throw conflict('Your opponent is opening the court. Refresh in a moment.');
  const cup=await open({opponent:user===game.a?game.b:game.a,requestID:claim.request,surface:night.surface,avatar:data.avatar});
  await db.prepare('UPDATE club_fixtures SET code=? WHERE night=? AND slot=? AND request=?').bind(cup.code,id,slot,claim.request).run();
  return {code:cup.code};
}

// The results screen and Club Nights can both initiate game two or three.
// They compete for the same unique fixture. A post-series rematch is standalone.
export async function linkSeriesRematch(db,club,source,code,actor) {
  const night=await first(db,`SELECT n.*,f.slot FROM club_nights n JOIN club_fixtures f ON n.id=f.night
    WHERE n.club_id=? AND f.code=? AND n.closed=0 AND json_array_length(n.roster)=2`,club,source);
  if (!night) return;
  const links=await rows(db,scores+' WHERE f.night=?',night.id);
  const card=nightCard(night,links,Date.now());
  const next=card.fixtures[night.slot+1];
  if (!card.fixtures[night.slot]?.winner || !next || next.winner) return;
  await db.prepare('INSERT OR IGNORE INTO club_fixtures(night,slot,opener,request,code) VALUES(?,?,?,?,?)')
    .bind(night.id,next.slot,actor,crypto.randomUUID(),code).run();
  if (!await first(db,'SELECT 1 FROM club_fixtures WHERE night=? AND slot=? AND code=?',night.id,next.slot,code)) {
    await db.prepare("DELETE FROM club_draws WHERE code=? AND club_id=? AND status='creating' AND host_id=?")
      .bind(code,club,actor).run();
    throw conflict('The next match is already set. Open it in Club Nights.');
  }
}
