-- One registration of a phone: new when it signs in again or changes the account, the same when it only
-- reports again. A waiting push message belongs to the registration it was meant for.

ALTER TABLE devices ADD COLUMN registration uuid NOT NULL DEFAULT gen_random_uuid();
