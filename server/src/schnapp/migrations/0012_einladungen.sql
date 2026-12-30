-- One valid invitation per game; a new one replaces the old one.
CREATE TABLE invitations (
    game_id    uuid PRIMARY KEY REFERENCES games ON DELETE CASCADE,
    code       text NOT NULL UNIQUE CHECK (code ~ '^[2-9A-HJKMNP-Z]{8}$'),
    expires_at timestamptz NOT NULL
);
-- A team everybody left in the lobby gives its name back; the engine compares the teams that take part
ALTER TABLE teams DROP CONSTRAINT teams_game_id_name_key;
