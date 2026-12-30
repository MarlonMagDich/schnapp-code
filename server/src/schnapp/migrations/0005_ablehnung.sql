-- A refused action also counts once: a repeated delivery gets the same answer. Empty: it was carried out.

ALTER TABLE actions ADD COLUMN refused text CHECK (refused ~ '^[a-z_]{1,50}$');
