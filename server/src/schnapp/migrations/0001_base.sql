-- Accounts, games, teams, players, rounds, events.

CREATE TABLE accounts (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    firebase_uid     text UNIQUE CHECK (length(firebase_uid) BETWEEN 1 AND 128),
    display_name     text CHECK (length(display_name) BETWEEN 1 AND 40),
    symbol           text CHECK (length(symbol) <= 40),
    age_confirmed_on date,
    created_at       timestamptz NOT NULL DEFAULT now(),
    blocked_at       timestamptz,
    deleted_at       timestamptz,
    -- An active account has an identity; a deleted one keeps nothing personal, only the row
    -- that old game results point to („Gelöschtes Konto“).
    CHECK (CASE WHEN deleted_at IS NULL THEN firebase_uid IS NOT NULL
                ELSE num_nonnulls(firebase_uid, display_name, symbol, age_confirmed_on) = 0 END)
);

CREATE TABLE games (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    host_id       uuid NOT NULL REFERENCES accounts,
    name          text CHECK (length(name) BETWEEN 1 AND 60),
    mode          text NOT NULL CHECK (mode ~ '^[a-z_]{1,30}$'),
    status        text NOT NULL DEFAULT 'lobby'
                  CHECK (status IN ('lobby', 'laeuft', 'pausiert', 'beendet', 'abgebrochen')),
    area          jsonb,
    time_zone     text NOT NULL DEFAULT 'Europe/Berlin',
    rules         jsonb NOT NULL DEFAULT '{}',
    rules_version integer NOT NULL DEFAULT 1 CHECK (rules_version > 0),
    last_seq      bigint NOT NULL DEFAULT 0 CHECK (last_seq >= 0),
    created_at    timestamptz NOT NULL DEFAULT now(),
    started_at    timestamptz,
    ended_at      timestamptz,
    CHECK (ended_at IS NULL OR started_at IS NULL OR ended_at >= started_at)
);
CREATE INDEX games_host ON games (host_id);

CREATE TABLE teams (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    game_id    uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    name       text NOT NULL CHECK (length(name) BETWEEN 1 AND 40),
    colour     text NOT NULL CHECK (length(colour) BETWEEN 1 AND 20),
    symbol     text NOT NULL CHECK (length(symbol) BETWEEN 1 AND 40),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (game_id, id), -- target of the composite keys: a team never appears in a foreign game
    UNIQUE (game_id, name)
);

CREATE TABLE players (
    game_id    uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    account_id uuid NOT NULL REFERENCES accounts,
    team_id    uuid,
    joined_at  timestamptz NOT NULL DEFAULT now(),
    left_at    timestamptz,
    PRIMARY KEY (game_id, account_id),
    FOREIGN KEY (game_id, team_id) REFERENCES teams (game_id, id)
);
CREATE INDEX players_account ON players (account_id);
CREATE INDEX players_team ON players (game_id, team_id);

CREATE TABLE rounds (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    game_id        uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    number         integer NOT NULL CHECK (number > 0),
    hiding_team_id uuid NOT NULL,
    phase          text NOT NULL CHECK (phase ~ '^[a-z_]{1,30}$'),
    rules          jsonb NOT NULL, -- locked copy: changes between rounds never alter an old round
    rules_version  integer NOT NULL CHECK (rules_version > 0),
    started_at     timestamptz,
    ended_at       timestamptz,
    result         jsonb,
    UNIQUE (game_id, number),
    UNIQUE (game_id, id),
    FOREIGN KEY (game_id, hiding_team_id) REFERENCES teams (game_id, id)
);

-- History of a game. `payload` never holds a place: places belong into `location`, the only column
-- that may be emptied later (player deletes the own ways). `seq` is internal and must not reach
-- seekers, gaps would tell them about hidden events.
CREATE TABLE events (
    game_id     uuid NOT NULL REFERENCES games ON DELETE CASCADE,
    seq         bigint NOT NULL CHECK (seq > 0),
    round_id    uuid,
    team_id     uuid,
    account_id  uuid REFERENCES accounts,
    kind        text NOT NULL CHECK (kind ~ '^[a-z_]{1,50}$'),
    payload     jsonb NOT NULL DEFAULT '{}',
    location    jsonb,
    client_id   uuid, -- chosen by the phone: a repeated delivery is stored once
    occurred_at timestamptz NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (game_id, seq),
    UNIQUE (game_id, account_id, client_id),
    FOREIGN KEY (game_id, round_id) REFERENCES rounds (game_id, id),
    FOREIGN KEY (game_id, team_id) REFERENCES teams (game_id, id)
);
CREATE INDEX events_account ON events (account_id);

CREATE FUNCTION events_unchangeable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF NEW.location IS NULL AND to_jsonb(NEW) - 'location' = to_jsonb(OLD) - 'location' THEN
            RETURN NEW;
        END IF;
    ELSIF NOT EXISTS (SELECT 1 FROM games WHERE id = OLD.game_id) THEN
        RETURN OLD; -- cascade: the whole game is being deleted
    END IF;
    RAISE EXCEPTION 'events are unchangeable' USING ERRCODE = 'restrict_violation';
END $$;
CREATE TRIGGER events_unchangeable BEFORE UPDATE OR DELETE ON events
    FOR EACH ROW EXECUTE FUNCTION events_unchangeable();
