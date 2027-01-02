import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {readFileSync,readdirSync} from 'node:fs';
import {digest} from '../src/apple-auth.mjs';
import {sendClubPushes} from '../src/club-alerts.mjs';
import worker from '../src/worker.mjs';
import {nightCard} from '../src/club-nights.mjs';
import {CupRoom} from '../src/cup-room.mjs';
import {startCup, recordResult} from '../src/cup-rules.mjs';

async function fixture() {
  const sql = new DatabaseSync(':memory:');
  const migrations = new URL('../migrations/', import.meta.url);
  for (const file of readdirSync(migrations).sort()) sql.exec(readFileSync(new URL(file,migrations),'utf8'));
  const db = {prepare(query) {
    const stmt = sql.prepare(query);
    // SQLite's native test driver binds numbered placeholders by name.
    const numbered = [...new Set(query.match(/\?\d+/g) ?? [])];
    const bound = (values = []) => {
      const params = numbered.length ? [Object.fromEntries(numbered.map(n=>[n,values[Number(n.slice(1))-1]]))] : values;
      return {read:stmt.columns().length>0,bind: (...args) => bound(args), run: () => ({meta:stmt.run(...params)}),
        first: () => stmt.get(...params), all: () => ({results:stmt.all(...params)})};
    };
    return bound();
  }, async batch(commands) {
    sql.exec('BEGIN');
    try { const results = commands.map(cmd=>cmd.read?cmd.all():cmd.run()); sql.exec('COMMIT'); return results; }
    catch (error) { sql.exec('ROLLBACK'); throw error; }
  }};
  const tokens = {};
  for (const [i,id] of ['a','b','c','d','e'].entries()) {
    const token = (i+1).toString().repeat(64); tokens[id] = token;
    sql.prepare('INSERT INTO users VALUES(?,?,?,1)').run(id,'apple-'+id,'alias');
    sql.prepare('INSERT INTO player_profiles(user_id,first_name,last_name) VALUES(?,?,?)').run(id,id.toUpperCase(),'Player');
    sql.prepare('INSERT INTO auth_sessions VALUES(?,?,?)').run(await digest(token),id,Date.now()+60000);
  }
  const rooms = new Map();
  const env = {DB:db,CUPS:{idFromName:code=>code,get:code=>{
    if (!rooms.has(code)) {
      const saved=new Map();
      const storage = {get:async k=>structuredClone(saved.get(k)),put:async(k,v)=>saved.set(k,structuredClone(v)),
        list:async ({prefix})=>new Map([...saved].filter(([k])=>k.startsWith(prefix))),setAlarm:async()=>{}};
      rooms.set(code,new CupRoom({storage,blockConcurrencyWhile:fn=>fn(),getWebSockets:()=>[]},env));
    }
    return rooms.get(code);
  }}};
  async function api(id,path,data,status=200) {
    const headers = id ? {Authorization:'Bearer '+tokens[id], 'X-Cup-Version':'3'} : {};
    const response = await worker.fetch(new Request('https://local.test'+path,
      {method:data===undefined?'GET':'POST',headers,body:data===undefined?undefined:JSON.stringify(data)}),env);
    const result = await response.json();
    assert.ok([status].flat().includes(response.status),JSON.stringify({path,result,expected:status,actual:response.status}));
    return result;
  }
  return {sql,api,rooms,env};
}
const clubFields = (name,visibility='public') => ({name,city:'Portland',state:'Oregon',country:'United States',visibility});
const create = (api,player,name,visibility) => api(player,'/clubs',clubFields(name,visibility));
const join = async (api,club,player,admin) => {
  await api(player,`/clubs/${club}/request`,{});
  await api(admin,`/clubs/${club}/decision`,{player,accept:true});
};

test('public discovery, private invitation, multiple memberships, and one admin per account', async () => {
  const {sql,api} = await fixture();
  try {
    await api(null,'/clubs',undefined,401);
    await api('a','/clubs',{name:'Incomplete'},400);
    const {id:open} = await create(api,'a','Net Rush Élite');
    const {id:privateClub} = await create(api,'b','Portland Private','private');
    for (const q of ['Net','élite','Portland','Oregon','United States']) {
      assert.deepEqual((await api('c','/clubs/search?q='+encodeURIComponent(q))).map(c=>c.id),[open]);
    }
    assert.deepEqual(await api('c','/clubs/search?q=Private'),[]);
    await api('c',`/clubs/${privateClub}`,undefined,404);
    await api('c',`/clubs/${privateClub}/request`,{},404);
    await api('a','/clubs',clubFields('Second club'),409);
    await api('c',`/clubs/${open}/request`,{});
    await api('d',`/clubs/${open}/decision`,{player:'c',accept:true},404);
    await api('a',`/clubs/${open}/decision`,{player:'c',accept:false});
    assert.deepEqual((await api('c','/clubs')).requests,[]);
    await join(api,open,'c','a');
    await join(api,open,'b','a');
    await api('a',`/clubs/${open}/transfer`,{player:'b'},409);
    await api('b',`/clubs/${privateClub}/invite`,{player:'c'});
    assert.deepEqual((await api('c','/clubs')).invitations.map(c=>c.id),[privateClub]);
    await api('d',`/clubs/${privateClub}/invitation`,{accept:true},404);
    await api('c',`/clubs/${privateClub}/invitation`,{accept:true});
    assert.deepEqual(new Set((await api('c','/clubs')).clubs.map(c=>c.id)),new Set([open,privateClub]));
    await api('a',`/clubs/${open}/transfer`,{player:'c'});
    const detail = await api('a',`/clubs/${open}`);
    assert.equal(detail.club.adminID,'c');
    assert.ok(detail.members.some(p=>p.id==='a'));
    await api('a',`/clubs/${open}/invite`,{player:'d'},403);
    await api('c','/clubs',clubFields('Not a second club'),409);
    await create(api,'a','Now available');
    assert.throws(() => sql.exec("DELETE FROM users WHERE id='c'"), /Transfer club administration/);
    await join(api,open,'e','c');
    sql.exec("DELETE FROM users WHERE id='c'");
    assert.equal((await api('e',`/clubs/${open}`)).club.adminID,'e');
    assert.equal((await api('a',`/clubs/${privateClub}`,undefined,404)).error,'Club membership required.');
  } finally { sql.close(); }
});

test('alert opt-outs persist and a new meetup RSVP defaults to a 30-minute reminder', async () => {
  const {sql,api} = await fixture();
  try {
    const {id} = await create(api,'a','Weekly');
    const path = '/clubs/'+id;
    await join(api,id,'b','a');
    for (const kind of ['challenge','created','started','live']) {
      await api('b',path+'/alerts',{kind,enabled:false});
    }
    await api('a',path+'/decision',{player:'b',accept:true});
    assert.deepEqual((await api('b',path+'/alerts')).enabled,[]);
    assert.equal((await api('b','/clubs')).hasAlerts,false);
    assert.equal((await api('a','/clubs')).hasAlerts,true);
    const starts = Date.now()+600000;
    const nights = path+'/nights';
    await api('a',nights,{action:'weekly',starts});
    const rsvp = {action:'rsvp',starts,available:true};
    await api('b',nights,rsvp);
    assert.equal((await api('b',nights)).remind,true);
    assert.deepEqual((await api('b','/clubs')).reminders,[{clubID:id,starts}]);
    await api('b',nights,{...rsvp,remind:false});
    await api('b',nights,rsvp);
    assert.equal((await api('b',nights)).remind,false);
    assert.deepEqual((await api('b','/clubs')).reminders,[]);
    await api('b',nights,{...rsvp,remind:true});
    await api('b',nights,{...rsvp,available:false});
    assert.deepEqual((await api('b','/clubs')).reminders,[]);
  } finally { sql.close(); }
});

