import {releaseUpdates} from './releases'
import {createIcons, Settings, Plus, LockKeyhole, Cloud, ScanQrCode, ScanLine, Image,
  ChevronRight, X, RefreshCw, Eye, ArrowUp, ArrowDown, Ellipsis} from 'lucide'
import * as mobile from './android/screen'
import * as accountAPI from './account'
import {native} from './bridge'
import {makeAccount, totp, type Account} from './otp'
import {reorder} from './reorder'
import {scanner} from './qr'
import {load, persist, passwordLock, sync, join, merge, recoveryKey, createAccount, type Identity, type Lock, type State} from './vault'

createIcons({icons:{Settings,Plus,LockKeyhole,Cloud,ScanQrCode,ScanLine,Image,ChevronRight,
  X,RefreshCw,Eye,ArrowUp,ArrowDown,Ellipsis,...(ANDROID ? mobile.icons : {})}, inTemplates:true})

const el = (id:string) => document.getElementById(id)!
const input = (id:string) => el(id) as HTMLInputElement
const dialog = (id:string) => el(id) as HTMLDialogElement
const activeDialog = () => dialog('releasePrompt').open ? dialog('releasePrompt') : dialog('approval').open ? dialog('approval') : document.querySelector<HTMLDialogElement>('dialog[open]')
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
let mailProof = ''
let mailTo = ''
let authMode: accountAPI.Mode = 'login'
let authGeneration = 0
let identity:Identity | undefined
let pairing:Awaited<ReturnType<typeof accountAPI.deviceRequest>> | undefined
let checking = false
let requesting = false
let usingKey = false
let pairDeadline = 0
let lastPrompt = ''
let checkingIncoming = false
let authenticating = false
let mailDeadline = 0

// A local document alone is never enough to show codes. An already linked
// installation still works offline, including when its sync session expires.
function linked() { return !!state?.link?.apple?.email }
function hasOriginals() { return !!state && !state.disconnected && !state.link?.apple && !!state.doc.accounts.length }

function close() { dismissDialog(false) }
function dismissDialog(preserveLogin:boolean) {
  const current = activeDialog()
  if (!current) return
  if (current.id === 'vault') {
    if (!preserveLogin) stopAuth()
    else { authGeneration++; input('authFields').disabled=false }
  }
  if (current.id === 'vault' && !connecting && identity && !state?.link?.apple) {
    abandonLogin()
  }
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
  const text = connecting ? '연결 중' : !linked() ? '로그인 필요' : syncError ? '동기화 대기' :
    link?.dirty ? '변경 사항 저장 중' : '동기화 켜짐'
  if (ANDROID) mobile.status(!state.doc.accounts.length,!!syncError,syncing)
  else {
    el('status').querySelector('span')!.textContent = text
    el('status').classList.toggle('bad', !!syncError)
  }
  el('syncText').textContent = syncError || text
  show('syncText', !authenticating && (!!link || connecting))
  show('accountForm', authenticating)
  show('signIn', !authenticating && !identity && (!linked() || needsLogin()))
  el('signIn').textContent = 'UniOTP 로그인'
  el('accountEmail').textContent = link?.apple?.email || ''
  show('accountEmail', !!link?.apple?.email)
  show('devices', !!link?.apple?.email && !needsLogin())
  show('disconnect', linked() && !authenticating)
  input('allowMerge').disabled = connecting
  input('useKey').disabled = connecting
  const first=!linked() && !!identity && !identity.existing
  show('first', first)
  el('register').textContent=connecting ? '연결 중…' : hasOriginals() ? '연결' : '다시 시도'
  input('register').disabled=connecting
  el('copyNotice').textContent=hasOriginals() ? '기존 OTP를 암호화해 '+(identity?.email || '')+' 계정에 연결해요.' : ''
  show('copyNotice',hasOriginals())
  show('pair', !linked() && !!identity?.existing)
  show('mergeRow', hasOriginals())
  show('waiting',!!pairing)
  show('ask',!pairing && !requesting)
  el('ask').textContent = usingKey ? '기기 승인으로 연결' : '다시 요청'
  show('useKey', !usingKey && !requesting)
  show('restore',usingKey)
  input('cancelPair').disabled = connecting
  el('match').textContent = pairing?.code || ''
  show('online', linked() && !authenticating)
  show('backup', linked() && !authenticating)
  for (const id of ['disconnect','syncNow']) {
    const btn = el(id).querySelector('button') || el(id)
    ;(btn as HTMLButtonElement).disabled = connecting || (id === 'syncNow' && syncing)
  }
}

