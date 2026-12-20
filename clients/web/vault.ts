import {native} from './bridge'
import {base64, decode, validate, type Vault} from './otp'

export type Identity = {owner:string, session:string, existing:boolean, expires:number}
export interface State {
  doc: Vault
  link?: {key: string, revision: number, dirty: boolean, moved: boolean, apple?: Identity}
  pendingKey?: string
  pendingOwner?: string
}
export type Lock = {key: CryptoKey, salt: string}
const bytes = (s: string) => new TextEncoder().encode(s)
const random = (length: number) => crypto.getRandomValues(new Uint8Array(length))
export const recoveryKey = () => base64(random(32))
const limit = 262144

async function seal(data: unknown, key: CryptoKey, aad: string) {
  const iv = random(12)
  const cipher = await crypto.subtle.encrypt({name:'AES-GCM', iv, additionalData: bytes(aad)}, key,
    bytes(JSON.stringify(data)))
  const out = new Uint8Array(12 + cipher.byteLength)
  out.set(iv)
  out.set(new Uint8Array(cipher), 12)
  return base64(out)
}
async function open(body: string, key: CryptoKey, aad: string) {
  const data = decode(body)
  const plain = await crypto.subtle.decrypt({name:'AES-GCM', iv: data.slice(0,12),
    additionalData: bytes(aad)}, key, data.slice(12))
  return JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(plain))
}

export async function passwordLock(password: string, salt = base64(random(16))): Promise<Lock> {
  const material = await crypto.subtle.importKey('raw', bytes(password), 'PBKDF2', false, ['deriveKey'])
  const key = await crypto.subtle.deriveKey({name:'PBKDF2', salt:decode(salt), iterations:600000, hash:'SHA-256'},
    material, {name:'AES-GCM', length:256}, false, ['encrypt','decrypt'])
  return {key, salt}
}

export async function load(password?: string): Promise<{state: State, lock?: Lock} | null> {
  const raw = await native<string | null>('load')
  if (raw === null) return {state:{doc:{format:1, accounts:[], deleted:[]}}}
  const saved = JSON.parse(raw)
  if (saved.salt && !password) return null
  const lock = saved.salt ? await passwordLock(password!, saved.salt) : undefined
  const state: State = lock ? await open(saved.cipher, lock.key, 'UniOTP/local/1') : saved
  state.doc = validate(state.doc)
  if (state.link && (!Number.isSafeInteger(state.link.revision) || state.link.revision < 1)) throw Error()
  return {state, lock}
}
export async function persist(state: State, lock?: Lock) {
  const value = lock ? {salt:lock.salt, cipher:await seal(state, lock.key, 'UniOTP/local/1')} : state
  await native('save', {data: JSON.stringify(value)})
}

export async function keys(value: string) {
  let raw
  try {raw = decode(value)} catch {raw = null}
  if (raw?.length !== 32) throw new Error('복구 키를 확인해 주세요.')
  const material = await crypto.subtle.importKey('raw', raw, 'HKDF', false, ['deriveBits','deriveKey'])
  const spec = (info:string) => ({name:'HKDF', hash:'SHA-256', salt:bytes('UniOTP/v1'), info:bytes(info)})
  const auth = await crypto.subtle.deriveBits(spec('authentication'), material, 256)
  const token = Array.from(new Uint8Array(auth), b => b.toString(16).padStart(2,'0')).join('')
  const key = await crypto.subtle.deriveKey(spec('encryption'), material, {name:'AES-GCM', length:256},
    false, ['encrypt','decrypt'])
  return {key, token}
}

