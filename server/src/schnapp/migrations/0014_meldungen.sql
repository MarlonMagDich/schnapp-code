-- What somebody reports to the admin: only references, so nothing is kept longer than the thing itself.
CREATE TABLE reports (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    game_id     uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    reporter_id uuid REFERENCES accounts, -- empty: that account has been deleted
    account_id  uuid NOT NULL REFERENCES accounts, -- whom it is about
    kind        text NOT NULL CHECK (kind IN ('nachricht', 'foto', 'person')),
    target_id   uuid NOT NULL, -- message, photo or account
    reason      text NOT NULL CHECK (reason IN ('beleidigung', 'belaestigung', 'sexuell', 'gefahr', 'sonstiges')),
    note        text CHECK (char_length(note) BETWEEN 1 AND 500),
    created_at  timestamptz NOT NULL DEFAULT now(),
    handled_at  timestamptz,
    UNIQUE (reporter_id, game_id, kind, target_id)
);
CREATE INDEX reports_account ON reports (account_id);
CREATE INDEX reports_open ON reports (created_at) WHERE handled_at IS NULL;

CREATE TABLE blocks (
    account_id uuid NOT NULL REFERENCES accounts, -- who has blocked
    blocked_id uuid NOT NULL REFERENCES accounts,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (account_id, blocked_id),
    CHECK (account_id <> blocked_id)
);
CREATE INDEX blocks_blocked ON blocks (blocked_id);
