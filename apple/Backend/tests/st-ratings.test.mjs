import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {readFileSync, readdirSync} from 'node:fs';
import {ratingFor, settleSTMatch} from '../src/st-ratings.mjs';
import {career} from '../src/tour.mjs';
import {settleLocalMatches, attachBotProfiles, eligibleBotMatch, observeBotSnapshot, settleBotMatch} from '../src/bot-profiles.mjs';
import {attachAvatarBots, avatarBotProfiles} from '../src/avatar-bots.mjs';
import {day} from '../src/st-rating-policy.mjs';

function fixture() {
  const sql = new DatabaseSync(':memory:');
  sql.exec('PRAGMA foreign_keys=ON');
  const migrations = new URL('../migrations/', import.meta.url);
  for (const file of readdirSync(migrations).sort()) sql.exec(readFileSync(new URL(file, migrations), 'utf8'));
  sql.exec("INSERT INTO users VALUES('a','apple-a','Alice',1),('b','apple-b','Bob',1),('c','apple-c','Chris',1)");
  const db = {
    prepare(query) {
      let values = [];
      const args = () => query.includes('?1')
        ? [Object.fromEntries(values.map((value,index) => [String(index+1),value]))] : values;
      const statement = {bind(...args) { values = args; return statement; },
        run() { return sql.prepare(query).run(...args()); }, first() { return sql.prepare(query).get(...args()); },
        all() { return {results:sql.prepare(query).all(...args())}; }};
      return statement;
    },
    async batch(statements) {
      sql.exec('BEGIN');
      try { const results = statements.map(s => s.run()); sql.exec('COMMIT'); return results; }
      catch (error) { sql.exec('ROLLBACK'); throw error; }
    }
  };
  const cup = {code: 'ABCDEFGH', rankingVersion: 1, participants: ['a', 'b', 'c'].map(id => ({id, kind: 'human'}))};
  const game = {id: 'semi-1', playerIDs: ['a','b'], status: 'complete', reason: 'played', score: [7,5], ratedPlayStarted: true};
  return {sql, db, cup, game};
}

test('new players start at 4t, human results update both and retries are exactly once', async () => {
  const {sql, db, cup, game} = fixture();
  try {
    assert.deepEqual(await ratingFor(db, 'a'), {points: 4, humanMatches: 0, wins: 0, tentative: true, avatarMatches:{easy:0,medium:0,hard:0}, verifiedOpponents:0, beatHardBot:false,clubTitles:0});
    const changes = await settleSTMatch(db, cup, game);
    assert.deepEqual(changes.map(c => c.after), [4.07, 3.93]);
    await settleSTMatch(db, cup, game);
    assert.deepEqual(await ratingFor(db, 'a'), {points: 4.07, humanMatches: 1, wins: 1, tentative: true, avatarMatches:{easy:0,medium:1,hard:0}, verifiedOpponents:0, beatHardBot:false,clubTitles:0});
    assert.deepEqual(await ratingFor(db, 'b'), {points: 3.93, humanMatches: 1, wins: 0, tentative: true, avatarMatches:{easy:0,medium:1,hard:0}, verifiedOpponents:0, beatHardBot:false,clubTitles:0});
  } finally { sql.close(); }
});
test('bots, forfeits, disconnects, unfinished games, old cups and unready humans never change ST', async () => {
  const {sql, db, cup, game} = fixture();
  try {
    for (const reason of ['forfeit','disconnect','simulated']) assert.deepEqual(await settleSTMatch(db, cup, {...game, reason}), []);
    for (const patch of [{status: 'live'}, {score: [6,5]}, {ratedPlayStarted: false}, {playerIDs: ['a','a']}]) {
      assert.deepEqual(await settleSTMatch(db, cup, {...game, ...patch}), []);
    }
    assert.deepEqual(await settleSTMatch(db, {...cup, rankingVersion: undefined}, game), []);
    assert.deepEqual(await settleSTMatch(db, {...cup, participants: [{id:'a',kind:'human'},{id:'b',kind:'bot'}]}, game), []);
    assert.equal((await ratingFor(db, 'a')).humanMatches, 0);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM st_results').get().n, 0);
  } finally { sql.close(); }
});
test('legacy rules retain their numeric weight and new receipts use avatar qualification', async () => {
  const {sql, db, cup, game} = fixture();
  try {
    for (let i=0;i<3;i++) {
      const changes = await settleSTMatch(db, {...cup,code:`CUP${i}`}, game);
      assert(changes.every(c => c.beforeTentative && c.tentative));
      assert.equal((await ratingFor(db, 'a')).tentative, true);
    }
    assert.equal((await ratingFor(db, 'a')).tentative, true);
    assert.equal((await ratingFor(db, 'b')).tentative, true);
    sql.exec("UPDATE st_ratings SET points=CASE user_id WHEN 'a' THEN 1 ELSE 10 END");
    const upset = await settleSTMatch(db, {...cup,code:'UPSET'}, game);
    assert(upset[0].after - upset[0].before > 0.1);
    sql.exec("UPDATE st_ratings SET points=CASE user_id WHEN 'a' THEN 10 ELSE 1 END");
    const bounded = await settleSTMatch(db, {...cup,code:'BOUND'}, {...game,score:[7,0]});
    assert.deepEqual(bounded.map(c=>c.after), [10,1]);
  } finally { sql.close(); }
});