test('club draw minimum, bot progression, membership, history, awards, rematches and activity', async () => {
  const {sql,api,rooms} = await fixture();
  try {
    const {id:club} = await create(api,'a','Active club');
    const {id:another} = await create(api,'d','Other club');
    await join(api,club,'b','a'); await join(api,club,'c','a'); await join(api,another,'a','d');
    const path = `/clubs/${club}`;
    const alerts = path+'/alerts';
    const feed = id=>api(id,'/club-alerts?after=0');
    await api('d',alerts,{kind:'live',enabled:true},404);
    for (const user of ['a','b','c']) {
      assert.deepEqual((await api(user,alerts)).enabled.sort(),['challenge','created','live','started']);
    }
    await api('a',alerts,{kind:'created',enabled:false});
    for (const kind of ['created','started']) await api('b',alerts,{kind,enabled:false});
    const tournament = await api('b',path+'/draw',{title:'Saturday Cup',size:4,requestID:crypto.randomUUID()});
    const cups = '/cups/'+tournament.code;
    assert.deepEqual((await feed('c')).events.map(e=>e.kind),['created']);
    await join(api,club,'e','a');
    assert.deepEqual((await feed('e')).events,[]);
    assert.deepEqual((await feed('b')).events,[]);
    await api('a',alerts,{kind:'created',enabled:true});
    assert.deepEqual((await feed('a')).events,[]);

    await api('d',cups+'/join',{},404);
    await api('b',cups+'/start',{},409);
    await api('a',cups+'/join',{});
    await api('a',cups+'/ready',{ready:true});
    const room = rooms.get(tournament.code);
    // Fixed draw pairs the two humans in one semifinal and both bots in the other.
    startCup(room.cup,'b',()=>0.999);
    await room.announce();
    const bot = room.cup.matches.find(m=>m.reason==='simulated'), human = room.cup.matches.find(m=>m.authorityID);
    assert.ok(bot); assert.equal(room.cup.participants.filter(p=>p.kind==='bot').length,2);
    let d = await api('a',path);
    assert.deepEqual(d.history.matches.map(m=>m.reason),[null,'simulated']);
    assert.equal(d.board.wins.length,0);
    assert.deepEqual(d.liveMatches,[]);
    human.status = 'live';
    human.startedAt = Date.now();
    await room.announce();
    await room.announce();
    assert.deepEqual((await feed('c')).events.map(e=>[e.kind,e.matchID]),[['started',''],['live',human.id]]);
    assert.deepEqual((await feed('b')).events,[]);
    await api('c',alerts,{kind:'live',enabled:false});
    assert.deepEqual((await feed('c')).events.map(e=>e.kind),['started']);
    assert.deepEqual((await api('a',path)).liveMatches.map(match=>match.matchID),[human.id]);
    sql.exec("INSERT INTO st_ratings(user_id,points) VALUES('b',4),('a',7) ON CONFLICT(user_id) DO UPDATE SET points=excluded.points");
    const sockets = human.playerIDs.map(userID => ({
      readyState:1, meta:{userID,matchID:human.id,expiresAt:Date.now()+60000,window:Date.now(),count:0},
      deserializeAttachment() { return this.meta; }, serializeAttachment(value) { this.meta=value; }, send() {}
    }));
    room.ctx.getWebSockets = () => sockets;
    for (const socket of sockets) await room.webSocketMessage(socket,JSON.stringify({type:'next',point:0}));
    assert.deepEqual(human.clubRanks,[4,7]);
    sql.exec("UPDATE st_ratings SET points=5 WHERE user_id IN ('a','b')");
    recordResult(room.cup,human.id,human.authorityID,[7,5]); await room.announce();
    const final = room.cup.matches.find(m=>m.id==='final');
    assert.ok(final.playerIDs.includes(bot.winnerID));
    d = await api('a',path);
    assert.equal(d.history.matches[0].matchID,'final');
    assert.equal(d.board.wins[0].id,'b');
    assert.equal(d.board.recap.biggest.upset,3);
    assert.equal(d.board.recap.player.name,'B Player');
    assert.equal(d.board.ratio.length,0);
    assert.equal(d.board.head[0].leftWins,0);
    recordResult(room.cup,'final',final.authorityID,[7,1]); await room.announce();
    assert.equal((await api('a',path)).board.wins[0].wins,1);
    assert.equal((await api('a','/clubs')).clubs.find(c=>c.id===club).activity,3);
    assert.equal((await api('a',path+'?week=previous')).board.recap.player,null);
    const challenge = await api('b',path+'/draw',{opponent:'a',requestID:crypto.randomUUID()});
    assert.ok((await api('a','/clubs')).challenges.find(c=>c.code===challenge.code));
    await api('c','/cups/'+challenge.code+'/join',{},404);
    const duel = await api('a','/cups/'+challenge.code+'/join',{});
    assert.equal(duel.status,'playing');
    assert.equal((await api('a','/cups/rematch',{code:tournament.code,match:human.id},403)).error,
      'Elimination matches do not offer rematches.');
    const duelRoom = rooms.get(duel.code);
    recordResult(duelRoom.cup,'final',duelRoom.cup.matches[0].authorityID,[7,5]);
    await duelRoom.announce();
    assert.equal((await api('a',path)).history.matches.find(m=>m.code===tournament.code && m.matchID===human.id).rematchAllowed,false);
    const rematch = await api('a','/cups/rematch',{code:duel.code,match:'final'});
    assert.equal(rematch.clubID,club);
    assert.ok((await api('b','/clubs')).challenges.find(c=>c.code===rematch.code));
    const accepted = await api('b','/cups/rematch',{code:duel.code,match:'final'});
    assert.equal(accepted.code,rematch.code);
    assert.equal(accepted.status,'playing');
    sql.prepare('DELETE FROM club_matches WHERE code=?').run(duel.code);

    // Keep five human matches in the preceding season and the played
    // Saturday semifinal in the current quarter.
    const now=new Date(), start=Date.UTC(now.getUTCFullYear(),3*Math.floor(now.getUTCMonth()/3),1);
    const insert=sql.prepare(`INSERT INTO club_matches(code,match_id,player0,player1,name0,name1,bot0,bot1,
      score0,score1,winner,status,reason,completed_at,rank0,rank1,recorded_at) VALUES(?,?,'a','b','A','B',0,0,7,0,0,'complete','played',?,7,4,?)`);
    for(let i=0;i<5;i++) insert.run(duel.code,'historical-'+i,start-86400000-i,start-86400000-i);
    d=await api('a',path);
    assert.equal(d.board.ratio[0].id,'a'); assert.equal(d.board.ratio[0].matches,6);
    const pairPath = path+'/rivalry?left=a&right=b';
    const all = await api('a',pairPath);
    assert.equal(all.matches,6);
    assert.equal(all.leftWins,5);
    assert.equal(all.streak,1);
    assert.equal(all.closest,'5–7');
    assert.equal((await api('a',pairPath+'&period=season')).matches,1);
    assert.equal((await api('a',pairPath+'&offset=5')).games.length,1);
    const current=await api('a',path+'?season='+start);
    assert.equal(current.board.ratio.length,0);
    assert.equal(current.board.wins[0].id,'b');
    const older=await api('a',path+'?season='+d.board.seasons[1]);
    assert.equal(older.board.ratio[0].wins,5);
    assert.equal(older.board.ratio[0].losses,0);
    for (let i=5;i<24;i++) insert.run(duel.code,'historical-'+i,start-86400000-i,start-86400000-i);
    const page1=await api('b',pairPath), page2=await api('b',pairPath+'&offset=20');
    assert.equal(page1.games.length,20);
    assert.equal(page1.more,true);
    assert.equal(page2.more,false);
    assert.equal(page2.leftWins,24);
    assert.equal(new Set([...page1.games,...page2.games].map(g=>g.code+':'+g.matchID)).size,25);
    assert.equal(page2.games.at(-1).matchID,'historical-23');
  } finally { sql.close(); }
});

