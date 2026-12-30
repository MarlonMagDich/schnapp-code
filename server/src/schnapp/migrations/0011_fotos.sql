-- Photos that answer a question. The files lie in the photo folder under the id of the row; what they show and
-- who may see them stands in the history of the game.
CREATE TABLE photos (
    id         uuid PRIMARY KEY,
    game_id    uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    account_id uuid NOT NULL REFERENCES accounts, -- who sent it: goes with the account
    bytes      integer NOT NULL CHECK (bytes > 0),
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX photos_account ON photos (account_id);
CREATE INDEX photos_game ON photos (game_id);