test('point margin rewards 7–1 more than 7–5, with smaller changes after establishment', async () => {
  for (const [matches, score, expected] of [[0,[7,1],[4.30,3.70]], [0,[7,5],[4.07,3.93]],
    [3,[7,1],[4.15,3.85]], [3,[7,5],[4.03,3.97]], [0,[1,7],[3.70,4.30]]]) {
    const {sql, db, cup, game} = fixture();
    try {
      await ratingFor(db,'a'); await ratingFor(db,'b');
      sql.prepare('UPDATE st_ratings SET human_matches=?').run(matches);
      const changes = await settleSTMatch(db,cup,{...game,score});
      assert.deepEqual(changes.map(c=>c.after),expected);
      assert(changes.every(c=>c.algorithmVersion === 2));
    } finally { sql.close(); }
  }
});
test('a close loss to a stronger human can raise ST while the weaker-than-expected winner drops', async () => {
  const {sql, db, cup, game} = fixture();
  try {
    await ratingFor(db,'a'); await ratingFor(db,'b');
    sql.exec("UPDATE st_ratings SET points=6 WHERE user_id='b'");
    const changes = await settleSTMatch(db,cup,{...game,score:[5,7]});
    assert.deepEqual(changes.map(c=>c.after),[4.09,5.91]);
    assert.equal((await ratingFor(db,'a')).wins,0);
    assert.equal((await ratingFor(db,'b')).wins,1);
  } finally { sql.close(); }
});
test('extended tiebreaks use point share rather than counting extra points as extra wins', async () => {
  const results = [];
  for (const score of [[8,6],[20,18],[7,0]]) {
    const {sql,db,cup,game} = fixture();
    try { results.push((await settleSTMatch(db,cup,{...game,score}))[0].after); }
    finally { sql.close(); }
  }
  assert.deepEqual(results,[4.06,4.02,4.4]);
});
test('existing version-1 receipts retain their changes and labels when retried under the new policy', async () => {
  const {sql, db, cup, game} = fixture();
  try {
    await ratingFor(db,'a'); await ratingFor(db,'b');
    sql.exec("UPDATE st_ratings SET points=4.4,human_matches=4,wins=1 WHERE user_id='a'; UPDATE st_ratings SET points=3.6,human_matches=4 WHERE user_id='b'");
    sql.exec("INSERT INTO st_results(id,player0,player1,winner,score0,score1,before0,before1,after0,after1,matches0,matches1,created_at,applied) VALUES('ABCDEFGH:semi-1','a','b',0,7,5,4,4,4.4,3.6,3,3,1,1)");
    const changes = await settleSTMatch(db,cup,game);
    assert.deepEqual(changes.map(c=>c.after),[4.4,3.6]);
    assert(changes.every(c=>c.beforeTentative && c.tentative && c.algorithmVersion === 1));
    assert.deepEqual(await ratingFor(db,'a'),{points:4.4,humanMatches:4,wins:1,tentative:true,avatarMatches:{easy:0,medium:1,hard:0},verifiedOpponents:1,beatHardBot:false,clubTitles:0});
  } finally { sql.close(); }
});
test('simultaneous cups use latest ratings without lost updates and old receipt retries cannot rewind them', async () => {
  const {sql, db, cup, game} = fixture();
  try {
    await Promise.all([settleSTMatch(db, cup, game), settleSTMatch(db, {...cup,code:'SECOND'}, {...game,playerIDs:['a','c']})]);
    const current = await ratingFor(db, 'a');
    assert.equal(current.humanMatches, 2);
    assert(current.points > 4.07);
    await settleSTMatch(db, cup, game);
    assert.deepEqual(await ratingFor(db, 'a'), current);
    sql.exec("DELETE FROM users WHERE id='a'");
    assert.equal(sql.prepare("SELECT COUNT(*) n FROM st_ratings WHERE user_id='a'").get().n, 0);
    assert.deepEqual(await settleSTMatch(db, cup, game), []);
    assert.equal((await ratingFor(db, 'b')).humanMatches, 1);
  } finally { sql.close(); }
});

