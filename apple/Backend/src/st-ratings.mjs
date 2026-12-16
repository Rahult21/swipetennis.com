import {completedScore} from './cup-rules.mjs';

import {avatarLevels, avatarMatchCount, avatarMatchesPerLevel, avatarTentativeSQL, curveSlope, day, expectedSQL, opponents, shown} from './st-rating-policy.mjs';

import {replaySTR, roundWeight} from './str-window.mjs';

export const ratingAlgorithm = 'rolling-30-v4';
export function publicRating(row) {
  const humanMatches = row?.human_matches ?? 0, verifiedOpponents = row?.verified_opponents ?? 0;
  const avatarMatches = Object.fromEntries(avatarLevels.map(level => [level, row?.[`avatar_${level}`] ?? 0]));
  return {points: row?.display_points ?? row?.points ?? 4, humanMatches,
    wins: row?.wins ?? 0, clubTitles: row?.club_titles ?? 0, tentative: avatarLevels.some(level => avatarMatches[level] < avatarMatchesPerLevel), avatarMatches,
    verifiedOpponents, beatHardBot: !!row?.beat_hard_bot};
}
export async function ratingFor(db, userID) {
  await db.prepare('INSERT OR IGNORE INTO st_ratings(user_id) SELECT id FROM users WHERE id=?').bind(userID).run();
  return publicRating(await db.prepare(`SELECT r.*, ${shown('r.points','r.practice_offset')} AS display_points,
    ${opponents('r.user_id')} AS verified_opponents,
    ${avatarLevels.map(level => `${avatarMatchCount('r.user_id', level)} AS avatar_${level}`).join(',')},
    (SELECT COUNT(*) FROM tour_trophies t JOIN club_draws d ON d.code=t.code
      WHERE t.owner=r.user_id AND d.kind='tournament') AS club_titles,
    EXISTS(SELECT 1 FROM st_bot_results WHERE user_id=r.user_id AND level='hard' AND score_human>score_bot AND applied=1) AS beat_hard_bot FROM st_ratings r WHERE r.user_id=?`).bind(userID).first());
}
export function eligibleSTMatch(cup, game) {
  return [1,2].includes(cup.rankingVersion) && game.ratedPlayStarted === true && game.status === 'complete' && game.reason === 'played'
    && completedScore(game.score) && game.playerIDs.length === 2 && game.playerIDs[0] !== game.playerIDs[1]
    && game.playerIDs.every(id => cup.participants.some(p => p.id === id && p.kind === 'human'));
}

// UTR-inspired performance scoring, not the official UTR formula: use the share
// of tiebreak POINTS won (not tennis games) against the expected share. A close
// loss to a stronger player can improve STR; an underperforming win can lower it.
// Read both ratings and apply both changes inside ONE D1 transaction. No read/modify
// race between simultaneous cups; an already-applied receipt changes neither player.
export async function settleSTMatch(db, cup, game, slope) {
  if (!eligibleSTMatch(cup, game)) return [];
  const [a, b] = game.playerIDs, id = `${cup.code}:${game.id}`, winner = game.score[0] > game.score[1] ? 0 : 1;
  const total = game.score[0] + game.score[1];
  const shares = game.score.map(points => points / total);
  if (cup.rankingVersion === 2) await settleWeightedMatch(db, game, id, a, b, winner, roundWeight(cup,game), slope);
  else {
    const after = (me, other, share) => `ROUND(MAX(1,MIN(10,${me}.points +
      CASE WHEN ${me}.human_matches < 3 THEN 0.8 ELSE 0.4 END *
      (${share} - MAX(0.1,MIN(0.9,0.5 + (${me}.points-${other}.points)/10.0))))),2)`;
    await db.batch([
      db.prepare('INSERT OR IGNORE INTO st_ratings(user_id) SELECT id FROM users WHERE id IN (?,?)').bind(a, b),
      db.prepare(`INSERT OR IGNORE INTO st_results
        (id,player0,player1,winner,score0,score1,before0,before1,after0,after1,matches0,matches1,created_at,applied,algorithm_version,
         tentative0,tentative1,after_tentative0,after_tentative1)
        SELECT ?,a.user_id,b.user_id,?,?,?,a.points,b.points,${after('a','b',shares[0])},
          ${after('b','a',shares[1])},a.human_matches,b.human_matches,?,0,2,
          ${avatarTentativeSQL('a.user_id')},${avatarTentativeSQL('b.user_id')},
          ${avatarTentativeSQL('a.user_id')},${avatarTentativeSQL('b.user_id')}
        FROM st_ratings a JOIN st_ratings b ON b.user_id=? WHERE a.user_id=?`)
        .bind(id, winner, ...game.score, game.completedAt ?? Date.now(), b, a),
      ...[0, 1].map(side => db.prepare(`UPDATE st_ratings SET
        points=(SELECT after${side} FROM st_results WHERE id=?),human_matches=human_matches+1,
        wins=wins+(SELECT CASE WHEN winner=${side} THEN 1 ELSE 0 END FROM st_results WHERE id=?)
        WHERE user_id=? AND EXISTS(SELECT 1 FROM st_results WHERE id=? AND applied=0)`)
        .bind(id, id, game.playerIDs[side], id)),
      qualifyHumanReceipt(db,id),
      db.prepare('UPDATE st_results SET applied=1 WHERE id=?').bind(id)
    ]);
  }
  const row = await db.prepare('SELECT * FROM st_results WHERE id=?').bind(id).first();
  const threshold = row?.algorithm_version === 1 ? 5 : 3;
  return row ? [0, 1].map(side => ({userID: game.playerIDs[side], before: row[`before${side}`],
    after: row[`after${side}`], humanMatches: row[`matches${side}`] + 1,
    beforeTentative: !!(row[`tentative${side}`] ?? (row[`matches${side}`] < threshold)),
    tentative: !!(row[`after_tentative${side}`] ?? (row[`matches${side}`] + 1 < threshold)), algorithmVersion: row.algorithm_version})) : [];
}

