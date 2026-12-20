-- Revision zero reserves one slot. Activation replaces the invitation digest
-- with the bearer digest in the same conditional write as the first snapshot.
CREATE TABLE vaults (
    key_hash TEXT PRIMARY KEY NOT NULL CHECK(length(key_hash) = 64),
    revision INTEGER NOT NULL DEFAULT 0,
    expires_at INTEGER,
    ciphertext BLOB,
    CHECK (
        (revision = 0 AND expires_at IS NOT NULL AND ciphertext IS NULL)
        OR
        (revision BETWEEN 1 AND 9007199254740991 AND expires_at IS NULL
         AND typeof(ciphertext) = 'blob' AND length(ciphertext) BETWEEN 29 AND 262144)
    )
) STRICT;
CREATE INDEX pending_expiry ON vaults(expires_at) WHERE revision = 0;