async function botDraw(db, level, user = 'a') {
  const cup = {code:'BOT0', rankingVersion:2, participants:[
    {id:user,kind:'human'}, {id:'bot',kind:'bot',level,style:'aggressive'}
  ]};
  await attachBotProfiles(db,cup);
  const bot = cup.participants[1];
  const game = {id:'final', playerIDs:[user,bot.id], status:'complete', reason:'played',
    score:[7,0], startedAt:day*100, completedAt:day*100+70000, authorityID:user};
  observeBotSnapshot(cup,game,{botST:bot.botST,botCapabilities:bot.capabilities});
  return {cup,bot,game};
}

const qualificationLevels = ['easy','medium','hard'];

function seedQualified(sql, user) {
  const insert = sql.prepare(`INSERT INTO st_bot_results
    (id,user_id,level,style,revision,score_human,score_bot,human_anchor,bot_rating,before,after,
     new_offset,human_matches,tentative,calibration,created_at,applied,avatar)
    VALUES(?,?,?,'baseline',1,4,7,4,4,4,4,0,0,1,0,1,1,'fixture')`);
  for (const level of qualificationLevels) for (let n=0; n<2; n++) insert.run(`seed-${user}-${level}-${n}`,user,level);
}

async function playNamed(db, level, code, user, score, reason='played') {
  const bot = {id:'bot',kind:'bot'};
  const cup = {code,level,rankingVersion:2,participants:[{id:user,kind:'human'},bot]};
  await attachAvatarBots(db,cup,()=>0);
  const game = {id:'final',playerIDs:[user,bot.id],status:'complete',reason,authorityID:user,
    score,startedAt:day,completedAt:day+60000};
  observeBotSnapshot(cup,game,{avatarBot:bot.avatarBot.avatar,botST:bot.botST,botCapabilities:bot.capabilities});
  return (await settleBotMatch(db,cup,game))[0];
}

