export interface Account {
  id: string
  issuer: string
  account: string
  secret: string
  digits: number
  algorithm: 'SHA1' | 'SHA256' | 'SHA512'
  period: number
  createdAtMs: number
}
export interface Vault {format: 1, accounts: Account[], deleted: string[]}

export function base64(bytes: Uint8Array) {
  let result = ''
  for (const byte of bytes) result += String.fromCharCode(byte)
  return btoa(result)
}
export function decode(text: string) {
  const bytes = Uint8Array.from(atob(text), c => c.charCodeAt(0))
  if (base64(bytes) !== text) throw new Error('잘못된 인코딩이에요.')
  return bytes
}

function fromBase32(input: string) {
  const text = input.trim().toUpperCase().replace(/[\s-]/g, '').replace(/=+$/, '')
  const invalid = new Error('Base32 비밀 키를 확인해 주세요.')
  if (!text || [1, 3, 6].includes(text.length % 8)) throw invalid
  let buffer = 0, bits = 0
  const bytes: number[] = []
  for (const c of text) {
    const index = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c)
    if (index < 0) throw invalid
    buffer = (buffer << 5) | index
    bits += 5
    if (bits >= 8) {
      bits -= 8
      bytes.push((buffer >> bits) & 255)
    }
  }
  if (buffer & ((1 << bits) - 1)) throw invalid
  return base64(new Uint8Array(bytes))
}

export function validate(value: Vault): Vault {
  const error = new Error('보관함 형식이 올바르지 않아요.')
  if (value.format !== 1 || !Array.isArray(value.accounts) || !Array.isArray(value.deleted)) throw error
  const seen = new Set<string>()
  function id(text: string) {
    if (typeof text !== 'string' || !/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(text)) throw error
    const uuid = text.toLowerCase()
    if (seen.has(uuid)) throw error
    seen.add(uuid)
    return uuid
  }
  const accounts = value.accounts.map(a => {
    if (typeof a.issuer !== 'string' || typeof a.account !== 'string' ||
        !['SHA1','SHA256','SHA512'].includes(a.algorithm) ||
        !Number.isSafeInteger(a.period) || a.period < 1 || !Number.isSafeInteger(a.createdAtMs) ||
        !Number.isInteger(a.digits) || a.digits < 1 || a.digits > 9 ||
        typeof a.secret !== 'string' || !decode(a.secret).length) throw error
    return {...a, id: id(a.id)}
  })
  return {format: 1, accounts, deleted: value.deleted.map(id)}
}

export function makeAccount(key: string, issuer: string, account: string, algorithm: string, digits: number, period: number): Account {
  if (/^otpauth:/i.test(key)) {
    let url: URL
    try { url = new URL(key) } catch { throw new Error('OTP 주소를 확인해 주세요.') }
    if (url.host.toLowerCase() !== 'totp') throw new Error('시간 기반 TOTP만 지원해요.')
    const query = new URLSearchParams(url.search.replaceAll('+', '%2B'))
    const param = (name: string) => [...query].find(([k]) => k.toLowerCase() === name)?.[1]
    const label = decodeURIComponent(url.pathname.slice(1))
    const separator = label.indexOf(':')
    issuer = param('issuer') || (separator < 0 ? '' : label.slice(0, separator))
    account = label.slice(separator + 1)
    key = param('secret') || ''
    digits = Number(param('digits') ?? 6)
    period = Number(param('period') ?? 30)
    algorithm = (param('algorithm') ?? 'SHA1').toUpperCase()
  }
  if (!issuer.trim() && !account.trim()) throw new Error('서비스 또는 계정 이름을 입력해 주세요.')
  const entry = {id: crypto.randomUUID(), issuer: issuer.trim(), account: account.trim(),
    secret: fromBase32(key), digits, period, algorithm: algorithm as Account['algorithm'], createdAtMs: Date.now()}
  return validate({format: 1, accounts: [entry], deleted: []}).accounts[0]
}

export async function totp(a: Account, seconds: number) {
  const key = await crypto.subtle.importKey('raw', decode(a.secret),
    {name: 'HMAC', hash: a.algorithm.replace('SHA', 'SHA-')}, false, ['sign'])
  const counter = new DataView(new ArrayBuffer(8))
  counter.setBigUint64(0, BigInt(Math.floor(seconds / a.period)))
  const mac = new DataView(await crypto.subtle.sign('HMAC', key, counter))
  const offset = mac.getUint8(mac.byteLength - 1) & 15
  const value = mac.getUint32(offset) & 0x7fffffff
  return String(value % 10 ** a.digits).padStart(a.digits, '0')
}
