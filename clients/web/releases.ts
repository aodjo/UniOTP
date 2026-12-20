import {native} from './bridge'

interface Build {version:string, dismissed?:string, play?:boolean, platform:'Windows-x64'|'Windows-arm64'|'Android'}
interface Release {
  tag_name:string, draft:boolean, prerelease:boolean, assets:{name:string,state:string}[]
}

function compare(a:string,b:string) {
  const parts = (s:string) => s.replace(/^v/,'').split('.').map(Number)
  const left=parts(a), right=parts(b)
  return left[0]-right[0] || left[1]-right[1] || left[2]-right[2]
}

function latest(releases:Release[], build:Build) {
  const extension=build.platform==='Android' ? 'apk' : 'exe'
  const filename=new RegExp('^UniOTP-'+build.platform+'(?:-v?[0-9.]+)?[.]'+extension+'$')
  return releases.filter(r=>r.draft===false && r.prerelease===false &&
    /^v?[0-9]{1,9}[.][0-9]{1,9}[.][0-9]{1,9}$/.test(r.tag_name) &&
    r.assets.some(a=>a.state==='uploaded' && filename.test(a.name)))
    .map(r=>r.tag_name).sort(compare).at(-1)
}

export function releaseUpdates(notify:(message:string)=>void, ready:()=>boolean) {
  const checkButton=document.querySelector<HTMLButtonElement>('#checkUpdate')!
  const popup=document.querySelector<HTMLDialogElement>('#releasePrompt')!
  const dismissKey='dismissedReleaseVersion'
  let build:Build|undefined
  let tag:string|undefined
  let presented:string|undefined
  let dismissed=''
  let nextCheck=0
  let checking=false
  let timer=0

  function show(manual=false) {
    if (!tag || popup.open || document.hidden) return
    const version=tag.replace(/^v/,'')
    if (manual) {
      if (!document.querySelector('#options[open]') || document.querySelector('#approval[open]')) return
    } else {
      if (dismissed===version || document.querySelector('dialog[open]')) return
      if (!ready()) { schedule(); return }
    }
    presented=tag
    popup.returnValue=''
    document.getElementById('releaseMessage')!.textContent=
      'UniOTP '+version+' 버전이 출시됐어요. GitHub에서 변경 사항과 설치 방법을 확인하세요.'
    popup.showModal()
  }
  function schedule() {
    clearTimeout(timer)
    if (tag && !popup.open && !document.hidden && dismissed!==tag.replace(/^v/,'')) {
      timer=window.setTimeout(()=>show(),450)
    }
  }
  // Retry after onboarding, login, device approval or any other dialog closes.
  document.addEventListener('close',schedule,true)
  popup.onclose=()=>{
    if (!presented || popup.returnValue==='suspended') return
    dismissed=presented.replace(/^v/,'')
    if (ANDROID) void native('dismissRelease',{version:dismissed}).catch(()=>{})
    else { try { localStorage.setItem(dismissKey,dismissed) } catch {} }
  }
  document.getElementById('viewRelease')!.onclick=()=>{
    const selected=presented
    popup.close()
    if (selected) void native('openRelease',{tag:selected}).catch(()=>notify('릴리스 페이지를 열지 못했어요.'))
  }
  checkButton.onclick=()=>tag ? show(true) : void check(true)
  async function check(manual=false) {
    if (checking || document.hidden) return
    if (!manual && Date.now()<nextCheck) { schedule(); return }
    checking=true
    checkButton.disabled=true
    checkButton.textContent='확인 중…'
    try {
      if (!build) {
        build=await native<Build>('buildInfo')
        if (ANDROID) dismissed=build.dismissed || ''
        else { try { dismissed=localStorage.getItem(dismissKey) || '' } catch {} }
        document.getElementById('version')!.textContent=build.version
      }
      if (build.play) {
        nextCheck=Infinity
        if (manual) await native('openRelease')
        return
      }
      const releases=JSON.parse(await native<string>('releases'))
      const newest=latest(releases,build)
      tag=newest && compare(newest, build.version)>0 ? newest : undefined
      nextCheck=Date.now()+12*3600_000
      if (manual && !tag) notify(newest ? '최신 버전입니다.' : '이 기기용으로 배포된 버전이 없어요.')
      if (manual && tag) show(true)
      schedule()
    } catch {
      nextCheck=Date.now()+3600_000
      if (manual) notify('업데이트를 확인하지 못했어요. 잠시 후 다시 시도해 주세요.')
    } finally {
      checking=false
      checkButton.disabled=false
      checkButton.textContent=build?.play ? 'Google Play에서 업데이트 확인' : tag ? '업데이트 보기' : '업데이트 확인'
    }
  }
  return check
}