test('two verified named avatar matches per tier establish STR and estimate bot-only skill once', async () => {
  const {sql,db} = fixture();
  try {
    for (const user of ['a','b','c']) {
      // An existing rating from human play remains the anchor.
      if (user==='c') {
        await ratingFor(db,user);
        sql.exec("UPDATE st_ratings SET points=6.25,human_matches=3 WHERE user_id='c'");
      }
      const score = user==='b' ? [0,7] : [7,0];
      for (const level of ['easy','medium','easy','medium','easy','hard']) {
        const code = `${user}-${level}-${(await ratingFor(db,user)).avatarMatches[level]}`;
        await playNamed(db,level,code,user,score);
      }
      assert.deepEqual((await ratingFor(db,user)).avatarMatches,{easy:2,medium:2,hard:1});
      assert.equal((await ratingFor(db,user)).tentative,true);
      assert.equal(await playNamed(db,'hard',`${user}-forfeit`,user,score,'forfeit'),undefined);
      const last = await playNamed(db,'hard',`${user}-complete`,user,score);
      assert.equal(last.beforeTentative,true);
      assert.equal(last.tentative,false);
      const rating = await ratingFor(db,user);
      assert.deepEqual(rating.avatarMatches,{easy:2,medium:2,hard:2});
      assert.equal(rating.tentative,false);
      assert.equal(rating.points,last.after);
      assert.deepEqual(await playNamed(db,'hard',`${user}-complete`,user,score),last);
      assert.deepEqual(await ratingFor(db,user),rating);
    }
    assert((await ratingFor(db,'a')).points > 7);
    assert((await ratingFor(db,'b')).points < 3);
    assert.equal(sql.prepare("SELECT points FROM st_ratings WHERE user_id='c'").get().points,6.25);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM st_bot_results WHERE placement_anchor IS NOT NULL').get().n,2);
    const afterPlacement = await playNamed(db,'hard','a-next','a',[7,0]);
    assert(afterPlacement.after-afterPlacement.before < 0.10);
  } finally { sql.close(); }
});

test('ranked humans outweigh hard bots, hard outweighs medium and easy, and repeat practice tapers', async () => {
  const {sql,db,cup,game} = fixture();
  try {
    const gains = [];
    for (const level of ['easy','medium','hard']) {
      const draw = await botDraw(db,level);
      draw.cup.code = level;
      const [change] = await settleBotMatch(db,draw.cup,draw.game);
      gains.push(change.after-change.before);
    }
    assert(gains[0] > 0 && gains[0] < gains[1] && gains[1] < gains[2]);
    assert.deepEqual(gains.map(n => Math.round(n*100)),[1,2,8]);
    const draw = await botDraw(db,'hard');
    const [repeat] = await settleBotMatch(db,draw.cup,draw.game);
    assert(repeat.after-repeat.before < gains[2]);
    assert.deepEqual(await settleBotMatch(db,draw.cup,draw.game),[repeat]);
    for (let i=0; i<100; i++) await settleBotMatch(db,{...draw.cup,code:'FARM'+i},draw.game);
    const before = await ratingFor(db,'a');
    assert.equal(before.points,4.35);
    assert.equal(before.humanMatches,0);
    assert.equal(before.beatHardBot,true);
    const [human] = await settleSTMatch(db,{...cup,rankingVersion:2},{...game,score:[7,0]});
    assert(human.after-human.before > gains[2]);
    assert.equal(sql.prepare("SELECT practice_offset FROM st_ratings WHERE user_id='a'").get().practice_offset,0.28);
  } finally { sql.close(); }
});

test('human matches fill their opponents’ tiers without filling a missing tier', async () => {
  const {sql,db,cup,game} = fixture();
  try {
    sql.exec("INSERT INTO users VALUES('d','apple-d','Drew',1)");
    cup.participants.push({id:'d',kind:'human'});
    cup.rankingVersion = 2;
    for (const user of ['b','c','d']) await ratingFor(db,user);
    sql.exec("UPDATE st_ratings SET human_matches=3 WHERE user_id IN ('b','c','d')");
    for (let i=0; i<5; i++) await settleSTMatch(db,{...cup,code:'REMATCH'+i},game);
    assert.equal((await ratingFor(db,'a')).tentative,true);
    assert.equal((await ratingFor(db,'a')).verifiedOpponents,1);
    await settleSTMatch(db,{...cup,code:'FIRST'},{...game,playerIDs:['a','c']});
    const [established] = await settleSTMatch(db,{...cup,code:'SECOND'},{...game,playerIDs:['a','d']});
    assert.equal(established.beforeTentative,true);
    assert.equal(established.tentative,true);
    assert.equal((await ratingFor(db,'a')).verifiedOpponents,3);
    assert.equal((await ratingFor(db,'a')).tentative,true);
  } finally { sql.close(); }
});

