import {native} from './bridge'
import {base64,decode} from './otp'
import {keys, type Identity} from './vault'

export class ExpiredRequest extends Error {}
export interface Device {id:string,publicKey:string}
const bytes=(s:string)=>new TextEncoder().encode(s)
const algorithm={name:'ECDH',namedCurve:'P-256'}

async function call<T>(action:string, payload:object, session?:string):Promise<T> {
  const {status,data} = await native<{status:number,data:string}>('request',{action,payload,session})
  if (action==='migrate' && status!==200) throw new Error('기존 보관함을 이전할 수 없어요. 연결된 기기와 계정을 확인해 주세요.')
  if (status===429) throw new Error('1분 뒤 다시 시도해 주세요.')
  if (status===410) throw new Error('인증 시간이 지났어요. 다시 시작해 주세요.')
  if (action==='mail' || action==='password') {
    if (status===409) throw new Error('이미 가입한 이메일이에요. 로그인해 주세요.')
    if (status===404) throw new Error('가입된 이메일이 아니에요.')
    if (status===400) throw new Error('이메일 주소를 확인해 주세요.')
    if (status===401) throw new Error('이메일, 비밀번호 또는 인증 번호를 확인해 주세요.')
    if (action==='mail' && status!==200) throw new Error('인증 메일을 보내지 못했어요. 잠시 후 다시 시도해 주세요.')
  }
  if (status === 401) throw new Error('로그인 시간 또는 확인 번호를 확인하고 다시 시도해 주세요.')
  if (status === 404 || status === 409) throw new ExpiredRequest('연결 요청이 만료됐어요. 다시 요청해 주세요.')
  if (status !== 200) throw new Error('지금은 UniOTP 로그인을 처리할 수 없어요.')
  return JSON.parse(data)
}
export type Mode = 'login'|'signup'|'reset'
type Grant = {pin:string}
export async function begin() {
  const flow=await call<{proof:string}>('begin',{platform:ANDROID?'Android':'Windows'})
  return flow.proof
}
export async function sendMail(email:string, mode:Mode) {
  const proof=await begin()
  await call('mail',{proof,email,mode})
  return proof
}
export async function passwordLogin(proof:string,email:string,password:string,mode:Mode,code:string) {
  const key=await crypto.subtle.importKey('raw',bytes(password),'PBKDF2',false,['deriveBits'])
  const bits=await crypto.subtle.deriveBits({name:'PBKDF2',hash:'SHA-256',iterations:600000,
    salt:bytes('UniOTP/password/v1/'+email)},key,256)
  const credential=Array.from(new Uint8Array(bits),b=>b.toString(16).padStart(2,'0')).join('')
  return call<Grant>('password',{proof,email,mode,code,credential})
}
export function finishLogin(proof:string,grant:Grant) {
  return call<Identity>('redeem',{proof,pin:grant.pin})
}
export const logout = (apple:Identity) => call('logout',{},apple.session)
export async function fingerprint(key:string) {
  const hash = await crypto.subtle.digest('SHA-256',decode(key))
  return Array.from(new Uint8Array(hash,0,6), b=>b.toString(16).padStart(2,'0'))
    .join('').toUpperCase().match(/.{4}/g)!.join(' ')
}
async function wrappingKey(privateKey:CryptoKey, peer:Uint8Array<ArrayBuffer>,id:string) {
  const pub = await crypto.subtle.importKey('raw',peer,algorithm,false,[])
  const shared = await crypto.subtle.deriveBits({name:'ECDH',public:pub},privateKey,256)
  const material = await crypto.subtle.importKey('raw',shared,'HKDF',false,['deriveKey'])
  return crypto.subtle.deriveKey({name:'HKDF',hash:'SHA-256',salt:bytes('UniOTP/approval/v1'),info:bytes(id)},
    material,{name:'AES-GCM',length:256},false,['encrypt','decrypt'])
}
export async function deviceRequest(apple:Identity) {
  const pair=await crypto.subtle.generateKey(algorithm,false,['deriveBits'])
  const publicKey=base64(new Uint8Array(await crypto.subtle.exportKey('raw',pair.publicKey)))
  const {id}=await call<{id:string}>('request',{publicKey},apple.session)
  return {
    code:await fingerprint(publicKey),
    async receive() {
      const {envelope}=await call<{envelope:string|null}>('receive',{id},apple.session)
      if (!envelope) return null
      const blob=decode(envelope)
      if (blob.length!==125) throw Error()
      const key=await wrappingKey(pair.privateKey,blob.slice(0,65),id)
      const raw=await crypto.subtle.decrypt({name:'AES-GCM',iv:blob.slice(65,77),additionalData:bytes(id)},key,blob.slice(77))
      return base64(new Uint8Array(raw))
    }
  }
}
export async function pending(apple:Identity,secret:string) {
  const {token}=await keys(secret)
  const {request}=await call<{request:Device|null}>('pending',{auth:token},apple.session)
  return request
}
export async function approve(apple:Identity,secret:string,device:Device) {
  const {id,publicKey}=device
  const pair=await crypto.subtle.generateKey(algorithm,false,['deriveBits'])
  const key=await wrappingKey(pair.privateKey,decode(publicKey),id)
  const iv=crypto.getRandomValues(new Uint8Array(12))
  const ciphertext=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:bytes(id)},key,decode(secret))
  const blob=new Uint8Array(125)
  blob.set(new Uint8Array(await crypto.subtle.exportKey('raw',pair.publicKey)))
  blob.set(iv,65)
  blob.set(new Uint8Array(ciphertext),77)
  await call('approve',{auth:(await keys(secret)).token,id,envelope:base64(blob)},apple.session)
}

export async function migrate(login:Identity, previous:Identity, key:string) {
  await call('migrate',{previous:previous.session, auth:(await keys(key)).token},login.session)
}
type Sessions = {current:string, devices:{id:string,platform:string,created:number,expires:number}[]}
export const listDevices = (login:Identity) => call<Sessions>('devices',{},login.session)
export const revoke = (login:Identity,id:string) => call('revoke',{id},login.session)