test('a private invite leads to one shared rivalry result, even after retry and rematch creation', async () => {
  const {sql,api,rooms} = await fixture();
  try {
    const {id} = await create(api,'a','Family','private');
    const club = '/clubs/'+id;
    const {token} = await api('a',club+'/invite-link',{});
    const preview = '/club-invites/'+token;
    assert.equal((await api(null,preview)).status,'pending');
    assert.equal((await api('b',preview,{accept:true})).status,'member');
    assert.deepEqual((await api('b',club+'/alerts')).enabled.sort(),['challenge','created','live','started']);
    const challenge = await api('b',club+'/draw',{opponent:'a',requestID:crypto.randomUUID()});
    const duel = await api('a','/cups/'+challenge.code+'/join',{});
    assert.equal(duel.status,'playing');
    const room = rooms.get(duel.code);
    const match = room.cup.matches[0];
    recordResult(room.cup,match.id,match.authorityID,[9,7]);
    await room.announce();
    await room.announce();
    await api('a','/cups/rematch',{code:duel.code,match:match.id});
    const left = await api('a',club), right = await api('b',club);
    assert.deepEqual(left.board.head,right.board.head);
    assert.equal(left.board.head.length,1);
    const pair = left.board.head[0];
    assert.equal(pair.matches,1);
    assert.equal(pair.leftWins,Number(pair.leftID===match.winnerID));
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM club_human_results').get().n,1);
    await api('c',club,undefined,404);
  } finally { sql.close(); }
});

test('share links preview private clubs and accept, decline, expire and revoke once', async () => {
  const {sql,api} = await fixture();
  try {
    const {id:old} = await create(api,'b','Old club');
    const {id:club} = await create(api,'a','Courtside Family','private');
    await join(api,old,'c','b');
    sql.prepare('UPDATE club_members SET joined_at=1 WHERE club_id=? AND user_id=?').run(old,'c');
    const path = `/clubs/${club}/invite-link`;
    await api('c',path,{},404);
    const {token} = await api('a',path,{});
    assert.match(token,/^[a-f0-9]{64}$/);
    assert.equal(sql.prepare('SELECT token_hash FROM club_invite_links').get().token_hash,await digest(token));
    const link = '/club-invites/'+token;
    const preview = await api(null,link);
    assert.equal(preview.club.name,'Courtside Family');
    assert.equal(preview.club.city,'Portland');
    assert.equal(preview.adminName,'A Player');
    assert.equal(preview.memberCount,1);
    assert.equal(preview.status,'pending');
    await api(null,link,{accept:true},401);
    await api('c',link,{},400);
    assert.equal((await api('a',link,{accept:true})).status,'member');
    assert.equal((await api('c',link)).status,'pending');
    const response = await api('c',link,{accept:true});
    assert.equal(response.status,'member'); assert.equal(response.memberCount,2);
    assert.deepEqual((await api('c','/clubs')).clubs.map(c=>c.id),[club,old]);
    assert.equal((await api('c',link,{accept:true})).memberCount,2);
    await api('d',link,{accept:true},404);
    await api('c',path,{},403);

    const declined = '/club-invites/'+(await api('a',path,{})).token;
    assert.equal((await api('d',declined,{accept:false})).status,'declined');
    assert.equal((await api('d',declined)).status,'declined');
    assert.equal((await api('d','/clubs')).clubs.length,0);
    await api('d',declined,{accept:true},409);
    await api('e',declined,{accept:true},404);

    const racing = '/club-invites/'+(await api('a',path,{})).token;
    const claims = await Promise.all(['d','e'].map(id=>api(id,racing,{accept:true},[200,404])));
    assert.equal(claims.filter(result=>result.status==='member').length,1);
    assert.equal((await api('a','/clubs/'+club)).members.length,3);

    const expired = (await api('a',path,{})).token;
    sql.prepare('UPDATE club_invite_links SET expires_at=1 WHERE token_hash=?').run(await digest(expired));
    await api(null,'/club-invites/'+expired,undefined,404);
    const outstanding = (await api('a',path,{})).token;
    await api('a','/clubs/'+club+'/transfer',{player:'c'});
    await api(null,'/club-invites/'+outstanding,undefined,404);
    const fresh = (await api('c',path,{})).token;
    assert.equal((await api(null,'/club-invites/'+fresh)).adminName,'C Player');
  } finally { sql.close(); }
});

test('Club round robin uses the normal draw, history and human-only stats endpoints', async () => {
  const {sql,api,rooms} = await fixture();
  try {
    const {id} = await create(api,'a','Round Robin Club');
    await join(api,id,'b','a');
    const club = `/clubs/${id}`;
    const requestID = crypto.randomUUID();
    await api('a',club+'/draw',{title:'Wrong size',size:8,format:'roundRobin',requestID},400);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM club_draws').get().n,0);
    const draw = await api('a',club+'/draw',{title:'League Night',size:4,format:'roundRobin',requestID});
    assert.equal(draw.format,'roundRobin');
    const cups = `/cups/${draw.code}`;
    await api('b',cups+'/join',{avatar:'Faye'});
    await api('b',cups+'/ready',{ready:true});
    await api('a',cups+'/start',{});
    const room = rooms.get(draw.code);
    const played = [];
    while (room.cup.status === 'playing' && played.length < 8) {
      const game = room.cup.matches.find(candidate => candidate.status==='waiting');
      played.push(game.id);
      recordResult(room.cup,game.id,game.authorityID,[7,4]);
      await room.announce();
    }
    const result = await api('a',cups);
    assert.equal(result.matches.length,8);
    assert.equal(result.podium.length,4);
    assert.deepEqual(new Set(result.podium), new Set(result.participants.map(p => p.id)));
    const detail = await api('a',club);
    assert.equal(detail.history.matches.length,8);
    assert.equal((await api('a',club+'/nights')).champions.length,0);
    assert(detail.history.matches.find(game => game.matchID==='bronze'));
    const human = result.matches.filter(game => game.reason==='played' && ['a','b'].every(id => game.playerIDs.includes(id)));
    assert.equal(detail.board.wins.reduce((total,player) => total+player.wins,0),human.length);
    assert.equal(detail.board.head.reduce((total,pair) => total+pair.matches,0),human.length);
  } finally { sql.close(); }
});