test('rolling STR weights longer tiebreaks and adapts faster after time away', async () => {
  async function update(score, daysAway) {
    const {sql,db,cup,game} = fixture();
    try {
      cup.rankingVersion = 2;
      await settleSTMatch(db,{...cup,code:'PRIOR'},{...game,score:[7,5],completedAt:day});
      sql.exec('UPDATE st_ratings SET points=4');
      return (await settleSTMatch(db,cup,{...game,score,completedAt:day*(1+daysAway)}))[0].after;
    } finally { sql.close(); }
  }
  assert(await update([7,3],60) > await update([7,3],1));
  assert(await update([8,6],1) > 4 + 0.8*(8/14-0.5));
});

test('bot calibration uses distinct established humans, versions capabilities and ignores stale or missing profiles', async () => {
  const {sql,db,cup,game} = fixture();
  try {
    const create = sql.prepare('INSERT INTO users VALUES(?,?,?,1)');
    for (const id of ['d','e','f','g','h','i','j','k']) create.run(id,id,id);
    cup.rankingVersion = 2;
    const users = ['a','b','c','d','e','f','g','h'];
    for (const user of [...users,'i','j','k']) await ratingFor(db,user);
    sql.exec('UPDATE st_ratings SET human_matches=5,points=6');
    for (const user of users) {
      seedQualified(sql,user);
      for (const peer of ['i','j','k']) {
        await settleSTMatch(db,{...cup,code:user+peer,participants:[{id:user,kind:'human'},{id:peer,kind:'human'}]},
          {...game,playerIDs:[user,peer],completedAt:day});
      }
    }
    const first = await botDraw(db,'hard','a');
    const ignored = {...first.game,botProfilePlayed:undefined};
    observeBotSnapshot(first.cup,ignored,{botST:first.bot.botST});
    assert.equal(eligibleBotMatch(first.cup,ignored),false);
    for (const user of users) {
      const draw = await botDraw(db,'hard',user);
      await settleBotMatch(db,{...draw.cup,code:'LEARN'+user},draw.game);
      await settleBotMatch(db,{...draw.cup,code:'REPEAT'+user},draw.game);
    }
    const profile = sql.prepare("SELECT * FROM bot_profiles WHERE level='hard' AND style='aggressive'").get();
    assert.equal(profile.revision,2);
    assert(profile.rating < profile.target && profile.run_scale > 1 && profile.pace_scale > 1 && profile.error_scale < 1);
    assert.equal(sql.prepare('SELECT COUNT(*) n FROM st_bot_results WHERE calibration=1').get().n,8);
    assert.equal(sql.prepare("SELECT COUNT(*) n FROM bot_profile_history WHERE level='hard' AND style='aggressive'").get().n,2);
    await settleBotMatch(db,{...first.cup,code:'STALE'},first.game);
    assert.equal(sql.prepare('SELECT calibration FROM st_bot_results WHERE id=?').get('STALE:final').calibration,0);
    assert.equal((await botDraw(db,'hard')).bot.capabilities.revision,2);
  } finally { sql.close(); }
});

test('live curve fits diverse established matches without getting dominated by rematches', async () => {
  const {sql,db,cup,game} = fixture();
  try {
    const receipt = sql.prepare(`INSERT INTO st_results
      (id,player0,player1,winner,score0,score1,before0,before1,after0,after1,matches0,matches1,created_at,applied,
       algorithm_version,tentative0,tentative1)
      VALUES(?,?,?,0,7,0,6,4,6,4,10,10,?,1,3,0,0)`);
    for (let i=0; i<50; i++) receipt.run('rematch'+i,'a','c',day);
    cup.rankingVersion = 2;
    await settleSTMatch(db,cup,{...game,completedAt:2*day});
    const fit = () => sql.prepare('SELECT * FROM st_curve').get();
    assert.equal(fit().sample_count,1);
    assert.equal(fit().slope,0.1);
    const user = sql.prepare('INSERT INTO users VALUES(?,?,?,0)');
    for (let i=0; i<49; i++) {
      const id = 'peer'+i;
      user.run(id,id,id);
      receipt.run('unique'+i,'a',id,2*day);
    }
    await settleSTMatch(db,{...cup,code:'NEXT'},{...game,completedAt:3*day});
    assert.equal(fit().sample_count,50);
    assert.equal(fit().slope,0.125);
  } finally { sql.close(); }
});

