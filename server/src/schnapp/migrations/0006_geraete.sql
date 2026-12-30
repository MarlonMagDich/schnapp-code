-- Phones that get push messages. The Firebase installation id
-- belongs to one installation of the app and to whoever signed in last.

CREATE TABLE devices (
    fid        text PRIMARY KEY CHECK (length(fid) BETWEEN 1 AND 200),
    account_id uuid NOT NULL REFERENCES accounts ON DELETE CASCADE,
    system     text NOT NULL CHECK (system IN ('android', 'ios')),
    seen_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX devices_account ON devices (account_id, seen_at);