test('a signed-in player can start one ranked match against a named avatar at a fixed tier', async () => {
  const {sql,api} = await fixture();
  try {
    const payload = {requestID:crypto.randomUUID(),rankedAvatar:true,level:'hard',surface:'hard'};
    const cup = await api('a','/cups',payload);
    assert.equal(cup.rankedAvatar,true);
    assert.equal(cup.status,'playing');
    assert.equal(cup.size,2);
    assert.equal(cup.matches.length,1);
    const bot = cup.participants.find(player=>player.kind==='bot');
    assert.equal(bot.avatarBot.level,'hard');
    assert.deepEqual(cup.matches[0].playerIDs,['a',bot.id]);
    assert.deepEqual(await api('a','/cups',payload),cup);
    await api('b',`/cups/${cup.code}/join`,{},409);
  } finally { sql.close(); }
});

test('completed local Practice and Grand Slam results combine with human Cup matches and sync once', async () => {
  const {sql,api} = await fixture();
  try {
    await api('a','/me');
    sql.prepare("UPDATE st_ratings SET human_matches=1 WHERE user_id='a'").run();
    sql.prepare(`INSERT INTO st_results
      (id,player0,player1,winner,score0,score1,before0,before1,after0,after1,matches0,matches1,created_at,applied)
      VALUES('human-easy','a','b',0,7,5,4,3.5,4,3.5,0,0,1,1)`).run();
    const make = (source,name,level,score,avatar,rating) => ({
      id:crypto.randomUUID(),playedAt:Date.now()-1000,source,name,level,score,avatar,rating,
      displayScore:score.join('–'),won:score[0]>score[1]
    });
    const matches = [
      make('Practice','Asha','easy',[7,5],'Woman'),
      make('Practice','Theo','hard',[5,7],'Man'),
      make('Local human','Player 2','medium',[7,4],undefined,4),
      make('Practice','Opponent','medium',[5,7]),
      make('Grand Slam','Ria','hard',[7,1],undefined,8.4)
    ];
    await api(null,'/me/match-results',{matches},401);
    await api('a','/me/match-results',{matches:[{...matches[0],source:'Recorded'}]},400);
    const synced = await api('a','/me/match-results',{matches});
    assert.deepEqual(new Set(synced.accepted),new Set(matches.map(m=>m.id)));
    const first = (await api('a','/me')).stRating;
    assert.deepEqual(first.avatarMatches,{easy:2,medium:2,hard:2});
    assert.equal(first.tentative,false);
    assert.equal(first.humanMatches,1);
    await api('a','/me/match-results',{matches});
    assert.deepEqual((await api('a','/me')).stRating,first);
    assert.deepEqual((await api('b','/me')).stRating.avatarMatches,{easy:0,medium:1,hard:0});
    const journal = (await api('a','/journal')).matches;
    assert.equal(journal.length,6);
    const theo=journal.find(row=>row.opponent==='Theo');
    assert.equal(theo.won,false);
    assert.equal(theo.source,'Practice');
    assert.equal(theo.displayScore,'5–7');
    assert.equal(sql.prepare("SELECT COUNT(*) n FROM avatar_bot_upsets").get().n,0);
  } finally { sql.close(); }
});


test('Tour results retry privately without changing STR or club records', async () => {
  const {sql,api} = await fixture();
  try {
    const before = await api('a','/me');
    assert.equal(before.tourJournal,true);
    assert.equal(before.expressJournal,true);
    assert.equal(before.fullTourJournal,true);
    const make = (eventID,score) => ({source:'Tour',id:crypto.randomUUID(),playedAt:Date.now()-1000,
      level:'hard',rating:8.4,score,displayScore:score.join('–'),won:score[0]>score[1],name:'Bea',eventID});
    const matches = [make('south_coast_250',[7,1]),make('major_01',[11,13]),make('major_01',[10,3]),
      make('roman_clay_1000',[8,6]),make('major_02',[10,8]),make('meadow_500',[2,7]),
      make('major_03',[10,4]),make('ohio_valley_1000',[7,0]),make('major_04',[9,11]),make('season_finals',[15,13])];
    for (const bad of [make('major_01',[7,1]),make('major_05',[10,0]),make('season_finals',[7,2]),make('meadow_500',[10,1]),make('south_coast_250',[10,3]),
        {...matches[1],won:true},{...matches[1],score:[4,10]}]) {
      await api('a','/me/match-results',{matches:[matches[0],bad]},400);
    }
    assert.equal((await api('a','/journal')).matches.length,0);
    for (let i=0;i<2;i++) await api('a','/me/match-results',{matches});
    const rows = (await api('a','/journal')).matches;
    assert.equal(rows.length,matches.length);
    assert.ok(rows.every(m=>m.source==='Tour'));
    for (const match of matches) {
      const row = rows.find(r=>r.id==='practice:'+match.id.toLowerCase());
      assert.equal(row.eventID,match.eventID);
      assert.equal(row.displayScore,match.displayScore);
      assert.equal(row.won,match.won);
    }
    assert.equal(rows.find(m=>m.eventID==='south_coast_250').displayScore,'7–1');
    assert.equal((await api('b','/journal')).matches.length,0);
    assert.deepEqual((await api('a','/me')).stRating,before.stRating);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM club_human_results').get().n,0);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM st_bot_results').get().n,0);
  } finally { sql.close(); }
});

test('major sync accepts either source and preserves the original result across upgrade retries', async () => {
  const {sql,api} = await fixture();
  try {
    await api('a','/me');
    const match = (source) => ({source,id:crypto.randomUUID(),playedAt:Date.now()-1000,
      level:'hard',rating:8.4,score:[10,8],displayScore:'10–8',won:true,name:'Bea'});
    const matches = [match('Grand Slam'),match('Major')];
    await api('a','/me/match-results',{matches});
    const first = (await api('a','/me')).stRating;
    const retry = matches.map(m=>({...m,source:'Major'}));
    await api('a','/me/match-results',{matches:retry});
    assert.deepEqual((await api('a','/me')).stRating,first);
    const journal = (await api('a','/journal')).matches;
    assert.equal(journal.length,2);
    assert.deepEqual(journal.map(row=>row.source).sort(),['Grand Slam','Major']);
    assert.equal(first.humanMatches,0);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM club_human_results').get().n,0);
  } finally { sql.close(); }
});

