import {createIcons, Settings, Plus, LockKeyhole, Cloud, ScanQrCode, ScanLine, Image,
  ChevronRight, X, RefreshCw, Eye, ArrowUp, ArrowDown, Ellipsis} from 'lucide'
import * as mobile from './android/screen'
import * as apple from './apple'
import {native} from './bridge'
import {makeAccount, totp, type Account} from './otp'
import {reorder} from './reorder'
import {scanner} from './qr'
import {load, persist, passwordLock, sync, create, join, merge, recoveryKey, createApple, type Identity, type Lock, type State} from './vault'

createIcons({icons:{Settings,Plus,LockKeyhole,Cloud,ScanQrCode,ScanLine,Image,ChevronRight,
  X,RefreshCw,Eye,ArrowUp,ArrowDown,Ellipsis,...(ANDROID ? mobile.icons : {})}, inTemplates:true})

const el = (id:string) => document.getElementById(id)!
const input = (id:string) => el(id) as HTMLInputElement
const dialog = (id:string) => el(id) as HTMLDialogElement
const activeDialog = () => document.querySelector<HTMLDialogElement>('dialog[open]')
const show = (id:string, visible:boolean) => el(id).hidden = !visible
const value = (id:string) => input(id).value.trim()
const now = () => Math.floor(Date.now()/1000)
const list = el('list')
const toast = el('toast')
let toastTimer = 0
function notify(message:string) {
  (activeDialog() || document.body).append(toast)
  if (ANDROID) toast.classList.toggle('copied',message==='복사됨')
  toast.textContent = message
  toast.hidden = false
  clearTimeout(toastTimer)
  toastTimer = window.setTimeout(() => toast.hidden = true, ANDROID ? 1600 : 2700)
}
function describe(error:unknown) {
  return error instanceof Error && /[가-힣]/.test(error.message) ? error.message : '작업을 완료하지 못했어요. 입력과 연결을 확인해 주세요.'
}

let state: State | undefined
let lock: Lock | undefined
let saving = false
let syncing = false
let connecting = false
let syncError = ''
let selected = ''
let confirmAction: (() => void) | undefined
let session = 0
let proof = ''
let identity:Identity | undefined
let pairing:Awaited<ReturnType<typeof apple.deviceRequest>> | undefined
let checking = false

function close() {
  const current = activeDialog()
  if (!current) return
  qr.stop()
  current.querySelectorAll('form').forEach(f => f.reset())
  for (const field of current.querySelectorAll('input[type=password],#key,#photo')) (field as HTMLInputElement).value = ''
  toast.hidden = true
  document.body.append(toast)
  current.close()
  confirmAction = undefined
}
function open(id:string) {
  close()
  dialog(id).showModal()
  if (ANDROID) dialog(id).scrollTop = 0
}
for (const d of document.querySelectorAll('dialog')) {
  d.addEventListener('cancel', e => { e.preventDefault(); close() })
}
document.querySelectorAll('[data-close]').forEach(b => {
  if (!ANDROID || !b.closest('#vault')) b.addEventListener('click', close)
})
function confirmChange(title:string, detail:string, action:()=>void) {
  open('confirm')
  el('question').textContent = title
  el('detail').textContent = detail
  confirmAction = action
}
el('yes').onclick = () => { const action = confirmAction; close(); action?.() }
function submit(id:string, action:()=>Promise<void>) {
  const form = el(id) as HTMLFormElement
  form.onsubmit = async e => {
    e.preventDefault()
    const button = form.querySelector<HTMLButtonElement>('button[type=submit],button:not([type])')!
    if (button.disabled) return
    button.disabled = true
    try { await action() } catch (e) { notify(describe(e)) }
    finally { button.disabled = false }
  }
}

// A server reply can commit only against the exact snapshot it started with.
async function save(next: State, protection: Lock | null | undefined = lock) {
  if (!state || saving) throw new Error('저장이 끝난 후 다시 시도해 주세요.')
  const epoch = session
  saving = true
  try {
    await persist(next, protection ?? undefined)
    if (session !== epoch) throw Error()
    state = next
    lock = protection ?? undefined
    render()
  } finally { saving = false }
}

