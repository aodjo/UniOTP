-- Installing this trigger does not modify any existing account or vault.
CREATE TRIGGER delete_account_data AFTER DELETE ON accounts
BEGIN
  DELETE FROM vaults WHERE owner_hash=OLD.id;
  DELETE FROM device_requests WHERE owner=OLD.id;
  DELETE FROM apple_sessions WHERE owner=OLD.id;
  DELETE FROM apple_login WHERE owner=OLD.id;
  DELETE FROM auth_flows WHERE owner=OLD.id OR email=OLD.email;
END;
