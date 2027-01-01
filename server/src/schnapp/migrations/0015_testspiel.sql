-- Test games (BA-18): simulated players and an own, faster clock.

ALTER TABLE accounts ADD COLUMN simulated boolean NOT NULL DEFAULT false;

-- `test_since` empty: a real game. Otherwise its clock showed the real time then and runs `time_factor` times as
-- fast: every moment in `events`, `rounds`, `started_at` and `ended_at` is by this clock, only `next_due_at`
-- and `created_at` are always real time.
ALTER TABLE games
    ADD COLUMN test_since timestamptz,
    ADD COLUMN time_factor integer NOT NULL DEFAULT 1 CHECK (time_factor BETWEEN 1 AND 60),
    ADD CONSTRAINT games_clock CHECK (test_since IS NOT NULL OR time_factor = 1);
CREATE INDEX games_test ON games (host_id) WHERE test_since IS NOT NULL;
