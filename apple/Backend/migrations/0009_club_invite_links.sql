CREATE TABLE club_invite_links (
  token_hash TEXT PRIMARY KEY,
  club_id TEXT NOT NULL REFERENCES clubs(id) ON DELETE CASCADE,
  issued_by TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at INTEGER NOT NULL,
  decided_by TEXT REFERENCES users(id) ON DELETE CASCADE,
  decision TEXT CHECK (decision IN ('accepted','declined')),
  decided_at INTEGER,
  CHECK ((decision IS NULL AND decided_by IS NULL AND decided_at IS NULL)
    OR (decision IS NOT NULL AND decided_by IS NOT NULL AND decided_at IS NOT NULL))
);
CREATE INDEX club_invite_links_club ON club_invite_links(club_id, expires_at);
CREATE INDEX club_invite_links_expiry ON club_invite_links(expires_at);

CREATE TRIGGER accept_club_invite_link AFTER UPDATE OF decision ON club_invite_links
WHEN OLD.decision IS NULL AND NEW.decision='accepted'
BEGIN
  INSERT INTO club_members VALUES (NEW.club_id,NEW.decided_by,NEW.decided_at);
  DELETE FROM club_admissions WHERE club_id=NEW.club_id AND user_id=NEW.decided_by;
END;

CREATE TRIGGER revoke_club_links_on_admin_transfer AFTER UPDATE OF admin_id ON clubs
WHEN OLD.admin_id<>NEW.admin_id
BEGIN
  DELETE FROM club_invite_links WHERE club_id=NEW.id AND decision IS NULL;
END;
