import { createRemoteJWKSet, errors, importPKCS8, jwtVerify, SignJWT } from 'jose'

export interface AppleEnv {
  DB: D1Database
  APPLE_KEY_ID?: string
  APPLE_PRIVATE_KEY?: string
}
const issuer = 'https://appleid.apple.com'
const nativeID = 'dev.junx.UniOTP'
const servicesID = 'dev.junx.uniotp.web'
const callback = 'https://uniotp-sync.aod-jo.workers.dev/v1/apple/callback'
const keys = createRemoteJWKSet(new URL(issuer + '/auth/keys'))
const headers = {'Cache-Control':'no-store', 'Referrer-Policy':'no-referrer', 'X-Content-Type-Options':'nosniff'}
const json = (value: unknown) => Response.json(value, { headers })
const now = () => Math.floor(Date.now()/1000)
const hex = (bytes: Uint8Array) => Array.from(bytes, b => b.toString(16).padStart(2,'0')).join('')
const secret = () => hex(crypto.getRandomValues(new Uint8Array(32)))
const valid = (text: unknown): text is string => typeof text === 'string' && /^[a-f0-9]{64}$/.test(text)
export async function digest(text:string) {
  return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))))
}
function reject(status = 401, error = 'unauthorized'): never {
  throw Response.json({error}, {status,headers})
}
// Keep diagnostics independent of tokens, user identifiers and upstream response text.
const loginErrors = {
  state:'로그인 요청이 만료되었거나 이미 사용됐어요. 앱에서 다시 시작해 주세요.',
  signing:'서버에서 Apple 로그인 요청에 서명하지 못했어요.',
  client:'Apple에서 앱의 로그인 설정을 확인하지 못했어요.',
  grant:'Apple에서 인증 코드를 확인하지 못했어요. 앱에서 다시 시작해 주세요.',
  request:'Apple이 로그인 요청 형식을 확인하지 못했어요.',
  connection:'Apple 인증 서버에 요청을 보내거나 응답을 받지 못했어요. 잠시 후 앱에서 다시 시도해 주세요.',
  exchange:'Apple에서 인증 결과를 받지 못했어요. 잠시 후 앱에서 다시 시도해 주세요.',
  keys:'Apple의 서명 키를 불러오지 못했어요. 잠시 후 앱에서 다시 시도해 주세요.',
  nonce:'로그인 요청과 응답이 일치하지 않아요. 앱에서 다시 시작해 주세요.',
  token:'Apple 로그인 응답을 확인하지 못했어요. 앱에서 다시 시작해 주세요.',
  storage:'로그인 요청을 처리하지 못했어요. 잠시 후 앱에서 다시 시도해 주세요.'
}
class LoginError extends Error {
  constructor(readonly reason:keyof typeof loginErrors) { super(loginErrors[reason]) }
}
async function identity(jwt:string, audience:string, nonce:string) {
  try {
    const {payload} = await jwtVerify(jwt, keys, {issuer, audience, algorithms:['RS256'],
      maxTokenAge:'5m', clockTolerance:5, requiredClaims:['exp','iat','sub','nonce']})
    if (payload.aud !== audience || !payload.sub) throw new LoginError('token')
    if (payload.nonce !== nonce) throw new LoginError('nonce')
    return digest('apple:' + payload.sub)
  } catch (error) {
    if (audience !== servicesID) reject()
    if (error instanceof LoginError) throw error
    if (error instanceof errors.JWTClaimValidationFailed && error.claim === 'nonce') throw new LoginError('nonce')
    if (error instanceof errors.JWKSTimeout || error instanceof errors.JWKSNoMatchingKey ||
        (error instanceof errors.JOSEError && error.code === 'ERR_JOSE_GENERIC')) throw new LoginError('keys')
    throw new LoginError('token')
  }
}
async function clientAssertion(env:AppleEnv) {
  if (!env.APPLE_PRIVATE_KEY || !env.APPLE_KEY_ID) throw new LoginError('signing')
  const key = await importPKCS8(env.APPLE_PRIVATE_KEY.trim().replaceAll('\\n','\n'), 'ES256')
  return new SignJWT({}).setProtectedHeader({alg:'ES256',kid:env.APPLE_KEY_ID.trim()})
    .setIssuer('85VUD9PZRQ').setSubject(servicesID).setAudience(issuer).setIssuedAt()
    .setExpirationTime('5m').sign(key)
}
async function webIdentity(code:string, nonce:string, env:AppleEnv) {
  const clientSecret = await clientAssertion(env).catch(() => { throw new LoginError('signing') })
  const res = await fetch(issuer+'/auth/token', {
    method:'POST', redirect:'error',
    headers:{'Content-Type':'application/x-www-form-urlencoded',Accept:'application/json'},
    body:new URLSearchParams({
      grant_type:'authorization_code', code, client_id:servicesID,
      client_secret:clientSecret, redirect_uri:callback
    }).toString()
  }).catch(() => { throw new LoginError('connection') })
  const tokens = await res.json<{id_token?:string,error?:string}>().catch(() => null)
  if (!res.ok || !tokens?.id_token) {
    switch (tokens?.error) {
      case 'invalid_client': throw new LoginError('client')
      case 'invalid_grant': throw new LoginError('grant')
      case 'invalid_request': throw new LoginError('request')
      default: throw new LoginError('exchange')
    }
  }
  return identity(tokens.id_token,servicesID,nonce)
}