interface Response {status: number, tag: string, body: string}
let cooldown = 0
async function request(args: object) {
  if (Date.now() < cooldown) throw new Error('잠시 후 다시 동기화해 주세요.')
  const result = await native<Response>('request', args)
  switch (result.status) {
    case 401: throw new Error('Apple 계정으로 다시 로그인해 주세요.')
    case 409: throw new Error('이미 등록된 보관함이에요. 다시 로그인해 주세요.')
    case 403: throw new Error('사용할 수 없는 초대 코드예요. 등록한 적이 있다면 복구 키로 연결해 주세요.')
    case 404: throw new Error('이 복구 키의 보관함을 찾지 못했어요.')
    case 412: throw new Error('다른 기기의 변경을 다시 확인할게요.')
    case 429: cooldown = Date.now() + 60000; throw new Error('요청이 많아 1분 뒤 다시 시도할게요.')
  }
  const revision = Number(result.tag?.slice(1,-1))
  if (!Number.isSafeInteger(revision) || revision < 1 || result.tag !== '"' + revision + '"')
    throw new Error('서버의 버전을 확인할 수 없어요.')
  return {...result, revision}
}

async function fetchVault(secret: string, known = 0, apple?: Identity) {
  const {token, key} = await keys(secret)
  const reply = await request({method:'GET', token, revision:known, session:apple?.session})
  if (reply.status === 304 && reply.revision === known && known) return null
  if (reply.status !== 200 || reply.revision <= known || decode(reply.body).length > limit)
    throw new Error('이전 버전이거나 잘못된 응답이에요.')
  const doc = validate(await open(reply.body, key, 'UniOTP/v1/' + reply.revision))
  return {doc, revision:reply.revision}
}

async function write(secret: string, doc: Vault, current: number, invite?: string, apple?:Identity) {
  const {token,key} = await keys(secret)
  const revision = current + 1
  const body = await seal(validate(doc), key, 'UniOTP/v1/' + revision)
  if (decode(body).length > limit) throw new Error('보관함 용량을 초과했어요.')
  const reply = await request({method:current === 0 ? 'POST' : 'PUT', invite, session:apple?.session, token, revision:current, body})
  if (reply.status !== (invite ? 201 : 204) || reply.revision !== revision)
    throw new Error('저장 결과를 확인하지 못했어요.')
  return revision
}

function linked(doc: Vault, key: string, revision: number, apple?:Identity): State {
  return {doc, link:{key, revision, apple, dirty:false, moved:false}}
}
export async function create(state: State, invite: string) {
  if (!/^[0-9a-f]{64}$/i.test(invite) || !state.pendingKey) throw new Error('초대 코드를 확인해 주세요.')
  const doc = {...state.doc, deleted:[]}
  return linked(doc, state.pendingKey, await write(state.pendingKey, doc, 0, invite.toLowerCase()))
}
export async function createApple(state: State, apple: Identity) {
  if (state.pendingOwner !== apple.owner || !state.pendingKey) throw Error()
  const doc = {...state.doc, deleted:[]}
  return linked(doc,state.pendingKey,await write(state.pendingKey,doc,0,undefined,apple),apple)
}
export async function join(secret: string, apple?:Identity) {
  const remote = await fetchVault(secret,0,apple)
  if (!remote) throw new Error('연결할 수 없어요.')
  return linked(remote.doc, secret, remote.revision,apple)
}

// Accounts are immutable. Union explicit deletions and new IDs. An intentional
// local reorder wins only for surviving rows, with remote additions appended.
export function merge(local: Vault, remote: Vault, moved: boolean): Vault {
  const deleted = new Set([...local.deleted, ...remote.deleted])
  const available = new Map([...local.accounts, ...remote.accounts].map(a => [a.id, a]))
  const order = moved ? [local, remote] : [remote, local]
  const ids = new Set(order.flatMap(v => v.accounts.map(a => a.id)))
  return {format:1, deleted:[...deleted], accounts:[...ids].filter(id => !deleted.has(id)).map(id => available.get(id)!)}
}
export async function sync(state: State): Promise<State> {
  const link = state.link!
  const remote = await fetchVault(link.key, link.revision,link.apple)
  if (!link.dirty) return remote ? linked(remote.doc, link.key, remote.revision,link.apple) : state
  const doc = remote ? merge(state.doc, remote.doc, link.moved) : state.doc
  const revision = await write(link.key, doc, remote?.revision ?? link.revision,undefined,link.apple)
  return linked(doc, link.key, revision,link.apple)
}
