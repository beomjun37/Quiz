// 화면 꺼짐 방지: 경기 중 폰이 잠들면 신호·지시를 놓친다. 지원하는 브라우저에서만(안 되면 조용히 넘어감)
import { useEffect } from 'react'
export function useWakeLock(on = true) {
  useEffect(() => {
    if (!on || !('wakeLock' in navigator)) return
    let lock = null, dead = false
    const get = async () => { try { if (document.visibilityState === 'visible') { lock = await navigator.wakeLock.request('screen'); if (dead) lock.release() } } catch { /* 배터리 절약 모드 등 */ } }
    get()
    const vis = () => { if (document.visibilityState === 'visible') get() }
    document.addEventListener('visibilitychange', vis)
    return () => { dead = true; document.removeEventListener('visibilitychange', vis); try { lock?.release() } catch { /* noop */ } }
  }, [on])
}
