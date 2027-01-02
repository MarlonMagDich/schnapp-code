-- Order of the events of a game, for the phones: grows strictly, also if the clock stands or goes back.
-- Empty: an event from before; its order is received_at in microseconds.

ALTER TABLE events ADD COLUMN sort_order bigint CHECK (sort_order > 0);