async function settleWeightedMatch(db, game, id, a, b, winner, round, slope) {
  const time = game.completedAt ?? Date.now();
  const length = Math.max(0.9, Math.min(1.25, Math.sqrt((game.score[0]+game.score[1])/10)));
  await db.batch([
    db.prepare('INSERT OR IGNORE INTO st_ratings(user_id) SELECT id FROM users WHERE id IN (?,?)').bind(a,b),
    db.prepare(`WITH players AS (
      SELECT ${shown('a.points','a.practice_offset')} v0,${shown('b.points','b.practice_offset')} v1,
        a.human_matches m0,b.human_matches m1,
        ${avatarTentativeSQL('a.user_id')} t0,${avatarTentativeSQL('b.user_id')} t1
      FROM st_ratings a JOIN st_ratings b ON b.user_id=?3 WHERE a.user_id=?2
    )
    INSERT OR IGNORE INTO st_results
      (id,player0,player1,winner,score0,score1,before0,before1,after0,after1,matches0,matches1,created_at,
       algorithm_version,tentative0,tentative1,expected0,round_weight,length_weight)
    SELECT ?1,?2,?3,?4,?5,?6,v0,v1,v0,v1,m0,m1,?7,4,t0,t1,
      ${expectedSQL('v0-v1','COALESCE(?8,(SELECT slope FROM st_curve WHERE id=1))')},?9,?10
    FROM players`).bind(id,a,b,winner,...game.score,time,slope ?? null,round,length),
    ...[a,b].flatMap((player,side) => [
      replaySTR(db,player,id,false,slope),
      db.prepare(`UPDATE st_ratings SET human_matches=human_matches+1,
        wins=wins+(SELECT winner=${side} FROM st_results WHERE id=?1)
        WHERE user_id=?2 AND EXISTS(SELECT 1 FROM st_results WHERE id=?1 AND applied=0)`).bind(id,player),
      db.prepare(`UPDATE st_results SET (anchor${side},after${side})=
        (SELECT points,${shown('points','practice_offset')} FROM st_ratings WHERE user_id=?2)
        WHERE id=?1 AND applied=0`).bind(id,player)
    ]),
    qualifyHumanReceipt(db,id),
    db.prepare('UPDATE st_results SET applied=1 WHERE id=?').bind(id),
    ...(slope == null ? [fitCurve(db,time)] : [])
  ]);
}

function qualifyHumanReceipt(db,id) {
  return db.prepare(`UPDATE st_results AS receipt
    SET after_tentative0=${avatarTentativeSQL('receipt.player0','?1')},
        after_tentative1=${avatarTentativeSQL('receipt.player1','?1')}
    WHERE receipt.id=?1 AND receipt.applied=0`).bind(id);
}

// Fit once a day from recent matches between established players. One result
// per pairing keeps frequent rematches from dominating the fit. A prior
// centered on the initial slope regularizes thinner samples.
function fitCurve(db,time) {
  return db.prepare(`WITH recent AS (
    SELECT before0-before1 gap,score0*1.0/(score0+score1)-0.5 observed,
      ROW_NUMBER() OVER(PARTITION BY MIN(player0,player1),MAX(player0,player1) ORDER BY created_at DESC,id DESC) rank
    FROM st_results
    WHERE algorithm_version>=3 AND applied=1 AND tentative0=0 AND tentative1=0 AND ABS(before0-before1)>=0.5
      AND created_at BETWEEN ?1-${180*day} AND ?1
      AND EXISTS(SELECT 1 FROM st_curve WHERE id=1 AND checked_at<=?1-${day})
  ), features AS (
    SELECT gap/(1+0.012*gap*gap) x,observed FROM recent WHERE rank=1
  ), fit AS (
    SELECT COUNT(*) n,(SUM(x*observed)+30*${curveSlope})/(SUM(x*x)+30) slope FROM features
  )
  UPDATE st_curve
  SET checked_at=?1,sample_count=(SELECT n FROM fit),
    slope=CASE WHEN (SELECT n FROM fit)>=50
      THEN MAX(0.075,MIN(0.125,(SELECT slope FROM fit))) ELSE slope END
  WHERE id=1 AND checked_at<=?1-${day}`).bind(time);
}