test('named bots calibrate from the last thirty eligible Cup matches, once per player per week', async () => {
  const {sql,db,game} = fixture();
  try {
    const seed = (await avatarBotProfiles(db)).find(profile => profile.avatar === 'Man');
    assert.equal(seed.rating, null);
    assert.equal(seed.target, 7.6);
    assert.equal((await avatarBotProfiles(db)).find(profile => profile.avatar === 'MidnightBlue').target, 3.9);
    const addUser = sql.prepare('INSERT INTO users VALUES(?,?,?,1)');
    const establish = sql.prepare("INSERT INTO st_ratings(user_id,points,human_matches) VALUES(?,8,5)");
    const evidence = sql.prepare(`INSERT INTO st_results
      (id,player0,player1,winner,score0,score1,before0,before1,after0,after1,matches0,matches1,created_at,applied)
      VALUES(?,?,?,0,7,5,5,5,5,5,5,5,?,1)`);
    for (const peer of ['a','b','c']) establish.run(peer);
    for (let i = 0; i <= 30; i++) {
      const id = 'human' + i;
      addUser.run(id,id,id);
      establish.run(id);
      seedQualified(sql,id);
      for (const peer of ['a','b','c']) evidence.run(id+peer,id,peer,day);
    }
    let sequence = 0;
    async function match(user, key, score = [7,1], avatar = 'Man') {
      const bot = {id:'bot',kind:'bot',level:'hard',style:'baseline'};
      const cup = {code:key,level:'hard',rankingVersion:2,participants:[{id:user,kind:'human'},bot]};
      await attachAvatarBots(db,cup,() => 0);
      const played = {...game, id:'final',playerIDs:[user,bot.id],authorityID:user,score,
        startedAt:2*day,completedAt:2*day+30000+1000*sequence++};
      const settings = {avatarBot:avatar,botST:bot.botST,botCapabilities:bot.capabilities};
      observeBotSnapshot(cup,played,settings);
      await settleBotMatch(db,cup,played);
      return bot;
    }
    await match('human0','WRONG_AVATAR',[7,1],'Raul');
    await match('human0','STRONG_RESULT',[0,7]);
    await match('human0','STRONG_RESULT',[0,7]);
    await match('human0','SAME_WEEK',[0,7]);
    for (let i = 1; i <= 28; i++) await match('human'+i,'AVATAR'+String(i).padStart(2,'0'));
    assert.deepEqual((await avatarBotProfiles(db)).find(profile => profile.avatar === 'Man'),seed);
    assert.equal(sql.prepare('SELECT COUNT(*) AS n FROM avatar_bot_results').get().n,29);
    const frozen = await match('human29','AVATAR29');
    assert.equal(frozen.capabilities.revision,1);
    const tuned = (await avatarBotProfiles(db)).find(profile => profile.avatar === 'Man');
    assert.equal(tuned.capabilities.revision,2);
    assert(tuned.rating < seed.target);
    assert(tuned.capabilities.run > seed.capabilities.run);
    assert(tuned.capabilities.reaction < seed.capabilities.reaction);
    assert(tuned.capabilities.error < seed.capabilities.error);
    await match('human30','AVATAR30');
    const next = (await avatarBotProfiles(db)).find(profile => profile.avatar === 'Man');
    assert(next.rating < tuned.rating);
    assert.deepEqual(next.capabilities,tuned.capabilities);
    assert.equal(sql.prepare("SELECT revision FROM bot_profiles WHERE level='hard' AND style='volley'").get().revision,1);
  } finally { sql.close(); }
});

