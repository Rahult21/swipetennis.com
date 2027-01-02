-- One reusable invitation per club, independent of approval-based group links.
CREATE TABLE club_public_links (
  club_id TEXT PRIMARY KEY REFERENCES clubs(id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL
);

CREATE TRIGGER revoke_public_club_link AFTER UPDATE OF admin_id, visibility ON clubs
WHEN NEW.admin_id <> OLD.admin_id OR NEW.visibility <> OLD.visibility
BEGIN
  DELETE FROM club_public_links WHERE club_id = NEW.id;
END;
