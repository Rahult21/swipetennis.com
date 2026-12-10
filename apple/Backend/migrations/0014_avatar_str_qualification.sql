ALTER TABLE st_bot_results ADD COLUMN avatar TEXT;
ALTER TABLE st_bot_results ADD COLUMN after_tentative INTEGER;
ALTER TABLE st_bot_results ADD COLUMN placement_anchor REAL;

-- Only backfill results with a separate receipt attesting the named avatar.
UPDATE st_bot_results SET avatar=COALESCE(
  (SELECT a.avatar FROM avatar_bot_upsets a WHERE a.id=st_bot_results.id AND a.applied=1),
  (SELECT a.avatar FROM avatar_bot_results a WHERE a.id=st_bot_results.id AND a.applied=1))
WHERE applied=1;
CREATE INDEX st_named_avatar_qualification ON st_bot_results(user_id,level,created_at,id)
  WHERE applied=1 AND avatar IS NOT NULL;
