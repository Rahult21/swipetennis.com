-- Older receipts don't reliably distinguish a duel from a tournament final.
ALTER TABLE st_results ADD COLUMN round_weight REAL NOT NULL DEFAULT 1;
ALTER TABLE st_results ADD COLUMN length_weight REAL NOT NULL DEFAULT 1;
ALTER TABLE st_bot_results ADD COLUMN round_weight REAL NOT NULL DEFAULT 1;
ALTER TABLE st_bot_results ADD COLUMN algorithm_version INTEGER NOT NULL DEFAULT 3;
CREATE INDEX st_bot_window ON st_bot_results(user_id,created_at DESC,id DESC);
CREATE INDEX st_curve_recent ON st_results(created_at DESC) WHERE algorithm_version>=3 AND applied=1;
