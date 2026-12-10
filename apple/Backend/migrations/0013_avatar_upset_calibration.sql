ALTER TABLE avatar_bot_profiles ADD COLUMN upset_boost REAL NOT NULL DEFAULT 0
  CHECK(upset_boost BETWEEN 0 AND 0.06);

CREATE TABLE avatar_bot_upsets (
  id TEXT PRIMARY KEY,
  avatar TEXT NOT NULL REFERENCES avatar_bot_profiles(avatar),
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  step REAL NOT NULL,
  applied INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX avatar_bot_upsets_pair ON avatar_bot_upsets(avatar, user_id, step);

-- The engine caps Easy's ordinary error multiplier at 1. Move the seeds below
-- that cap so the first boost can improve every avatar's rally reliability.
UPDATE avatar_bot_profiles
SET error=ROUND(error-0.18, 2), revision=revision+1
WHERE level='easy';