async function refresh(manual = false) {
  if (!linked() || !state?.link || document.hidden || drag.busy() || syncing || saving || connecting) return
  if (state.link.apple && state.link.apple.expires <= now()) {
    syncError='UniOTP 계정으로 다시 로그인해 주세요.'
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
  if (!state || !linked()) throw new Error('먼저 로그인해 주세요.')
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
  confirmChange('인증 코드를 삭제할까요?', label(account) + '의 인증 코드는 복구할 수 없어요.', () => {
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
  show('gate',false)
  show('app',linked())
  show('accountGate',!linked())
  if (!linked()) {
    list.replaceChildren()
    status()
    return
  }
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
  if (!linked()) return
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
    throw new Error('이미 등록한 인증 코드예요.')
  await change([...rows,entry])
  close()
  list.scrollTop = list.scrollHeight
})

function needsLogin() {
  const apple = state?.link?.apple
  return !!apple && (apple.expires <= now() || syncError === 'UniOTP 계정으로 다시 로그인해 주세요.')
}
function enterVault() {
  vaultScreen()
  if (!authenticating && !identity && (!linked() || needsLogin())) el('signIn').click()
}
function vaultScreen() {
  if (mailDeadline <= now()) mailProof=''
  open('vault')
  if (authenticating) input('loginEmail').value=mailTo
  el('reveal').lastChild!.textContent='복구 키 표시'
  el('devices').removeAttribute('open')
  el('deviceList').replaceChildren()
  show('keyHintVault',false)
  show('key',false)
  show('copyKey',false)
  status()
}
el('vaultButton').onclick = enterVault
el('enterAccount').onclick = enterVault
if (!ANDROID) el('status').onclick = enterVault
el('devices').ontoggle = async () => {
  const login=state?.link?.apple
  if (!login?.email || !el('devices').hasAttribute('open')) return
  const list=el('deviceList')
  list.textContent='기기 확인 중…'
  try {
    const result=await accountAPI.listDevices(login)
    if (state?.link?.apple?.session!==login.session || !dialog('vault').open) return
    list.replaceChildren()
    for (const device of result.devices) {
      const row=document.createElement('p')
      const here=device.id===result.current
      row.textContent=device.platform+' · '+new Date(device.created*1000).toLocaleString()+(here?' · 이 기기':' ')
      if (!here) {
        const button=document.createElement('button')
        button.textContent='로그아웃'
        button.onclick=()=>confirmChange(device.platform+'에서 로그아웃할까요?', '동기화가 중지돼요. 기기에 저장된 OTP는 남아요.', async ()=>{
          if (state?.link?.apple?.session!==login.session) return
          try {
            await accountAPI.revoke(login,device.id)
            notify('기기에서 로그아웃했어요.')
          } catch(error) { notify(describe(error)) }
        })
        row.append(button)
      }
      list.append(row)
    }
  } catch(error) { list.textContent=describe(error) }
}
el('syncNow').onclick = () => refresh(true)
el('reveal').onclick = () => {
  const visible = input('key').hidden
  input('key').value = visible ? state?.link?.key || state?.pendingKey || '' : ''
  el('reveal').lastChild!.textContent=visible ? '복구 키 가리기' : '복구 키 표시'
  show('keyHintVault',visible)
  show('key',visible)
  show('copyKey',visible)
}
el('copyKey').onclick = () => copy(value('key'))
el('disconnect').onclick = () => confirmChange('이 기기에서 로그아웃할까요?',
  '보관함은 서버에 남아요. 다시 로그인할 때 다른 기기의 승인이나 복구 키가 필요해요.', async () => {
    if (!state?.link || syncing || state.link.dirty) { notify('동기화가 끝난 후 다시 시도해 주세요.'); return }
    try {
      const old = state.link.apple
      await save({doc:state.doc,disconnected:true})
      if (old) void accountAPI.logout(old).catch(()=>{})
      identity = pairing = undefined
      stopAuth()
      syncError = ''
      enterVault()
    } catch (e) {notify(describe(e))}
  })

if (ANDROID) {
  const policyLinks = document.createElement('div')
  policyLinks.className = 'accountLinks'
  for (const op of ['privacy','deleteAccountPage']) {
    const openPage = () => void native(op).catch(() => notify('브라우저를 열지 못했어요.'))
    el(op).onclick = openPage
    const link = document.createElement('button')
    link.type = 'button'
    link.textContent = el(op).textContent
    link.onclick = openPage
    policyLinks.append(link)
  }
  el('accountForm').append(policyLinks)
}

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
    if (ANDROID) await mobile.launch(false)
      .catch(() => notify('화면 설정을 읽지 못했어요.'))
    if (epoch!==session || !state) return
    if (!linked() || authenticating) enterVault()
    void checkReleases()
    void checkIncoming()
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
  if (dialog('releasePrompt').open) dialog('releasePrompt').close('suspended')
  if (dialog('approval').open) { lastPrompt=''; close() }
  if (!lock) {
    if (dialog('vault').open || dialog('options').open) dismissDialog(true)
    if (!state && !input('unlock').hidden) session++
    return
  }
  session++
  if (!connecting) abandonLogin()
  identity = pairing = undefined
  input('allowMerge').checked=false
  dismissDialog(true)
  toast.hidden = true
  el('decoded').textContent = el('selected').textContent = el('detail').textContent = ''
  drag.cancel()
  state = undefined
  lock = undefined
  list.replaceChildren()
  show('app',false)
  show('accountGate',false)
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
  refresh:()=>state?.link ? void refresh(true) : enterVault()
}) : undefined
Object.assign(window, {hideApp, back: () => {
  if (dialog('approval').open || dialog('releasePrompt').open) { close(); return true }
  if (mobileBack?.()) return true
  if (!activeDialog()) return false
  close()
  return true
}})
document.addEventListener('visibilitychange', () => {
  if (document.hidden) { if (!window.UniOTP) hideApp() }
  else {
    if (state && authenticating && !activeDialog()) vaultScreen()
    tick()
    if (state) void checkReleases()
    void checkIncoming()
    void refresh()
  }
})
window.setInterval(() => void refresh(), 4000)
function clock() { if (!document.hidden) tick(); setTimeout(clock, 1010 - Date.now()%1000) }
clock()
const checkReleases=releaseUpdates(notify,()=>linked() && !authenticating && !identity &&
  !connecting && !checkingIncoming && !drag.busy())
