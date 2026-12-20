'use strict'
const el=id=>document.getElementById(id)
let proof, busy=false
async function submit(event,task) {
  event.preventDefault()
  if (busy) return
  busy=true
  el('message').textContent=''
  const buttons=document.querySelectorAll('button')
  buttons.forEach(b=>b.disabled=true)
  try { await task() }
  catch (error) {
    el('message').textContent=/[가-힣]/.test(error.message)?error.message:'처리하지 못했어요. 잠시 후 다시 시도하세요.'
  } finally {
    busy=false
    buttons.forEach(b=>b.disabled=false)
  }
}
async function api(action,body) {
  const res=await fetch('/v1/account/'+action,{method:'POST',credentials:'omit',redirect:'error',
    headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})
  if (res.status===429) throw Error('1분 후 다시 시도하세요.')
  if (res.status===401) throw Error('이메일과 비밀번호를 확인하세요.')
  if (res.status===410) throw Error('번호를 확인하세요. 만료되었다면 취소하고 다시 시작하세요.')
  if (!res.ok) throw Error('요청을 처리하지 못했어요. 잠시 후 다시 시도하세요.')
  return res.json()
}
el('request').onsubmit=event=>submit(event,async()=>{
  const email=el('email').value.trim().toLowerCase()
  const credential=await passwordCredential(email,el('password').value)
  el('password').value=''
  const result=await api('webdeletioncode',{email,credential})
  proof=result.proof
  el('request').reset()
  el('request').hidden=true
  el('sent').textContent=email+' 주소로 보낸 8자리 번호를 10분 안에 입력하세요.'
  el('verify').hidden=false
  el('code').focus()
})
el('cancel').onclick=()=>{
  proof=undefined
  el('verify').reset()
  el('verify').hidden=true
  el('sent').textContent=el('message').textContent=''
  el('request').hidden=false
  el('email').focus()
}
el('verify').onsubmit=event=>submit(event,async()=>{
  if (!proof || !confirm('UniOTP 계정과 서버의 보관함을 영구 삭제할까요? 이 작업은 되돌릴 수 없습니다.')) return
  await api('webdeleteaccount',{proof,code:el('code').value,confirm:'delete'})
  el('cancel').onclick()
  el('entry').hidden=true
  el('message').textContent='UniOTP 계정과 서버의 보관함을 삭제했습니다.'
})
