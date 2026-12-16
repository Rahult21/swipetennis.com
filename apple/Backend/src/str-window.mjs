import {day, expectedSQL, practiceLimit, practiceWeights, tentativeMatches} from './st-rating-policy.mjs';

export const windowSize = 30;

// A duel also uses "final". Only server-owned draws qualify for round weighting.
export function roundWeight(cup,game) {
  if (![4,8].includes(cup.size)) return 1;
  if (game.id==='final') return 1.35;
  if (/^semi-[12]$/.test(game.id)) return 1.20;
  return /^(quarter-[1-4]|round-[1-3]-[12]|bronze)$/.test(game.id) ? 1.10 : 1;
}

// The two players see the same frozen pre-match ratings. Replay never reads an
// opponent's current STR, an earlier after-rating, a title, or a lifetime win count.
export function latestSQL(user,pending=null,bot=false) {
  const active = isBot => pending && isBot===bot ? `(applied=1 OR id=${pending})` : 'applied=1';
  return `SELECT created_at,id,before1 opponent,score0 own,score1 other,NULL level,
      round_weight,length_weight,after0 rating FROM st_results WHERE player0=${user} AND ${active(false)}
    UNION ALL
    SELECT created_at,id,before0,score1,score0,NULL,round_weight,length_weight,after1
      FROM st_results WHERE player1=${user} AND ${active(false)}
    UNION ALL
    SELECT created_at,id,bot_rating,score_human,score_bot,level,round_weight,1,after
      FROM st_bot_results WHERE user_id=${user} AND ${active(true)}
    ORDER BY created_at DESC,id DESC LIMIT ${windowSize}`;
}

// Run inside the same batch as the pending receipt. One deterministic window
// across all sources, even when an offline upload arrives out of order.
export function replaySTR(db,user,id,bot,slope=null) {
  const table = bot ? 'st_bot_results' : 'st_results';
  const gain = `0.4*(1+MIN(1.0,${tentativeMatches}.0/e.humans))*e.length_weight*
    (CASE WHEN last_human IS NULL THEN 1 ELSE 1+MIN(0.5,(e.created_at-last_human)/${120*day}.0) END)`;
  const practice = `0.4*(CASE e.level WHEN 'easy' THEN ${practiceWeights.easy}
    WHEN 'medium' THEN ${practiceWeights.medium} ELSE ${practiceWeights.hard} END)/(1+e.repeats/8.0)`;
  return db.prepare(`WITH RECURSIVE
    latest AS MATERIALIZED (${latestSQL('?2','?1',bot)}),
    ordered AS (
      SELECT *,ROW_NUMBER() OVER (ORDER BY created_at,id) n,
        SUM(level IS NULL) OVER () humans,
        own*1.0/(own+other) observed,
        (1.0-(ROW_NUMBER() OVER (ORDER BY created_at DESC,id DESC)-1)/${2*(windowSize-1)}.0) *
        round_weight * (CASE WHEN round_weight>1 THEN 1+0.02*(opponent-1) ELSE 1 END) weight
      FROM latest
    ), events AS MATERIALIZED (
      SELECT o.*,COALESCE(?3,c.slope) slope,
        (SELECT COUNT(*) FROM ordered p WHERE p.level=o.level AND p.n<>o.n
          AND ABS(p.created_at-o.created_at)<=${7*day}) repeats
      FROM ordered o JOIN st_curve c ON c.id=1
    ),
    -- Estimate a starting level from balanced practice before the first human
    -- result in this window. Each difficulty has two votes and 4 has two votes.
    practice AS (
      SELECT *, SUM(weight) OVER (PARTITION BY level) tier_weight
      FROM events WHERE level IS NOT NULL AND n<COALESCE((SELECT MIN(n) FROM events WHERE level IS NULL),${windowSize+1})
    ), candidates(k) AS (
      SELECT 10 WHERE (SELECT COUNT(*) FROM (SELECT level FROM practice GROUP BY level HAVING COUNT(*)>=2))=3
      UNION ALL SELECT k+1 FROM candidates WHERE k<100
    ), placement AS (
      SELECT k/10.0 points FROM candidates CROSS JOIN practice GROUP BY k
      ORDER BY ABS(SUM(2*weight/tier_weight*(${expectedSQL('k/10.0-opponent','slope')}-observed))
        +2*(${expectedSQL('k/10.0-4','slope')}-0.5)), ABS(k-40),k LIMIT 1
    ), replay(step,anchor,off,last_human) AS (
      -- Preserve an imported anchor with missing receipts only until a full window exists.
      SELECT 0, CASE WHEN human_matches>0 AND (SELECT COUNT(*) FROM latest)<${windowSize}
        AND NOT EXISTS(SELECT 1 FROM latest WHERE level IS NULL) THEN points
        ELSE COALESCE((SELECT points FROM placement),4.0) END,0.0,NULL
      FROM st_ratings WHERE user_id=?2
      UNION ALL
      SELECT e.n,
        CASE WHEN e.level IS NULL THEN ROUND(MAX(1,MIN(10,anchor+e.weight*${gain}*
          (e.observed-${expectedSQL('anchor-e.opponent','e.slope')}))),4) ELSE anchor END,
        CASE WHEN e.level IS NULL THEN ROUND(off*0.8,4)
          ELSE ROUND(MAX(-${practiceLimit},MIN(${practiceLimit},off+e.weight*${practice}*
            (e.observed-${expectedSQL('anchor+off-e.opponent','e.slope')}))),4) END,
        CASE WHEN e.level IS NULL THEN e.created_at ELSE last_human END
      FROM replay JOIN events e ON e.n=step+1
    )
    UPDATE st_ratings SET (points,practice_offset)=(SELECT anchor,off FROM replay ORDER BY step DESC LIMIT 1)
    WHERE user_id=?2 AND EXISTS(SELECT 1 FROM ${table} WHERE id=?1 AND applied=0)
      AND EXISTS(SELECT 1 FROM latest WHERE id=?1)`).bind(id,user,slope);
}
