const headers = {'Cache-Control':'no-store', 'Referrer-Policy':'no-referrer', 'X-Content-Type-Options':'nosniff'}
export const json = (value: unknown) => Response.json(value, { headers })
export const now = () => Math.floor(Date.now()/1000)
export const hex = (bytes: Uint8Array) => Array.from(bytes, b => b.toString(16).padStart(2,'0')).join('')
export const secret = () => hex(crypto.getRandomValues(new Uint8Array(32)))
export const valid = (text: unknown): text is string => typeof text === 'string' && /^[a-f0-9]{64}$/.test(text)
export async function digest(text:string) {
  return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))))
}
export function reject(status = 401, error = 'unauthorized'): never {
  throw Response.json({error}, {status,headers})
}
export async function sessionFor(request:Request, env:AccountEnv) {
  const token = request.headers.get('X-UniOTP-Session')
  if (!valid(token)) reject()
  const hash = await digest('session:' + token)
  const owner = await env.DB.prepare('SELECT owner FROM apple_sessions WHERE digest=? AND expires>?')
    .bind(hash,now()).first<string>('owner')
  if (!owner) reject()
  return {owner,hash}
}

export interface AccountEnv {
  DB:D1Database
  MAIL_FROM:string
  RESEND_API_KEY?:string
  AUTH_LIMIT:RateLimit
}