setInterval(()=>{ if (state) void checkReleases() },3600_000)
void start()

function onAccount(id:string, action:()=>Promise<void>) {
  el(id).onclick = async () => {
    const control = input(id)
    if (control.disabled || connecting) return
    control.disabled = true
    try { await action() } catch (e) { notify(describe(e)) }
    finally { control.disabled = false; status() }
  }
}
function abandonLogin() {
  if (identity && !state?.link?.apple) void accountAPI.logout(identity).catch(()=>{})
  identity=pairing=undefined
  usingKey=false
  input('allowMerge').checked=false
}
function stopAuth() {
  authGeneration++
  authenticating=false
  mailProof=mailTo=''
  input('authFields').disabled=false
  ;(el('accountForm') as HTMLFormElement).reset()
  el('authNotice').textContent=''
}
function changeMode(mode:accountAPI.Mode) {
  authMode=mode
  mailProof=mailTo=''
  const login=mode==='login'
  el('loginTitle').textContent=el('loginSubmit').textContent=login?'로그인':mode==='signup'?'회원가입':'비밀번호 재설정'
  el('passwordLabel').textContent=login?'비밀번호':'새 비밀번호 (12자 이상)'
  input('loginPassword').autocomplete=login?'current-password':'new-password'
  input('loginPassword').value=input('confirmPassword').value=input('mailCode').value=''
  input('mailCode').required=!login
  input('confirmPassword').required=!login
  input('confirmPassword').disabled=login
  show('confirmPasswordRow',!login)
  clearPasswordMismatch()
  el('authNotice').textContent=''
  el('sendMail').textContent='인증 번호 받기'
  for (const id of ['signup','resetAccount']) show(id,login)
  for (const id of ['verifyEmail','backToLogin']) show(id,!login)
  show('resetHint',mode==='reset')
}
el('signIn').onclick=()=>{
  if (connecting || authenticating) return
  authenticating=true
  changeMode('login')
  input('loginEmail').value=state?.link?.apple?.email || ''
  status()
}
el('cancelLogin').onclick=close
el('signup').onclick=()=>changeMode('signup')
el('resetAccount').onclick=()=>changeMode('reset')
el('backToLogin').onclick=()=>changeMode('login')
function clearPasswordMismatch() {
  show('passwordMismatch',false)
  input('confirmPassword').removeAttribute('aria-invalid')
}
input('loginPassword').oninput=input('confirmPassword').oninput=clearPasswordMismatch
el('accountForm').addEventListener('reset',clearPasswordMismatch)
async function authenticate(action:'mail'|'password') {
  const fields=input('authFields')
  if (!authenticating || fields.disabled) return
  const epoch=session, generation=authGeneration
  const valid=()=>authenticating && generation===authGeneration && epoch===session && dialog('vault').open
  const email=value('loginEmail').toLowerCase()
  if (action==='mail' && !input('loginEmail').reportValidity()) return
  if (action==='password' && authMode!=='login' && input('loginPassword').value!==input('confirmPassword').value) {
    el('authNotice').textContent=''
    show('passwordMismatch',true)
    input('confirmPassword').setAttribute('aria-invalid','true')
    input('confirmPassword').focus()
    return
  }
  fields.disabled=true
  const notice=el('authNotice')
  notice.textContent=action==='mail'?'메일 보내는 중…':'인증 중…'
  try {
    if (action==='mail') {
      const result=await accountAPI.sendMail(email,authMode)
      if (!valid()) return
      mailProof=result
      mailTo=email
      mailDeadline=now()+600
      input('mailCode').value=''
      el('sendMail').textContent='다시 받기'
      notice.textContent='이메일로 보낸 8자리 인증 번호를 입력해 주세요.'
      return
    }
    const verifying=authMode!=='login'
    if (verifying && (!mailProof || mailDeadline<=now() || email!==mailTo))
      throw new Error('이 이메일로 인증 번호를 받아 주세요.')
    const proof=verifying ? mailProof : await accountAPI.begin()
    if (!valid()) return
    const grant=await accountAPI.passwordLogin(proof,email,input('loginPassword').value,authMode,value('mailCode'))
    if (!valid()) return
    input('loginPassword').value=input('confirmPassword').value=input('mailCode').value=''
    const login=await accountAPI.finishLogin(proof,grant)
    if (!valid()) { void accountAPI.logout(login).catch(()=>{}); return }
    stopAuth()
    status()
    await acceptLogin(login,epoch)
  } catch(error) {
    if (valid()) notice.textContent=describe(error)
    else if (epoch===session && !authenticating) notify(describe(error))
  } finally { if (generation===authGeneration) fields.disabled=false }
}
el('sendMail').onclick=()=>void authenticate('mail')
el('accountForm').onsubmit=e=>{e.preventDefault();void authenticate('password')}
async function acceptLogin(login:Identity, epoch:number) {
  if (!state || epoch!==session) return
  if (state.link?.apple) {
    const previous=state.link.apple
    if (previous && !previous.email && login.email) {
      confirmChange('기존 보관함을 연결할까요?', login.email+' 계정에 이 보관함을 연결해요. 이메일을 확인해 주세요.', async () => {
        if (session!==epoch || state?.link?.apple?.session!==previous.session || connecting) return
        connecting=true
        const key=state.link.key
        try {
          if (!login.existing) await accountAPI.migrate(login,previous,key)
          const remote=await join(key,login)
          if (session!==epoch || state?.link?.apple?.session!==previous.session) return
          if (remote.link!.revision < state.link.revision) throw new Error('최신 보관함을 확인할 수 없어요.')
          // Keep any pending changes and let the normal revision merge handle them.
          await save({...state,link:{...state.link,apple:login}})
          syncError=''
          notify('기존 보관함을 연결했어요.')
        } catch (error) { notify(describe(error)) }
        finally { connecting=false; status(); void refresh() }
      })
      return
    }
    if (state.link.apple?.owner!==login.owner) {
      void accountAPI.logout(login).catch(()=>{})
      throw new Error('연결된 UniOTP 계정과 달라요.')
    }
    await save({...state,link:{...state.link,apple:login}})
    syncError=''
    status()
    void refresh()
    return
  }
  identity=login
  usingKey=false
  pairing=undefined
  input('allowMerge').checked=false
  status()
  if (login.existing && state.pendingOwner===login.owner && state.pendingKey) {
    await linkAccount(state.pendingKey,true)
  } else if (login.existing) {
    await requestApproval()
  } else if (!hasOriginals()) {
    await linkAccount()
  }
}