test('club pushes target active subscribed sessions and advance the device cursor', async t => {
  const {sql,api,env} = await fixture();
  try {
    const {id} = await create(api,'a','Court Club');
    await join(api,id,'b','a');
    assert.equal((await api('b','/clubs')).hasAlerts,true);
    const token = 'a'.repeat(64);
    await api('b','/club-alert-device',{token});
    const {code} = await api('a','/clubs/'+id+'/draw',{title:'Evening Cup',size:4,requestID:crypto.randomUUID()});
    const key = await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
    Object.assign(env,{APNS_PRIVATE_KEY:Buffer.from(await crypto.subtle.exportKey('pkcs8',key.privateKey)).toString('base64'),
      APNS_KEY_ID:'test',APNS_TEAM_ID:'team',APPLE_CLIENT_ID:'com.swipetennis.app'});
    const send = t.mock.method(globalThis,'fetch',async (url,options)=>{
      assert.ok(url.endsWith('/device/'+token));
      const payload = JSON.parse(options.body);
      assert.equal(payload.owner,'b');
      assert.equal(payload.events[0].code,code);
      assert.equal(payload.aps.category,'CLUB_DRAW');
      return new Response(null,{status:200});
    });
    await sendClubPushes(env);
    await sendClubPushes(env);
    assert.equal(send.mock.callCount(),1);
    await api('b','/auth/logout',{});
    assert.equal(sql.prepare('SELECT COUNT(*) AS n FROM club_alert_devices').get().n,0);
  } finally { sql.close(); }
});

test('name-only private club, scheduled counter, exclusive court and private H2H', async () => {
  const {sql,api,rooms} = await fixture();
  try {
    await api('a','/clubs',{name:'Incomplete',visibility:'public'},400);
    const {id} = await api('a','/clubs',{name:'Family',visibility:'private'});
    const base = '/clubs/'+id, path = base+'/schedule';
    const series = base+'/rivalry?left=a&right=b';
    assert.equal((await api('a',base)).club.city,'');
    assert.deepEqual(await api('d','/clubs/search?q=Family'),[]);
    await api('a',series,undefined,404);
    for (const player of ['b','c']) {
      await api('a',base+'/invite',{player});
      await api(player,base+'/invitation',{accept:true});
      assert.ok((await api(player,base+'/alerts')).enabled.includes('challenge'));
    }
    assert.equal((await api('a',series)).matches,0);
    await api('d',series,undefined,404);
    await api('a',series+'&offset=-1',undefined,400);
    const plan = {action:'propose',opponent:'b',startsAt:Date.now()+3600000,surface:'hard'};
    await api('a',path,{...plan,opponent:'d'},404);
    await api('a',path,{...plan,startsAt:1},400);
    await api('a',path,plan);
    await api('a',path,plan,409);
    const inbox = async who => (await api(who,'/clubs')).scheduled;
    const [original] = await inbox('b');
    assert.equal(original.opponent,'a');
    assert.deepEqual(await inbox('c'),[]);
    await api('c',path,{id:original.id,action:'accept'},404);
    await api('a',path,{id:original.id,action:'accept'},409);
    await api('b',path,{id:original.id,action:'accept'});
    await api('a',path,{id:original.id,action:'open'},409);
    await api('b',path,{id:original.id,action:'cancel'});
    assert.deepEqual(await inbox('a'),[]);
    await api('a',path,plan);
    const [second] = await inbox('b');
    await api('b',path,{id:second.id,action:'counter',startsAt:Date.now()+120000,surface:'clay'});
    await api('a',path,{id:second.id,action:'accept'},404);
    const [next] = await inbox('a');
    assert.equal(next.proposer,'b');
    await api('a',path,{id:next.id,action:'accept'});
    assert.equal(rooms.size,0);
    const {code} = await api('a',path,{id:next.id,action:'open'});
    await api('b',path,{id:next.id,action:'open'},404);
    assert.deepEqual(await inbox('b'),[]);
    assert.equal((await api('b','/club-alerts?after=0')).events[0].code,code);
    assert.deepEqual((await api('c','/club-alerts?after=0')).events,[]);
    await api('b','/cups/'+code+'/join',{});
    const room=rooms.get(code), match=room.cup.matches[0];
    recordResult(room.cup,match.id,match.authorityID,[9,7]);
    await room.announce();
    await room.announce();
    const left=await api('a',series), right=await api('b',base+'/rivalry?left=b&right=a');
    assert.equal(left.games[0].surface,'clay');
    assert.equal(left.matches,1);
    assert.equal(left.leftWins+right.leftWins,1);
    assert.equal(left.leftPoints,right.rightPoints);
    assert.equal(left.leftPoints+left.rightPoints,16);
    for (const reason of ['disconnect','forfeit','simulated']) {
      sql.prepare('UPDATE club_matches SET reason=?').run(reason);
      assert.equal((await api('a',series)).matches,0);
    }
    await api('a',path,plan);
    await api('b',base+'/leave',{});
    assert.deepEqual(await inbox('a'),[]);
    await api('a',series,undefined,404);
  } finally { sql.close(); }
});

test('admin-only editing, removal, visibility, transfer, deletion and retired codes',async()=>{
  const {sql,api,rooms}=await fixture();
  try {
    const {id}=await create(api,'a','Court');
    const path='/clubs/'+id;
    await join(api,id,'b','a');
    await join(api,id,'c','a');
    await api('d',path+'/request',{});
    const data={name:'New club',visibility:'private'};
    for (const action of ['edit','remove','delete']) await api('b',path+'/'+action,{...data,player:'c',confirm:'Court'},403);
    await api('a',path+'/edit',{name:'Missing location',visibility:'public'},400);
    await api('a',path+'/edit',data);
    assert.equal((await api('a',path)).requests.length,0);
    assert.deepEqual(await api('e','/clubs/search?q=New'),[]);
    await api('a',path+'/edit',clubFields('New Courts'));
    assert.equal((await api('d','/clubs/search?q=New'))[0].city,'Portland');
    await api('a',path+'/remove',{player:'a'},409);
    const starts=Date.now()+600000;
    await api('c',path+'/nights',{action:'weekly',starts},403);
    await api('a',path+'/nights',{action:'weekly',starts});
    await api('b',path+'/nights',{action:'rsvp',starts,available:true,remind:true});
    assert.deepEqual((await api('b','/clubs')).reminders,[{clubID:id,starts}]);
    const duel=await api('b',path+'/draw',{opponent:'c',requestID:crypto.randomUUID()});
    await api('a',path+'/remove',{player:'b'},409);
    await api('a',path+'/delete',{confirm:'New Courts'},409);
    await api('c','/cups/'+duel.code+'/join',{});
    const room=rooms.get(duel.code);
    recordResult(room.cup,'final',room.cup.matches[0].authorityID,[7,4]); await room.announce();
    await api('a',path+'/remove',{player:'b'});
    assert.deepEqual((await api('b','/clubs')).reminders,[]);
    await api('b',path+'/nights',undefined,404);
    await api('b','/cups/'+duel.code,undefined,404);
    assert.equal((await api('a',path)).history.matches.length,1);
    await api('a',path+'/transfer',{player:'c'});
    await api('a',path+'/edit',data,403);
    const invite=await api('c',path+'/invite-link',{});
    await api('c',path+'/delete',{confirm:'Court'},400);
    await api('c',path+'/delete',{confirm:'New Courts'});
    await api(null,'/club-invites/'+invite.token,undefined,404);
    await api('c','/cups/'+duel.code,undefined,404);
    await api('c','/cups/'+duel.code+'/join',{},404);
    assert.deepEqual((await api('c','/clubs')).clubs,[]);
    assert.deepEqual(sql.prepare('PRAGMA foreign_key_check').all(),[]);
    await create(api,'c','A new start');
  } finally { sql.close(); }
});

