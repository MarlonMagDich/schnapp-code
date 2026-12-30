-- Stops, lines and points of interest of the area of a game, loaded once from OpenStreetMap.

CREATE TABLE game_maps (
    game_id     uuid PRIMARY KEY REFERENCES games ON DELETE CASCADE,
    stops       jsonb,
    lines       jsonb,
    places      jsonb,
    scope       jsonb, -- how complete each of the three is
    loaded_at   timestamptz,
    attempts    integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    next_try_at timestamptz NOT NULL DEFAULT now(),
    CHECK (loaded_at IS NULL OR num_nulls(stops, lines, places, scope) = 0)
);
