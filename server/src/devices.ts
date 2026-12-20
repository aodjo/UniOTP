import { digest, reject, valid, secret, json, now, sessionFor, type AccountEnv } from './common'

export async function devices(request:Request, env:AccountEnv, action:string, data:Record<string,string>) {
  const {owner,hash} = await sessionFor(request,env)
  if (action === 'migrate') {
    // The legacy installation must still have both an active session and the vault key.
    if (!valid(data.previous) || !valid(data.auth)) reject()
    const result = await env.DB.prepare(`
      UPDATE OR IGNORE vaults SET owner_hash=?1
      WHERE key_hash=?2 AND revision>0
        AND owner_hash=(SELECT owner FROM apple_sessions WHERE digest=?3 AND expires>?4 AND platform IS NULL)
        AND NOT EXISTS(SELECT 1 FROM accounts WHERE id=vaults.owner_hash)
        AND EXISTS(SELECT 1 FROM accounts WHERE id=?1)
        AND EXISTS(SELECT 1 FROM apple_sessions WHERE digest=?5 AND owner=?1 AND expires>?4)
    `).bind(owner,await digest('auth:'+data.auth),await digest('session:'+data.previous),now(),hash).run()
    if (!result.meta.changes) reject(409,'migration_conflict')
    return json({})
  }
  if (action === 'devices') {
    const rows=await env.DB.prepare('SELECT digest AS id,platform,created,expires FROM apple_sessions WHERE owner=? AND expires>? AND platform IS NOT NULL ORDER BY created DESC').bind(owner,now()).all()
    return json({current:hash,devices:rows.results})
  }
  if (action === 'revoke') {
    if (!valid(data.id) || data.id===hash) reject(400)
    await env.DB.prepare('DELETE FROM apple_sessions WHERE digest=? AND owner=?').bind(data.id,owner).run()
    return json({})
  }
  if (action === 'logout') {
    await env.DB.batch([
      env.DB.prepare('DELETE FROM apple_sessions WHERE digest=?').bind(hash),
      env.DB.prepare('DELETE FROM device_requests WHERE requester=?').bind(hash)
    ])
    return json({})
  }
  if (action === 'request') {
    if (!binary(data.publicKey,65) || atob(data.publicKey).charCodeAt(0)!==4) reject(400)
    const id = secret()
    const [,created] = await env.DB.batch([
      env.DB.prepare('DELETE FROM device_requests WHERE requester=?').bind(hash),
      env.DB.prepare(`INSERT INTO device_requests(id,owner,requester,public_key,expires)
        SELECT ?1,?2,?3,?4,?5 WHERE EXISTS(SELECT 1 FROM vaults WHERE owner_hash=?2)
        AND EXISTS(SELECT 1 FROM apple_sessions WHERE digest=?3 AND owner=?2 AND expires>?6)`)
        .bind(id,owner,hash,data.publicKey,now()+300,now())
    ])
    if (!created.meta.changes) reject(404)
    return json({id})
  }
  if (action === 'receive') {
    if (!valid(data.id)) reject(400)
    const row = await env.DB.prepare('SELECT envelope FROM device_requests WHERE id=? AND requester=? AND owner=? AND expires>?')
      .bind(data.id,hash,owner,now()).first<{envelope:string|null}>()
    if (!row) reject(404)
    return json({envelope:row.envelope})
  }
  // Only an already linked device with both credentials may review requests.
  if (!valid(data.auth)) reject()
  const known = await env.DB.prepare('SELECT 1 FROM vaults WHERE owner_hash=? AND key_hash=?')
    .bind(owner,await digest('auth:'+data.auth)).first()
  if (!known) reject()
  if (action === 'pending') {
    const row = await env.DB.prepare('SELECT id,public_key AS publicKey FROM device_requests WHERE owner=? AND expires>? AND envelope IS NULL ORDER BY expires DESC LIMIT 1')
      .bind(owner,now()).first()
    return json({request:row})
  }
  if (action === 'decline') {
    if (!valid(data.id)) reject(400)
    const declined = await env.DB.prepare('DELETE FROM device_requests WHERE id=? AND owner=? AND expires>? AND envelope IS NULL')
      .bind(data.id,owner,now()).run()
    if (!declined.meta.changes) reject(409)
    return json({})
  }
  if (action === 'approve') {
    if (!valid(data.id) || !binary(data.envelope,125)) reject(400)
    const accepted = await env.DB.prepare('UPDATE device_requests SET envelope=? WHERE id=? AND owner=? AND expires>? AND envelope IS NULL')
      .bind(data.envelope,data.id,owner,now()).run()
    if (!accepted.meta.changes) reject(409)
    return json({})
  }
  return reject(404)
}
function binary(text:string, size:number) {
  try {return typeof text==='string' && atob(text).length===size && btoa(atob(text))===text}
  catch {return false}
}
