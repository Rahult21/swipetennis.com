ALTER TABLE player_profiles ADD COLUMN city TEXT NOT NULL DEFAULT '';
ALTER TABLE player_profiles ADD COLUMN state TEXT NOT NULL DEFAULT '';
ALTER TABLE player_profiles ADD COLUMN country TEXT NOT NULL DEFAULT '';
ALTER TABLE player_profiles DROP COLUMN display_name;
ALTER TABLE player_profiles ADD COLUMN display_name TEXT GENERATED ALWAYS AS (trim(first_name || ' ' || last_name)) VIRTUAL;

CREATE TABLE clubs (
  id TEXT PRIMARY KEY, name TEXT NOT NULL, city TEXT NOT NULL, state TEXT NOT NULL, country TEXT NOT NULL,
  visibility TEXT NOT NULL CHECK (visibility IN ('public','private')),
  admin_id TEXT NOT NULL UNIQUE REFERENCES users(id) ON DELETE RESTRICT,
  created_at INTEGER NOT NULL, search_key TEXT NOT NULL
);
CREATE TABLE club_members (
  club_id TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  joined_at INTEGER NOT NULL, PRIMARY KEY(club_id,user_id)
);
CREATE INDEX club_member_account ON club_members(user_id);
CREATE TRIGGER club_add_admin AFTER INSERT ON clubs BEGIN
  INSERT INTO club_members VALUES(NEW.id,NEW.admin_id,NEW.created_at);
END;
CREATE TRIGGER club_transfer_admin BEFORE UPDATE OF admin_id ON clubs
WHEN NOT EXISTS(SELECT 1 FROM club_members WHERE club_id=NEW.id AND user_id=NEW.admin_id)
BEGIN SELECT RAISE(ABORT, 'Club admin must be a member'); END;
CREATE TRIGGER club_keep_admin BEFORE DELETE ON club_members
WHEN EXISTS(SELECT 1 FROM clubs WHERE id=OLD.club_id AND admin_id=OLD.user_id)
BEGIN SELECT RAISE(ABORT, 'Transfer club administration first'); END;
CREATE TRIGGER club_account_deletion BEFORE DELETE ON users BEGIN
  UPDATE clubs SET admin_id=(
    SELECT user_id FROM club_members m WHERE m.club_id=clubs.id AND m.user_id<>OLD.id
    AND NOT EXISTS(SELECT 1 FROM clubs c WHERE c.admin_id=m.user_id)
    ORDER BY m.joined_at,m.user_id LIMIT 1
  ) WHERE admin_id=OLD.id AND EXISTS(
    SELECT 1 FROM club_members m WHERE m.club_id=clubs.id AND m.user_id<>OLD.id
    AND NOT EXISTS(SELECT 1 FROM clubs c WHERE c.admin_id=m.user_id)
  );
  SELECT RAISE(ABORT, 'Transfer club administration before deleting this account')
  WHERE EXISTS(SELECT 1 FROM clubs c JOIN club_members m ON m.club_id=c.id
    WHERE c.admin_id=OLD.id AND m.user_id<>OLD.id);
  DELETE FROM clubs WHERE admin_id=OLD.id;
END;

-- Preserve old invite-only groups. That schema did not record the founder or
-- location, so appoint a member deterministically and leave location blank.
INSERT INTO clubs
SELECT c.code,c.name,'','','','private',MIN(m.user_id),0,''
FROM tour_clubs c JOIN tour_members m ON m.club=c.code GROUP BY c.code;
INSERT OR IGNORE INTO club_members SELECT club,user_id,0 FROM tour_members;

CREATE TABLE club_admissions (
  club_id TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('request','invite')),
  created_at INTEGER NOT NULL, PRIMARY KEY(club_id,user_id)
);
CREATE INDEX club_admissions_account ON club_admissions(user_id,kind);

CREATE TABLE club_draws (
  code TEXT PRIMARY KEY, club_id TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
  host_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  opponent_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  kind TEXT NOT NULL CHECK(kind IN ('tournament','challenge')),
  title TEXT NOT NULL, status TEXT NOT NULL, created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL
);
CREATE INDEX club_draw_list ON club_draws(club_id,status,created_at);

CREATE TABLE club_matches (
  code TEXT NOT NULL REFERENCES club_draws(code) ON DELETE CASCADE,
  match_id TEXT NOT NULL,
  player0 TEXT REFERENCES users(id) ON DELETE SET NULL,
  player1 TEXT REFERENCES users(id) ON DELETE SET NULL,
  name0 TEXT NOT NULL, name1 TEXT NOT NULL, bot0 INTEGER NOT NULL, bot1 INTEGER NOT NULL,
  score0 INTEGER NOT NULL, score1 INTEGER NOT NULL, winner INTEGER,
  status TEXT NOT NULL, reason TEXT, started_at INTEGER, completed_at INTEGER,
  rank0 REAL, rank1 REAL, recorded_at INTEGER NOT NULL, PRIMARY KEY(code,match_id)
);
CREATE INDEX club_match_activity ON club_matches(code,completed_at DESC);
CREATE VIEW club_human_results AS
SELECT m.*,d.club_id FROM club_matches m JOIN club_draws d ON d.code=m.code
WHERE m.completed_at IS NOT NULL AND m.status='complete' AND m.reason='played'
  AND m.bot0=0 AND m.bot1=0 AND m.player0 IS NOT NULL AND m.player1 IS NOT NULL;


CREATE TRIGGER redact_club_player BEFORE DELETE ON users BEGIN
  UPDATE club_matches SET name0='Deleted player' WHERE player0=OLD.id;
  UPDATE club_matches SET name1='Deleted player' WHERE player1=OLD.id;
END;
