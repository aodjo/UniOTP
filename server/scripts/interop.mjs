// Run only against a fresh, disposable vault. Keys pass to Swift through stdin.
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { mkdtempSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from "node:crypto"

const target = process.argv[2]
if (!["--local", "--remote"].includes(target)) throw Error("Choose --local or --remote")
const local = target === "--local"
const url = (local ? "http://127.0.0.1:8787" : "https://uniotp-sync.aod-jo.workers.dev") + "/v1/vault"
const dir = mkdtempSync(join(tmpdir(), "uniotp-"))
const binary = join(dir, "interop")
const root = randomBytes(32)
const derive = info => Buffer.from(hkdfSync("sha256", root, "UniOTP/v1", info, 32))
const auth = derive("authentication").toString("hex")
const key = derive("encryption")
function request(method, headers = {}, body) {
  return fetch(url, { method, redirect: "error", signal: AbortSignal.timeout(15000),
    headers: { Authorization: "Bearer " + auth, ...headers }, body })
}
function swift(...input) {
  execFileSync(binary, { input: [root.toString("base64"), ...input, ""].join("\n"), timeout: 90000 })
}

try {
  execFileSync("swiftc", ["../UniOTP/Sync/VaultClient.swift", "test/Interop.swift",
    ...(local ? ["-D", "UNIOTP_LOCAL_TEST"] : []), "-o", binary])
  const invite = execFileSync(process.execPath, ["scripts/invite.mjs", target], { encoding: "utf8" }).trim()
  swift("create", invite)
  console.log("Swift created and verified revision 1, including conditional GET")
  const response = await request("GET")
  assert.equal(response.status, 200)
  assert.equal(response.headers.get("etag"), '"1"')
  const data = Buffer.from(await response.arrayBuffer())
  assert.ok(!data.includes("UniOTP Test"))
  const open = createDecipheriv("aes-256-gcm", key, data.subarray(0, 12))
  open.setAAD(Buffer.from("UniOTP/v1/1"))
  open.setAuthTag(data.subarray(-16))
  const doc = JSON.parse(Buffer.concat([open.update(data.subarray(12, -16)), open.final()]))
  assert.equal(doc.accounts[0].secret, Buffer.from("test-only").toString("base64"))
  doc.accounts[0].account = "other device"
  const nonce = randomBytes(12)
  const seal = createCipheriv("aes-256-gcm", key, nonce)
  seal.setAAD(Buffer.from("UniOTP/v1/2"))
  const body = Buffer.concat([nonce, seal.update(JSON.stringify(doc)), seal.final(), seal.getAuthTag()])
  const updated = await request("PUT", { "If-Match": '"1"', "Content-Type": "application/octet-stream" }, body)
  assert.equal(updated.status, 204)
  assert.equal(updated.headers.get("etag"), '"2"')
  console.log("Node decrypted revision 1 and wrote revision 2")
  swift("update")
  assert.equal((await request("GET")).status, 404)
  console.log("Swift verified revision 2, rejected stale write, wrote revision 3 and deleted the test vault")
} catch (error) {
  const read = await request("GET")
  if (read.status === 200) {
    const result = await request("DELETE", { "If-Match": read.headers.get("etag") })
    assert.equal(result.status, 204)
  }
  throw error
} finally {
  rmSync(dir, { recursive: true, force: true })
}
