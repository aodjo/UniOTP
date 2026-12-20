import {account, digest, sessionFor, type AccountEnv} from './account'

interface Env extends AccountEnv {
  DB: D1Database
  REQUESTS: RateLimit
  CREATIONS: RateLimit
}

const headers = {
  "Cache-Control": "private, no-store, no-transform",
  "X-Content-Type-Options": "nosniff",
  "Strict-Transport-Security": "max-age=31536000",
}
const maxBytes = 256 * 1024
const methods = ["POST", "GET", "PUT", "DELETE"]

function fail(status: number, error: string, extra: Record<string, string> = {}): never {
  throw Response.json({ error }, { status, headers: { ...headers, ...extra } })
}

function snapshot(status: number, revision: number, data: number[] | null = null) {
  return new Response(data ? new Uint8Array(data) : null, {
    status,
    headers: { ...headers, ETag: '"' + revision + '"', "Content-Type": "application/octet-stream" },
  })
}

function parseRevision(value: string | null): number {
  if (!value) fail(428, "revision_required")
  const match = /^"([1-9][0-9]{0,15})"$/.exec(value)
  if (!match || !Number.isSafeInteger(Number(match[1]))) fail(400, "invalid_revision")
  return Number(match[1])
}

async function readSnapshot(request: Request) {
  if (request.headers.get("Content-Type") !== "application/octet-stream" ||
      request.headers.has("Content-Encoding")) fail(415, "binary_required")
  if (Number(request.headers.get("Content-Length")) > maxBytes) fail(413, "too_large")
  if (!request.body) fail(400, "missing_snapshot")

  // Enforce the limit even when the request uses chunked transfer.
  const reader = request.body.getReader()
  const buf = new Uint8Array(maxBytes)
  let offset = 0
  for (;;) {
    const { done, value } = await reader.read()
    if (done) break
    if (offset + value.byteLength > maxBytes) {
      await reader.cancel()
      fail(413, "too_large")
    }
    buf.set(value, offset)
    offset += value.byteLength
  }
  if (offset < 29) fail(400, "invalid_snapshot")
  return buf.buffer.slice(0, offset)
}

async function handle(request: Request, env: Env) {
  const url = new URL(request.url)
  if (url.protocol !== "https:" && !["localhost", "127.0.0.1", "[::1]"].includes(url.hostname)) {
    fail(400, "https_required")
  }
  const method = request.method
  if (url.pathname === "/health" && method === "GET") {
    return Response.json({ ok: true, protocol: 1 }, { headers })
  }
  const action = url.pathname.match(/^\/v1\/account\/([a-z]+)$/)?.[1]
  if ((!action && url.pathname !== "/v1/vault") || url.search) fail(404, "not_found")
  if (!methods.includes(method)) fail(405, "method_not_allowed", { Allow: methods.join(", ") })

  const key = request.headers.get("CF-Connecting-IP") ?? "local"
  if (!(await env.REQUESTS.limit({ key })).success ||
      (method === "POST" && (!action || action === "start" || action === "begin" || action === "request") && !(await env.CREATIONS.limit({ key })).success)) {
    fail(429, "rate_limited", { "Retry-After": "60" })
  }
  if (action) return account(request,env,action)
  const session = request.headers.has('X-UniOTP-Session') ? await sessionFor(request,env) : null
  const owner = session?.owner ?? null
  const token = /^Bearer ([a-f0-9]{64})$/.exec(request.headers.get("Authorization") ?? "")
  if (!token) fail(401, "bearer_required", { "WWW-Authenticate": "Bearer" })
  const id = await digest("auth:"+token[1])

  if (method === "POST") {
    if (session) {
      const data = await readSnapshot(request)
      const result = await env.DB.prepare(
        'INSERT OR IGNORE INTO vaults(key_hash,revision,ciphertext,owner_hash) SELECT ?1,1,?2,?3 WHERE EXISTS(SELECT 1 FROM apple_sessions WHERE owner=?3 AND digest=?4 AND expires>?5)'
      ).bind(id,data,session.owner,session.hash,Math.floor(Date.now()/1000)).run()
      if (!result.meta.changes) fail(409,"already_registered")
      return snapshot(201,1)
    }
    const invite = request.headers.get("X-UniOTP-Invite") ?? ""
    if (!/^[a-f0-9]{64}$/.test(invite) || invite === token[1]) fail(403, "invalid_invite")
    const data = await readSnapshot(request)
    const result = await env.DB.prepare(
      `UPDATE OR IGNORE vaults SET key_hash = ?1, revision = 1, ciphertext = ?2, expires_at = NULL
       WHERE key_hash = ?3 AND revision = 0 AND expires_at > unixepoch()`
    ).bind(id, data, await digest("invite:"+invite)).run()
    if (!result.meta.changes) fail(403, "registration_denied")
    return snapshot(201, 1)
  }

  if (method === "GET") {
    const tag = request.headers.get("If-None-Match")
    const known = tag === null ? 0 : parseRevision(tag)
    const row = await env.DB.prepare(
      `SELECT revision, CASE WHEN revision <> ?1 THEN ciphertext END AS data
       FROM vaults WHERE key_hash = ?2 AND revision > 0 AND owner_hash IS ?3`
    ).bind(known, id, owner).first<{ revision: number, data: number[] | null }>()
    if (!row) fail(404, "not_found")
    return snapshot(row.data === null ? 304 : 200, row.revision, row.data)
  }

  // A single SQL write checks the revision and authorization atomically.
  const current = parseRevision(request.headers.get("If-Match"))
  const result = method === "DELETE"
    ? await env.DB.prepare("DELETE FROM vaults WHERE key_hash = ?1 AND revision = ?2 AND owner_hash IS ?3")
        .bind(id, current, owner).run()
    : await env.DB.prepare(
        "UPDATE vaults SET ciphertext = ?1, revision = revision + 1 WHERE key_hash = ?2 AND revision = ?3 AND owner_hash IS ?4"
      ).bind(await readSnapshot(request), id, current, owner).run()
  if (!result.meta.changes) fail(412, "precondition_failed")
  if (method === "DELETE") return new Response(null, { status: 204, headers })
  return snapshot(204, current + 1)
}

export default {
  async fetch(request, env) {
    try {
      return await handle(request, env)
    } catch (error) {
      if (error instanceof Response) return error
      // Keep request headers, payloads and D1 diagnostics out of responses/logs.
      return Response.json({ error: "unavailable" }, { status: 503, headers })
    }
  },
} satisfies ExportedHandler<Env>
