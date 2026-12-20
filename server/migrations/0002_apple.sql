-- NULL preserves the original invite-only vaults. Linked vaults require both factors.
ALTER TABLE vaults ADD COLUMN owner_hash TEXT;
CREATE UNIQUE INDEX vault_owner ON vaults(owner_hash) WHERE owner_hash IS NOT NULL;

CREATE TABLE apple_login (
  id TEXT PRIMARY KEY, kind TEXT NOT NULL, nonce TEXT NOT NULL,
  expires INTEGER NOT NULL, owner TEXT, confirmation TEXT, failures INTEGER NOT NULL DEFAULT 0
) STRICT;
CREATE INDEX login_expiry ON apple_login(expires);

CREATE TABLE apple_sessions (
  digest TEXT PRIMARY KEY, owner TEXT NOT NULL, expires INTEGER NOT NULL
) STRICT;
CREATE INDEX session_expiry ON apple_sessions(expires);

CREATE TABLE device_requests (
  id TEXT PRIMARY KEY, owner TEXT NOT NULL, requester TEXT NOT NULL,
  public_key TEXT NOT NULL, expires INTEGER NOT NULL, envelope TEXT
) STRICT;
CREATE INDEX device_owner ON device_requests(owner, expires);
