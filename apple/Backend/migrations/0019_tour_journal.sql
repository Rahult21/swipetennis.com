-- Offline Tour results are journal entries only. They never feed STR or club statistics.
CREATE TABLE tour_journal (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  played_at INTEGER NOT NULL,
  opponent TEXT NOT NULL,
  score0 INTEGER NOT NULL,
  score1 INTEGER NOT NULL,
  event TEXT NOT NULL,
  PRIMARY KEY(user_id,id)
);
