-- Deleting a club must not turn its codes into ordinary invite codes.
CREATE TRIGGER club_draw_unindex BEFORE DELETE ON club_draws BEGIN
  DELETE FROM cup_memberships WHERE cup_code=OLD.code;
END;
CREATE TRIGGER club_member_cleanup AFTER DELETE ON club_members BEGIN
  DELETE FROM club_admissions WHERE club_id=OLD.club_id AND user_id=OLD.user_id;
  DELETE FROM cup_memberships WHERE user_id=OLD.user_id AND cup_code IN
    (SELECT code FROM club_draws WHERE club_id=OLD.club_id);
END;
CREATE TRIGGER club_private AFTER UPDATE OF visibility ON clubs WHEN NEW.visibility='private' BEGIN
  DELETE FROM club_admissions WHERE club_id=NEW.id AND kind='request';
END;

CREATE TABLE club_weekly (
  club_id TEXT PRIMARY KEY REFERENCES clubs(id) ON DELETE CASCADE, starts INTEGER NOT NULL
);
CREATE TABLE club_rsvp (
  club_id TEXT NOT NULL, user_id TEXT NOT NULL, starts INTEGER NOT NULL, remind INTEGER NOT NULL,
  PRIMARY KEY(club_id,user_id),
  FOREIGN KEY(club_id,user_id) REFERENCES club_members(club_id,user_id) ON DELETE CASCADE
);
CREATE INDEX club_rsvp_user ON club_rsvp(user_id,starts);
CREATE TABLE club_nights (
  id TEXT PRIMARY KEY, club_id TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
  host TEXT REFERENCES users(id) ON DELETE SET NULL, surface TEXT NOT NULL,
  created INTEGER NOT NULL, roster TEXT NOT NULL, closed INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX night_list ON club_nights(club_id,created);
CREATE TABLE club_fixtures (
  night TEXT NOT NULL REFERENCES club_nights(id) ON DELETE CASCADE, slot INTEGER NOT NULL,
  opener TEXT REFERENCES users(id) ON DELETE SET NULL, request TEXT NOT NULL,
  code TEXT UNIQUE REFERENCES club_draws(code) ON DELETE SET NULL, PRIMARY KEY(night,slot)
);
-- Stop unfinished rotations if a participant leaves. Preserve individual H2H results.
CREATE TRIGGER club_stop_nights AFTER DELETE ON club_members BEGIN
  UPDATE club_nights SET closed=1 WHERE club_id=OLD.club_id
    AND EXISTS(SELECT 1 FROM json_each(roster) WHERE value=OLD.user_id);
END;
CREATE TRIGGER club_forget_nights BEFORE DELETE ON users BEGIN
  DELETE FROM club_nights WHERE EXISTS(SELECT 1 FROM json_each(roster) WHERE value=OLD.id);
END;
CREATE TABLE club_champions (
  code TEXT PRIMARY KEY REFERENCES club_draws(code) ON DELETE CASCADE,
  player TEXT REFERENCES users(id) ON DELETE SET NULL, completed INTEGER NOT NULL
);
CREATE TABLE club_cheers (
  id TEXT PRIMARY KEY, code TEXT NOT NULL REFERENCES club_draws(code) ON DELETE CASCADE,
  author TEXT REFERENCES users(id) ON DELETE CASCADE, message TEXT NOT NULL, created INTEGER NOT NULL,
  reported INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX club_cheer_time ON club_cheers(created);
