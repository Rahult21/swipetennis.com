import {readFileSync, readdirSync} from 'node:fs';
import {DatabaseSync} from 'node:sqlite';
import {completedScore} from '../src/cup-rules.mjs';
import {settleSTMatch} from '../src/st-ratings.mjs';
import {settleBotMatch} from '../src/bot-profiles.mjs';
import {curveSlope, practiceWeights} from '../src/st-rating-policy.mjs';

// Accept SQL query JSON (Wrangler's results wrapper or an array of rows).
function rows(file) {
  const data = JSON.parse(readFileSync(file, 'utf8'));
  return data[0]?.results ? data.flatMap(batch => batch.results) : data;
}

const [humanFile, botFile] = process.argv.slice(2);
if (!humanFile) {
  console.error('Usage: node apple/Backend/scripts/evaluate-str.mjs human-results.json [bot-results.json]');
  process.exit(2);
}

const humans = rows(humanFile).map(r => ({...r, score:[r.score0,r.score1]}));
const bots = botFile ? rows(botFile).map(r => ({...r, score:[r.score_human,r.score_bot]})) : [];
const events = [...humans, ...bots].sort((a,b) => a.created_at-b.created_at || a.id.localeCompare(b.id));
if (events.some(r => !completedScore(r.score) || !Number.isFinite(r.created_at))) {
  throw new Error('Expected completed tiebreak scores and settlement timestamps.');
}
const total = humans.length;
if (total < 30) {
  console.log(JSON.stringify({humanMatches:total, botMatches:bots.length, conclusion:'Insufficient ranked human history (minimum 30 for an exploratory holdout).'}));
  process.exit(0);
}

const peers = new Set(humans.flatMap(r => [r.player0,r.player1]).concat(bots.map(r => r.user_id)));
const split = Math.floor(total * 0.7);
const migrations = new URL('../migrations/', import.meta.url);

function metrics() {
  return {matches:0, absoluteError:0, logLoss:0, points:0};
}
function record(m, prediction, [a,b]) {
  const n = a+b;
  m.matches++;
  m.absoluteError += Math.abs(a/n-prediction);
  m.logLoss -= a*Math.log(prediction) + b*Math.log1p(-prediction);
  m.points += n;
}
function summary(m) {
  return {matches:m.matches, pointShareMAE:m.absoluteError/m.matches, pointLogLoss:m.logLoss/m.points};
}

async function replay(version, slope, useBots) {
  const sql = new DatabaseSync(':memory:');
  try {
    for (const file of readdirSync(migrations).sort()) sql.exec(readFileSync(new URL(file,migrations),'utf8'));
    const seed = sql.prepare('INSERT INTO users VALUES(?,?,?,0)');
    for (const id of peers) seed.run(id,id,'Replay');
    const db = {
      prepare(query) {
        const stmt = sql.prepare(query);
        let values = [];
        const args = () => query.includes('?1')
          ? [Object.fromEntries(values.map((value,index) => [String(index+1),value]))] : values;
        const result = {bind(...input) { values = input; return result; },
          run: () => stmt.run(...args()), first: () => stmt.get(...args())};
        return result;
      },
      batch(statements) {
        sql.exec('BEGIN');
        try { for (const statement of statements) statement.run(); sql.exec('COMMIT'); }
        catch (error) { sql.exec('ROLLBACK'); throw error; }
      }
    };
    const fit = metrics(), holdout = metrics();
    let seen = 0, index = 0;
    for (const r of events) {
      const game = {id:'match', score:r.score, status:'complete', reason:'played', completedAt:r.created_at};
      const cup = {code:String(index++), rankingVersion:version};
      if (r.user_id != null) {
        if (!useBots || !Object.hasOwn(practiceWeights,r.level) || !Number.isFinite(r.bot_rating)) continue;
        cup.participants = [{id:r.user_id,kind:'human'},
          {id:'bot',kind:'bot',level:r.level,style:r.style,botST:r.bot_rating,capabilities:{revision:r.revision}}];
        await settleBotMatch(db,cup,{...game,playerIDs:[r.user_id,'bot'],authorityID:r.user_id,
          botProfilePlayed:true,startedAt:r.created_at-1000*(r.score[0]+r.score[1])});
        continue;
      }
      cup.participants = [r.player0,r.player1].map(id => ({id,kind:'human'}));
      const [first,second] = await settleSTMatch(db,cup,{...game,ratedPlayStarted:true,playerIDs:[r.player0,r.player1]},slope);
      const gap = first.before-second.before;
      record(seen++ < split ? fit : holdout,
        version === 1 ? Math.max(0.1,Math.min(0.9,0.5+gap/10))
          : sql.prepare('SELECT expected0 FROM st_results WHERE id=?').get(cup.code+':match').expected0,r.score);
    }
    return {fit:summary(fit),holdout:summary(holdout)};
  } finally { sql.close(); }
}

const baseline = await replay(1,curveSlope,false);
const shipped = await replay(2,undefined,bots.length > 0);
const noPractice = bots.length ? await replay(2,undefined,false) : null;
const candidates = [];
for (const slope of [0.075,curveSlope,0.125]) {
  candidates.push({slope, ...await replay(2,slope,bots.length > 0)});
}
const selected = candidates.sort((a,b) => a.fit.pointLogLoss-b.fit.pointLogLoss)[0];
console.log(JSON.stringify({humanMatches:total, botMatches:bots.length, warmupMatches:split,
  baseline:baseline.holdout, v3:shipped.holdout, v3WithoutPractice:noPractice?.holdout,
  fitted:{slope:selected.slope,...selected.holdout},
  conclusion:shipped.holdout.pointShareMAE < baseline.holdout.pointShareMAE
    ? 'V3 had lower point-share error on this holdout.' : 'V3 did not improve point-share error on this holdout.'}, null, 2));
