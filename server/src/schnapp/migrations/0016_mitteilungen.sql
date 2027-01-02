-- What the settings of a phone ask for: kinds of notifications switched off, sound, vibration, sound while hiding.
ALTER TABLE devices
    ADD COLUMN muted        text[] NOT NULL DEFAULT '{}' CHECK (cardinality(muted) <= 20),
    ADD COLUMN sound        boolean NOT NULL DEFAULT true,
    ADD COLUMN vibration    boolean NOT NULL DEFAULT true,
    ADD COLUMN sound_hiding boolean NOT NULL DEFAULT false;
