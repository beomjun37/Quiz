import { useEffect, useState } from 'react'
import { ROOM, rpc } from './supabase'
import { DEMO } from './demo'

// 방 정보(이름). 기본 방이면 null, 확인 중이면 undefined, 없는 방이면 false
let cache
const subs = new Set()
if (ROOM && !DEMO) rpc('hq_room_info', { p_code: ROOM }).then((r) => { cache = r || false; subs.forEach((f) => f()) }).catch(() => { cache = false; subs.forEach((f) => f()) })
export function useRoom() {
  const [, tick] = useState(0)
  useEffect(() => { const f = () => tick((n) => n + 1); subs.add(f); return () => subs.delete(f) }, [])
  return ROOM && !DEMO ? cache : null
}

// 크리스마스 방: 방 이름에 '송년회'가 들어가면 눈 내리는 테마 + 작은 로고(빔·폰·진행 모두)
const FLAKES = Array.from({ length: 28 }, (_, i) => ({ l: (i * 37) % 100, d: 9 + ((i * 7) % 10), dl: -((i * 13) % 19), s: 4 + (i % 4) * 2, o: 0.35 + (i % 5) * 0.12 }))
function Snow() {
  const n = innerWidth < 600 ? 16 : 28
  return <div className="snow" aria-hidden="true">{FLAKES.slice(0, n).map((f, i) =>
    <i key={i} style={{ left: `${f.l}%`, width: f.s, height: f.s, opacity: f.o, animationDuration: `${f.d}s`, animationDelay: `${f.dl}s` }} />)}</div>
}
export function XmasDeco({ page }) {
  const room = useRoom()
  const on = !!room && /송년회/.test(room.name ?? '') && page !== 'host'   // 진행자 화면은 평소 그대로
  useEffect(() => {
    const el = document.documentElement
    if (on) { el.dataset.theme = 'xmas'; el.dataset.page = page } else { delete el.dataset.theme }
  }, [on, page])
  if (!on) return null
  return <><Snow /><div className="xmas-logo">🎄 2026 채티 송년회</div></>
}

// 없는 방 코드로 들어왔을 때
export function RoomGate({ children }) {
  const room = useRoom()
  if (room === false) {
    const home = location.pathname + '#/play'
    return <div className="phone" style={{ justifyContent: 'center', textAlign: 'center' }}>
      <div className="big-icon" style={{ margin: '0 auto' }}>🔍</div>
      <h1 className="title">방을 찾을 수 없어요</h1>
      <p className="lead">방 코드 <b>{ROOM}</b> 가 맞는지 진행자에게 확인해 주세요.</p>
      <a className="primary" href={home} style={{ textDecoration: 'none', textAlign: 'center' }}>게임존으로 가기</a>
    </div>
  }
  return children
}

// 진행자 화면 위의 작은 방 표시
export function RoomChip() {
  const room = useRoom()
  if (!room) return null
  return <div className="room-chip">방 <b>{room.code}</b>{room.name ? ` · ${room.name}` : ''}</div>
}
