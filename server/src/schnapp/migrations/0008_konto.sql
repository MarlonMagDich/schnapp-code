-- Disclaimer: which text version the account confirmed and when (server time).

ALTER TABLE accounts
    ADD COLUMN notice_version integer CHECK (notice_version > 0),
    ADD COLUMN notice_confirmed_at timestamptz,
    ADD CONSTRAINT accounts_notice CHECK (
        num_nulls(notice_version, notice_confirmed_at) <> 1
        AND (deleted_at IS NULL OR notice_version IS NULL)
    );

-- Deletions under way. The personal data in `accounts` is gone at once; the row here disappears when the games
-- are cleaned and Firebase has deleted the identity. Until then this sign-in gets no new account.
CREATE TABLE account_deletions (
    firebase_uid text PRIMARY KEY CHECK (length(firebase_uid) BETWEEN 1 AND 128),
    account_id   uuid UNIQUE REFERENCES accounts, -- empty: there was only a sign-in
    requested_at timestamptz NOT NULL DEFAULT now()
);
