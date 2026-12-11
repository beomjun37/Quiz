// 브레인 악셀 그랑프리 데이터 소스. 송년회 퀴즈(useView)와 같은 방식, 테이블만 rc_ 로 따로.
//  1) rc_state Realtime 구독 + 진행자 'bump' 방송 → 바로 다시 읽기
//  2) 폴링(소켓이 조용히 죽는 LTE 대비)
//  3) 화면 복귀·온라인 복귀 시 재조회
import { useCallback, useEffect, useRef, useState } from 'react'
import { rpc, supabase } from '../lib/supabase'
import { noteServerTime, serverNow } from '../lib/clock'
import { DEMO } from '../lib/demo'

// ── 데모(#/race/demo 안의 화면들): 서버 대신 부모 페이지가 postMessage 로 화면 상태를 보낸다 ──
// lib/demo 의 DEMO(주소에 ?demo)일 때는 rpc 도 서버로 가지 않는다(lib/supabase).
let demoState = null
const demoSubs = new Set()
if (DEMO) addEventListener('message', (e) => { if (e.origin === location.origin && e.data?.rcDemo) { demoState = e.data.rcDemo; demoSubs.forEach((f) => f()) } })
export const demoMe = () => { const m = location.hash.match(/[?&]as=(\w+)/); if (!m) return null; return m[1].startsWith('r') ? { role: 'racer', token: m[1] } : { role: 'fan', id: m[1] } }
function useDemoRace(me, onCheers, onChats) {
  const pick = () => (demoState ? { ...demoState.view, me: demoState.mes?.[me] ?? null, _for: me ?? null } : null)
  const [view, setView] = useState(pick)
  const seen = useRef(new Set())
  const cb = useRef(onCheers); cb.current = onCheers
  const cb2 = useRef(onChats); cb2.current = onChats
  const seen2 = useRef(new Set())
  useEffect(() => {
    const f = () => {
      const v = pick(); if (!v) return
      noteServerTime(v.server_now)
      const fresh = (v.cheers ?? []).filter((c) => !seen.current.has(c.id))
      fresh.forEach((c) => seen.current.add(c.id))
      if (fresh.length) cb.current?.(fresh)
      const fresh2 = (v.chats ?? []).filter((c) => !seen2.current.has(c.id))
      fresh2.forEach((c) => seen2.current.add(c.id))
      if (fresh2.length) cb2.current?.(fresh2)
      setView(v)
    }
    demoSubs.add(f); f(); return () => demoSubs.delete(f)
  }, [me]) // eslint-disable-line
  return { view, error: null, refetch: async () => view }
}

