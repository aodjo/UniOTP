type Reply = {id: number, value?: unknown, error?: boolean}
declare global {
  interface Window {
    UniOTP?: {send: (message: string) => void}
    chrome?: {webview?: {
      postMessage: (request: unknown) => void
      addEventListener: (name: string, handler: (event: MessageEvent) => void) => void
    }}
    receive: (message: Reply) => void
  }
}

let sequence = 0
const pending = new Map<number, (message: Reply) => void>()
window.receive = message => pending.get(message.id)?.(message)
window.chrome?.webview?.addEventListener('message', event => window.receive(event.data))

export function native<T = void>(op: string, args: object = {}): Promise<T> {
  return new Promise((resolve, reject) => {
    const id = ++sequence
    const fail = () => {
      pending.delete(id)
      reject(new Error(op === 'request' ? '서버에 연결할 수 없어요.' : '기기에서 작업을 완료하지 못했어요.'))
    }
    const timer = setTimeout(fail, 30000)
    pending.set(id, reply => {
      clearTimeout(timer)
      pending.delete(id)
      if (reply.error) fail()
      else resolve(reply.value as T)
    })
    const request = {id, op, ...args}
    if (window.UniOTP) window.UniOTP.send(JSON.stringify(request))
    else if (window.chrome?.webview) window.chrome.webview.postMessage(request)
    else fail()
  })
}
