import {createIcons, Camera, Check, ChevronLeft, Clipboard, ClipboardPaste, Keyboard, Shield, UserRoundKey, Trash2, Copy} from 'lucide'
import {native} from '../bridge'

export const icons = {Camera,Check,ChevronLeft,Clipboard,ClipboardPaste,Keyboard,Shield,UserRoundKey}

const el = (id:string) => document.getElementById(id)!
const field = (id:string) => el(id) as HTMLInputElement
const dialog = (id:string) => el(id) as HTMLDialogElement
const pages = [
  ['UniOTP는 어떤 앱인가요?', 'UniOTP는 2단계 인증에 사용하는 일회용 인증 코드를 생성하고 관리하는 인증 앱입니다.'],
  ['메인 화면', '코드를 탭해 복사하고, 계정을 길게 눌러 순서를 바꾸거나 스와이프해 삭제할 수 있습니다.'],
  ['계정 추가하기', '+를 눌러 QR 코드를 스캔하거나 직접 입력으로 설정 키를 추가하세요.'],
  ['설정', '인증 잠금과 보관함 동기화를 관리하고, 복사한 코드의 삭제 시간을 설정할 수 있습니다.']
]

type Preferences = {intro:boolean, clear:boolean, delay:number, version:string}
let prefs: Preferences | undefined
let step = 0
let fromSettings = false

function page(index:number) {
  step = Math.max(0, Math.min(index, pages.length-1))
  el('intro').dataset.step = String(step)
  el('slides').querySelector('h2')!.textContent = pages[step][0]
  el('slides').querySelector('p')!.textContent = pages[step][1]
  el('next').textContent = step === 3 ? '시작하기' : '다음'
  el('pages').querySelectorAll('button').forEach((b,i) => b.setAttribute('aria-current', String(i === step)))
}
export async function launch(first:boolean) {
  prefs = await native<Preferences>('preferences')
  if (!prefs.intro && first && !document.querySelector('dialog[open]')) {
    page(0)
    dialog('intro').showModal()
  }
  field('clear').checked = prefs.clear
  field('delay').value = String(prefs.delay)
  el('delayRow').hidden = !prefs.clear
  el('version').textContent = prefs.version
}

export function manual() {
  el('editor').classList.remove('scan')
  el('editor').scrollTop = 0
}
export function updateEditor(uri:boolean, valid:boolean) {
  el('advanced').hidden = uri
  el('keyHint').hidden = uri
  field('saveAccount').disabled = !valid
}

export function options(locked:boolean) {
  el('passPanel').hidden = true
  el('protectToggle').setAttribute('aria-checked', String(locked))
  el('options').scrollTop=0
}

export function status(linked:boolean, empty:boolean, error:boolean, busy:boolean) {
  if (empty) {
    el('nav').classList.remove('compact')
    el('nav').style.removeProperty('--travel')
    el('nav').style.removeProperty('--alpha')
  }
  el('appTitle').textContent = linked ? 'UniOTP · Apple' : 'UniOTP'
  el('refresh').hidden = !empty && !error
  field('refresh').disabled = busy
  el('refresh').classList.toggle('busy',busy)
}

export function decorateRow(row:HTMLElement, remove:()=>void) {
  const code = row.querySelector<HTMLButtonElement>('.code')!
  const more = row.querySelector<HTMLButtonElement>('.more')!
  const ring = row.querySelector<HTMLElement>('.ring')!
  ring.insertAdjacentHTML('afterbegin','<svg viewBox="0 0 30 30" aria-hidden="true"><circle cx="15" cy="15" r="13.5"/><circle cx="15" cy="15" r="13.5" pathLength="100"/></svg>')
  more.append('관리')
  const action = (side:string,title:string,icon:string,click:()=>void) => {
    const button = document.createElement('button')
    button.className = 'swipe '+side
    const symbol = document.createElement('i')
    symbol.dataset.lucide = icon
    button.append(symbol,title)
    button.onclick = click
    row.append(button)
  }
  action('left','코드 복사','copy',()=>code.click())
  action('right','삭제','trash-2',remove)
  createIcons({icons:{Copy,Trash2}, root:row})
}

export function ring(row:HTMLElement,remaining:number,period:number) {
  const arc = row.querySelector<SVGCircleElement>('.ring circle:last-child')!
  row.classList.toggle('reset',remaining===period || !arc.style.strokeDashoffset)
  arc.style.strokeDashoffset = String(100 - remaining*100/period)
}

type Actions = {
  open:(id:string)=>void, close:()=>void, notify:(msg:string)=>void,
  camera:()=>Promise<void>, stop:()=>void, update:()=>void, refresh:()=>void
}

