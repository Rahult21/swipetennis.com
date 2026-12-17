-- Store only the latest private save. Compare revisions atomically on every write.
CREATE TABLE career_backups(
 owner TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
 revision TEXT NOT NULL, updated INTEGER NOT NULL, payload TEXT NOT NULL, checksum TEXT NOT NULL
);
CREATE TABLE club_groups(
 club_id TEXT PRIMARY KEY REFERENCES clubs(id) ON DELETE CASCADE, hash TEXT UNIQUE NOT NULL,
 expires INTEGER NOT NULL, remaining INTEGER NOT NULL CHECK(remaining BETWEEN 0 AND 20)
);
CREATE TRIGGER reset_group_link AFTER UPDATE OF admin_id ON clubs WHEN NEW.admin_id<>OLD.admin_id BEGIN
 DELETE FROM club_groups WHERE club_id=OLD.id;
END;
CREATE TABLE club_four(
 night TEXT PRIMARY KEY REFERENCES club_nights(id) ON DELETE CASCADE,
 vote0 INTEGER DEFAULT 0, vote1 INTEGER DEFAULT 0
);
CREATE TABLE fixture_times(
 night TEXT REFERENCES club_nights(id) ON DELETE CASCADE, slot INTEGER, starts INTEGER NOT NULL,
 proposer TEXT REFERENCES users(id) ON DELETE CASCADE, accepted INTEGER NOT NULL DEFAULT 0,
 PRIMARY KEY(night,slot)
);
CREATE TABLE draw_invites(
 code TEXT REFERENCES club_draws(code) ON DELETE CASCADE, player TEXT REFERENCES users(id) ON DELETE CASCADE,
 PRIMARY KEY(code,player)
);
CREATE TRIGGER end_draw_invites AFTER DELETE ON club_members BEGIN
 DELETE FROM draw_invites WHERE player=OLD.user_id AND code IN (SELECT code FROM club_draws WHERE club_id=OLD.club_id);
END;
-- Opt-in, random per-run identifiers. Never include player names, tokens or scores.
CREATE TABLE pilot_steps(
 owner TEXT REFERENCES users(id) ON DELETE CASCADE, run TEXT, stage TEXT, stamp INTEGER,
 PRIMARY KEY(owner,run,stage)
);
CREATE INDEX pilot_stamp ON pilot_steps(stamp);
