-- One open proposal per pair. A changed proposal gets a new id so a stale
-- notification cannot accept different terms. Leaving cancels either side.
CREATE TABLE club_plans (
  id TEXT PRIMARY KEY, club_id TEXT NOT NULL, a TEXT NOT NULL, b TEXT NOT NULL,
  proposer TEXT NOT NULL, starts_at INTEGER NOT NULL, surface TEXT NOT NULL,
  accepted INTEGER NOT NULL DEFAULT 0, opener TEXT,
  UNIQUE(club_id,a,b), CHECK(a<b), CHECK(proposer IN (a,b)),
  FOREIGN KEY(club_id,a) REFERENCES club_members(club_id,user_id) ON DELETE CASCADE,
  FOREIGN KEY(club_id,b) REFERENCES club_members(club_id,user_id) ON DELETE CASCADE
);
CREATE INDEX club_plans_a ON club_plans(a,starts_at);
CREATE INDEX club_plans_b ON club_plans(b,starts_at);
CREATE INDEX club_plans_expiry ON club_plans(starts_at);

-- Older results have no reliable surface. Keep their scores without guessing.
CREATE TABLE club_courts (
  code TEXT PRIMARY KEY REFERENCES club_draws(code) ON DELETE CASCADE,
  surface TEXT NOT NULL CHECK(surface IN ('hard','clay','grass'))
);
CREATE TRIGGER club_challenge_alert AFTER UPDATE OF status ON club_draws
WHEN NEW.kind='challenge' AND NEW.status='lobby' AND OLD.status<>'lobby'
BEGIN
  INSERT OR IGNORE INTO club_alert_events(code,kind) VALUES(NEW.code,'challenge');
END;
