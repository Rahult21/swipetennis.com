// Real local Worker + Durable Objects + D1 + WebSockets. Never writes to production.
import assert from 'node:assert/strict';
import {randomUUID, randomBytes, createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {mkdtempSync, writeFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import WebSocket from 'ws';
import {setTimeout as delay} from 'node:timers/promises';

const origin = new URL(process.env.LOCAL_WORKER_URL ?? 'http://127.0.0.1:8788/api/');
assert(['localhost', '127.0.0.1', '[::1]'].includes(origin.hostname) && origin.protocol === 'http:', 'Local tests only');
const wrapper = fileURLToPath(new URL('../wrangler.sh', import.meta.url));
const directory = mkdtempSync(join(tmpdir(), 'swipetennis-cup-test-'));
const accounts = Array.from({length: 5}, (_, i) => ({id: randomUUID(), token: randomBytes(32).toString('hex'), name: `Cup test ${i}`}));
const sockets = [];
function sql(statement) {
  const path = join(directory, 'fixture.sql'); writeFileSync(path, statement);
  execFileSync(wrapper, ['d1', 'execute', 'swipetennisdb', '--local', '--file', path], {stdio: 'pipe', env: {...process.env, WRANGLER_SEND_METRICS: 'false'}});
}
async function api(path, account = accounts[0], body, status = 200, method = body === undefined ? 'GET' : 'POST') {
  const response = await fetch(new URL(path, origin), {method, headers: {'Content-Type': 'application/json', 'X-Cup-Version':'3', ...(account ? {Authorization: `Bearer ${account.token}`} : {})},
    body: body === undefined ? undefined : JSON.stringify(body)});
  const result = await response.json(); assert.equal(response.status, status, JSON.stringify(result)); return result;
}
async function connect(cup, match, account, endpoint = 'socket') {
  const url = new URL(`cups/${cup.code}/matches/${match.id}/${endpoint}`, origin); url.protocol = 'ws:';
  const ws = new WebSocket(url, {headers: {Authorization: `Bearer ${account.token}`, 'X-Cup-Net':'1'}});
  const queue = [], waiting = [];
  ws.on('message', data => {
    const value = JSON.parse(data.toString());
    const i = waiting.findIndex(w => w.test(value));
    if (i >= 0) { const [waiter] = waiting.splice(i, 1); clearTimeout(waiter.timer); waiter.resolve(value); }
    else queue.push(value);
  });
  const receive = (type, predicate = () => true) => new Promise((resolve, reject) => {
    const test = value => value.type === type && predicate(value), index = queue.findIndex(test);
    if (index >= 0) { resolve(queue.splice(index, 1)[0]); return; }
    const waiter = {test, resolve, timer: setTimeout(() => reject(new Error(`Timed out waiting for ${type}: ${JSON.stringify(queue)}`)), 8000)};
    waiting.push(waiter);
  });
  await new Promise((resolve, reject) => { ws.once('open', resolve); ws.once('error', reject); ws.once('unexpected-response', (_, response) => reject(new Error(`Upgrade rejected: ${response.statusCode}`))); });
  const client = {ws, receive, send: value => ws.send(JSON.stringify(value)), account}; sockets.push(client);
  client.welcome = await receive('welcome'); return client;
}
function state(score, local, phase = 'point') {
  return {players: [{pos: {x: 4, y: 24}}, {pos: {x: 4, y: 0}}], settings: {tournament: true, local},
    scoring: {format: 'Tiebreak', points: score}, phase};
}
async function play(cup, match, loserPoints = 0, spectator, modernBot = false) {
  const players = match.playerIDs.map(id => accounts.find(a => a.id === id)).filter(Boolean);
  const clients = [];
  for (const account of players) clients.push(await connect(cup, match, account));
  for (const client of clients) await client.receive('presence', value => value.ready);
  const host = clients.find(c => c.account.id === match.authorityID), guest = clients.find(c => c !== host);
  let epoch = 0;
  const bot = modernBot && cup.participants.find(p => p.id === match.playerIDs[1] && p.kind === 'bot');
  const snapshot = (points,phase) => {
    const frame = state(points, clients.length === 2, phase);
    if (bot) Object.assign(frame.settings,{botST:bot.botST,botCapabilities:bot.capabilities});
    return frame;
  };
  host.send({type: 'snapshot', snapshot: snapshot([0,0],'ready')});
  if (guest) {
    await guest.receive('snapshot');
    guest.send({type: 'snapshot', snapshot: state([7, 0], true, 'finished')});
    assert.match((await guest.receive('error')).message, /host/);
    guest.send({type: 'input', side: 0, input: {kind: 'tap', point: {x: 4, y: 0}}});
    const input = await host.receive('input'); assert.equal(input.side, 1); assert.equal(input.input.kind, 'tap');
  }
  async function advance(point) {
    for (const client of clients) client.send({type:'next',point,epoch});
    for (const client of clients) await client.receive('advance',message=>message.point===point);
  }
  if (guest) {
    host.send({type:'next',point:0});
    host.send({type:'snapshot',snapshot:state([1,0],true)});
    assert.match((await host.receive('error')).message,/advance/);
  }
  let watcher;
  const emptyBoard = {type:'spectator-board',watching:false,text:null};
  const watchingBoard = {type:'spectator-board',watching:true,text:null};
  const cheerBoard = {...watchingBoard,text:'What a point!'};
  if (spectator) {
    await assert.rejects(connect(cup, match, host.account, 'watch'), /403/);
    await assert.rejects(connect(cup, match, accounts[4], 'watch'), /404/);
    watcher = await connect(cup, match, spectator, 'watch');
    assert.equal(watcher.welcome.authority, false);
    assert.deepEqual(await host.receive('spectator-board'), emptyBoard);
    assert.deepEqual(await host.receive('spectator-board'), watchingBoard);
    assert.deepEqual(await watcher.receive('spectator-board'), watchingBoard);
    await watcher.receive('presence', value => value.ready);
    watcher.send({type:'input',input:{kind:'tap',point:{x:4,y:24}}});
    assert.match((await watcher.receive('error')).message, /cannot control/);
    watcher.send({type:'cheer',point:0,text:'Go!'});
    assert.match((await watcher.receive('error')).message, /between points/);
  }
  let total = 0;
  for (let score = 1; score <= 7; score++) {
    if (score === 7) {
      for (let lost = 1; lost <= loserPoints; lost++) {
        await advance(total++);
        host.send({type:'snapshot',epoch,snapshot:snapshot([6,lost],'point')});
        if (guest) await guest.receive('snapshot',message=>message.snapshot.scoring.points[1] === lost);
      }
    }
    await advance(total++);
    if (watcher && score === 2) {
      host.send({type:'snapshot',epoch,snapshot:snapshot([1,0],'live')});
      await watcher.receive('snapshot', message => message.snapshot.phase === 'live');
      watcher.ws.close();
      assert.deepEqual(await host.receive('spectator-board'), emptyBoard);
      watcher = await connect(cup, match, spectator, 'watch');
      assert.equal(watcher.welcome.snapshot.phase, 'live');
      assert.deepEqual(await host.receive('spectator-board'), cheerBoard);
      assert.deepEqual(await watcher.receive('spectator-board'), cheerBoard);
    }
    if (bot) await delay(1050);
    if (score === 4 && guest && match.id === 'semi-1') {
      const second = {...snapshot([3,0],'serving'), servePreparation:{number:2}};
      host.send({type:'snapshot',epoch,snapshot:second});
      await guest.receive('snapshot',message=>message.snapshot.servePreparation?.number===2);
      guest.ws.close();
      const interrupted = await host.receive('presence',message=>!message.ready && message.restartPoint===3);
      assert.equal(interrupted.epoch,1);
      const replacement = await connect(cup, match, guest.account);
      const restart = await host.receive('presence',message=>message.ready && message.restartPoint===3);
      assert.deepEqual(restart.snapshot.scoring.points,[3,0]);
      assert.equal(restart.snapshot.servePreparation.number,2);
      // The old point, and a second serve on the new point, cannot cross the restart boundary.
      host.send({type:'snapshot',epoch,snapshot:snapshot([4,0],'point')});
      epoch = restart.epoch;
      host.send({type:'snapshot',epoch,snapshot:second});
      host.send({type:'snapshot',epoch,snapshot:{...second,servePreparation:{number:1}}});
      const reset = await replacement.receive('snapshot');
      assert.equal(reset.epoch,epoch);
      assert.equal(reset.snapshot.servePreparation.number,1);
      assert.deepEqual(reset.snapshot.scoring.points,[3,0]);
      guest.ws = replacement.ws; guest.receive = replacement.receive; guest.send = replacement.send;
    }
    host.send({type: 'snapshot', epoch, snapshot: snapshot([score, score === 7 ? loserPoints : 0], score === 7 ? 'finished' : 'point')});
    if (guest) await guest.receive('snapshot', message => message.snapshot.scoring.points[0] === score);
    if (watcher) await watcher.receive('snapshot', message => message.snapshot.scoring.points[0] === score);
    if (watcher && score === 1) {
      watcher.send({type:'cheer',point:1,text:'One two three four five six seven eight nine ten eleven'});
      assert.match((await watcher.receive('error')).message, /10 words/);
      watcher.send({type:'cheer',point:1,text:'  What   a point!  '});
      const cheer = {type:'cheer',point:1,text:'What a point!'};
      const received=await host.receive('cheer');
      assert.match(received.cheerID,/^[a-f0-9-]{36}$/i);
      cheer.cheerID=received.cheerID;
      assert.deepEqual(received,cheer);
      if (guest) assert.deepEqual(await guest.receive('cheer'), cheer);
      assert.deepEqual(await watcher.receive('cheer'), cheer);
      assert.equal((await watcher.receive('cheer-sent')).point, 1);
      watcher.ws.close();
      assert.deepEqual(await host.receive('spectator-board'), emptyBoard);
      watcher = await connect(cup, match, spectator, 'watch');
      assert.deepEqual(await host.receive('spectator-board'), cheerBoard);
      assert.deepEqual(await watcher.receive('spectator-board'), cheerBoard);
      assert(!Object.hasOwn(watcher.welcome.cup.matches.find(m => m.id === match.id), 'latestCheer'));
      watcher.send({type:'cheer',point:1,text:'Again!'});
      assert.match((await watcher.receive('error')).message, /one cheer/);
    }
    // Every point is checkpointed, including the one used for reconnection.
    if (score === 3 && guest) {
      guest.ws.close();
      const presence = await host.receive('presence', value => !value.ready);
      assert(presence.deadline > Date.now());
      const replacement = await connect(cup, match, guest.account);
      assert.deepEqual(replacement.welcome.snapshot.scoring.points, [3, 0]);
      await host.receive('presence', value => value.ready);
      guest.ws = replacement.ws; guest.receive = replacement.receive; guest.send = replacement.send;
    }
  }
  const result = (await host.receive('cup', value => value.cup.matches.find(m => m.id === match.id)?.status === 'complete')).cup;
  watcher?.ws.close();
  for (const client of clients) client.ws.close();
  return result;
}

try {
  sql(accounts.map(a => `INSERT INTO users VALUES('${a.id}','cup-test-${a.id}','${a.name}',${Date.now()});
    INSERT INTO auth_sessions VALUES('${createHash('sha256').update(a.token).digest('hex')}','${a.id}',${Date.now() + 600000});`).join('\n'));
  await api('cups', null, undefined, 401);
  const profiles = await api('cups/bots', null);
  for (const [level, rating] of [['easy',3],['medium',5.4],['hard',7.5]]) {
    const tier = profiles.filter(bot=>bot.level===level);
    assert.equal(tier.length,5);
    assert(tier.every(bot=>bot.rating===rating && bot.capabilities.revision===1));
  }
  const named = await api('cups/avatars', null);
  assert.equal(named.length,20);
  assert.equal(named.filter(profile=>profile.level==='easy').length,8);
  assert.equal(named.filter(profile=>profile.level==='medium').length,8);
  assert.deepEqual(named.find(profile=>profile.avatar==='Etta'),{
    avatar:'Etta',level:'medium',target:5.4,rating:null,
    capabilities:{revision:1,run:1.01,pace:1,reaction:0.96,error:0.88,risk:0.94}
  });
  assert(named.every(profile=>profile.rating===null && profile.capabilities.revision===1));
  let namedCup = await api('cups',accounts[0],{requestID:randomUUID(),level:'hard',surface:'hard',avatarBots:true});
  namedCup = await api(`cups/${namedCup.code}/start`,accounts[0],{});
  const namedBots = namedCup.participants.filter(player=>player.kind==='bot');
  assert.equal(new Set(namedBots.map(bot=>bot.avatarBot.avatar)).size,3);
  for (const bot of namedBots) {
    assert.equal(bot.level,'hard');
    assert(bot.botST>7);
    assert.deepEqual(bot.avatarBot,named.find(profile=>profile.avatar===bot.avatarBot.avatar));
  }
  for (const account of accounts) assert.deepEqual((await api('me', account)).stRating,
    {points:4,humanMatches:0,wins:0,tentative:true,verifiedOpponents:0,avatarMatches:{easy:0,medium:0,hard:0},beatHardBot:false,clubTitles:0});
  const requestID = randomUUID();
  let cup = await api('cups', accounts[0], {requestID, title: 'Local Cup', level: 'medium', surface: 'hard'});
  assert.equal((await api('cups', accounts[0], {requestID, level: 'medium', surface: 'hard'})).code, cup.code, 'Create retries reuse the cup');
  await api(`cups/${cup.code}`, accounts[1], undefined, 403);
  await api(`cups/${cup.code}/delete-account`, accounts[0], undefined, 404);
  for (const account of accounts.slice(1, 4)) await api(`cups/${cup.code}/join`, account, {name: account.name});
  await api(`cups/${cup.code}/join`, accounts[4], {}, 409);
  await api(`cups/${cup.code}/start`, accounts[1], {}, 403);
  await api(`cups/${cup.code}/start`, accounts[0], {}, 409);
  for (const account of accounts.slice(1, 4)) await api(`cups/${cup.code}/ready`, account, {ready: true});
  cup = await api(`cups/${cup.code}/start`, accounts[0], {});
  assert.equal(cup.matches.length, 2); assert.equal(cup.participants.filter(p => p.kind === 'bot').length, 0);
  for (const match of [...cup.matches]) cup = await play(cup, match, 1);
  assert(cup.matches.filter(m=>m.id !== 'final').every(m=>
    m.ratingChanges[0].after === 4.27 && m.ratingChanges[1].after === 3.73));
  assert.equal(cup.matches.length, 3);
  cup = await play(cup, cup.matches[2]); assert.equal(cup.status, 'complete'); assert(cup.championID);
  assert(cup.matches.every(game => game.ratingChanges.length === 2));
  const ratings = await Promise.all(accounts.slice(0,4).map(async account => (await api('me',account)).stRating));
  assert.equal(ratings.reduce((sum,r)=>sum+r.humanMatches,0),6);
  assert.equal(ratings.reduce((sum,r)=>sum+r.wins,0),3);
  const beforeBots = (await api('me')).stRating;
  assert((await api('cups')).cups.some(item => item.code === cup.code));
  assert.equal((await api('cups', accounts[4])).cups.length, 0);
  let solo = await api('cups', accounts[0], {requestID: randomUUID(), title: 'Bot Cup', level: 'hard', surface: 'clay'});
  solo = await api(`cups/${solo.code}/start`, accounts[0], {});
  assert.equal(solo.participants.filter(p => p.kind === 'bot' && p.level === 'hard').length, 3);
  solo = await play(solo, solo.matches.find(m => m.authorityID === accounts[0].id));
  solo = await play(solo, solo.matches.find(m => m.id === 'final'));
  assert.equal(solo.championID, accounts[0].id);
  assert.deepEqual((await api('me')).stRating,beforeBots,'Legacy client bot matches leave STR and human stats unchanged');
  assert(solo.matches.every(game=>!game.ratingChanges));
  let practice = await api('cups',accounts[0],{requestID:randomUUID(),level:'hard',surface:'hard'});
  practice = await api(`cups/${practice.code}/start`,accounts[0],{});
  const practiceMatch = practice.matches.find(m => m.authorityID === accounts[0].id);
  practice = await play(practice,practiceMatch,0,undefined,true);
  const [practiceChange] = practice.matches.find(m => m.id === practiceMatch.id).ratingChanges;
  assert(practiceChange.after > practiceChange.before);
  const practiced = (await api('me')).stRating;
  assert.equal(practiced.points,practiceChange.after);
  assert.equal(practiced.humanMatches,beforeBots.humanMatches);
  assert.equal(practiced.beatHardBot,true);
  const history = await api('career',accounts[0]);
  assert(history.trophies.some(t=>t.code===solo.code));
  assert(history.rivals.length > 0 && history.trend.length > 0);
  const journal = await api('journal', accounts[0]);
  assert.equal(journal.matches.length, beforeBots.humanMatches);
  assert(journal.matches.every(row => row.id.startsWith(cup.code + ':') && row.ownScore + row.otherScore >= 7));
  assert(journal.matches.every((row, index, all) => index === 0 || row.playedAt <= all[index-1].playedAt));
  const settled = cup.matches.find(match => match.id === journal.matches[0].id.split(':')[1]);
  const adjustment = settled.ratingChanges.find(change => change.userID === accounts[0].id);
  assert.equal(journal.matches[0].after-journal.matches[0].before, adjustment.after-adjustment.before);
  const club = (await api('clubs',accounts[0],{name:'Net Rush',city:'Portland',state:'Oregon',country:'US',visibility:'public'})).id;
  const clubProfile = await api(`clubs/${club}`,accounts[0]);
  assert.equal(clubProfile.members.find(p => p.id === accounts[0].id).rank,practiced.points);
  await api(`clubs/${club}/request`,accounts[1],{});
  await api(`clubs/${club}/decision`,accounts[0],{player:accounts[1].id,accept:true});
  await api(`clubs/${club}/request`,accounts[2],{});
  await api(`clubs/${club}/decision`,accounts[0],{player:accounts[2].id,accept:true});
  let clubCup = await api(`clubs/${club}/draw`,accounts[0],{title:'Club Classic',size:4,requestID:randomUUID()});
  await api(`cups/${clubCup.code}/start`,accounts[0],{},409);
  await api(`cups/${clubCup.code}/join`,accounts[1],{});
  await api(`cups/${clubCup.code}/ready`,accounts[1],{ready:true});
  clubCup = await api(`cups/${clubCup.code}/start`,accounts[0],{});
  assert.equal(clubCup.participants.filter(p=>p.kind==='bot').length,2);
  const visibleDraw = await api(`cups/${clubCup.code}`, accounts[2]);
  assert.equal(visibleDraw.code, clubCup.code);
  assert(!visibleDraw.participants.some(p => p.id === accounts[2].id));
  await api(`cups/${clubCup.code}`, accounts[4], undefined, 404);
  await assert.rejects(connect(clubCup, clubCup.matches.find(game=>game.authorityID), accounts[2], 'watch'), /409/);
  for (const game of clubCup.matches.filter(game=>game.authorityID)) clubCup = await play(clubCup,game,0,accounts[2]);
  const clubFinal = clubCup.matches.find(game=>game.id==='final');
  if (clubFinal.status!=='complete') clubCup = await play(clubCup,clubFinal,0,accounts[2]);
  const standings = await api(`clubs/${club}`,accounts[0]);
  assert.equal(standings.history.matches.length,3);
  assert.equal(standings.board.wins[0].wins,1);
  assert.equal(standings.board.head[0].matches,1);
  assert.equal(standings.board.ratio.length,0);
  const weekly = await api('cups/find',accounts[0],{mode:'weekly'});
  assert.equal(weekly.size,8);
  let open = await api(`cups/${weekly.code}/start`, accounts[0], {});
  const openTarget = weekly.participants[0].stRating.points;
  const closest = [3,5.4,7.5].reduce((a,b) => Math.abs(a-openTarget) <= Math.abs(b-openTarget) ? a : b);
  assert(open.participants.filter(p=>p.kind==='bot').every(p=>p.botST===closest && p.capabilities.revision===1));
  for (const round of ['quarter-','semi-','final']) {
    const game = open.matches.find(m=>m.id.startsWith(round) && m.playerIDs.includes(accounts[0].id));
    open = await play(open,game);
  }
  assert.equal(open.matches.length,7);
  assert.equal(open.championID,accounts[0].id);
  const firstPlayer = accounts[4];
  const duel = await api('cups/find',firstPlayer,{mode:'duel'});
  const peer = accounts.find(a => a.id === cup.championID);
  const paired = await api('cups/find',peer,{mode:'duel'});
  assert.equal(paired.code,duel.code);
  const played = await play(paired,paired.matches[0]);
  const rematch = {code:played.code, match:'final'};
  const repeat = await api('cups/rematch',peer,rematch);
  assert.equal((await api(`cups/${played.code}`,firstPlayer)).matches[0].rematchRequestedBy,peer.id);
  await api(`cups/${repeat.code}/join`,accounts.find(a=>a.id!==peer.id && a.id!==firstPlayer.id),{},403);
  const accepted = await api('cups/rematch',firstPlayer,rematch);
  assert.equal(accepted.code,repeat.code); assert.equal(accepted.status,'playing');
  let league = await api('cups', accounts[0], {
    requestID: randomUUID(), title:'Round Robin',level:'medium',surface:'hard',size:4,format:'roundRobin'
  });
  for (const player of accounts.slice(1,4)) {
    await api(`cups/${league.code}/join`,player,{});
    await api(`cups/${league.code}/ready`,player,{ready:true});
  }
  league = await api(`cups/${league.code}/start`,accounts[0],{});
  for (let i=0; i<8; i++) {
    const game = league.matches.find(match => match.status === 'waiting');
    assert(game);
    league = await play(league,game);
  }
  assert.equal(league.status,'complete');
  assert.deepEqual(new Set(league.podium),new Set(accounts.slice(0,4).map(a => a.id)));
  assert.equal(league.standings.reduce((wins,p) => wins+p.wins,0),6);
  assert.equal(league.matches.filter(game => game.id.startsWith('round-')).length,6);
  await api('me', accounts[0], undefined, 200, 'DELETE');
  const anonymized = await api(`cups/${cup.code}`, accounts[1]);
  assert.equal(anonymized.participants.find(p => p.id === accounts[0].id).name, 'Deleted player');
  console.log('PASS: club-only read-only live spectating and point-end cheers, round robin and medal matches, STR matchmaking and rematches, weekly eight-player cup, permanent trophies, rivals, club tournament history, score consent, four-human and bot cups, STR 4t initialization, human and bot rating changes, human-only W/L stats, legacy bot exclusion, invite authorization, readiness, capacity, fixed bot level, live input relay, snapshot ownership, reconnect checkpoints, semifinals/finals, result persistence and account deletion.');
} finally {
  for (const client of sockets) client.ws.terminate();
  for (const account of accounts.slice(1)) await api('me', account, undefined, 200, 'DELETE').catch(() => {});
  sql(`DELETE FROM users WHERE id IN (${accounts.map(a => `'${a.id}'`).join(',')});`);
  rmSync(directory, {recursive: true, force: true});
}
