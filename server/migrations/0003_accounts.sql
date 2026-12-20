-- Keep all existing vault ciphertext, device sessions and revisions intact.
CREATE TABLE accounts (
  id TEXT PRIMARY KEY, email TEXT UNIQUE NOT NULL, salt TEXT NOT NULL,
  verifier TEXT NOT NULL, created INTEGER NOT NULL
) STRICT;
CREATE TABLE auth_flows (
  id TEXT PRIMARY KEY, platform TEXT NOT NULL, expires INTEGER NOT NULL,
  email TEXT, purpose TEXT, code TEXT, mail_at INTEGER,
  attempts INTEGER NOT NULL DEFAULT 0, owner TEXT, pin TEXT, browser TEXT, challenge TEXT
) STRICT;
CREATE INDEX flow_expiry ON auth_flows(expires);
CREATE INDEX flow_mail ON auth_flows(email,mail_at);
CREATE TABLE passkeys (
  id TEXT PRIMARY KEY, owner TEXT NOT NULL REFERENCES accounts(id),
  public_key BLOB NOT NULL, counter INTEGER NOT NULL, created INTEGER NOT NULL
) STRICT;
CREATE INDEX passkey_owner ON passkeys(owner);
ALTER TABLE apple_sessions ADD COLUMN platform TEXT;
ALTER TABLE apple_sessions ADD COLUMN created INTEGER;
CREATE INDEX account_sessions_owner ON apple_sessions(owner);
CREATE TRIGGER remove_device_request AFTER DELETE ON apple_sessions
BEGIN
  DELETE FROM device_requests WHERE requester=OLD.digest;
END;