// 팀 색: F1 중계처럼 또렷하게(드레스 코드 옐로·레드·그린과 겹치지 않게)
export const TEAMS = {
  1: { label: '1팀', color: '#3b82ff', code: 'T1' },
  2: { label: '2팀', color: '#ff8a00', code: 'T2' },
  3: { label: '3팀', color: '#19e3c3', code: 'T3' },
}
// 라운드: 1·2·3등 3·2·1점, 결승 2배
export const ROUNDS = {
  r1: { no: 'ROUND 1', name: '스타트 신호', en: 'LIGHTS OUT', icon: '🚦', tries: 3,
    rule: '빨간불 5개가 모두 꺼지는 순간 탭! 먼저 누르면 부정출발', how: '3번 출발해서 반응 시간 합이 짧은 순' },
  r2: { no: 'ROUND 2', name: '풀악셀', en: 'FULL THROTTLE', icon: '🔥', tries: 1,
    rule: '10초 동안 미친 듯이 연타! 팀원들 연타가 슬립스트림으로 더해져요', how: '대표 연타 + 팀원 평균 연타의 절반' },
  r3: { no: 'ROUND 3', name: '눈치 존', en: 'MIND GAME', icon: '👀', tries: 3,
    rule: '4칸 중 점수 칸에 서세요. 다른 대표와 겹치면 충돌, 0점!', how: '3랩 동안 얻은 점수 합' },
  fin: { no: 'FINAL', name: '숫자야구', en: 'BRAIN BASEBALL', icon: '⚾', tries: 1,
    rule: '비밀 숫자 3자리(1~9, 서로 다른 숫자)를 맞혀라! S는 숫자·자리 다 맞음, B는 숫자만 맞음', how: '적은 횟수로 맞힌 순(같으면 빨리) · 최대 10번 · 3분 · 포인트 2배' },
}
export const ORDER = ['r1', 'r2', 'r3', 'fin']
export const AVATARS = ['🐯', '🐰', '🐻', '🦊', '🐼', '🐸', '🐧', '🦄', '🐶', '🐱']
export const CHEERS = ['👏', '🔥', '🚀', '💪', '😂', '❤️']
export const QUICK_CHATS = ['가즈아!!', 'ㅋㅋㅋㅋㅋ', '침착해!', '역전 가자', '와 미쳤다', '아깝다ㅠㅠ']
export const DRESS = {
  yellow: { label: '옐로', hex: '#ffd43b', ink: '#2a2000' },
  red: { label: '레드', hex: '#ff5a5f', ink: '#2a0002' },
  green: { label: '그린', hex: '#3ddc97', ink: '#00261a' },
}
export const BENEFITS = [
  ['드레스 코드 색 1순위로 고르기', '요리 대결 차례 1순위로 고르기'],
  ['드레스 코드 색 2순위로 고르기', '요리 대결 차례 2순위로 고르기'],
  ['남은 색 · 남은 요리 차례', '설거지·마지막 정리 미션 🧽'],
]
export const ERR = {
  BAD_CODE: '인증번호가 맞지 않아요', BAD_NAME: '이름을 1~10자로 적어 주세요', AVATAR_TAKEN: '다른 팀이 고른 아바타예요',
  TOO_LATE: '시간이 끝났어요', CLOSED: '지금은 할 수 없어요', NOT_YET: '잠깐만요, 곧 열려요', NOT_RACER: '대표 정보가 없어요. 다시 입장해 주세요',
  NOT_YOUR_TURN: '아직 내 차례가 아니에요', COLOR_TAKEN: '이미 다른 팀이 고른 색이에요', SLOT_TAKEN: '이미 다른 팀이 고른 차례예요', BAD_SLOT: '요리 차례를 골라 주세요', BAD_PIN: 'PIN 이 틀렸어요', PIN_LOCKED: '잠시 잠겼어요. 5분 뒤 다시',
  ONLY_IN_LOBBY: '대기 단계에서만 바꿀 수 있어요', NOT_IN_Q: '문제가 열려 있을 땐 바꿀 수 없어요', BAD_CODES: '서로 다른 4자리 숫자 3개를 넣어 주세요', NOT_FAN: '다시 입장해 주세요', CHAT_OFF: '지금은 채팅이 꺼져 있어요', TOO_FAST: '조금 천천히! 2초에 한 번 보낼 수 있어요', BAD_TEXT: '1~30자로 적어 주세요', FULL: '참관 인원이 다 찼어요', NOT_LAST: '꼴찌 팀만 던질 수 있어요', BAD_GUESS: '1~9 중 서로 다른 숫자 3개를 넣어 주세요', SAME_GUESS: '이미 넣어 본 숫자예요', NO_TARGET: '던질 상대가 없어요', ALREADY: '이번 라운드 바나나는 이미 날아갔어요',
}
export const errText = (e) => { const m = String(e?.message ?? e); const k = Object.keys(ERR).find((x) => m.includes(x)); return k ? ERR[k] : '연결이 불안정해요. 다시 눌러 주세요' }

// 로컬 저장(폰을 새로고침해도 같은 자리로). 시크릿 창 등에서 막혀도 동작은 하게.
export const store = {
  get(k) { try { return JSON.parse(localStorage.getItem(`rc-${k}`)) } catch { return null } },
  set(k, v) { try { v == null ? localStorage.removeItem(`rc-${k}`) : localStorage.setItem(`rc-${k}`, JSON.stringify(v)) } catch { /* noop */ } },
}

let bumpCh = null
const bumpers = new Set()
function bumpChannel() {
  if (bumpCh) return bumpCh
  bumpCh = supabase.channel('rc_bump', { config: { broadcast: { self: false, ack: false } } })
    .on('broadcast', { event: 'bump' }, () => bumpers.forEach((f) => f()))
    .subscribe()
  return bumpCh
}
// 상태를 바꾼 쪽이 쏘면 다른 화면이 바로 다시 읽는다(폴링·DB 알림이 받쳐 준다)
export function bump() { if (DEMO) return; try { bumpChannel().send({ type: 'broadcast', event: 'bump', payload: {} }) } catch { /* noop */ } }

/**
 * @param me 대표 token 또는 참관자 id (빔·진행자는 null)
 * @param withCheers 빔만 true: 새 응원 이모지를 같이 받는다
 */
