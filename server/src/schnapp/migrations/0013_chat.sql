-- Chat of a game. Not in `events`: those are unchangeable, a text must be removable. `team_id` empty: common chat.
CREATE TABLE messages (
    game_id    uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    id         uuid NOT NULL, -- chosen by the phone: a repeated delivery is stored once
    team_id    uuid,
    account_id uuid NOT NULL REFERENCES accounts,
    nr         integer NOT NULL CHECK (nr > 0), -- order in its chat; counted per chat, gaps would tell about others
    stand      integer NOT NULL, -- last change in its chat: a phone asks for everything after the last one it has
    text       text CHECK (char_length(text) BETWEEN 1 AND 500), -- empty: removed
    written_at timestamptz NOT NULL, -- real time
    sent_at    timestamptz NOT NULL, -- arrival at the server
    removed_at timestamptz,
    PRIMARY KEY (game_id, id),
    CHECK ((text IS NULL) = (removed_at IS NOT NULL)),
    FOREIGN KEY (game_id, team_id) REFERENCES teams (game_id, id)
);
CREATE INDEX messages_stand ON messages (game_id, team_id, stand);
CREATE INDEX messages_account ON messages (account_id);
CREATE INDEX messages_removed ON messages (removed_at) WHERE removed_at IS NOT NULL;
