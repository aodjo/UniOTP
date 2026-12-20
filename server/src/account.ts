import { digest, hex, json, now, reject, secret, sessionFor, valid, type AccountEnv } from './common'
import { devices } from './devices'
export { digest, sessionFor, type AccountEnv } from './common'

const origin='https://uniotp-sync.aod-jo.workers.dev'
const encoder=new TextEncoder()
type User={id:string,email:string,salt:string,verifier:string}
type Flow={id:string,platform:string,expires:number,owner:string|null}
const directory=['macOS','iOS','Windows','Android']
const deviceActions=['migrate','devices','revoke','logout','request','receive','pending','approve','decline']
function pin() {
  let n:number
  do { n=crypto.getRandomValues(new Uint32Array(1))[0] } while(n>=4200000000)
  return String(n%100000000).padStart(8,'0')
}

// The client performs the first 600k PBKDF2 iterations. Never store the transmitted credential.
async function verifier(credential:string,salt:string) {
  const key=await crypto.subtle.importKey('raw',encoder.encode(credential),'PBKDF2',false,['deriveBits'])
  return hex(new Uint8Array(await crypto.subtle.deriveBits({name:'PBKDF2',hash:'SHA-256',
    iterations:100000,salt:encoder.encode(salt)},key,256)))
}

async function sendMail(env:AccountEnv, flow:Flow, email:string, purpose:string) {
  if (!env.RESEND_API_KEY) reject(503,'mail_unavailable')
  const code=pin()
  const sent=await env.DB.prepare(`UPDATE auth_flows SET email=?,purpose=?,code=?,mail_at=?
    WHERE id=? AND owner IS NULL AND (mail_at IS NULL OR mail_at<=?)
    AND NOT EXISTS(SELECT 1 FROM auth_flows WHERE email=? AND mail_at>?)`)
    .bind(email,purpose,await digest(flow.id+':email:'+code),now(),flow.id,now()-60,email,now()-60).run()
  if (!sent.meta.changes) reject(429,'wait')
  return deliverCode(env,email,code,purpose==='reset'?'비밀번호 재설정':'회원가입')
}

async function deliverCode(env:AccountEnv,email:string,code:string,subject:string) {
  const instructions=subject==='회원 탈퇴'
    ? '탈퇴하면 계정과 서버의 보관함이 영구 삭제됩니다. 직접 탈퇴하려는 경우에만 UniOTP 회원 탈퇴 화면에 입력하세요.'
    : '로그인 창에만 입력하세요.'
  const result=await fetch('https://api.resend.com/emails',{
    method:'POST',redirect:'error',headers:{Authorization:'Bearer '+env.RESEND_API_KEY,'Content-Type':'application/json'},
    body:JSON.stringify({from:'UniOTP <'+env.MAIL_FROM+'>',to:[email],subject:'[UniOTP] '+subject+' 인증 번호',
      text:subject+' 인증 번호는 '+code+'입니다. '+instructions+' 본인이 요청하지 않았다면 이 메일을 무시하세요.'})
  })
  if (!result.ok) reject(503,'mail_unavailable')
  return json({})
}

// A deletion code is valid only for the session that requested it. Never
// accept a client-supplied destination or an ordinary signup/reset code.
async function deletion(request:Request,env:AccountEnv,action:string,data:Record<string,string>) {
  if (request.headers.has('Origin')) reject(403)
  const {owner,hash}=await sessionFor(request,env)
  const db=env.DB, time=now(), id=await digest('delete:'+hash)
  if (!(await env.AUTH_LIMIT.limit({key:action+':owner:'+owner})).success) reject(429)
  if (action==='deletioncode') {
    if (!env.RESEND_API_KEY) reject(503,'mail_unavailable')
    const email=await db.prepare('SELECT email FROM accounts WHERE id=?').bind(owner).first<string>('email')
    if (!email) reject()
    const code=pin()
    const sent=await db.prepare(`INSERT INTO auth_flows(id,platform,expires,email,purpose,code,mail_at,owner)
      SELECT ?1,platform,?2,?3,'delete',?4,?5,?6 FROM apple_sessions
      WHERE digest=?7 AND owner=?6 AND expires>?5 AND platform IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM auth_flows WHERE email=?3 AND mail_at>?8)
      ON CONFLICT(id) DO UPDATE SET expires=excluded.expires,code=excluded.code,mail_at=excluded.mail_at,attempts=0`)
      .bind(id,time+600,email,await digest(id+':email:'+code),time,owner,hash,time-60).run()
    if (!sent.meta.changes) reject(429,'wait')
    return deliverCode(env,email,code,'회원 탈퇴')
  }
  if (typeof data.code!=='string' || !/^[0-9]{8}$/.test(data.code) || data.confirm!=='delete') reject(400)
  const proof=await digest(id+':email:'+data.code)
  const [,removed]=await db.batch([
    db.prepare(`UPDATE auth_flows SET attempts=attempts+1 WHERE id=? AND owner=? AND purpose='delete'
      AND expires>? AND attempts<6 AND code<>?`).bind(id,owner,time,proof),
    db.prepare(`DELETE FROM accounts WHERE id=?1
      AND EXISTS(SELECT 1 FROM apple_sessions WHERE digest=?2 AND owner=?1 AND expires>?3)
      AND EXISTS(SELECT 1 FROM auth_flows WHERE id=?4 AND owner=?1 AND email=accounts.email
        AND purpose='delete' AND expires>?3 AND attempts<6 AND code=?5)`).bind(owner,hash,time,id,proof)
  ])
  if (!removed.meta.changes) reject(410,'email_code')
  return json({})
}

