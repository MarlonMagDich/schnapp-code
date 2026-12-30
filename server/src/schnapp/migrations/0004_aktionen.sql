-- Actions already carried out, by the account that sent them: a repeated delivery counts once. The account of an
-- event is the person it is about, so events.client_id cannot tell this.

CREATE TABLE actions (
    game_id     uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    account_id  uuid NOT NULL REFERENCES accounts ON DELETE CASCADE,
    client_id   uuid NOT NULL, -- chosen by the phone
    received_at timestamptz NOT NULL,
    PRIMARY KEY (game_id, account_id, client_id)
);
CREATE INDEX actions_account ON actions (account_id);

ALTER TABLE events DROP CONSTRAINT events_game_id_account_id_client_id_key;
