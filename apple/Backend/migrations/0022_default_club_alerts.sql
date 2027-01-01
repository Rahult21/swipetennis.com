-- Only initialize new memberships. An absent row on an existing membership
-- may be a deliberate opt-out. Ignore events from before the member joined.
CREATE TRIGGER club_default_alerts AFTER INSERT ON club_members
BEGIN
  INSERT INTO club_alert_preferences (club_id, user_id, kind, after_id)
  SELECT NEW.club_id, NEW.user_id, kind, COALESCE((SELECT MAX(id) FROM club_alert_events), 0)
  FROM (SELECT 'challenge' AS kind UNION ALL SELECT 'created' UNION ALL SELECT 'started' UNION ALL SELECT 'live');
END;
