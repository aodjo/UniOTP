-- Authentication only. No vault, account, device or session data changes.
DROP TABLE passkeys;
ALTER TABLE auth_flows DROP COLUMN challenge;
ALTER TABLE auth_flows DROP COLUMN browser;