test('named avatar upsets strengthen the shared profile with a 90% repeat step', async () => {
  const {sql,db,game} = fixture();
  try {
    sql.exec(`INSERT INTO users VALUES('d','apple-d','Dana',1),('e','apple-e','Eli',1);
      INSERT INTO st_ratings(user_id,points,human_matches)
      VALUES('a',7,5),('b',7,5),('c',7,5),('d',4,5),('e',4,5);
      INSERT INTO st_results
      (id,player0,player1,winner,score0,score1,before0,before1,after0,after1,matches0,matches1,created_at,applied)
      SELECT human.user_id||peer.user_id,human.user_id,peer.user_id,0,7,5,4,7,4,7,5,5,1,1
      FROM st_ratings human CROSS JOIN st_ratings peer
      WHERE human.user_id IN ('d','e') AND peer.user_id IN ('a','b','c');`);
    seedQualified(sql,'d');
    seedQualified(sql,'e');
    const profile = async () => (await avatarBotProfiles(db)).find(p => p.avatar === 'Tomas');
    async function play(code, user = 'd', score = [7,4], verified = true) {
      const bot = {id:'bot',kind:'bot'};
      const cup = {code,level:'medium',rankingVersion:2,participants:[{id:user,kind:'human'},bot]};
      await attachAvatarBots(db,cup,() => 0.4);
      assert.equal(bot.avatarBot.avatar,'Tomas');
      const played = {...game,playerIDs:[user,bot.id],authorityID:user,score,startedAt:1,completedAt:30000};
      if (verified) observeBotSnapshot(cup,played,{avatarBot:'Tomas',botST:bot.botST,botCapabilities:bot.capabilities});
      await settleBotMatch(db,cup,played);
      return bot.avatarBot.capabilities;
    }
    const seed = (await profile()).capabilities;
    assert.deepEqual(await play('first'),seed);
    const first = (await profile()).capabilities;
    assert.deepEqual(first,{revision:2,run:1.025,pace:1.0075,reaction:0.9375,error:0.93,risk:0.94});
    await play('first'); // Settlement retry cannot apply another boost.
    await play('unverified','d',[7,4],false);
    await play('bot-wins','d',[4,7]);
    sql.exec("UPDATE st_ratings SET points=4 WHERE user_id='a'");
    await play('tentative','a');
    sql.exec("UPDATE st_ratings SET points=6 WHERE user_id='e'");
    await play('higher-ranked','e');
    sql.exec("UPDATE st_ratings SET points=4 WHERE user_id='e'");
    await play('higher-ranked','e'); // Retries keep the original decision.
    assert.deepEqual((await profile()).capabilities,first);
    assert.deepEqual(await play('second'),first);
    const second = (await profile()).capabilities;
    assert.equal(second.run,1.0385);
    assert.equal(second.error,0.903);
    assert.deepEqual(await play('new-human','e'),second);
    assert.equal((await profile()).capabilities.run,1.0535);
    for (let i = 0; i < 20; i++) await play('repeat-'+i);
    const steps = sql.prepare("SELECT id,step FROM avatar_bot_upsets WHERE step>0 ORDER BY rowid").all();
    assert.equal(steps[0].step,0.015);
    assert.equal(steps[1].step,0.0135);
    assert.equal(steps[2].step,0.015);
    assert.equal(sql.prepare("SELECT upset_boost FROM avatar_bot_profiles WHERE avatar='Tomas'").get().upset_boost,0.06);
    assert.equal((await profile()).capabilities.error,0.84);
  } finally { sql.close(); }
});

test('club titles count only the player’s club tournaments, excluding open cups', async () => {
  const {sql, db} = fixture();
  try {
    sql.exec(`INSERT INTO clubs VALUES('club','A','','','','public','a',0,'a');
      INSERT INTO club_draws VALUES('CLUB1234','club','a',NULL,'tournament','Final','complete',0,1);
      INSERT INTO tour_trophies VALUES('CLUB1234','a','Final','Open',4,1),('OPEN1234','a','Other','Open',4,1);`);
    assert.equal((await ratingFor(db,'a')).clubTitles,1);
    assert.equal((await ratingFor(db,'b')).clubTitles,0);
  } finally { sql.close(); }
});