async function checkedEmail(request:Request,env:AccountEnv,action:string,data:Record<string,string>) {
  const email=typeof data.email==='string'?data.email.trim().toLowerCase():''
  if (email.length>254 || !/^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,63}$/.test(email)) reject(400)
  const ip=request.headers.get('CF-Connecting-IP')??'local'
  if (!(await env.AUTH_LIMIT.limit({key:action+':ip:'+ip})).success ||
      !(await env.AUTH_LIMIT.limit({key:action+':email:'+await digest(email)})).success) reject(429)
  return email
}

async function checkPassword(user:User|null,credential:string) {
  if (!valid(credential)) reject(400)
  const actual=await verifier(credential,user?.salt??secret())
  if (!user || !crypto.subtle.timingSafeEqual(encoder.encode(actual),encoder.encode(user.verifier))) reject()
  return user
}

// This flow never issues a login session or grants access to the vault.
// A reset invalidates pending requests, including requests racing the password check.
async function webDeletion(request:Request,env:AccountEnv,action:string,data:Record<string,string>) {
  if (request.headers.get('Origin')!==origin) reject(403)
  const db=env.DB, time=now()
  if (action==='webdeletioncode') {
    const email=await checkedEmail(request,env,'password',data)
    const user=await checkPassword(await db.prepare('SELECT * FROM accounts WHERE email=?').bind(email).first<User>(),data.credential)
    if (!env.RESEND_API_KEY) reject(503,'mail_unavailable')
    const proof=secret(), code=pin(), id=await digest('webdelete:'+proof)
    const sent=await db.prepare(`INSERT INTO auth_flows(id,platform,expires,email,purpose,code,mail_at,owner)
      SELECT ?1,'Web',?2,email,'webdelete',?3,?4,id FROM accounts
      WHERE id=?5 AND email=?6 AND verifier=?7
        AND NOT EXISTS(SELECT 1 FROM auth_flows WHERE email=?6 AND mail_at>?8)`)
      .bind(id,time+600,await digest(id+':email:'+code),time,user.id,email,user.verifier,time-60).run()
    if (!sent.meta.changes) reject(429,'wait')
    await deliverCode(env,email,code,'회원 탈퇴')
    return json({proof})
  }
  if (!valid(data.proof) || typeof data.code!=='string' || !/^[0-9]{8}$/.test(data.code) || data.confirm!=='delete') reject(400)
  const id=await digest('webdelete:'+data.proof), hash=await digest(id+':email:'+data.code)
  const [,removed]=await db.batch([
    db.prepare(`UPDATE auth_flows SET attempts=attempts+1 WHERE id=? AND purpose='webdelete'
      AND expires>? AND attempts<6 AND code<>?`).bind(id,time,hash),
    db.prepare(`DELETE FROM accounts WHERE id=(SELECT owner FROM auth_flows WHERE id=? AND purpose='webdelete'
      AND email=accounts.email AND expires>? AND attempts<6 AND code=?)`).bind(id,time,hash)
  ])
  if (!removed.meta.changes) reject(410,'email_code')
  return json({})
}

async function password(env:AccountEnv,flow:Flow,email:string,data:Record<string,string>) {
  if (!valid(data.credential)) reject(400)
  const db=env.DB
  const user=await db.prepare('SELECT * FROM accounts WHERE email=?').bind(email).first<User>()
  if (data.mode==='login') return (await checkPassword(user,data.credential)).id
  const salt=secret()
  if (!['signup','reset'].includes(data.mode) || !/^[0-9]{8}$/.test(data.code)) reject(400)
  const consumed=await db.prepare(`UPDATE auth_flows SET code=NULL WHERE id=? AND email=? AND purpose=? AND code=?
    AND expires>? AND owner IS NULL AND attempts<=6`).bind(flow.id,email,data.mode,
      await digest(flow.id+':email:'+data.code),now()).run()
  if (!consumed.meta.changes) reject(401,'email_code')
  const hash=await verifier(data.credential,salt)
  if (data.mode==='signup') {
    const id=secret()
    const created=await db.prepare('INSERT OR IGNORE INTO accounts VALUES(?,?,?,?,?)').bind(id,email,salt,hash,now()).run()
    if (!created.meta.changes) reject(409,'registered')
    return id
  }
  if (!user) reject(404,'no_account')
  await db.batch([
    db.prepare('UPDATE accounts SET verifier=?,salt=? WHERE id=?').bind(hash,salt,user.id),
    db.prepare('DELETE FROM apple_sessions WHERE owner=?').bind(user.id),
    db.prepare('DELETE FROM auth_flows WHERE owner=?').bind(user.id)
  ])
  return user.id
}

