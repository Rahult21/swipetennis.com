CREATE TABLE club_alert_preferences (
  club_id TEXT NOT NULL, user_id TEXT NOT NULL, kind TEXT NOT NULL,
  after_id INTEGER NOT NULL, PRIMARY KEY(club_id,user_id,kind),
  FOREIGN KEY(club_id,user_id) REFERENCES club_members(club_id,user_id) ON DELETE CASCADE
);
CREATE INDEX club_alert_owner ON club_alert_preferences(user_id);
CREATE TABLE club_alert_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT NOT NULL REFERENCES club_draws(code) ON DELETE CASCADE,
  kind TEXT NOT NULL, match_id TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL DEFAULT (unixepoch()*1000),
  UNIQUE(code,kind,match_id)
);
CREATE TRIGGER club_alert_draw AFTER UPDATE OF status ON club_draws
WHEN NEW.kind='tournament' AND NEW.status<>OLD.status AND NEW.status IN ('lobby','playing')
BEGIN
  INSERT OR IGNORE INTO club_alert_events(code,kind) VALUES(NEW.code,CASE NEW.status WHEN 'lobby' THEN 'created' ELSE 'started' END);
END;
CREATE TRIGGER club_alert_live_insert AFTER INSERT ON club_matches
WHEN NEW.status='live' AND EXISTS(SELECT 1 FROM club_draws WHERE code=NEW.code AND kind='tournament')
BEGIN
  INSERT OR IGNORE INTO club_alert_events(code,kind,match_id) VALUES(NEW.code,'live',NEW.match_id);
END;
CREATE TRIGGER club_alert_live_update AFTER UPDATE OF status ON club_matches
WHEN NEW.status='live' AND OLD.status<>'live' AND EXISTS(SELECT 1 FROM club_draws WHERE code=NEW.code AND kind='tournament')
BEGIN
  INSERT OR IGNORE INTO club_alert_events(code,kind,match_id) VALUES(NEW.code,'live',NEW.match_id);
END;
CREATE TABLE club_alert_devices (
  token TEXT PRIMARY KEY, session_hash TEXT NOT NULL REFERENCES auth_sessions(token_hash) ON DELETE CASCADE,
  cursor INTEGER NOT NULL, sandbox INTEGER NOT NULL DEFAULT 0
);
