import {completedScore} from './cup-rules.mjs';
import {settleAvatarBotMatch} from './avatar-bots.mjs';
import {day, expectedSQL, opponents, practiceLimit, practiceWeights, shown, tentativeSQL} from './st-rating-policy.mjs';

const capabilityKeys = ['run', 'pace', 'reaction', 'error', 'risk'];

const displayRating = value => Math.round(value * 100) / 100;
const capabilities = row => ({revision: row.revision, ...Object.fromEntries(
  capabilityKeys.map(key => [key, row[key + '_scale']]))});

export async function botProfiles(db) {
  const {results} = await db.prepare('SELECT * FROM bot_profiles ORDER BY target, style').all();
  return results.map(row => ({level: row.level, style: row.style, rating: displayRating(row.rating),
    capabilities: capabilities(row)}));
}

export async function refreshBotRatings(db, cup) {
  const bots = cup.participants.filter(player => player.kind === 'bot' && !player.avatarBot);
  if (!bots.length) return false;
  const profiles = await botProfiles(db);
  let changed = false;
  for (const bot of bots) {
    const rating = profiles.find(row => row.level === bot.level && row.style === bot.style)?.rating;
    if (rating != null && rating !== bot.currentBotST) {
      bot.currentBotST = rating;
      changed = true;
    }
  }
  return changed;
}

export async function attachBotProfiles(db, cup) {
  const {results} = await db.prepare('SELECT * FROM bot_profiles').all();
  const humans = cup.participants.filter(player => player.kind === 'human');
  const bots = cup.participants.filter(player => player.kind === 'bot');
  for (const [index, bot] of bots.entries()) {
    const target = humans[index % humans.length].stRating?.points ?? 4;
    const choices = results.filter(row => row.style === bot.style);
    const profile = cup.adaptive
      ? choices.reduce((best,row) => Math.abs(row.rating-target) < Math.abs(best.rating-target) ? row : best)
      : choices.find(row => row.level === bot.level);
    bot.level = profile.level;
    bot.botST = displayRating(profile.rating);
    bot.currentBotST = bot.botST;
    bot.capabilities = capabilities(profile);
  }
}

function matchBot(cup, game) {
  if (cup.rankingVersion !== 2 || game.playerIDs.length !== 2) return;
  const [human, bot] = game.playerIDs.map(id => cup.participants.find(p => p.id === id));
  if (human?.kind === 'human' && bot?.kind === 'bot' && game.authorityID === human.id && bot.capabilities) return bot;
}

// Old clients can finish the same draw. Only clients using the published profile
// on every snapshot contribute observations for this profile.
export function observeBotSnapshot(cup, game, settings) {
  const bot = matchBot(cup, game);
  if (!bot) return;
  const applied = settings.botCapabilities;
  const matches = settings.botST === bot.botST && applied?.revision === bot.capabilities.revision
    && (!bot.avatarBot || settings.avatarBot === bot.avatarBot.avatar)
    && capabilityKeys.every(key => applied[key] === bot.capabilities[key]);
  game.botProfilePlayed = game.botProfilePlayed !== false && matches;
}

export function eligibleBotMatch(cup, game) {
  return !!matchBot(cup,game) && game.botProfilePlayed === true && game.status === 'complete'
    && game.reason === 'played' && completedScore(game.score)
    && game.completedAt - game.startedAt >= 1000 * (game.score[0] + game.score[1]);
}

