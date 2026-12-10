export const day = 86400000;
export const tentativeMatches = 5;
export const minimumOpponents = 3;
export const practiceWeights = {easy: 0.05, medium: 0.10, hard: 0.25};
export const practiceLimit = 0.35;
export const curveSlope = 0.10;

// A smooth, symmetric curve on the 1–10 scale. The slope is an initial
// estimate and can be evaluated on chronological holdouts.
export const expectedSQL = (gap, slope = curveSlope) => `MAX(0.05,MIN(0.95,0.5 + ${slope} * (${gap}) / (1 + 0.012 * (${gap}) * (${gap}))))`;

export const shown = (anchor, offset) => `ROUND(MAX(1,MIN(10,${anchor} + ${offset})),2)`;
export const opponents = id => `(
  SELECT COUNT(*) FROM (
    SELECT player1 AS opponent FROM st_results WHERE player0=${id} AND applied=1
    UNION
    SELECT player0 FROM st_results WHERE player1=${id} AND applied=1
  ) played JOIN st_ratings peer ON peer.user_id=played.opponent WHERE peer.human_matches>=3
)`;
export const humanExperienceTentativeSQL = (matches, unique) => `(${matches}<${tentativeMatches} OR ${unique}<${minimumOpponents})`;

export const avatarMatchesPerLevel = 2;
export const avatarLevels = Object.keys(practiceWeights);
export const strLevel = rating => rating < 4 ? 'easy' : rating < 7 ? 'medium' : 'hard';
const tierSQL = rating => `CASE WHEN ${rating}<4 THEN 'easy' WHEN ${rating}<7 THEN 'medium' ELSE 'hard' END`;
export const qualificationResultsSQL = (user, pending = null) => {
  const applied = pending == null ? 'applied=1' : `(applied=1 OR id=${pending})`;
  return `SELECT level, created_at, id, bot_rating AS opponent_rating,
      score_human AS own_score, score_bot AS other_score
    FROM st_bot_results WHERE user_id=${user} AND ${applied}
    UNION ALL
    SELECT ${tierSQL('before1')},created_at,id,before1,score0,score1
      FROM st_results WHERE player0=${user} AND ${applied}
    UNION ALL
    SELECT ${tierSQL('before0')},created_at,id,before0,score1,score0
      FROM st_results WHERE player1=${user} AND ${applied}`;
};
export const avatarMatchCount = (user, level) => `(
  SELECT COUNT(*) FROM (SELECT 1 FROM (${qualificationResultsSQL(user)})
    WHERE level='${level}' LIMIT ${avatarMatchesPerLevel})
)`;
export const avatarTentativeSQL = (user, pending = null) => `(
  SELECT COUNT(*)<${avatarLevels.length} FROM (
    SELECT level FROM (${qualificationResultsSQL(user,pending)})
    GROUP BY level HAVING COUNT(*)>=${avatarMatchesPerLevel}
  )
)`;
