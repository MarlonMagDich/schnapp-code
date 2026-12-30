-- When the engine has to look at a game again; empty: nothing is due (lobby, pause, end).

ALTER TABLE games ADD COLUMN next_due_at timestamptz;
CREATE INDEX games_due ON games (next_due_at) WHERE next_due_at IS NOT NULL;
