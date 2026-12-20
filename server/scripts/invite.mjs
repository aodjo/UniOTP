import { createHash, randomBytes } from "node:crypto"
import { execFileSync } from "node:child_process"
import { fileURLToPath } from "node:url"

const target = process.argv[2]
if (!["--remote", "--local"].includes(target)) throw Error("Choose --local or --remote")
const code = randomBytes(32).toString("hex")
const hash = createHash("sha256").update("invite:" + code).digest("hex")
const sql = `
  DELETE FROM vaults WHERE revision = 0 AND expires_at <= unixepoch();
  INSERT INTO vaults (key_hash, expires_at) VALUES ('${hash}', unixepoch() + 86400);
`
const wrangler = fileURLToPath(new URL("../node_modules/wrangler/bin/wrangler.js", import.meta.url))
execFileSync(process.execPath, [wrangler, "d1", "execute", "DB", target, "--command", sql, "--json"],
  { stdio: ["ignore", "ignore", "inherit"] })
// Only the digest goes to Wrangler. The raw code goes to the operator once.
process.stdout.write(code + "\n")
