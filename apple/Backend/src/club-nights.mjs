import {cupError} from './cup-rules.mjs';

const first = (db, sql, ...args) => db.prepare(sql).bind(...args).first();
const rows = async (db, sql, ...args) => (await db.prepare(sql).bind(...args).all()).results;
const week = 7*86400000;
const ok = {ok:true};
const conflict = message => cupError(409,message);
const validID = id => typeof id==='string' && /^[a-f0-9-]{36}$/i.test(id);

export function pairs(players) {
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
  const four=series && night.vote0!=null;
  const venues=['hard','clay','grass','hard',night.surface];
  const table=players.map(id=>({id,wins:0,played:0,points:0,difference:0}));
  let finished=0;
  const fixtures=(four ? Array(5).fill(players) : pairs(players)).map(([a,b],slot)=>{
    const link=links.find(r=>r.slot===slot);
    const game={a,b,slot,surface:four ? venues[slot] : night.surface};
    const time=night.times?.find(t=>t.slot===slot);
    if(time) Object.assign(game,time);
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
  const tied=four && finished===4 && table[0].wins===2;
  const complete=four ? finished>=4 && !tied : series ? table[0].wins===2 : finished===fixtures.length;
  const decider=tied && night.vote0 && night.vote1;
  const visible=four ? Math.min(4,finished+1)+Number(!!decider || finished===5) : finished+Number(!complete);
  const leaders=complete ? table.filter(r=>compare(r,table[0])===0).map(r=>r.id) : [];
  return {four,tied:!!tied,votes:four ? players.filter((_,i)=>night['vote'+i]) : [],id:night.id,host:night.host,surface:night.surface,created:night.created,table,leaders,
    fixtures:series ? fixtures.slice(0,visible) : fixtures};
}

const nightQuery='SELECT n.*,f.vote0,f.vote1 FROM club_nights n LEFT JOIN club_four f ON f.night=n.id ';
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
  const [available,nights,links,champions,reports,times]=await Promise.all([
    rows(db,'SELECT user_id id,remind FROM club_rsvp WHERE club_id=? AND starts=?',club.id,starts),
    rows(db,nightQuery+'WHERE club_id=? AND closed=0 ORDER BY created DESC',club.id),
    rows(db,scores+' JOIN club_nights n ON n.id=f.night WHERE n.club_id=? AND n.closed=0',club.id),
    rows(db,`SELECT c.code,c.player,c.completed,d.title FROM club_champions c JOIN club_draws d ON d.code=c.code
      WHERE d.club_id=? ORDER BY c.completed DESC`,club.id),
    club.adminID===user ? rows(db,`SELECT c.id,c.author,c.message FROM club_cheers c JOIN club_draws d ON d.code=c.code
      WHERE d.club_id=? AND c.reported=1 ORDER BY c.created DESC LIMIT 30`,club.id) : [],
    rows(db,'SELECT t.* FROM fixture_times t JOIN club_nights n ON t.night=n.id WHERE n.club_id=? AND n.closed=0',club.id)
  ]);
  return {starts,available:available.map(p=>p.id),remind:available.some(p=>p.id===user && p.remind===1),
    nights:nights.map(n=>nightCard({...n,times:times.filter(t=>t.night===n.id)},links.filter(l=>l.night===n.id),now)),champions,reports};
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
    if (data.remind!==undefined && typeof data.remind!=='boolean') throw cupError(400,'Invalid reminder setting.');
    // Repeating an RSVP for the same meetup must keep an explicit opt-out.
    if (data.available) await db.prepare(`INSERT INTO club_rsvp (club_id,user_id,starts,remind)
      VALUES(?1,?2,?3,COALESCE(?4,1))
      ON CONFLICT(club_id,user_id) DO UPDATE SET starts=excluded.starts,
        remind=CASE WHEN club_rsvp.starts=excluded.starts THEN COALESCE(?4,club_rsvp.remind) ELSE excluded.remind END`)
      .bind(club.id,user,starts,data.remind===undefined ? null : Number(data.remind)).run();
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
    if(data.four && players.length!==2) throw cupError(400,'Choose one rival.');
    const roster=JSON.stringify(players);
    await db.batch([db.prepare(`INSERT OR IGNORE INTO club_nights(id,club_id,host,surface,created,roster)
      SELECT ?,?,?,?,?,? WHERE (SELECT COUNT(*) FROM club_members WHERE club_id=?
        AND user_id IN (SELECT value FROM json_each(?)))=?`).bind(id,club.id,user,surface,now,roster,club.id,roster,players.length),
      db.prepare('INSERT INTO club_four(night) SELECT ? WHERE changes()=1 AND ?=1').bind(id,Number(data.four===true))]);
    if (!await first(db,'SELECT 1 FROM club_nights WHERE id=? AND club_id=? AND host=? AND roster=? AND surface=?',id,club.id,user,roster,surface))
      throw conflict('Check the roster and try again.');
    return ok;
  }
  const night=await first(db,nightQuery+'WHERE id=? AND club_id=? AND closed=0',id,club.id);
  if (!night) throw cupError(404,'This event is no longer available.');
  if (action==='close' && user===night.host) {
    await db.prepare('UPDATE club_nights SET closed=1 WHERE id=?').bind(id).run();
    return ok;
  }
  if (action==='vote') {
    const i=JSON.parse(night.roster).indexOf(user);
    const links=await rows(db,scores+' WHERE f.night=?',id);
    if(i<0 || !nightCard(night,links,now).tied) throw conflict('A decider needs a tied series.');
    await db.prepare(`UPDATE club_four SET vote${i}=1 WHERE night=?`).bind(id).run();
    return ok;
  }
  if (!['open','plan','confirm','unschedule'].includes(action) || !Number.isSafeInteger(slot)) throw cupError(400,'Choose a fixture.');
  const links=await rows(db,scores+' WHERE f.night=?',id);
  const game=nightCard(night,links,now).fixtures[slot];
  if (!game || ![game.a,game.b].includes(user)) throw cupError(403,'Only the scheduled players can open this match.');
  if (game.winner) throw conflict('This match is already complete.');
  if (game.code && action!=='open') throw conflict('The court is already open.');
  if (game.code) return {code:game.code};
  const plan=await first(db,'SELECT * FROM fixture_times WHERE night=? AND slot=?',id,slot);
  if(action==='plan') {
    if(!Number.isSafeInteger(starts)||starts<=now||starts>now+30*86400000) throw cupError(400,'Choose a time in the next 30 days.');
    await db.prepare('INSERT OR REPLACE INTO fixture_times VALUES(?,?,?,?,0)').bind(id,slot,starts,user).run();
    return ok;
  }
  if(action==='confirm' || action==='unschedule') {
    if(!plan || starts!==plan.starts || (action==='confirm' && plan.proposer===user)) throw conflict('Refresh the proposed time.');
    const query=action==='confirm'?'UPDATE fixture_times SET accepted=1':'DELETE FROM fixture_times';
    const r=await db.prepare(query+' WHERE night=? AND slot=? AND starts=? AND proposer=?').bind(id,slot,starts,plan.proposer).run();
    if(!r.meta.changes) throw conflict('The time changed.');
    return ok;
  }
  if(plan && (!plan.accepted || plan.starts-now>600000)) throw conflict('Confirm or clear the scheduled time first.');
  // A claim survives network retries. Only an expired or unplayed draw can be replaced.
  const prior=links.find(r=>r.slot===slot);
  if (prior?.code) await db.prepare(`DELETE FROM club_fixtures WHERE night=? AND slot=? AND code=?
    AND NOT EXISTS(SELECT 1 FROM club_human_results WHERE code=?)`).bind(id,slot,prior.code,prior.code).run();
  await db.prepare('INSERT OR IGNORE INTO club_fixtures(night,slot,opener,request) VALUES(?,?,?,?)')
    .bind(id,slot,user,crypto.randomUUID()).run();
  const claim=await first(db,'SELECT * FROM club_fixtures WHERE night=? AND slot=?',id,slot);
  if (claim?.opener!==user) throw conflict('Your opponent is opening the court. Refresh in a moment.');
  const cup=await open({opponent:user===game.a?game.b:game.a,requestID:claim.request,surface:game.surface,avatar:data.avatar});
  await db.prepare('UPDATE club_fixtures SET code=? WHERE night=? AND slot=? AND request=?').bind(cup.code,id,slot,claim.request).run();
  return {code:cup.code};
}

// The results screen and Club Nights can both initiate game two or three.
// They compete for the same unique fixture. A post-series rematch is standalone.
export async function linkSeriesRematch(db,club,source,code,actor) {
  const night=await first(db,`SELECT n.*,f.slot FROM club_nights n JOIN club_fixtures f ON n.id=f.night
    WHERE n.club_id=? AND f.code=? AND n.closed=0 AND json_array_length(n.roster)=2`,club,source);
  if (!night) return;
  if (await first(db,'SELECT 1 FROM club_four WHERE night=?',night.id) ||
      await first(db,'SELECT 1 FROM fixture_times WHERE night=? AND slot=?',night.id,night.slot+1)) return;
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
