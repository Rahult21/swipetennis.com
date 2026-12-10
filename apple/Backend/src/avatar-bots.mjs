import {day, expectedSQL, opponents, shown, tentativeSQL} from './st-rating-policy.mjs';

function profile(row) {
  const adjustment = Math.min(0.09, row.adjustment + row.upset_boost);
  const scale = (value, low, high) => Math.round(Math.max(low, Math.min(high, value)) * 10000) / 10000;
  return {avatar: row.avatar, level: row.level, target: row.target, rating: row.rating, capabilities: {
    revision: row.revision,
    run: scale(row.run + adjustment, 0.85, 1.20),
    pace: scale(row.pace + 0.5 * adjustment, 0.85, 1.15),
    reaction: scale(row.reaction - 1.5 * adjustment, 0.75, 1.25),
    error: scale(row.error - 2 * adjustment, 0.60, 1.45),
    risk: row.risk
  }};
}

async function rows(db) {
  return (await db.prepare('SELECT * FROM avatar_bot_profiles ORDER BY target, avatar').all()).results;
}

export async function avatarBotProfiles(db) {
  return (await rows(db)).map(profile);
}

export async function attachAvatarBots(db, cup, random = Math.random) {
  const all = await rows(db);
  const humans = cup.participants.filter(player => player.kind === 'human');
  const bots = cup.participants.filter(player => player.kind === 'bot');
  const used = new Set(humans.map(player => player.avatar));
  for (const [index, bot] of bots.entries()) {
    const points = humans[index % humans.length].stRating?.points ?? 4;
    const level = cup.adaptive ? (points < 4 ? 'easy' : points < 7 ? 'medium' : 'hard') : cup.level;
    const tier = all.filter(row => row.level === level);
    const available = tier.filter(row => !used.has(row.avatar));
    const choices = available.length ? available : tier;
    const row = choices[Math.floor(random() * choices.length)];
    used.add(row.avatar);
    bot.avatarBot = profile(row);
    bot.name = row.name + ' · AI';
    bot.level = row.level;
    bot.style = row.style;
    bot.botST = row.rating ?? row.target;
    bot.capabilities = bot.avatarBot.capabilities;
  }
}

// Existing Cup validation attests the score and the profile revision before this runs.
export async function settleAvatarBotMatch(db, cup, game, bot) {
  const [humanScore, botScore] = game.score;
  const id = `${cup.code}:${game.id}`;
  const avatar = bot.avatarBot.avatar;
  const slope = '(SELECT slope FROM st_curve WHERE id=1)';
  const expected = expectedSQL('p.target - recent.human_anchor', slope);
  await db.batch([
    db.prepare(`INSERT OR IGNORE INTO avatar_bot_upsets (id,avatar,user_id,step)
      SELECT ?1,?2,u.id,CASE
        WHEN ?4>?5 AND ${shown('r.points','r.practice_offset')}<?6 AND NOT ${tentativeSQL('r.human_matches', opponents('r.user_id'))}
        THEN COALESCE((
          SELECT MIN(previous.step)*0.9 FROM avatar_bot_upsets previous
          WHERE previous.avatar=?2 AND previous.user_id=u.id AND previous.step>0
        ),0.015)
        ELSE 0 END
      FROM users u LEFT JOIN st_ratings r ON r.user_id=u.id WHERE u.id=?3`)
      .bind(id,avatar,game.playerIDs[0],humanScore,botScore,bot.botST),
    db.prepare(`INSERT OR IGNORE INTO avatar_bot_results
      (id,avatar,user_id,revision,human_score,bot_score,human_anchor,created_at)
      SELECT ?1,?2,r.user_id,?4,?5,?6,r.points,?7 FROM st_ratings r
      WHERE r.user_id=?3 AND NOT ${tentativeSQL('r.human_matches', opponents('r.user_id'))}
        AND NOT EXISTS(SELECT 1 FROM avatar_bot_results previous
          WHERE previous.avatar=?2 AND previous.user_id=?3 AND ABS(previous.created_at-?7)<${7*day})`)
      .bind(id,avatar,game.playerIDs[0],bot.avatarBot.capabilities.revision,humanScore,botScore,game.completedAt),
    db.prepare(`WITH recent AS (
      SELECT * FROM avatar_bot_results WHERE avatar=?2 ORDER BY created_at DESC,id DESC LIMIT 30
    ), evidence AS (
      SELECT COUNT(*) matches, COUNT(DISTINCT recent.user_id) opponents,
        AVG(recent.bot_score*1.0/(recent.bot_score+recent.human_score) - ${expected}) gap,
        SUM(recent.revision=p.revision) fresh
      FROM recent JOIN avatar_bot_profiles p ON p.avatar=recent.avatar
    ), change AS (
      SELECT gap, CASE
        WHEN fresh<5 OR ABS(gap)<0.05 THEN p.adjustment
        ELSE ROUND(MAX(CASE p.level WHEN 'hard' THEN 0 ELSE -0.045 END,
                       MIN(0.06,p.adjustment - CASE WHEN gap<0 THEN -0.015 ELSE 0.015 END)),4)
      END adjustment
      FROM evidence JOIN avatar_bot_profiles p ON p.avatar=?2
      WHERE matches=30 AND opponents>=8
    )
    UPDATE avatar_bot_profiles
      SET rating=ROUND(MAX(1,MIN(10,target+(SELECT gap FROM change)/${slope})),2),
          revision=revision+((SELECT adjustment FROM change)<>adjustment),
          adjustment=(SELECT adjustment FROM change)
      WHERE avatar=?2 AND EXISTS(SELECT 1 FROM change)
        AND EXISTS(SELECT 1 FROM avatar_bot_results WHERE id=?1 AND applied=0)`).bind(id,avatar),
    db.prepare('UPDATE avatar_bot_results SET applied=1 WHERE id=?').bind(id),
    db.prepare(`UPDATE avatar_bot_profiles
      SET upset_boost=MIN(0.06, upset_boost+u.step),
          revision=revision+(MIN(0.09,adjustment+MIN(0.06,upset_boost+u.step))>MIN(0.09,adjustment+upset_boost))
      FROM avatar_bot_upsets u WHERE u.id=?1 AND u.applied=0 AND u.step>0 AND avatar_bot_profiles.avatar=u.avatar`).bind(id),
    db.prepare('UPDATE avatar_bot_upsets SET applied=1 WHERE id=?').bind(id)
  ]);
}