async function linkAccount(key?:string,recovering=false) {
  if (!state || !identity || state.link?.apple || saving || connecting) return
  const auth=identity, epoch=session
  if (key && hasOriginals() && !recovering && !input('allowMerge').checked)
    throw new Error('이 기기의 인증 코드를 병합할지 확인해 주세요.')
  connecting=true
  status()
  try {
    if (!key && state.pendingOwner!==auth.owner)
      await save({...state,pendingKey:recoveryKey(),pendingOwner:auth.owner})
    const current=state
    const result=key ? await join(key,auth) : await createAccount(current,auth)
    if (state!==current || session!==epoch || identity!==auth) return
    if (key && !current.disconnected && (current.doc.accounts.length || recovering)) {
      const local = recovering ? current.doc : {...current.doc,deleted:[]}
      result.doc=merge(local,result.doc,false)
      result.link!.dirty=true
    }
    await save(result)
    pairing=identity=undefined
    syncError=''
    if (dialog('vault').open) close()
    if (ANDROID && !key) void mobile.launch(true).catch(()=>{})
    notify('연결했어요. 설정에서 복구 키를 확인해 주세요.')
  } finally { connecting=false; status() }
}
onAccount('register',()=>linkAccount())
submit('restore',()=>linkAccount(value('restoreKey')))
async function requestApproval() {
  if (!identity || requesting || connecting) return
  const current=identity
  requesting=true
  pairing=undefined
  usingKey=false
  input('restoreKey').value=''
  el('requestError').textContent='연결 요청 중…'
  status()
  try {
    const deadline=now()+300
    const device=await accountAPI.deviceRequest(current)
    if (current!==identity) return
    pairing=device
    pairDeadline=deadline
    el('requestError').textContent=''
  } catch (e) {
    if (current===identity) el('requestError').textContent=describe(e)
  } finally { requesting=false; status() }
}
onAccount('ask',requestApproval)
el('useKey').onclick=()=>{
  pairing=undefined
  usingKey=true
  el('requestError').textContent=''
  status()
  input('restoreKey').focus()
}
el('cancelPair').onclick=close
async function receive() {
  if (!pairing || checking || !state || !identity || !dialog('vault').open || connecting) return
  if (now()>=pairDeadline) {
    pairing=undefined
    el('requestError').textContent='요청이 만료됐어요. 다시 요청해 주세요.'
    status()
    return
  }
  // Sending a request does not authorize merging the local accounts.
  if (hasOriginals() && !input('allowMerge').checked) {
    el('requestError').textContent='연결을 완료하려면 인증 코드 병합에 동의해 주세요.'
    return
  }
  const waiting=pairing
  checking=true
  try {
    const key=await waiting.receive()
    if (waiting!==pairing || !dialog('vault').open) return
    el('requestError').textContent=''
    if (key) await linkAccount(key)
  } catch (error) {
    if (waiting!==pairing) return
    if (error instanceof accountAPI.ExpiredRequest) pairing=undefined
    el('requestError').textContent=describe(error)
    status()
  } finally { checking=false }
}
input('allowMerge').onchange=()=>void receive()
setInterval(()=>{if (!document.hidden) void receive()},3000)

