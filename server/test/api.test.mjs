import { test, before, after } from "node:test"
import assert from "node:assert/strict"
import { readFile, readdir } from "node:fs/promises"
import { createHash, randomBytes } from "node:crypto"
import { Miniflare, convertV4MiniflareOptions } from "miniflare"
import { build } from "esbuild"

const config = JSON.parse(await readFile("wrangler.jsonc", "utf8"))
const hex = () => randomBytes(32).toString("hex")
const hash = text => createHash("sha256").update(text).digest("hex")
let mf, db
before(async () => {
  const bundle = await build({ entryPoints: [config.main], bundle: true, format: "esm", write: false })
  mf = new Miniflare(convertV4MiniflareOptions({
    modules: true, script: bundle.outputFiles[0].text, compatibilityDate: config.compatibility_date,
    d1Databases: ["DB"], ratelimits: Object.fromEntries(config.ratelimits.map(({name, ...limit}) => [name, limit])),
  }))
  db = await mf.getD1Database("DB")
  for (const file of (await readdir("migrations")).filter(name=>name.endsWith(".sql")).sort()) {
    const sql = await readFile("migrations/"+file, "utf8")
    for (const statement of sql.split(/;\s*(?=--|CREATE|ALTER|DROP|$)/i).filter(s=>s.trim())) {
      await db.prepare(statement).run()
    }
  }
})
after(async () => mf?.dispose())

async function issue(ttl = 60) {
  const invite = hex()
  await db.prepare("INSERT INTO vaults (key_hash, expires_at) VALUES (?, unixepoch() + ?)")
    .bind(hash("invite:" + invite), ttl).run()
  return invite
}
function request(method, token, headers = {}, body) {
  return mf.dispatchFetch("https://test.invalid/v1/vault", {
    method, headers: { ...(token ? { Authorization: "Bearer " + token } : {}),
      "Content-Type": "application/octet-stream", ...headers }, body,
  })
}
const create = (token, invite, body = randomBytes(80)) =>
  request("POST", token, { "X-UniOTP-Invite": invite }, body)
const match = n => ({ "If-Match": '"' + n + '"' })

test("one-time registration, confidential lookup and conditional fetch", async () => {
  const invite = await issue()
  const token = hex()
  const payload = randomBytes(128)
  const response = await create(token, invite, payload)
  assert.equal(response.status, 201)
  assert.equal(response.headers.get("etag"), '"1"')
  assert.equal((await create(hex(), invite)).status, 403)
  const stored = await db.prepare("SELECT key_hash, expires_at FROM vaults WHERE revision=1").first()
  assert.equal(stored.key_hash, hash("auth:" + token))
  assert.equal(stored.expires_at, null)
  const read = await request("GET", token)
  assert.equal(read.status, 200)
  assert.match(read.headers.get("cache-control"), /no-store/)
  assert.deepEqual(Buffer.from(await read.arrayBuffer()), payload)
  assert.equal((await request("GET", token, { "If-None-Match": '"1"' })).status, 304)
  assert.equal((await request("GET", hex())).status, 404)
  assert.equal((await request("GET")).status, 401)
  assert.equal((await request("DELETE", hex(), match(1))).status, 412)
})

test("expired or missing invitations cannot activate a slot", async () => {
  assert.equal((await create(hex(), await issue(-1))).status, 403)
  assert.equal((await create(hex(), "")).status, 403)
})

test("two racing devices cannot overwrite or delete a newer revision", async () => {
  const token = hex()
  assert.equal((await create(token, await issue())).status, 201)
  const bodies = [randomBytes(32), randomBytes(64)]
  const results = await Promise.all(bodies.map(data => request("PUT", token, match(1), data)))
  assert.deepEqual(results.map(r => r.status).sort(), [204, 412])
  assert.equal((await request("DELETE", token, match(1))).status, 412)
  const read = await request("GET", token, { "If-None-Match": '"1"' })
  assert.equal(read.headers.get("etag"), '"2"')
  assert.deepEqual(Buffer.from(await read.arrayBuffer()), bodies[results.findIndex(r => r.ok)])
  assert.equal((await request("DELETE", token, match(2))).status, 204)
  assert.equal((await request("GET", token)).status, 404)
})

test("input limits and preconditions are enforced before writing", async () => {
  const token = hex()
  const data = randomBytes(40)
  assert.equal((await request("PUT", token, {}, data)).status, 428)
  assert.equal((await request("DELETE", token, { "If-Match": "*" })).status, 400)
  assert.equal((await request("PUT", token, { ...match(1), "Content-Type": "application/json" }, data)).status, 415)
  assert.equal((await request("PUT", token, match(1), randomBytes(28))).status, 400)
  assert.equal((await request("PUT", token, match(1), randomBytes(262145))).status, 413)
  const payload = randomBytes(262144)
  assert.equal((await create(token, await issue(), payload)).status, 201)
  const read = await request("GET", token)
  assert.deepEqual(Buffer.from(await read.arrayBuffer()), payload)
})

test("an invitation is consumed exactly once under concurrent activation", async () => {
  const code = await issue()
  const results = await Promise.all([create(hex(), code), create(hex(), code)])
  assert.deepEqual(results.map(r => r.status).sort(), [201, 403])
})

test("registration limits do not block reads", async () => {
  const attempts = await Promise.all(Array.from({ length: 11 }, () => create(hex(), "")))
  const limited = attempts.find(r => r.status === 429)
  assert.ok(limited)
  assert.equal(limited.headers.get("retry-after"), "60")
  assert.equal((await request("GET", hex())).status, 404)
})
