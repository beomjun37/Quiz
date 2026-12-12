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