test('a member hosts a series and three-person rotation, resumes a fixture and gets a shared tie',async()=>{
  const {sql,api,rooms}=await fixture();
  try {
    const {id}=await create(api,'a','Night');
    const path='/clubs/'+id+'/nights';
    for (const who of ['b','c','d']) await join(api,id,who,'a');
    const createNight=async players=>{
      const body={id:crypto.randomUUID(),players,surface:'grass',action:'create'};
      await api('b',path,body);
      await api('b',path,body);
      return body.id;
    };
    const get=async id=>(await api('b',path)).nights.find(n=>n.id===id);
    const play=async(id,slot,winner)=>{
      const game=(await get(id)).fixtures[slot];
      const body={id,slot,action:'open'};
      await api('d',path,body,403);
      const {code}=await api(game.a,path,body);
      assert.equal((await api(game.b,path,body)).code,code);
      await api(game.b,'/cups/'+code+'/join',{});
      const room=rooms.get(code), m=room.cup.matches[0];
      recordResult(room.cup,m.id,m.authorityID,m.playerIDs[0]===winner?[7,5]:[5,7]);
      await room.announce(); await room.announce();
    };
    const series=await createNight(['a','b']);
    await play(series,0,'a');
    const first=(await get(series)).fixtures[0];
    const [source]=[...rooms.values()].filter(room=>room.cup?.matches[0]?.winnerID===first.winner);
    const rematch=await api('a','/cups/rematch',{code:source.cup.code,match:'final'});
    assert.equal((await get(series)).fixtures[1].code,rematch.code);
    await play(series,1,'b');
    assert.equal((await get(series)).leaders.length,0);
    assert.equal((await api('a','/clubs/'+id)).board.recap.tied.players.length,2);
    await play(series,2,'b');
    assert.deepEqual((await get(series)).leaders,['b']);
    assert.equal((await api('b','/clubs/'+id)).board.head[0].matches,3);
    const triangle=await createNight(['a','b','c']);
    assert.equal((await get(triangle)).fixtures.length,3);
    for(const game of (await get(triangle)).fixtures) {
      const winner=game.a==='a' && game.b==='c'?'c':game.a==='c' && game.b==='a'?'c':[game.a,game.b].sort()[0];
      await play(triangle,game.slot,winner);
    }
    assert.equal((await get(triangle)).leaders.length,3);
    const table=(await get(triangle)).table;
    assert.ok(table.every(p=>p.played===2 && p.difference===0));
    assert.equal((await api('b',path)).champions.length,0);
    await api('c','/clubs/'+id+'/leave',{});
    assert.equal(await get(triangle),undefined);
  } finally {sql.close();}
});

test('members host singles and doubles, one all-human Club Champion, concessions are explicit',async()=>{
  const {sql,api,rooms}=await fixture();
  try {
    const {id}=await create(api,'a','Family Cup');
    for (const p of ['b','c','d']) await join(api,id,p,'a');
    const path='/clubs/'+id;
    const draw=await api('b',path+'/draw',{title:'Family Cup',size:4,requestID:crypto.randomUUID()});
    const cups='/cups/'+draw.code;
    for (const user of ['a','c','d']) {
      await api(user,cups+'/join',{});
      await api(user,cups+'/ready',{ready:true});
    }
    await api('b',cups+'/start',{});
    const room=rooms.get(draw.code);
    while (room.cup.status==='playing') {
      const game=room.cup.matches.find(g=>g.status==='waiting');
      recordResult(room.cup,game.id,game.authorityID,[7,4]);
    }
    await room.announce();await room.announce();
    const hub=(await api('a',path+'/nights'));
    assert.equal(hub.champions.length,1);
    assert.equal(hub.champions[0].player,room.cup.championID);
    const game=room.cup.matches.find(m=>m.id==='final');
    const viewer=room.cup.participants.find(p=>!game.playerIDs.includes(p.id));
    const meta={watching:true,userID:viewer.id};
    let delivered;
    room.broadcast=value=>{delivered=value;};
    await room.cheer({serializeAttachment(){},send(){}},meta,game,{text:'Great shot!',point:game.score[0]+game.score[1]});
    const report={action:'report',id:delivered.cheerID};
    await api('e',path+'/nights',report,404);
    await api('b',path+'/nights',report);
    assert.equal((await api('a',path+'/nights')).reports[0].message,'Great shot!');
    assert.deepEqual((await api('b',path+'/nights')).reports,[]);
    await api('b',path+'/nights',{...report,action:'dismiss'},403);
    await api('a',path+'/nights',{...report,action:'dismiss'});
    assert.deepEqual((await api('a',path+'/nights')).reports,[]);
    const doubles=await api('c',path+'/doubles',{title:'Pairs',size:2,requestID:crypto.randomUUID(),partner:'b'});
    const pair=path+'/doubles/'+doubles.id;
    await api('b',pair+'/confirm',{});
    await api('a',pair+'/enter',{partner:'d'});
    await api('d',pair+'/confirm',{});
    await api('c',pair+'/start',{});
    await api('a',path+'/remove',{player:'b'},409);
    const event=await api('c',pair+'/concede/final',{});
    assert.equal(event.matches[0].reason,'conceded');
    assert.deepEqual(event.matches[0].pairs.flat().sort(),['a','b','c','d']);
    await api('a',path+'/remove',{player:'b'});
  } finally {sql.close();}
});

test('night rotations cover every pair once including odd fields and series stop at two wins',()=>{
  for (let count=3;count<=8;count++) {
    const roster=Array.from('abcdefgh').slice(0,count);
    const {fixtures}=nightCard({roster:JSON.stringify(roster)},[],Date.now());
    assert.equal(fixtures.length,count*(count-1)/2);
    assert.equal(new Set(fixtures.map(g=>[g.a,g.b].sort().join())).size,fixtures.length);
    for (const p of roster) assert.equal(fixtures.filter(g=>g.a===p || g.b===p).length,count-1);
  }
  const series={roster:'["a","b"]'};
  const links=[0,1].map(slot=>({slot,player0:'b',player1:'a',winner:1,score0:5,score1:7}));
  const result=nightCard(series,links,Date.now());
  assert.equal(result.fixtures.length,2);
  assert.deepEqual(result.leaders,['a']);
  assert.equal(result.table[0].difference,4);
  assert.equal(result.table[0].points,14);
  const postponed=nightCard(series,[{slot:0,code:'OLD',status:'lobby',expires_at:1000}],2000);
  assert.equal(postponed.fixtures.length,1);
  assert.equal(postponed.fixtures[0].code,undefined);
});

test('Tour readiness checks both migrations without reading or returning player data', async () => {
  for (const table of ['club_nights','tour_journal']) {
    const {sql,api} = await fixture();
    try {
      assert.deepEqual(await api(null,'/health?check=tour'),{
        ok:true, rulesVersion:3, clubsVersion:3, journalVersion:1, tourReady:true, expressJournal:true, fullTourJournal:true
      });
      sql.exec('DROP TABLE '+table);
      assert.deepEqual(await api(null,'/health?check=tour',undefined,503),{ok:false,tourReady:false});
    } finally { sql.close(); }
  }
});

