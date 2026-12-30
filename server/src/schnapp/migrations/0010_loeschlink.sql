-- To send the deletion link the server signs in for the account. If the account was deleted a moment before, Firebase
-- creates its identity again. The row is written before that sign-in and goes once it is certain that none was left.
CREATE TABLE identity_checks (
    id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    firebase_uid text NOT NULL CHECK (length(firebase_uid) BETWEEN 1 AND 128),
    started_at   timestamptz NOT NULL DEFAULT now()
);
