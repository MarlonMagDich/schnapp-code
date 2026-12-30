-- From when an event counts for the clocks (server time); occurred_at stays the real time of the action.
-- Empty: from occurred_at.

ALTER TABLE events ADD COLUMN effective_at timestamptz;
