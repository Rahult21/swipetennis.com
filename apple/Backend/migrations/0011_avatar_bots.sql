CREATE TABLE avatar_bot_profiles (
  avatar TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  level TEXT NOT NULL,
  style TEXT NOT NULL,
  target REAL NOT NULL,
  run REAL NOT NULL,
  reaction REAL NOT NULL,
  error REAL NOT NULL,
  pace REAL NOT NULL,
  risk REAL NOT NULL,
  rating REAL,
  revision INTEGER NOT NULL DEFAULT 1,
  adjustment REAL NOT NULL DEFAULT 0 CHECK(adjustment BETWEEN -0.045 AND 0.06)
);

INSERT INTO avatar_bot_profiles(avatar,name,level,style,target,run,reaction,error,pace,risk) VALUES
  ('Remy','Remy','easy','baseline',3.0,1.00,1.00,1.18,0.95,0.86),
  ('Ellis','Ellis','easy','allcourt',3.3,1.02,0.97,1.16,0.95,0.91),
  ('Anton','Anton','easy','volley',3.6,1.04,0.94,1.13,0.97,0.94),
  ('MidnightBlue','Paes','easy','aggressive',3.9,1.05,0.91,1.10,0.98,1.00),
  ('Luca','Luca','medium','retriever',5.0,1.04,1.00,0.99,0.98,0.86),
  ('Tomas','Tomas','medium','baseline',5.4,1.01,0.96,0.96,1.00,0.94),
  ('Emil','Emil','medium','aggressive',5.8,1.02,0.92,0.93,1.04,1.02),
  ('Ilan','Ilan','medium','aggressive',6.3,1.04,0.88,0.88,1.04,1.08),
  ('Man','Theo','hard','volley',7.6,1.09,0.89,0.72,1.05,0.96),
  ('Nico','Nico','hard','allcourt',7.9,1.09,0.86,0.76,1.07,1.04),
  ('Finn','Finn','hard','aggressive',8.2,1.11,0.81,0.77,1.10,1.14),
  ('Raul','Raul','hard','aggressive',8.5,1.12,0.76,0.72,1.11,1.17);

CREATE TABLE avatar_bot_results (
  id TEXT PRIMARY KEY,
  avatar TEXT NOT NULL REFERENCES avatar_bot_profiles(avatar),
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  revision INTEGER NOT NULL,
  human_score INTEGER NOT NULL,
  bot_score INTEGER NOT NULL,
  human_anchor REAL NOT NULL,
  created_at INTEGER NOT NULL,
  applied INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX avatar_bot_recent ON avatar_bot_results(avatar, created_at DESC, id DESC);
CREATE INDEX avatar_bot_user ON avatar_bot_results(avatar, user_id, created_at DESC);
