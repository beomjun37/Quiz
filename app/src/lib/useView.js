import { useCallback, useEffect, useRef, useState } from 'react'
import { ROOM, rpc, supabase } from './supabase'
import { noteServerTime, serverNow } from './clock'
import { DEMO, useDemoView } from './demo'

/**
 * 모든 화면의 데이터 소스. 원본 워크샵 앱과 같은 3중 안전망:
 *  1) hq_state Realtime 구독 → 진행자가 단계를 넘기면 1초 안에 재조회
 *  2) 폴링 (소켓이 조용히 죽는 LTE 환경 대비)
 *  3) 화면 복귀·온라인 복귀 시 재조회 + 재구독
 */
// 빠른 알림: 진행자가 버튼을 누르면 바로 'bump' 방송을 쏘고, 빔·폰은 받자마자 다시 읽는다.
// (DB 변경 알림 postgres_changes 는 서버 사정에 따라 몇 초씩 늦게 오는 일이 있어서, 방송을 앞에 하나 더 둔다)
const bumpers = new Set()
const signals = new Set()     // 진행자가 보내는 그 밖의 신호(소리 테스트 등): (event, payload) => void
let bumpCh = null
function bumpChannel() {
  if (bumpCh) return bumpCh
  bumpCh = supabase.channel(ROOM ? `hq_bump:${ROOM}` : 'hq_bump', { config: { broadcast: { self: false, ack: false } } })
    .on('broadcast', { event: 'bump' }, () => bumpers.forEach((f) => f()))
    .on('broadcast', { event: 'signal' }, ({ payload }) => signals.forEach((f) => f(payload?.kind, payload)))
    .subscribe()
  return bumpCh
}
export function bump() { try { bumpChannel().send({ type: 'broadcast', event: 'bump', payload: {} }) } catch { /* 폴링·DB 알림이 받쳐 준다 */ } }
export function signal(kind, payload = {}) { try { bumpChannel().send({ type: 'broadcast', event: 'signal', payload: { ...payload, kind } }) } catch { /* noop */ } }
export function useSignal(fn) {
  const ref = useRef(fn); ref.current = fn
  useEffect(() => { bumpChannel(); const f = (k, p) => ref.current(k, p); signals.add(f); return () => signals.delete(f) }, [])
}

export function useView(playerId, pollMs = 3000) {
  if (DEMO) return useDemoView(playerId) // eslint-disable-line react-hooks/rules-of-hooks -- 페이지마다 고정값
  const [view, setView] = useState(null)
  const [error, setError] = useState(null)
  const idRef = useRef(playerId)
  const lastRoster = useRef(null)
  const live = useRef(false)   // Realtime 이 붙어 있으면 폴링을 느슨하게
  idRef.current = playerId

  const refetch = useCallback(async () => {
    try {
      const asked = idRef.current ?? null
      const v = await rpc('hq_view', { p_player: asked })
      noteServerTime(v.server_now)
      if (asked !== (idRef.current ?? null)) return // 그 사이 입장/퇴장했으면 낡은 응답은 버린다
      v._for = asked
      if (v.roster == null) v.roster = lastRoster.current   // 문제 중엔 서버가 명단을 안 보낸다
      else lastRoster.current = v.roster
      setView(v); setError(null)
      return v
    } catch (e) { setError(e.message) }
  }, [])

  useEffect(() => { refetch() }, [playerId, refetch])

  useEffect(() => {
    let channel = null, dead = false
    const connect = () => {
      if (channel) supabase.removeChannel(channel)
      channel = supabase.channel(`hq_state:${crypto.randomUUID()}`)
        // 70명이 같은 순간에 몰리지 않게 0~0.4초 흩어서 다시 읽는다
        .on('postgres_changes', { event: '*', schema: ROOM ? `r_${ROOM.toLowerCase()}` : 'public', table: 'hq_state' }, () => { if (!dead) setTimeout(refetch, Math.random() * 400) })
        .subscribe((st) => { live.current = st === 'SUBSCRIBED' })
    }
    connect()
    // 진행자 방송을 받으면 바로(0~0.3초 흩어서) 다시 읽는다
    bumpChannel()
    const onBump = () => { if (!dead) setTimeout(refetch, Math.random() * 300) }
    bumpers.add(onBump)
    const resync = () => { if (document.visibilityState === 'visible') { refetch(); connect() } }
    document.addEventListener('visibilitychange', resync)
    addEventListener('online', resync); addEventListener('focus', resync)
    // 소켓이 살아 있으면 폴링은 안전망이라 2배 간격, 끊겼으면 원래 간격
    let tick = 0
    const t = setInterval(() => { if (document.visibilityState !== 'visible') return; tick++; if (!live.current || !idRef.current || tick % 2 === 0) refetch() }, pollMs)  // 진행자·빔(참가자 id 없음)은 제출 수를 봐야 해서 그대로
    return () => {
      dead = true; clearInterval(t); bumpers.delete(onBump)
      document.removeEventListener('visibilitychange', resync)
      removeEventListener('online', resync); removeEventListener('focus', resync)
      if (channel) supabase.removeChannel(channel)
    }
  }, [refetch, pollMs])

  return { view, error, refetch }
}

/** 남은 초 (서버 시각 기준). 250ms 마다 갱신. */
export function useCountdown(startIso, limit) {
  const calc = () => (startIso === 'hold' ? limit : startIso ? Math.min(limit, Math.max(0, limit - (serverNow() - Date.parse(startIso)) / 1000)) : 0)
  const [left, setLeft] = useState(calc)
  useEffect(() => { setLeft(calc()); const t = setInterval(() => setLeft(calc()), 250); return () => clearInterval(t) }, [startIso, limit]) // eslint-disable-line
  return left
}
