-- Private operator report. Bind :start to enrollment start in Unix ms. No identifying columns.
WITH
clock AS (SELECT unixepoch()*1000 AS now,86400000 AS day),
clubs_in AS (SELECT c.id,c.created_at FROM clubs c WHERE c.visibility='private' AND c.created_at>=:start),
played AS (
 SELECT h.club_id,h.completed_at,min(h.player0,h.player1) AS a,max(h.player0,h.player1) AS b,
 row_number() OVER (PARTITION BY h.club_id ORDER BY h.completed_at,h.code,h.match_id) AS position
 FROM club_human_results h JOIN clubs_in c ON c.id=h.club_id
),
firsts AS (SELECT * FROM played WHERE position=1),
pairs AS (SELECT club_id,a,b,min(completed_at) AS completed_at FROM played GROUP BY club_id,a,b),
recent AS (SELECT * FROM played,clock WHERE completed_at BETWEEN now-7*day AND now),
appearances AS (SELECT club_id,a AS person FROM recent UNION SELECT club_id,b FROM recent),
runs AS (SELECT owner,run,min(CASE WHEN stage='express' THEN stamp END) AS started,
 min(CASE WHEN stage='pilot' THEN stamp END) AS pilot_start,
 min(CASE WHEN stage='fullTour' THEN stamp END) AS full_start,
 min(CASE WHEN stage='loss' THEN stamp END) AS lost,
 min(CASE WHEN stage='continued' THEN stamp END) AS resumed,
 min(CASE WHEN stage='review' THEN stamp END) AS reviewed
 FROM pilot_steps WHERE stamp>=:start GROUP BY owner,run),
starters AS (SELECT *,row_number() OVER(PARTITION BY owner ORDER BY started,run) AS n FROM runs WHERE started IS NOT NULL),
losses AS (SELECT *,row_number() OVER(PARTITION BY owner ORDER BY lost,run) AS n FROM runs WHERE lost IS NOT NULL),
metrics(metric,target,eligible,met) AS (
 SELECT 'First match within 7 days',60,count(*),count(CASE WHEN f.completed_at<=c.created_at+7*day THEN 1 END)
 FROM clubs_in c LEFT JOIN firsts f ON c.id=f.club_id, clock WHERE c.created_at<=now-7*day
 UNION ALL
 SELECT 'Club pair returns on another UTC date in 7 days',40,count(*),count(CASE WHEN EXISTS(
 SELECT 1 FROM played p WHERE p.club_id=f.club_id AND p.a=f.a AND p.b=f.b AND p.completed_at/86400000>f.completed_at/86400000
 AND p.completed_at<=f.completed_at+7*day) THEN 1 END)
 FROM pairs f, clock WHERE f.completed_at<=now-7*day
 UNION ALL
 SELECT 'Three active members in trailing week',50,count(*),count(CASE WHEN
 (SELECT count(*) FROM appearances a WHERE a.club_id=c.id)>=3 THEN 1 END)
 FROM clubs_in c,clock WHERE c.created_at<=now-7*day AND EXISTS(SELECT 1 FROM recent r WHERE r.club_id=c.id)
 AND (SELECT count(*) FROM club_members m WHERE m.club_id=c.id)>=4
 UNION ALL
 SELECT 'Next event after first eligible loss in 7 days',50,count(*),count(CASE WHEN resumed BETWEEN lost AND lost+7*day THEN 1 END)
 FROM losses,clock WHERE n=1 AND lost<=now-7*day
 UNION ALL
 SELECT 'Express review within 30 days',25,count(*),count(CASE WHEN reviewed BETWEEN started AND started+30*day THEN 1 END)
 FROM starters,clock WHERE n=1 AND started<=now-30*day
 UNION ALL
 SELECT 'Full Tour finishers starting another season',NULL,count(*),count(CASE WHEN EXISTS(
   SELECT 1 FROM runs next WHERE next.owner=f.owner AND next.run<>f.run
     AND coalesce(next.full_start,next.started,next.pilot_start)>f.reviewed) THEN 1 END)
 FROM (SELECT owner,run,reviewed,row_number() OVER(PARTITION BY owner ORDER BY reviewed,run) AS n
   FROM runs WHERE full_start IS NOT NULL AND reviewed>=full_start) f WHERE f.n=1
)
SELECT metric,target,eligible,met,round(100.0*met/nullif(eligible,0),1) AS percent FROM metrics;