function status() {
  if (!state) return
  const link = state.link
  const text = connecting ? '연결 중' : !link ? '이 기기에 저장' : syncError ? '동기화 대기' :
    link.dirty ? '변경 사항 저장 중' : '동기화 켜짐'
  el('status').querySelector('span')!.textContent = ANDROID && link?.apple && !link.dirty && !syncError
    ? 'Apple 계정 연결됨' : text
  el('status').classList.toggle('bad', !!syncError)
  el('syncText').textContent = syncError || (link ? '연결됨 · 보관함 버전 ' + link.revision : text)
  if (ANDROID) mobile.status(!!link?.apple,!state.doc.accounts.length,!!syncError,syncing)
  else show('connect', !link)
  show('apple', !link || !!link.apple)
  show('appleCode', !!proof)
  show('pending', !!link?.apple)
  show('signIn', !link || !!link.apple)
  el('signIn').textContent = link?.apple ? 'Apple 계정으로 다시 로그인' : 'Apple로 로그인'
  show('first', !link && !!identity && !identity.existing)
  show('pair', !link && !!identity?.existing)
  show('mergeRow', !!state.doc.accounts.length)
  show('receive',!!pairing)
  el('match').textContent = pairing?.code || ''
  show('offline', !link && !identity && !proof && !state.pendingOwner)
  show('online', !!link)
  show('join', state.doc.accounts.length === 0)
  show('noJoin', state.doc.accounts.length !== 0)
  show('backup', !!link || !!state.pendingKey)
  show('resume', !!state.pendingKey && !state.pendingOwner)
  for (const id of ['join','create','resume','disconnect','syncNow']) {
    const btn = el(id).querySelector('button') || el(id)
    ;(btn as HTMLButtonElement).disabled = connecting || (id === 'syncNow' && syncing)
  }
}

async function refresh(manual = false) {
  if (!state?.link || document.hidden || drag.busy() || syncing || saving || connecting) return
  if (state.link.apple && state.link.apple.expires <= now()) {
    syncError='Apple 계정으로 다시 로그인해 주세요.'
    status()
    return
  }
  const original = state
  syncing = true
  status()
  try {
    const next = await sync(original)
    if (state !== original || saving || drag.busy()) return
    if (next !== original) await save(next)
    syncError = ''
    if (manual) notify('동기화했어요.')
  } catch (error) {
    if (state === original) syncError = describe(error)
  } finally { syncing = false; status() }
}

async function change(accounts:Account[], removed?:string, moved=false) {
  if (!state) return
  if (connecting) throw new Error('보관함 연결이 끝난 후 다시 시도해 주세요.')
  const {link,doc} = state
  const deleted = removed ? [...doc.deleted, removed] : doc.deleted
  const next = {...state, doc:{...doc, accounts, deleted}}
  if (link) next.link = {...link, dirty:true, moved:link.moved || moved}
  await save(next)
  void refresh()
}

async function move(from:number,to:number) {
  if (!state) return
  const accounts = [...state.doc.accounts]
  if (!accounts[from] || !accounts[to] || from === to) return
  accounts.splice(to,0,accounts.splice(from,1)[0])
  try { await change(accounts,undefined,true) } catch (error) { notify(describe(error)) }
}
const drag = reorder(list, move)
const label = (a:Account) => a.issuer || a.account || 'OTP'
function options(a:Account) {
  const accounts = state!.doc.accounts
  selected = a.id
  el('selected').textContent = label(a)
  input('up').disabled = accounts[0] === a
  input('down').disabled = accounts.at(-1) === a
  open('action')
}
for (const [id, step] of [['up',-1],['down',1]] as const) {
  el(id).onclick = () => {
    const index = state!.doc.accounts.findIndex(a => a.id === selected)
    close()
    if (index >= 0) void move(index,index+step)
  }
}
el('delete').onclick = () => promptDelete(selected)
function promptDelete(id:string) {
  const account = state!.doc.accounts.find(a => a.id === id)
  if (!account) {close(); return}
  confirmChange('계정을 삭제할까요?', label(account) + ' 계정의 인증 코드는 복구할 수 없어요.', () => {
    if (!state?.doc.accounts.some(a => a.id === account.id)) return
    change(state.doc.accounts.filter(a => a.id !== account.id), account.id).catch(e => notify(describe(e)))
  })
}

