import jsQR from 'jsqr'

export function scanner(video: HTMLVideoElement, accept: (value:string) => void, warn: (s:string)=>void) {
  const canvas = document.createElement('canvas')
  const ctx = canvas.getContext('2d', {willReadFrequently:true})!
  let generation = 0
  let stream: MediaStream | undefined
  function stop() {
    generation++
    stream?.getTracks().forEach(track => track.stop())
    stream = undefined
    video.srcObject = null
    video.hidden = true
    canvas.width = 0
  }
  function read(source: CanvasImageSource, w:number, h:number) {
    if (!w || !h) return
    const scale = Math.min(1, 1200 / Math.max(w,h))
    const width = canvas.width = Math.max(1, Math.round(w*scale))
    const height = canvas.height = Math.max(1, Math.round(h*scale))
    ctx.drawImage(source, 0, 0, width, height)
    return jsQR(ctx.getImageData(0,0,width,height).data, width, height)?.data
  }
  async function camera() {
    if (stream) {stop(); return}
    const current = ++generation
    try {
      const capture = await navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:'environment'}},audio:false})
      if (current !== generation) { capture.getTracks().forEach(t => t.stop()); return }
      stream = capture
      video.srcObject = capture
      video.hidden = false
      await video.play()
      function scan() {
        if (generation !== current) return
        const text = read(video,video.videoWidth,video.videoHeight)
        if (text) { stop(); accept(text) }
        else setTimeout(scan, 180)
      }
      scan()
    } catch {
      if (generation === current) { stop(); warn('카메라 권한을 확인하거나 QR 이미지를 열어 주세요.') }
    }
  }
  async function image(file: File) {
    stop()
    const current = generation
    try {
      if (file.size > 25000000) throw Error()
      const bitmap = await createImageBitmap(file)
      if (generation !== current) {bitmap.close(); return}
      const text = read(bitmap,bitmap.width,bitmap.height)
      bitmap.close()
      canvas.width = 0
      if (!text) throw Error()
      accept(text)
    } catch { warn('이미지에서 QR 코드를 읽지 못했어요.') }
  }
  return {camera, image, stop}
}