export async function settleBotMatch(db, cup, game) {
  if (!eligibleBotMatch(cup,game)) return [];
  const bot = matchBot(cup,game), user = game.playerIDs[0];
  if (bot.avatarBot) await settleAvatarBotMatch(db, cup, game, bot);
  const id = `${cup.code}:${game.id}`, [humanScore, botScore] = game.score;
  const gap = '(target-rating)';
  const tune = (key, direction, low, high) =>
    `ROUND(MAX(${low},MIN(${high},${key}_scale + MAX(-0.08,MIN(0.08,${gap} * (${direction}))))),4)`;
  await db.batch([
    db.prepare('INSERT OR IGNORE INTO st_ratings(user_id) SELECT id FROM users WHERE id=?').bind(user),
    db.prepare(`WITH evidence AS (
      SELECT r.points,r.practice_offset,r.human_matches,
        ${tentativeSQL('r.human_matches',opponents('r.user_id'))} tentative,
        (SELECT COUNT(*) FROM st_bot_results WHERE user_id=?2 AND level=?3 AND created_at>=?9-${7*day} AND applied=1) recent,
        NOT EXISTS(SELECT 1 FROM st_bot_results WHERE user_id=?2 AND level=?3 AND style=?4 AND calibration=1
          AND applied=1 AND created_at>=?9-${7*day}) fresh,
        EXISTS(SELECT 1 FROM bot_profiles WHERE level=?3 AND style=?4 AND revision=?5) current
      FROM st_ratings r WHERE r.user_id=?2
    ), updated AS (
      SELECT *, ROUND(MAX(-${practiceLimit},MIN(${practiceLimit},practice_offset +
        ${0.4 * practiceWeights[bot.level]} * (?6*1.0/(?6+?7) - ${expectedSQL('points + practice_offset - ?8','(SELECT slope FROM st_curve WHERE id=1)')})/(1+recent))),4) next
      FROM evidence
    )
    INSERT OR IGNORE INTO st_bot_results
      (id,user_id,level,style,revision,score_human,score_bot,human_anchor,bot_rating,before,after,new_offset,human_matches,tentative,calibration,created_at)
    SELECT ?1,?2,?3,?4,?5,?6,?7,points,?8,${shown('points','practice_offset')},${shown('points','next')},next,
      human_matches,tentative,(?10 AND fresh AND current AND NOT tentative),?9 FROM updated`)
      .bind(id,user,bot.level,bot.style,bot.capabilities.revision,humanScore,botScore,bot.botST,game.completedAt,bot.avatarBot ? 0 : 1),
    db.prepare(`UPDATE st_ratings SET practice_offset=(SELECT new_offset FROM st_bot_results WHERE id=?1)
      WHERE user_id=?2 AND EXISTS(SELECT 1 FROM st_bot_results WHERE id=?1 AND applied=0)`).bind(id,user),
    db.prepare(`UPDATE bot_profiles SET samples=samples+1, rating=ROUND(MAX(1,MIN(10,rating+
      (SELECT 0.65*(score_bot*1.0/(score_bot+score_human) - ${expectedSQL('rating-human_anchor','(SELECT slope FROM st_curve WHERE id=1)')})
      FROM st_bot_results WHERE id=?3))),4)
      WHERE level=?1 AND style=?2 AND EXISTS(SELECT 1 FROM st_bot_results WHERE id=?3 AND applied=0 AND calibration=1
        AND revision=bot_profiles.revision)`).bind(bot.level,bot.style,id),
    db.prepare(`UPDATE bot_profiles SET revision=revision+1,samples=0,
      run_scale=${tune('run',"CASE style WHEN 'retriever' THEN 0.07 ELSE 0.04 END",0.85,1.15)},
      pace_scale=${tune('pace',"CASE style WHEN 'aggressive' THEN 0.07 ELSE 0.035 END",0.85,1.15)},
      reaction_scale=${tune('reaction','-0.055',0.75,1.25)},
      error_scale=${tune('error','-0.12',0.65,1.45)},
      risk_scale=${tune('risk',"CASE WHEN style IN ('aggressive','allcourt') THEN 0.065 ELSE 0.025 END",0.8,1.2)}
      WHERE level=?1 AND style=?2 AND samples>=8 AND ABS(${gap})>0.15
        AND (SELECT COUNT(DISTINCT user_id) FROM st_bot_results WHERE level=?1 AND style=?2
          AND revision=bot_profiles.revision AND calibration=1 AND created_at>=?4-${90*day})>=8
        AND EXISTS(SELECT 1 FROM st_bot_results WHERE id=?3 AND applied=0 AND calibration=1 AND revision=bot_profiles.revision)`)
      .bind(bot.level,bot.style,id,game.completedAt),
    db.prepare(`INSERT OR IGNORE INTO bot_profile_history
      SELECT level,style,revision,?4,rating,run_scale,pace_scale,reaction_scale,error_scale,risk_scale FROM bot_profiles
      WHERE level=?1 AND style=?2 AND EXISTS(SELECT 1 FROM st_bot_results WHERE id=?3 AND applied=0 AND calibration=1)`)
      .bind(bot.level,bot.style,id,game.completedAt),
    db.prepare('UPDATE st_bot_results SET applied=1 WHERE id=?').bind(id)
  ]);
  const row = await db.prepare('SELECT * FROM st_bot_results WHERE id=?').bind(id).first();
  return row ? [{userID:user, before:row.before, after:row.after, humanMatches:row.human_matches,
    beforeTentative:!!row.tentative, tentative:!!row.tentative, algorithmVersion:3}] : [];
}
