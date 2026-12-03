ALTER TABLE st_ratings ADD COLUMN practice_offset REAL NOT NULL DEFAULT 0 CHECK(abs(practice_offset) <= 0.35);
ALTER TABLE st_results ADD COLUMN tentative0 INTEGER;
ALTER TABLE st_results ADD COLUMN tentative1 INTEGER;
ALTER TABLE st_results ADD COLUMN after_tentative0 INTEGER;
ALTER TABLE st_results ADD COLUMN after_tentative1 INTEGER;
ALTER TABLE st_results ADD COLUMN expected0 REAL;
ALTER TABLE st_results ADD COLUMN anchor0 REAL;
ALTER TABLE st_results ADD COLUMN anchor1 REAL;
CREATE INDEX st_results_player0 ON st_results(player0, created_at DESC);
CREATE INDEX st_results_player1 ON st_results(player1, created_at DESC);

CREATE TABLE bot_profiles (
  level TEXT NOT NULL,
  style TEXT NOT NULL,
  target REAL NOT NULL,
  rating REAL NOT NULL CHECK(rating BETWEEN 1 AND 10),
  revision INTEGER NOT NULL DEFAULT 1,
  samples INTEGER NOT NULL DEFAULT 0,
  run_scale REAL NOT NULL DEFAULT 1 CHECK(run_scale BETWEEN 0.85 AND 1.15),
  pace_scale REAL NOT NULL DEFAULT 1 CHECK(pace_scale BETWEEN 0.85 AND 1.15),
  reaction_scale REAL NOT NULL DEFAULT 1 CHECK(reaction_scale BETWEEN 0.75 AND 1.25),
  error_scale REAL NOT NULL DEFAULT 1 CHECK(error_scale BETWEEN 0.65 AND 1.45),
  risk_scale REAL NOT NULL DEFAULT 1 CHECK(risk_scale BETWEEN 0.8 AND 1.2),
  PRIMARY KEY(level, style)
);
WITH tiers(level,target) AS (VALUES ('easy',3.0),('medium',5.4),('hard',7.5)),
  styles(style) AS (VALUES ('baseline'),('aggressive'),('volley'),('allcourt'),('retriever'))
INSERT INTO bot_profiles(level,style,target,rating) SELECT level,style,target,target FROM tiers CROSS JOIN styles;

CREATE TABLE bot_profile_history (
  level TEXT NOT NULL,
  style TEXT NOT NULL,
  revision INTEGER NOT NULL,
  changed_at INTEGER NOT NULL,
  rating REAL NOT NULL,
  run_scale REAL NOT NULL,
  pace_scale REAL NOT NULL,
  reaction_scale REAL NOT NULL,
  error_scale REAL NOT NULL,
  risk_scale REAL NOT NULL,
  PRIMARY KEY(level,style,revision)
);
INSERT INTO bot_profile_history SELECT level,style,revision,0,rating,run_scale,pace_scale,reaction_scale,error_scale,risk_scale FROM bot_profiles;

CREATE TABLE st_bot_results (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  level TEXT NOT NULL,
  style TEXT NOT NULL,
  revision INTEGER NOT NULL,
  score_human INTEGER NOT NULL,
  score_bot INTEGER NOT NULL,
  human_anchor REAL NOT NULL,
  bot_rating REAL NOT NULL,
  before REAL NOT NULL,
  after REAL NOT NULL,
  new_offset REAL NOT NULL,
  human_matches INTEGER NOT NULL,
  tentative INTEGER NOT NULL,
  calibration INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  applied INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX st_bot_user_style ON st_bot_results(user_id,level,style,created_at DESC);
CREATE INDEX st_bot_calibration ON st_bot_results(level,style,revision,created_at,user_id) WHERE calibration=1;

CREATE TABLE st_curve (
  id INTEGER PRIMARY KEY CHECK(id=1),
  slope REAL NOT NULL CHECK(slope BETWEEN 0.075 AND 0.125),
  checked_at INTEGER NOT NULL,
  sample_count INTEGER NOT NULL DEFAULT 0
);
INSERT INTO st_curve VALUES(1,0.10,0,0);
CREATE INDEX st_results_v3_recent ON st_results(created_at DESC) WHERE algorithm_version=3 AND applied=1;