async function complete(env:AccountEnv,flow:Flow,owner:string) {
  const confirmation=pin()
  const updated=await env.DB.prepare(`UPDATE auth_flows SET owner=?,pin=?,attempts=0,code=NULL
    WHERE id=? AND expires>? AND owner IS NULL AND attempts<=6
      AND EXISTS(SELECT 1 FROM accounts WHERE id=?1)`)
    .bind(owner,await digest(flow.id+':pin:'+confirmation),flow.id,now()).run()
  if (!updated.meta.changes) reject()
  return json({pin:confirmation,platform:flow.platform})
}

export async function account(request:Request,env:AccountEnv,action:string) {
  if (request.method!=='POST') reject(405)
  if (!request.headers.get('Content-Type')?.startsWith('application/json')) reject(415)
  if (Number(request.headers.get('Content-Length')??'0')>32768 || request.headers.has('Transfer-Encoding')) reject(413)
  const data=await request.json<Record<string,string>>().catch(()=>reject(400))
  if (!data || typeof data!=='object') reject(400)
  const db=env.DB
  if (action==='start' || action==='begin') {
    if (!directory.includes(data.platform)) reject(400)
    const proof=secret(),id=await digest((action==='begin'?'app:':'login:')+proof)
    await db.batch([
      db.prepare('DELETE FROM auth_flows WHERE expires<=?').bind(now()),
      db.prepare('DELETE FROM apple_sessions WHERE expires<=?').bind(now()),
      db.prepare('DELETE FROM device_requests WHERE expires<=?').bind(now()),
      db.prepare('INSERT INTO auth_flows(id,platform,expires) VALUES(?,?,?)').bind(id,data.platform,now()+600)
    ])
    if (action==='begin') return json({proof})
    return json({proof,url:origin+'/#'+id})
  }
  if (action==='finish' || action==='redeem') {
    if (!valid(data.proof)||!/^[0-9]{8}$/.test(data.pin)) reject()
    const id=await digest((action==='redeem'?'app:':'login:')+data.proof), hashed=await digest(id+':pin:'+data.pin)
    const flow=await db.prepare(`DELETE FROM auth_flows WHERE id=? AND expires>? AND pin=? AND attempts<5
      AND owner IS NOT NULL RETURNING owner,platform`).bind(id,now(),hashed).first<Flow>()
    if (!flow) {
      await db.prepare('UPDATE auth_flows SET attempts=attempts+1 WHERE id=? AND owner IS NOT NULL').bind(id).run()
      reject()
    }
    const email=await db.prepare('SELECT email FROM accounts WHERE id=?').bind(flow.owner).first<string>('email')
    if (!email) reject()
    const session=secret(), expires=now()+30*86400
    const issued=await db.prepare('INSERT INTO apple_sessions(digest,owner,expires,platform,created) SELECT ?1,?2,?3,?4,?5 WHERE EXISTS(SELECT 1 FROM accounts WHERE id=?2)')
      .bind(await digest('session:'+session),flow.owner,expires,flow.platform,now()).run()
    if (!issued.meta.changes) reject()
    const existing=!!await db.prepare('SELECT 1 FROM vaults WHERE owner_hash=?').bind(flow.owner).first()
    return json({session,owner:flow.owner,email,existing,expires})
  }
  if (action==='deletioncode' || action==='deleteaccount') return deletion(request,env,action,data)
  if (action==='webdeletioncode' || action==='webdeleteaccount') return webDeletion(request,env,action,data)
  if (deviceActions.includes(action)) return devices(request,env,action,data)
  if (action!=='password' && action!=='mail') reject(404,'not_found')
  // Browser requests must match the web origin. Native requests prove possession
  // of a separate, app-only flow secret. Never accept a browser flow ID here.
  const native=valid(data.proof) && !request.headers.has('Origin')
  if (!native && (request.headers.get('Origin')!==origin || !valid(data.id))) reject(403)
  const flowID=native ? await digest('app:'+data.proof) : data.id
  const flow=await db.prepare('SELECT id,platform,expires,owner FROM auth_flows WHERE id=? AND expires>? AND attempts<6').bind(flowID,now()).first<Flow>()
  if (!flow) reject(410,'expired')
  if (flow.owner) reject(400)
  const email=await checkedEmail(request,env,action,data)
  if (action==='mail') {
    if (!['signup','reset'].includes(data.mode)) reject(400)
    return sendMail(env,flow,email,data.mode)
  }
  const counted=await db.prepare('UPDATE auth_flows SET attempts=attempts+1 WHERE id=? AND attempts<6 AND owner IS NULL').bind(flow.id).run()
  if (!counted.meta.changes) reject()
  return complete(env,flow,await password(env,flow,email,data))
}