function canPrompt() {
  const modal=activeDialog()
  return !document.hidden && !drag.busy() && !connecting && !authenticating &&
    (!modal || ['vault','options','approval'].includes(modal.id))
}
async function checkIncoming() {
  const link=state?.link
  if (!link?.apple?.email || needsLogin() || checkingIncoming || !canPrompt()) return
  const login=link.apple
  const popup=dialog('approval')
  checkingIncoming=true
  try {
    const device=await accountAPI.pending(login,link.key)
    if (state?.link?.apple?.session!==login.session || !canPrompt()) return
    if (popup.open && lastPrompt!==device?.id) close()
    if (!device || device.id===lastPrompt) return
    const code=await accountAPI.fingerprint(device.publicKey)
    if (state?.link?.apple?.session!==login.session || !canPrompt()) return
    lastPrompt=device.id
    el('approvalCode').textContent=code
    el('approve').onclick=async()=>{
      close()
      if (state?.link?.apple?.session!==login.session || document.hidden) return
      try {
        await accountAPI.approve(login,link.key,device)
        notify('기기 연결을 승인했어요.')
      } catch (e) { notify(describe(e)) }
    }
    popup.showModal()
  } catch {
    // A later foreground poll can retry without interrupting the account list.
  } finally { checkingIncoming=false }
}
setInterval(()=>void checkIncoming(),5000)