test('duels stay neutral, later rounds and stronger opposition carry more weight for both outcomes', async () => {
  async function run(size,id,opponent=4) {
    const {db,sql,cup,game}=fixture();
    try {
      await ratingFor(db,'b');
      sql.prepare("UPDATE st_ratings SET points=? WHERE user_id='b'").run(opponent);
      const results=await settleSTMatch(db,{...cup,size,rankingVersion:2},{...game,id,score:[7,1]});
      assert.equal(results[0].algorithmVersion,4);
      assert.equal(results[0].after,(await ratingFor(db,'a')).points);
      assert.equal(results[1].after,(await ratingFor(db,'b')).points);
      return results.map(r=>r.after);
    } finally { sql.close(); }
  }
  const scores=await Promise.all([[2,'final'],[8,'quarter-1'],[4,'semi-1'],[4,'final']].map(args=>run(...args)));
  for (let i=1;i<scores.length;i++) {
    assert(scores[i][0]>scores[i-1][0]);
    assert(scores[i][1]<scores[i-1][1]);
  }
  const duel=await run(2,'final',8), final=await run(4,'final',8);
  assert((final[0]-4)/(duel[0]-4) > (scores[3][0]-4)/(scores[0][0]-4));
  assert.deepEqual(await run(4,'round-2-1'),scores[1]);
  assert.deepEqual(await run(4,'bronze'),scores[1]);
});

test('recent wins outweigh early wins and late uploads replay by completion time', async () => {
  async function simulate(winLast,reverse) {
    const {db,sql,cup,game}=fixture();
    try {
      for (const n of reverse ? [1,0] : [0,1]) {
        await settleSTMatch(db,{...cup,rankingVersion:2,code:'ORDER'+n},{...game,
          completedAt:day+n,playerIDs:['a',n===0?'b':'c'],score:n===Number(winLast)?[7,0]:[0,7]});
      }
      return (await ratingFor(db,'a')).points;
    } finally { sql.close(); }
  }
  assert(await simulate(true,false)>await simulate(false,false));
  assert.equal(await simulate(true,false),await simulate(true,true));
});

test('one 30-result window combines sources, drops the oldest and preserves achievements and retries', async () => {
  async function simulate(firstScore) {
    const {db,sql,cup,game}=fixture();
    const now=Date.UTC(2026,0,1);
    const practice = n => ({id:'00000000-1111-4444-8888-'+String(n).padStart(12,'0'),source:'Practice',
      level:'hard',rating:7,name:'Practice',playedAt:now+n,score:[7,4],displayScore:'7–4',won:true});
    try {
      cup.rankingVersion=2;
      const first={...game,completedAt:now,score:firstScore};
      const original=await settleSTMatch(db,cup,first);
      for(let i=1;i<=29;i++) await settleLocalMatches(db,'a',[practice(i)],now+100);
      const at30=(await ratingFor(db,'a')).points;
      const last={...game,score:[7,1],completedAt:now+30,playerIDs:['c','a']};
      await settleSTMatch(db,{...cup,code:'LAST'},last);
      const current=await ratingFor(db,'a');
      assert.equal(current.humanMatches,2);
      assert.equal(current.wins,+(firstScore[0]>firstScore[1]));
      assert.deepEqual(await settleSTMatch(db,cup,first),original);
      await settleLocalMatches(db,'a',[{...practice(55),playedAt:now-1}],now+100);
      assert.deepEqual(await ratingFor(db,'a'),current);
      sql.exec("INSERT INTO tour_trophies VALUES('WIN44444','a','Final','Open',4,1)");
      const profile=await career(db,'a');
      assert.equal(profile.trophies.length,1);
      assert.equal(profile.trend.length,30);
      assert.equal(profile.trend.at(0).time,now+1);
      assert.equal(profile.trend.at(-1).rating,current.points);
      assert.equal(profile.summary.matches,2);
      assert.equal((await ratingFor(db,'a')).points,current.points);
      return [at30,current.points];
    } finally { sql.close(); }
  }
  const win=await simulate([7,0]),loss=await simulate([0,7]);
  assert(win[0]>loss[0]);
  assert.equal(win[1],loss[1]);
});