test('STR readiness checks both receipt tables without exposing player data', async () => {
  const {sql,api} = await fixture();
  try {
    assert.deepEqual(await api(null,'/health?check=str'),{ok:true,stRatingAlgorithm:'rolling-30-v4'});
    sql.exec('ALTER TABLE st_bot_results DROP COLUMN round_weight');
    assert.deepEqual(await api(null,'/health?check=str',undefined,503),{ok:false,stRatingAlgorithm:null});
  } finally { sql.close(); }
});

test('group access requires admin approval, has a budget and can be revoked',async()=>{
  const {api,sql}=await fixture();
  try {
    const {id}=await create(api,'a','Clubhouse','private'), path='/clubs/'+id;
    await api('b',path+'/group-link',{},[403,404]);
    const {token}=await api('a',path+'/group-link',{});
    const invite='/club-invites/'+token;
    assert.equal((await api(null,invite)).group,true);
    await api(null,invite,{accept:true},401);
    await api('c',invite,{accept:false});
    for(let i=0;i<2;i++) assert.equal((await api('b',invite,{accept:true})).status,'requested');
    assert.equal(sql.prepare('SELECT remaining FROM club_groups').get().remaining,19);
    await api('b',path,undefined,404);
    await api('a',path+'/decision',{player:'b',accept:true});
    assert.equal((await api('b',invite)).status,'member');
    await api('a',path+'/group-link',{revoke:true});
    await api('d',invite,{accept:true},404);
    const later=await api('a',path+'/group-link',{});
    sql.exec('UPDATE club_groups SET expires=1');
    await api(null,'/club-invites/'+later.token,undefined,404);
  } finally { sql.close(); }
});

test('two players confirm, postpone and split four courts before mutually agreeing a fifth',async()=>{
  const {api,sql,rooms}=await fixture();
  try {
    const club=(await create(api,'a','Four Courts')).id,base='/clubs/'+club;
    for(const p of ['b','c','d']) await join(api,club,p,'a');
    const path=base+'/nights',id=crypto.randomUUID(),get=async()=>(await api('a',path)).nights[0];
    const createSeries={action:'create',id,surface:'clay',players:['a','b'],four:true};
    await api('a',path,createSeries);
    await api('a',path,createSeries);
    const starts=Date.now()+3600000, plan={action:'plan',id,slot:0,starts};
    await api('a',path,plan);
    await api('a',path,{...plan,action:'confirm'},409);
    await api('b',path,{...plan,action:'confirm'});
    assert.equal((await get()).fixtures[0].accepted,1);
    assert.equal((await api('b','/clubs')).fixtures.length,1);
    assert.equal((await api('c','/clubs')).fixtures.length,0);
    await api('a',path,{...plan,action:'open'},409);
    await api('b',path,{...plan,starts:starts+5000});
    await api('b',path,{...plan,action:'unschedule'},409);
    await api('b',path,{...plan,action:'unschedule',starts:starts+5000});
    for(const [slot,surface] of ['hard','clay','grass','hard','clay'].entries()){
      if(slot===4){
        assert.equal((await get()).tied,true);
        await api('c',path,{id,action:'vote'},409);
        await api('a',path,{id,action:'vote'});
        assert.equal((await get()).fixtures.length,4);
        await api('b',path,{id,action:'vote'});
      }
      assert.equal((await get()).fixtures[slot].surface,surface);
      const {code}=await api('a',path,{action:'open',id,slot});
      await api('b','/cups/'+code+'/join',{});
      const room=rooms.get(code),m=room.cup.matches[0];
      recordResult(room.cup,m.id,m.authorityID,m.playerIDs[0]===(slot%2?'b':'a')?[7,5]:[5,7]);
      await room.announce(); await room.announce();
    }
    const card=await get();
    assert.equal(card.fixtures.length,5);
    assert.deepEqual(card.leaders,['a']);
    assert.equal((await api('a',base+'/rivalry?left=a&right=b')).courts.length,3);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM club_champions').get().n,0);
    const {code}=await api('a',base+'/draw',{requestID:crypto.randomUUID(),title:'Friendly Cup',size:4,invited:['b','c']});
    assert.ok((await api('b','/clubs')).challenges.some(c=>c.code===code));
    assert.ok(!(await api('d','/clubs')).challenges.some(c=>c.code===code));
    await api('b','/cups/'+code+'/join',{});
    assert.ok(!(await api('b','/clubs')).challenges.some(c=>c.code===code));
  } finally { sql.close(); }
});

test('career saves are private, revisioned and cannot be silently replaced after deletion',async()=>{
  const {api,sql,env}=await fixture();
  try {
    const path='/me/career-backup',payload='QUJDREVGRw==',data={expected:'',payload,checksum:await digest(payload)};
    await api(null,path,undefined,401);
    assert.equal((await api('a','/health?check=5a')).careerBackup,1);
    assert.equal((await api('a',path)).save,null);
    const {revision}=await api('a',path,data);
    assert.equal((await api('b',path)).save,null);
    await api('b',path,{...data,expected:revision},409);
    await api('a',path,{...data,checksum:'bad'},400);
    await api('a',path,data,409);
    const second=await api('a',path,{...data,expected:revision});
    assert.notEqual(second.revision,revision);
    await api('a',path,{remove:true,expected:revision},409);
    assert.equal((await api('a',path)).save.payload,payload);
    env.PAUSE_CAREER_WRITES='true';
    await api('a',path,data,503);
    env.PAUSE_CAREER_WRITES='false';
    await api('a',path,{remove:true,expected:second.revision});
    await api('a',path,{...data,expected:second.revision},409);
    assert.equal((await api('a',path)).save,null);
    await api('a',path,data);
    sql.prepare("DELETE FROM users WHERE id='a'").run();
    assert.equal(sql.prepare('SELECT count(*) n FROM career_backups').get().n,0);
  } finally { sql.close(); }
});

test('pilot report waits for mature cohorts and counts one account once',async()=>{
  const {api,sql}=await fixture();
  try{
    const path='/me/pilot',run=crypto.randomUUID(),stamp=Date.now()-40*86400000;
    const steps=['express','loss','continued','review'].map((stage,index)=>({stage,run,stamp:stamp+index*86400000}));
    await api(null,path,{steps},401);
    await api('a',path,{steps:[{...steps[0],name:'bad'}]},400);
    await api('a',path,{steps:[{stage:'token',run,stamp}]},400);
    await api('a',path,{steps});
    await api('a',path,{steps});
    await api('b',path,{steps:[{stage:'express',run,stamp:Date.now()}]});
    assert.equal(sql.prepare('SELECT count(*) n FROM pilot_steps').get().n,5);
    const report=sql.prepare(readFileSync(new URL('../scripts/pilot-report.sql',import.meta.url),'utf8')).all({start:0});
    assert.equal(report.length,6);
    assert.equal(report[0].percent,null);
    assert.equal(report[3].met,1);
    assert.equal(report[4].percent,100);
  } finally { sql.close(); }
});

