'use strict'
const el=id=>document.getElementById(id)
const id=location.hash.slice(1)
let mode='login', busy=false
const message=text=>{el('message').textContent=text}
const errors={
  registered:'이미 가입한 이메일이에요. 로그인해 주세요.',
  no_account:'이메일과 연결된 계정이 없어요.',
  mail_unavailable:'인증 메일을 보내지 못했어요. 잠시 후 다시 시도해 주세요.',
  email_code:'이메일 인증 번호를 다시 확인해 주세요.',
  expired:'로그인 시간이 지났어요. UniOTP에서 다시 시작해 주세요.',
  unauthorized:'인증하지 못했어요. 입력한 정보를 확인해 주세요.'
}
async function api(action,payload={}) {
  const res=await fetch('/v1/account/'+action,{method:'POST',credentials:'omit',redirect:'error',
    headers:{'Content-Type':'application/json'},body:JSON.stringify({id,...payload})})
  const data=await res.json()
  if (res.status===429) throw Error('요청이 많아요. 1분 뒤 다시 시도해 주세요.')
  if (!res.ok) throw Error(errors[data.error]||'처리하지 못했어요. 다시 시도해 주세요.')
  return data
}
async function run(task) {
  if (busy) return
  busy=true
  message('')
  const buttons=document.querySelectorAll('button')
  buttons.forEach(b=>b.disabled=true)
  try { await task() }
  catch (error) { message(/[가-힣]/.test(error.message) ? error.message : '인증이 취소되었거나 연결할 수 없어요.') }
  finally { busy=false; buttons.forEach(b=>b.disabled=false) }
}
function screen(next) {
  mode=next
  message('')
  const login=mode==='login'
  el('title').textContent=el('submit').textContent=login?'로그인':next==='signup'?'회원가입':'비밀번호 재설정'
  el('passwordTitle').textContent=login?'비밀번호':'새 비밀번호 (12자 이상)'
  el('password').autocomplete=login?'current-password':'new-password'
  el('password').value=el('confirmPassword').value=el('code').value=''
  el('confirmPasswordRow').hidden=el('confirmPassword').disabled=login
  el('confirmPassword').required=!login
  clearPasswordMismatch()
  el('code').required=!login
  el('verify').hidden=el('login').hidden=login
  el('signup').hidden=el('reset').hidden=!login
  el('resetNotice').hidden=mode!=='reset'
}
for(const name of ['login','signup','reset']) el(name).onclick=()=>screen(name)
const address=()=>el('email').value.trim().toLowerCase()
el('mail').onclick=()=>run(async()=>{
  if(!el('email').reportValidity()) return
  await api('mail',{mode,email:address()})
  message('메일로 보낸 8자리 인증 번호를 입력하세요.')
  el('code').focus()
})
function finish(result) {
  el('auth').reset()
  el('entry').hidden=true
  el('done').hidden=false
  el('title').textContent='로그인 완료'
  const native=['macOS','iOS'].includes(result.platform)
  el('pin').hidden=native
  el('back').hidden=!native
  if(native) el('back').href='uniotp-auth://complete#'+result.pin
  else el('pin').textContent=result.pin
  el('instruction').textContent=native?'앱으로 돌아가서 연결을 완료하세요.':'UniOTP 앱에 아래 확인 번호를 입력하세요.'
}
function clearPasswordMismatch() {
  el('passwordMismatch').hidden=true
  el('confirmPassword').removeAttribute('aria-invalid')
}
el('password').oninput=el('confirmPassword').oninput=clearPasswordMismatch
el('auth').onsubmit=e=>{
  e.preventDefault()
  if (mode!=='login' && el('password').value!==el('confirmPassword').value) {
    message('')
    el('passwordMismatch').hidden=false
    el('confirmPassword').setAttribute('aria-invalid','true')
    el('confirmPassword').focus()
    return
  }
  run(async()=>{
    const email=address(),encode=text=>new TextEncoder().encode(text)
    const material=await crypto.subtle.importKey('raw',encode(el('password').value),'PBKDF2',false,['deriveBits'])
    const bits=await crypto.subtle.deriveBits({name:'PBKDF2',salt:encode('UniOTP/password/v1/'+email),
      iterations:600000,hash:'SHA-256'},material,256)
    const credential=Array.from(new Uint8Array(bits),b=>b.toString(16).padStart(2,'0')).join('')
    finish(await api('password',{email,mode,code:el('code').value,credential}))
  })
}
if (/^[0-9a-f]{64}$/.test(id)) el('entry').hidden=false
else message('UniOTP 앱에서 설정 → UniOTP 보관함을 열어 로그인을 시작하세요.')