export function useRace(me, pollMs = 2500, { withCheers = false, onCheers, onChats } = {}) {
  if (DEMO) return useDemoRace(me, onCheers, onChats) // eslint-disable-line react-hooks/rules-of-hooks -- 페이지마다 고정값
  const [view, setView] = useState(null)
  const [error, setError] = useState(null)
  const meRef = useRef(me); meRef.current = me
  const cheerRef = useRef(null)
  const onCheersRef = useRef(onCheers); onCheersRef.current = onCheers
  const chatRef = useRef(null)
  const onChatsRef = useRef(onChats); onChatsRef.current = onChats
  const live = useRef(false)

  const refetch = useCallback(async () => {
    try {
      const asked = meRef.current ?? null
      const v = await rpc('rc_view', { p_me: asked, p_cheers: withCheers ? (cheerRef.current ?? -1) : null, p_chat: withCheers ? (chatRef.current ?? -1) : null })
      noteServerTime(v.server_now)
      if (asked !== (meRef.current ?? null)) return   // 그 사이 입장/퇴장했으면 낡은 응답은 버린다
      v._for = asked
      if (withCheers) {
        // 처음 열었을 땐 지난 응원은 건너뛰고 지금부터 띄운다
        if (cheerRef.current != null && v.cheers?.length) onCheersRef.current?.(v.cheers.filter((c) => c.id > cheerRef.current))
        cheerRef.current = Math.max(cheerRef.current ?? 0, v.cheer_last ?? 0)
        if (chatRef.current != null && v.chats?.length) onChatsRef.current?.(v.chats.filter((c) => c.id > chatRef.current))
        chatRef.current = Math.max(chatRef.current ?? 0, v.chat_last ?? 0)
      }
      setView(v); setError(null)
      return v
    } catch (e) { setError(e.message) }
  }, [withCheers])

  useEffect(() => { refetch() }, [me, refetch])

  useEffect(() => {
    let channel = null, dead = false
    const connect = () => {
      if (channel) supabase.removeChannel(channel)
      channel = supabase.channel(`rc_state:${crypto.randomUUID()}`)
        .on('postgres_changes', { event: '*', schema: 'public', table: 'rc_state' }, () => { if (!dead) setTimeout(refetch, Math.random() * 300) })
        .subscribe((st) => { live.current = st === 'SUBSCRIBED' })
    }
    connect()
    bumpChannel()
    const onBump = () => { if (!dead) setTimeout(refetch, Math.random() * 250) }
    bumpers.add(onBump)
    const resync = () => { if (document.visibilityState === 'visible') { refetch(); connect() } }
    document.addEventListener('visibilitychange', resync)
    addEventListener('online', resync); addEventListener('focus', resync)
    // 소켓이 살아 있으면 참관자 폴링은 2배 간격(50명 기준 서버 부담을 줄인다)
    let tick = 0
    const t = setInterval(() => {
      if (document.visibilityState !== 'visible') return
      tick++
      if (!live.current || pollMs < 2000 || tick % 2 === 0) refetch()
    }, pollMs)
    return () => {
      dead = true; clearInterval(t); bumpers.delete(onBump)
      document.removeEventListener('visibilitychange', resync)
      removeEventListener('online', resync); removeEventListener('focus', resync)
      if (channel) supabase.removeChannel(channel)
    }
  }, [refetch, pollMs])

  return { view, error, refetch }
}

/** 서버 시각(ms)을 주기적으로 다시 그린다. 연출·카운트다운용 */
export function useNow(ms = 100) {
  const [t, setT] = useState(serverNow)
  useEffect(() => { const k = setInterval(() => setT(serverNow()), ms); return () => clearInterval(k) }, [ms])
  return t
}
export const at = (iso) => (iso ? Date.parse(iso) : null)
export const fmtSec = (ms, d = 3) => (ms / 1000).toFixed(d)

export const joined = (view) => (view?.teams ?? []).filter((t) => t.name)
export const rankOf = (view, team) => (view?.ranks ?? []).indexOf(team) + 1
// 종합 순위(타이밍 타워): 포인트 합 → 팀 번호
export const standings = (view) => joined(view).slice().sort((a, b) => b.total - a.total || a.team - b.team)

// ── 정답 존 모드 ─────────────────────────────────────────
// 맵은 0~1 좌표. 가운데 원은 출발점(답 없음), 나머지는 사분면 ①②③④.
export const ZONE_R = 0.14
export const zoneOf = (x, y) => (Math.hypot(x - 0.5, y - 0.5) < ZONE_R ? null : (y < 0.5 ? 0 : 2) + (x < 0.5 ? 0 : 1))
export const zoneCenter = (z) => ({ x: z % 2 ? 0.75 : 0.25, y: z < 2 ? 0.25 : 0.75 })

// 아바타 위치는 DB 를 거치지 않고 Realtime 방송으로 주고받는다(빔·대표 폰만 듣는다).
let moveCh = null
const movers = new Set()
function moveChannel() {
  if (moveCh || DEMO) return moveCh
  moveCh = supabase.channel('rc_move', { config: { broadcast: { self: false, ack: false } } })
    .on('broadcast', { event: 'pos' }, ({ payload }) => movers.forEach((f) => f(payload)))
    .subscribe()
  return moveCh
}
export function sendMove(team, qi, x, y) {
  try { moveChannel()?.send({ type: 'broadcast', event: 'pos', payload: { team, qi, x: +x.toFixed(3), y: +y.toFixed(3) } }) } catch { /* 칸 정보는 DB 로도 간다 */ }
}
/** 이번 문제(qi)에서 받은 팀별 위치 { [team]: {x, y} } */
export function useMoves(qi, enabled = true) {
  const [pos, setPos] = useState({})
  const qiRef = useRef(qi); qiRef.current = qi
  useEffect(() => { setPos({}) }, [qi])
  useEffect(() => {
    if (!enabled) return   // 응원단 폰은 방송을 받지 않는다(50명 × 초당 여러 번은 무겁다) → DB 의 칸 정보로 그린다
    moveChannel()
    const f = (p) => { if (p?.qi === qiRef.current) setPos((o) => ({ ...o, [p.team]: { x: p.x, y: p.y } })) }
    movers.add(f); return () => movers.delete(f)
  }, [enabled])
  return pos
}