test('changing a doubles partner releases the previous seat and resets consent until play',async()=>{
  const {api,sql}=await fixture();
  try {
    const {id}=await create(api,'a','Switch Partners');
    for(const who of ['b','c','d']) await join(api,id,who,'a');
    const path='/clubs/'+id+'/doubles';
    const event=await api('a',path,{title:'Evening',size:2,partner:'b',requestID:crypto.randomUUID()});
    const room=path+'/'+event.id;
    await api('b',room+'/confirm',{});
    await api('b',room+'/swap',{previous:'a',partner:'c'},403);
    await api('a',room+'/swap',{previous:'b',partner:'e'},400);
    const updated=await api('a',room+'/swap',{previous:'b',partner:'c'});
    assert.equal(updated.teams[0].confirmed,false);
    await api('b',room+'/confirm',{},403);
    await api('b',room+'/enter',{partner:'d'});
    await api('d',room+'/confirm',{});
    await api('a',room+'/start',{},409);
    await api('c',room+'/confirm',{});
    await api('a',room+'/start',{});
    await api('a',room+'/swap',{previous:'c',partner:'b'},409);
    await api('b',room+'/concede/final',{});
  } finally { sql.close(); }
});

test('Full Tour Elite receipts retry across both calendars without touching rankings',async()=>{
  const {api,sql}=await fixture();
  try {
    const events=['gulf_pearl','california_oasis','south_beach','riviera_clay','iberian_clay',
      'great_lakes','bund_harbor','beijing_capital','seine_indoor','han_river'];
    const matches=events.map(event=>({source:'Tour',id:crypto.randomUUID(),playedAt:Date.now()-1000,
      level:'hard',score:[9,7],displayScore:'9–7',won:true,name:'Emil',eventID:event+'_1000'}));
    const before=await api('a','/me');
    await api('a','/me/match-results',{matches:[{...matches[0],score:[10,3],displayScore:'10–3'}]},400);
    for (let i=0;i<3;i++) await api('a','/me/match-results',{matches});
    const rows=(await api('a','/journal')).matches;
    assert.equal(rows.length,10);
    assert.deepEqual(rows.map(r=>r.eventID).sort(),matches.map(m=>m.eventID).sort());
    assert.equal((await api('b','/journal')).matches.length,0);
    assert.deepEqual((await api('a','/me')).stRating,before.stRating);
    for(const table of ['club_human_results','st_bot_results','avatar_bot_upsets'])
      assert.equal(sql.prepare('SELECT COUNT(*) n FROM '+table).get().n,0);
  } finally { sql.close(); }
});

test('pilot accounting counts each club pair once and separates Full Tour repeats from Express',async()=>{
  const {sql,api}=await fixture();
  try {
    const day=86400000, now=Date.now(), start=now-45*day;
    const {id}=await create(api,'a','Group','private');
    sql.prepare("UPDATE clubs SET created_at=? WHERE id=?").run(start,id);
    for (const player of ['b','c','d']) sql.prepare('INSERT INTO club_members VALUES(?,?,?)').run(id,player,start);
    sql.prepare("INSERT INTO club_draws VALUES('TEST',?, 'a',NULL,'tournament','test','complete',?,?)").run(id,start,now);
    const report=()=>sql.prepare(readFileSync(new URL('../scripts/pilot-report.sql',import.meta.url),'utf8')).all({start});
    assert.equal(report()[2].eligible,0);
    const add=(key,a,b,d)=>sql.prepare("INSERT INTO club_matches VALUES('TEST',?,?,?,'','',0,0,7,2,0,'complete','played',NULL,?,NULL,NULL,?)")
      .run(key,a,b,now-d*day,now);
    add('1','a','b',10);add('2','b','a',10);add('3','a','c',9);
    add('4','b','a',6);add('5','a','b',5);add('6','c','d',3);
    const run=crypto.randomUUID(), path='/me/pilot';
    await api('a',path,{steps:[
      {stage:'fullTour',run,stamp:start},{stage:'review',run,stamp:start+day},
      {stage:'express',run:crypto.randomUUID(),stamp:now-day}]});
    const result=report();
    assert.equal(result[1].eligible,2);
    assert.equal(result[1].met,1);
    assert.equal(result[2].met,1);
    assert.equal(result[4].eligible,0);
    assert.equal(result[5].eligible,1);
    assert.equal(result[5].met,1);
  } finally {sql.close();}
});

test('public club links admit multiple signed-in players directly and only admins can manage them',async()=>{
  const {api,sql}=await fixture();
  try {
    const {id}=await create(api,'a','Friends','private'), path='/clubs/'+id;
    const admin=path+'/public-link';
    await api('b',admin,{},404);
    const start=Date.now();
    const {token,expiresAt}=await api('a',admin,{});
    const invite='/club-invites/'+token;
    assert.match(token,/^[a-f0-9]{64}$/);
    assert.equal(sql.prepare('SELECT token_hash FROM club_public_links').get().token_hash,await digest(token));
    assert.ok(expiresAt>=start+86400000 && expiresAt<=Date.now()+86400000);
    const preview=await api(null,invite);
    assert.equal(preview.publicLink,true);
    assert.equal(preview.status,'pending');
    assert.equal(preview.expiresAt,expiresAt);
    assert.equal(preview.memberCount,1);
    await api(null,invite,{accept:true},401);
    await api('d',invite,{},400);
    assert.equal((await api('d',invite,{accept:false})).status,'declined');
    await api('d',path,undefined,404);
    const group='/club-invites/'+(await api('a',path+'/group-link',{})).token;
    await api('b',group,{accept:true});
    await api('a',path+'/invite',{player:'c'});
    for(const player of ['b','b','c']) {
      const reply=await api(player,invite,{accept:true});
      assert.equal(reply.status,'member');
      assert.equal(reply.memberCount,player==='b'?2:3);
      await api(player,path);
    }
    assert.equal(sql.prepare('SELECT count(*) n FROM club_admissions').get().n,0);
    await api('b',admin,{revoke:true},403);
    await api('b',admin,{},403);
    const next='/club-invites/'+(await api('a',admin,{})).token;
    await api('e',invite,{accept:true},404);
    await api('a',admin,{revoke:true});
    await api('e',next,{accept:true},404);
    assert.equal((await api('e',group,{accept:true})).status,'requested');
    const final='/club-invites/'+(await api('a',admin,{})).token;
    await api('a',path+'/transfer',{player:'b'});
    await api('e',final,{accept:true},404);
  } finally { sql.close(); }
});

test('all newly issued club invitation links expire in 24 hours, including on direct POST',async()=>{
  const {api,sql}=await fixture();
  try {
    const {id}=await create(api,'a','One day');
    for(const [type,table,field] of [['invite','club_invite_links','expires_at'],
        ['group','club_groups','expires'],['public','club_public_links','expires_at']]) {
      const before=Date.now();
      const {token,expiresAt}=await api('a','/clubs/'+id+'/'+type+'-link',{});
      assert.ok(expiresAt>=before+86400000 && expiresAt<=Date.now()+86400000);
      const invite='/club-invites/'+token;
      assert.equal((await api(null,invite)).expiresAt,expiresAt);
      sql.prepare(`UPDATE ${table} SET ${field}=?`).run(Date.now());
      await api(null,invite,undefined,404);
      await api('b',invite,{accept:true},404);
    }
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM club_members').get().n,1);
  } finally { sql.close(); }
});
