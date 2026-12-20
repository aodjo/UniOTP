// One list owns the pointer. No transferable data or system drag preview.
export function reorder(list: HTMLElement, move: (from: number, to: number) => void) {
  let gesture: {
    pointer: number, row: HTMLElement, index:number, target:number, start:number, y:number,
    offset:number, top:number, pitch:number, held:boolean, pan:boolean, mouse:boolean,
    velocity:number, time:number, startX:number, swipe:number, exit:boolean
  } | undefined
  let delay = 0, frame = 0, blockClick = false

  let revealed:HTMLElement | undefined
  function conceal() {
    if (!revealed) return
    revealed.style.transform = ''
    revealed = undefined
  }
  if (ANDROID) {
    document.addEventListener('pointerdown',e=>{
      if (revealed && !revealed.parentElement?.contains(e.target as Node)) conceal()
    },true)
    list.addEventListener('click',e=>{
      if ((e.target as Element).closest('.swipe,.more')) conceal()
    })
  }

  function paint() {
    const g = gesture
    if (!g?.held) return
    const height = g.row.offsetHeight
    const wanted = g.top + g.y - g.start
    const bounded = Math.max(0, Math.min(list.clientHeight - height, wanted))
    const delta = wanted - bounded
    if (delta) list.scrollTop += Math.max(-8, Math.min(8, delta))
    const top = Math.max(0, Math.min((list.childElementCount - 1) * g.pitch, bounded + list.scrollTop - g.offset))
    g.target = Math.round(top / g.pitch)
    Array.from(list.children).forEach((node, i) => {
      const shift = i === g.index ? top - i*g.pitch :
        i > g.index && i <= g.target ? -g.pitch : i < g.index && i >= g.target ? g.pitch : 0
      ;(node as HTMLElement).style.transform = 'translateY(' + shift + 'px)'
    })
    if (delta) frame = requestAnimationFrame(paint)
  }

  function lift() {
    if (!gesture || gesture.pan || list.children.length < 2) return
    gesture.held = true
    gesture.row.classList.add('lift')
    blockClick = true
    paint()
  }
  list.addEventListener('pointerdown', e => {
    if (!e.isPrimary || e.button !== 0 || gesture) return
    cancelAnimationFrame(frame)
    blockClick = false
    const button = (e.target as Element).closest<HTMLElement>('.code')
    if (!button) return
    const exit = ANDROID && revealed === button
    if (ANDROID) conceal()
    if (exit) blockClick = true
    const row = button.parentElement!
    const index = Array.from(list.children).indexOf(row)
    const pitch = row.offsetHeight + parseFloat(getComputedStyle(row).marginBottom)
    const top = row.getBoundingClientRect().top - list.getBoundingClientRect().top
    gesture = {pointer:e.pointerId, startX:e.clientX, swipe:0, exit, row, index, target:index, start:e.clientY, y:e.clientY,
      offset:top + list.scrollTop - pitch * index, top, pitch, held:false, pan:false,
      mouse:e.pointerType === 'mouse', velocity:0, time:e.timeStamp}
    button.setPointerCapture(e.pointerId)
    if (!exit && !gesture.mouse) delay = window.setTimeout(lift, 300)
  })
  list.addEventListener('pointermove', e => {
    const g = gesture
    if (!g || g.pointer !== e.pointerId) return
    if (ANDROID && !g.held && !g.pan && !g.exit) {
      const dx=e.clientX-g.startX
      if (g.swipe || (Math.abs(dx)>9 && Math.abs(dx)>Math.abs(e.clientY-g.start))) {
        clearTimeout(delay)
        blockClick=true
        g.swipe=dx || 0.01
        g.row.classList.add('swiping')
        const button = g.row.querySelector<HTMLElement>('.code')!
        const shift = Math.max(-156,Math.min(78,dx))
        button.style.transform = 'translateX(' + shift + 'px)'
        return
      }
    }
    if (!g.held && !g.pan && Math.abs(e.clientY-g.start) > (g.mouse ? 4 : 8)) {
      clearTimeout(delay)
      if (g.mouse) lift()
      else { g.pan = true; blockClick = true }
    }
    if (g.pan) {
      const dy = g.y - e.clientY
      list.scrollTop += dy
      g.velocity = dy * 16 / Math.max(8, e.timeStamp-g.time)
      g.time = e.timeStamp
    }
    g.y = e.clientY
    if (g.held) { cancelAnimationFrame(frame); paint() }
  })
  function finish(commit: boolean) {
    const g = gesture
    if (!g) return
    clearTimeout(delay)
    cancelAnimationFrame(frame)
    gesture = undefined
    if (ANDROID && g.swipe) {
      g.row.classList.remove('swiping')
      const code=g.row.querySelector<HTMLElement>('.code')!
      const full=commit && -g.swipe>g.row.offsetWidth*.72
      const x=commit && !full && Math.abs(g.swipe)>36 ? (g.swipe>0 ? 78 : -156) : 0
      code.style.transform=x ? 'translateX('+x+'px)' : ''
      if (x) revealed=code
      if (full) g.row.querySelector<HTMLButtonElement>('.right')!.click()
    }
    g.row.classList.remove('lift')
    for (const row of list.children) (row as HTMLElement).style.transform = ''
    if (commit && g.held && g.index !== g.target) move(g.index, g.target)
    if (commit && g.pan && performance.now()-g.time < 80) {
      let speed = g.velocity
      function coast() {
        list.scrollTop += speed
        speed *= 0.92
        if (Math.abs(speed) > 0.6) frame = requestAnimationFrame(coast)
      }
      coast()
    }
  }
  list.addEventListener('click', event => {
    if (blockClick && event.detail) {
      blockClick = false
      event.stopImmediatePropagation()
      event.preventDefault()
    }
  }, true)
  list.addEventListener('pointerup', e => { if (gesture?.pointer === e.pointerId) finish(true) })
  list.addEventListener('lostpointercapture', e => { if (gesture?.pointer === e.pointerId) finish(false) })
  list.addEventListener('pointercancel', () => finish(false))
  window.addEventListener('blur', () => {finish(false);conceal()})
  window.addEventListener('keydown', e => { if (e.key === 'Escape') finish(false) })
  list.addEventListener('contextmenu', e => e.preventDefault())
  return {busy: () => !!gesture, cancel:() => {finish(false);conceal()}}
}