async function copy(text:string) {
  try { await native('copy', {text}); notify(ANDROID ? '복사됨' : '클립보드에 복사했어요.') }
  catch (e) {notify(describe(e))}
}
function render() {
  if (!state) return
  const accounts = state.doc.accounts
  drag.cancel()
  show('app',true)
  show('gate',false)
  show('lock',!!lock)
  show('empty',accounts.length === 0)
  show('list',accounts.length > 0)
  if (!ANDROID) el('count').textContent = '인증 코드' + (accounts.length ? '  ' + accounts.length : '')
  const rows = accounts.map(a => {
    const template = el('row') as HTMLTemplateElement
    const row = template.content.firstElementChild!.cloneNode(true) as HTMLElement
    row.querySelector('.avatar')!.textContent = Array.from(label(a))[0].toUpperCase()
    row.querySelector('strong')!.textContent = label(a)
    row.querySelector('small')!.textContent = a.issuer ? a.account : ''
    row.querySelector('bdi')!.classList.toggle('long',a.digits > 7)
    row.querySelector<HTMLButtonElement>('.code')!.onclick = async () => {
      try { await copy(await totp(a,now())) } catch { notify('코드를 만들지 못했어요.') }
    }
    row.querySelector<HTMLButtonElement>('.more')!.onclick = () => options(a)
    if (ANDROID) mobile.decorateRow(row,()=>promptDelete(a.id))
    return row
  })
  list.replaceChildren(...rows)
  status()
  tick()
}
function tick() {
  const seconds = now()
  state?.doc.accounts.forEach((a,i) => {
    const row = list.children[i] as HTMLElement
    const remaining = a.period - seconds % a.period
    row.classList.toggle('urgent',remaining <= 5)
    if (ANDROID) mobile.ring(row,remaining,a.period)
    else row.style.setProperty('--progress', (remaining/a.period*100)+'%')
    row.querySelector('.ring span')!.textContent = String(remaining)
    const counter = String(Math.floor(seconds/a.period))
    if (row.dataset.counter === counter) return
    row.dataset.counter = counter
    const text = row.querySelector('bdi')!
    totp(a,seconds).then(code => {
      if (row.dataset.counter !== counter) return
      const half = Math.floor(code.length/2)
      text.textContent = code.slice(0,half) + '\u2009' + code.slice(half)
    }).catch(() => {text.textContent = '—'})
  })
}