export async function sessionFor(request:Request, env:AppleEnv) {
  const token = request.headers.get('X-UniOTP-Session')
  if (!valid(token)) reject()
  const hash = await digest('session:' + token)
  const owner = await env.DB.prepare('SELECT owner FROM apple_sessions WHERE digest=? AND expires>?')
    .bind(hash,now()).first<string>('owner')
  if (!owner) reject()
  return {owner,hash}
}

async function issue(owner:string, env:AppleEnv) {
  const session = secret()
  const expires = now()+30*86400
  await env.DB.prepare('INSERT INTO apple_sessions VALUES (?,?,?)')
    .bind(await digest('session:'+session),owner,expires).run()
  const existing = !!await env.DB.prepare('SELECT 1 FROM vaults WHERE owner_hash=?').bind(owner).first()
  return json({session, owner, existing, expires})
}

function page(message:string) {
  return new Response('<!doctype html><html lang="ko"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>UniOTP</title><body style="font:18px/1.65 system-ui;text-align:center;padding:12vh 6vw"><h2>UniOTP</h2>'+message+'</body></html>',
    {headers:{...headers,'Content-Type':'text/html; charset=utf-8',
      'Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'"}})
}
async function callbackPage(request:Request, env:AppleEnv) {
  const form = new URLSearchParams(await request.text())
  const id = form.get('state')
  const code = form.get('code')
  if (!valid(id) || !code) return page('로그인을 취소했어요. 앱으로 돌아가세요.')
  const row = await env.DB.prepare("SELECT nonce FROM apple_login WHERE id=? AND kind='web' AND expires>? AND owner IS NULL")
    .bind(id, now()).first<{nonce:string}>()
  if (!row) throw new LoginError('state')
  const owner = await webIdentity(code,row.nonce,env)
  // A browser-only confirmation prevents someone who sent the login URL
  // to another device from collecting a session just by polling the Worker.
  const pin = String(crypto.getRandomValues(new Uint32Array(1))[0] % 100000000).padStart(8,'0')
  const result = await env.DB.prepare('UPDATE apple_login SET owner=?,confirmation=? WHERE id=? AND owner IS NULL AND expires>?')
    .bind(owner,await digest(id+':'+pin),id,now()).run()
  if (!result.meta.changes) throw new LoginError('state')
  return page('로그인을 시작한 UniOTP 앱에만 입력하세요.<h1 style="letter-spacing:4px">'+pin+'</h1>다른 사람에게 이 번호를 알려주지 마세요.')
}

export async function apple(request:Request, env:AppleEnv, action:string) {
  if (request.method !== 'POST') reject(405)
  if (Number(request.headers.get('Content-Length') ?? '0') > 16384 || request.headers.has('Transfer-Encoding')) reject(413)
  if (action === 'callback') {
    try { return await callbackPage(request,env) }
    catch (error) {
      const reason = error instanceof LoginError ? error.reason : 'storage'
      return page(loginErrors[reason] + '<p style="color:#666;font-size:14px">Apple · ' + reason + '</p>')
    }
  }
  if (!request.headers.get('Content-Type')?.startsWith('application/json')) reject(415)
  const data = await request.json<Record<string,string>>().catch(() => reject(400))
  if (!data || typeof data !== 'object') reject(400)
  if (action === 'start') {
    if (!['native','web'].includes(data.kind)) reject(400)
    if (data.kind === 'web' && !(env.APPLE_KEY_ID && env.APPLE_PRIVATE_KEY)) reject(503,'apple_configuration')
    const proof = secret(), nonce = secret()
    const id = await digest('login:'+proof)
    await env.DB.batch([
      env.DB.prepare('DELETE FROM apple_login WHERE expires<=?').bind(now()),
      env.DB.prepare('DELETE FROM apple_sessions WHERE expires<=?').bind(now()),
      env.DB.prepare('DELETE FROM device_requests WHERE expires<=?').bind(now()),
      env.DB.prepare('INSERT INTO apple_login(id,kind,nonce,expires) VALUES (?,?,?,?)').bind(id,data.kind,nonce,now()+300)
    ])
    if (data.kind === 'native') return json({proof,nonce})
    const params = new URLSearchParams({client_id:servicesID,redirect_uri:callback,response_type:'code',
      response_mode:'form_post',state:id,nonce})
    return json({proof,url:issuer+'/auth/authorize?'+params})
  }
  if (action === 'finish') {
    if (!valid(data.proof)) reject()
    const id = await digest('login:'+data.proof)
    const row = await env.DB.prepare('SELECT * FROM apple_login WHERE id=? AND expires>? AND failures<5')
      .bind(id,now()).first<{kind:string,nonce:string,owner:string,confirmation:string}>()
    if (!row) reject()
    if (row.kind === 'web' && (!row.owner || !/^\d{8}$/.test(data.pin) || row.confirmation !== await digest(id+':'+data.pin))) {
      await env.DB.prepare('UPDATE apple_login SET failures=failures+1 WHERE id=?').bind(id).run()
      reject()
    }
    const owner = row.kind === 'web' ? row.owner : await identity(data.token,nativeID,row.nonce)
    const consumed = await env.DB.prepare('DELETE FROM apple_login WHERE id=? AND expires>? AND failures<5').bind(id,now()).run()
    if (!consumed.meta.changes) reject()
    return issue(owner,env)
  }

  const {owner,hash} = await sessionFor(request,env)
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
    const exists = await env.DB.prepare('SELECT 1 FROM vaults WHERE owner_hash=?').bind(owner).first()
    if (!exists) reject(404)
    await env.DB.batch([
      env.DB.prepare('DELETE FROM device_requests WHERE requester=?').bind(hash),
      env.DB.prepare('INSERT INTO device_requests(id,owner,requester,public_key,expires) VALUES (?,?,?,?,?)')
        .bind(id,owner,hash,data.publicKey,now()+300)
    ])
    return json({id})
  }
  if (action === 'receive') {
    if (!valid(data.id)) reject(400)
    const row = await env.DB.prepare('SELECT envelope FROM device_requests WHERE id=? AND requester=? AND owner=? AND expires>?')
      .bind(data.id,hash,owner,now()).first<{envelope:string|null}>()
    if (!row) reject(404)
    return json({envelope:row.envelope})
  }
  // Only an already linked device with both credentials can approve a new one.
  if (!valid(data.auth)) reject()
  const known = await env.DB.prepare('SELECT 1 FROM vaults WHERE owner_hash=? AND key_hash=?')
    .bind(owner,await digest('auth:'+data.auth)).first()
  if (!known) reject()
  if (action === 'pending') {
    const row = await env.DB.prepare('SELECT id,public_key AS publicKey FROM device_requests WHERE owner=? AND expires>? AND envelope IS NULL ORDER BY expires DESC LIMIT 1')
      .bind(owner,now()).first()
    return json({request:row})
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