export function setup(actions:Actions) {
  const {open, close, notify, camera, stop, update, refresh} = actions
  async function savePrefs() {
    if (!prefs) return
    try { await native('appearance',prefs) }
    catch { notify('설정을 저장하지 못했어요.') }
  }
  el('guide').onclick = () => { page(0); open('intro') }
  el('pages').querySelectorAll('button').forEach((b,i) => b.onclick = () => page(i))
  el('intro').addEventListener('close',()=>{
    if (prefs && !prefs.intro) { prefs.intro=true; void savePrefs() }
  })
  el('next').onclick = () => {
    if (step<3) return page(step+1)
    close()
  }
  // Restrict sheet dismissal to its header so it never swallows a form scroll.
  for (const id of ['options','editor','vault','action']) {
    const sheet=dialog(id)
    for (const bar of sheet.querySelectorAll('header')) {
      let origin:number | undefined
      bar.style.touchAction='none'
      bar.onpointerdown=e=>{
        if (!e.isPrimary || (e.target as Element).closest('button')) return
        origin=e.clientY
        bar.setPointerCapture(e.pointerId)
      }
      bar.onpointermove=e=>{
        if (origin!==undefined) sheet.style.transform='translateY('+Math.max(0,e.clientY-origin)+'px)'
      }
      bar.onpointerup=e=>{
        if (origin!==undefined && e.clientY-origin>90) close()
        origin=undefined
        sheet.style.transform=''
      }
      bar.onlostpointercapture=()=>{ origin=undefined; sheet.style.transform='' }
    }
  }
  let x=0
  el('slides').onpointerdown = e => {x=e.clientX; el('slides').setPointerCapture(e.pointerId)}
  el('slides').onpointerup = e => {
    if (Math.abs(e.clientX-x)>46) page(step+(x>e.clientX?1:-1))
  }
  el('protectToggle').setAttribute('role','switch')
  el('protectToggle').onclick = () => {
    const panel = el('passPanel')
    panel.hidden = !panel.hidden
    if (!panel.hidden) panel.scrollIntoView({block:'nearest'})
    else (el('protect') as HTMLFormElement).reset()
  }
  field('clear').onchange = () => {
    if (!prefs) return
    prefs.clear=field('clear').checked
    el('delayRow').hidden=!prefs.clear
    void savePrefs()
  }
  field('delay').onchange = () => {
    if (!prefs) return
    prefs.delay=Number(field('delay').value)
    void savePrefs()
  }
  el('refresh').onclick=refresh
  el('nav').querySelector('h1')!.onclick=()=>el('list').scrollTo({top:0,behavior:'smooth'})
  const nav=el('nav')
  el('list').onscroll=()=>{
    const y=Math.max(0,el('list').scrollTop)
    nav.classList.toggle('compact',y>45)
    nav.style.setProperty('--travel',-Math.min(45,y)+'px')
    nav.style.setProperty('--alpha',String(Math.max(0,1-y/45)))
  }
  const back = dialog('vault').querySelector<HTMLButtonElement>('header button')!
  back.removeAttribute('data-close')
  back.setAttribute('aria-label','뒤로')
  back.innerHTML='<i data-lucide="chevron-left"></i>'
  createIcons({icons:{ChevronLeft},root:back})
  back.onclick=()=>{close(); if (fromSettings) el('settings').click()}
  dialog('vault').addEventListener('close',()=>{fromSettings=false})
  el('options').addEventListener('click',e=>{
    if ((e.target as Element).closest('#status,#vaultButton')) fromSettings=true
  },true)
  const editor=dialog('editor')
  const video=el('preview') as HTMLVideoElement
  function unavailable(denied:boolean) {
    el('unavailable').hidden=!denied
    el('finder').classList.toggle('inactive',denied)
  }
  async function scan() {
    stop()
    editor.classList.add('scan')
    editor.scrollTop=0
    unavailable(false)
    await camera()
    if (editor.open && editor.classList.contains('scan') && video.hidden) unavailable(true)
  }
  el('manualButton').onclick=()=>{stop();manual();update()}
  el('add').onclick=el('start').onclick=()=>{
    editor.classList.add('scan')
    open('editor')
    update()
    void scan()
  }
  el('camera').onclick=el('scanBack').onclick=el('retryCamera').onclick=scan
  el('openPhoto').onclick=()=>el('gallery').click()
  el('gallery').onclick=()=>{stop();manual();field('photo').click()}
  el('paste').onclick=async()=>{
    try {
      const text = await native<string>('pasteOTP')
      if (!editor.open) return
      if (!text) return notify('클립보드에서 유효한 otpauth:// 링크를 찾지 못했어요.')
      field('secret').value = text
      update()
    } catch {notify('클립보드를 읽지 못했어요.')}
  }
  editor.querySelectorAll<HTMLElement>('.stepper').forEach(group=>{
    const input=group.querySelector('input')!
    group.querySelectorAll('button').forEach((button,i)=>button.onclick=()=>{
      const delta=(i===0?-1:1)*(input.id==='period'?15:1)
      input.value=String(Math.min(+input.max,Math.max(+input.min,Number(input.value)+delta)))
      update()
    })
  })
  el('new').addEventListener('input',update)
  document.addEventListener('visibilitychange',()=>{
    if (!document.hidden && editor.open && editor.classList.contains('scan') && video.hidden) void scan()
  })
  return () => {
    if (editor.open && !editor.classList.contains('scan')) { void scan(); return true }
    if (dialog('vault').open) { back.click(); return true }
    if (dialog('intro').open && step>0) {page(step-1); return true}
    return false
  }
}