function parse() {
  return makeAccount(value('secret'), value('issuer'), value('account'), value('algorithm'),
    Number(value('digits')), Number(value('period')))
}
function updateLabel() {
  const uri = /^otpauth:/i.test(value('secret'))
  show('manual', !uri)
  show('decoded',uri)
  input('digits').disabled = input('period').disabled = uri
  if (ANDROID) {
    const ready = !!value('secret') && (uri || !!(value('issuer') || value('account')))
    mobile.updateEditor(uri, ready)
  }
  if (uri) {
    try {
      const a = parse()
      el('decoded').textContent = [a.issuer,a.account,a.algorithm,a.digits+'자리',a.period+'초'].filter(Boolean).join(' · ')
    } catch (e) {el('decoded').textContent = describe(e)}
  }
}
const qr = scanner(el('preview') as HTMLVideoElement, data => {
  if (ANDROID) mobile.manual()
  if (!/^otpauth:\/\/totp\//i.test(data)) {notify('시간 기반 OTP용 QR 코드가 아니에요.'); return}
  input('secret').value = data
  updateLabel()
},notify)
if (!ANDROID) input('secret').oninput = updateLabel
el('camera').onclick = qr.camera
el('gallery').onclick = () => { qr.stop(); input('photo').click() }
input('photo').onchange = () => {
  const file = input('photo').files?.[0]
  input('photo').value = ''
  if (file) void qr.image(file)
}
el('start').onclick = el('add').onclick = () => { open('editor'); updateLabel() }
submit('new', async () => {
  const entry = parse()
  const rows = state!.doc.accounts
  if (rows.some(a => a.secret === entry.secret && a.issuer === entry.issuer && a.account === entry.account))
    throw new Error('이미 등록한 계정이에요.')
  await change([...rows,entry])
  close()
  list.scrollTop = list.scrollHeight
})

function vaultScreen() {
  open('vault')
  show('key',false)
  show('copyKey',false)
  status()
}
el('status').onclick = el('vaultButton').onclick = vaultScreen
if (!ANDROID) el('connect').onclick = vaultScreen
el('syncNow').onclick = () => refresh(true)
async function connect(kind:'create'|'join'|'resume') {
  if (!state || state.link || connecting || saving) return
  const epoch = session
  const invite = value('invite')
  const recovery = value('recovery')
  if (state.pendingOwner || (kind === 'join' && state.doc.accounts.length)) throw Error()
  if (kind === 'create' && !/^[\da-f]{64}$/i.test(invite)) throw new Error('초대 코드를 확인해 주세요.')
  connecting = true
  status()
  try {
    if (kind === 'create' && !state.pendingKey) await save({...state,pendingKey:recoveryKey()})
    const snapshot = state
    const result = kind === 'create' ? await create(snapshot,invite)
      : await join(kind === 'join' ? recovery : snapshot.pendingKey!)
    if (session !== epoch || state !== snapshot) return
    if (kind === 'resume') {
      result.doc = merge(snapshot.doc, result.doc, true)
      result.link!.dirty = true
    }
    await save(result)
    syncError = ''
    if (activeDialog() === dialog('vault')) vaultScreen()
    notify(kind === 'create' ? '등록했어요. 복구 키를 따로 보관하세요.' : '보관함을 연결했어요.')
  } finally { connecting = false; status() }
}
submit('create', () => connect('create'))
submit('join', () => connect('join'))
el('resume').onclick = () => connect('resume').catch(e => notify(describe(e)))
el('reveal').onclick = () => {
  const visible = input('key').hidden
  input('key').value = visible ? state?.link?.key || state?.pendingKey || '' : ''
  show('key',visible)
  show('copyKey',visible)
}
el('copyKey').onclick = () => copy(value('key'))
el('disconnect').onclick = () => confirmChange('동기화를 해제할까요?',
  '계정은 이 기기와 서버에 남아요. 다시 연결하려면 복구 키가 필요해요.', async () => {
    if (!state?.link || syncing || state.link.dirty) { notify('동기화가 끝난 후 다시 시도해 주세요.'); return }
    try {
      const old = state.link.apple
      await save({doc:state.doc})
      if (old) void apple.logout(old).catch(()=>{})
      identity = pairing = undefined
      proof = ''
      syncError = ''
      status()
    } catch (e) {notify(describe(e))}
  })

el('settings').onclick = () => {
  if (ANDROID) mobile.options(!!lock)
  open('options')
  show('current', !!lock)
  show('removePass', !!lock)
  input('current').required = !!lock
}
async function protect(remove:boolean) {
  const snapshot = state
  if (!snapshot) return
  const password = input('pass').value
  if (!remove && (password.length < 8 || password !== input('confirmPass').value))
    throw new Error('새 비밀번호 두 개가 같은지 확인해 주세요.')
  if (lock) {
    try {
      if (!await load(input('current').value)) throw Error()
    } catch { throw new Error('현재 비밀번호를 확인해 주세요.') }
  }
  const nextLock = remove ? null : await passwordLock(password)
  if (snapshot !== state || activeDialog() !== dialog('options')) throw new Error('변경 사항이 있어요. 다시 시도해 주세요.')
  await save(snapshot, nextLock)
  close()
  notify(remove ? '앱 잠금을 해제했어요.' : '앱 비밀번호를 설정했어요.')
}
submit('protect',() => protect(false))
el('removePass').onclick = () => protect(true).catch(e => notify(describe(e)))

async function start(password?:string) {
  const epoch = session
  try {
    const loaded = await load(password)
    if (epoch !== session) return
    if (!loaded) {
      show('unlock',true)
      el('notice').textContent = '앱 비밀번호를 입력해 주세요.'
      return
    }
    state = loaded.state
    lock = loaded.lock
    render()
    if (ANDROID) void mobile.launch(!lock && !state.link && !state.doc.accounts.length && !state.pendingKey && !proof)
      .catch(() => notify('화면 설정을 읽지 못했어요.'))
    if (proof) vaultScreen()
    void refresh()
  } catch {
    if (password) el('notice').textContent = '비밀번호 또는 저장된 보관함을 확인해 주세요.'
    else {
      el('notice').textContent = '기기 보관함을 열지 못했어요. 기존 자료는 덮어쓰지 않았어요.'
      show('retry',true)
    }
  }
}
function hideApp() {
  qr.stop()
  if (!lock) {
    if (dialog('vault').open || dialog('options').open) close()
    if (!state && !input('unlock').hidden) session++
    return
  }
  session++
  identity = pairing = undefined
  input('allowMerge').checked=false
  close()
  toast.hidden = true
  el('decoded').textContent = el('selected').textContent = el('detail').textContent = ''
  drag.cancel()
  state = undefined
  lock = undefined
  list.replaceChildren()
  show('app',false)
  show('gate',true)
  show('unlock',true)
  el('notice').textContent = '앱 비밀번호를 입력해 주세요.'
}
submit('unlock', async () => {
  const password = input('password').value
  input('password').value = ''
  await start(password)
})
el('retry').onclick = () => location.reload()
el('lock').onclick = hideApp
const mobileBack = ANDROID ? mobile.setup({
  open,close,notify,stop:qr.stop,camera:qr.camera,update:updateLabel,
  refresh:()=>state?.link ? void refresh(true) : vaultScreen()
}) : undefined
Object.assign(window, {hideApp, back: () => {
  if (mobileBack?.()) return true
  if (!activeDialog()) return false
  close()
  return true
}})
document.addEventListener('visibilitychange', () => {
  if (document.hidden) { if (!window.UniOTP) hideApp() }
  else {
    if (state && proof && !activeDialog()) vaultScreen()
    tick()
    void refresh()
  }
})
window.setInterval(() => void refresh(), 4000)
function clock() { if (!document.hidden) tick(); setTimeout(clock, 1010 - Date.now()%1000) }
clock()
void start()

function onApple(id:string, action:()=>Promise<void>) {
  el(id).onclick = async () => {
    const control = input(id)
    if (control.disabled || connecting) return
    control.disabled = true
    try { await action() } catch (e) { notify(describe(e)) }
    finally { control.disabled = false; status() }
  }
}
onApple('signIn',async () => {
  identity=undefined
  pairing=undefined
  input('allowMerge').checked=false
  proof = await apple.startLogin()
  input('pin').value = ''
})
submit('appleCode',async () => {
  const epoch=session
  const login=await apple.finishLogin(proof,value('pin'))
  proof=''
  input('pin').value=''
  status()
  if (!state || epoch!==session) return
  if (state.link) {
    if (state.link.apple?.owner!==login.owner) throw new Error('연결된 Apple 계정과 달라요.')
    await save({...state,link:{...state.link,apple:login}})
    syncError=''
    status()
    void refresh()
    return
  }
  identity=login
  pairing=undefined
  input('allowMerge').checked=false
  status()
  if (login.existing && state.pendingOwner===login.owner && state.pendingKey) {
    await linkApple(state.pendingKey,true)
  }
})

async function linkApple(key?:string,recovering=false) {
  if (!state || !identity || state.link || saving || connecting) return
  const auth=identity, epoch=session
  if (key && state.doc.accounts.length && !recovering && !input('allowMerge').checked)
    throw new Error('이 기기 계정을 병합할지 확인해 주세요.')
  connecting=true
  try {
    if (!key && state.pendingOwner!==auth.owner)
      await save({...state,pendingKey:recoveryKey(),pendingOwner:auth.owner})
    const current=state
    const result=key ? await join(key,auth) : await createApple(current,auth)
    if (state!==current || session!==epoch) return
    if (key && (current.doc.accounts.length || recovering)) {
      const local = recovering ? current.doc : {...current.doc,deleted:[]}
      result.doc=merge(local,result.doc,false)
      result.link!.dirty=true
    }
    await save(result)
    pairing=identity=undefined
    syncError=''
    if (dialog('vault').open) vaultScreen()
    notify('연결했어요. 복구 키를 따로 보관하세요.')
  } finally { connecting=false; status() }
}
onApple('register',()=>linkApple())
submit('restore',()=>linkApple(value('restoreKey')))
onApple('ask',async () => {
  if (!identity) return
  if (state?.doc.accounts.length && !input('allowMerge').checked) throw new Error('계정 병합 여부를 확인해 주세요.')
  const current=identity
  const device=await apple.deviceRequest(current)
  if (current===identity) pairing=device
})
async function receive(manual=true) {
  if (!pairing || checking || !state || !identity || !dialog('vault').open) return
  const waiting=pairing
  checking=true
  try {
    const key=await waiting.receive()
    if (waiting!==pairing || !dialog('vault').open) return
    if (key) await linkApple(key)
    else if (manual) notify('아직 승인 대기 중이에요.')
  } finally {checking=false}
}
onApple('receive',()=>receive())
setInterval(()=>{if (!document.hidden) void receive(false).catch(()=>{})},3000)
onApple('pending',async () => {
  const link=state?.link
  if (!link?.apple) return
  const device=await apple.pending(link.apple,link.key)
  if (!device) {notify('대기 중인 요청이 없어요.');return}
  const code=await apple.fingerprint(device.publicKey)
  if (link!==state?.link || !dialog('vault').open) return
  confirmChange(code,'새 기기의 번호와 정확히 일치하는지 확인하세요. 승인하면 모든 계정을 읽고 변경할 수 있어요.',async () => {
    try {
      if (state?.link?.apple?.session!==link.apple?.session) return
      await apple.approve(link.apple!,link.key,device)
      notify('기기 연결을 승인했어요.')
    } catch (e) {notify(describe(e))}
  })
})
