import { TEAMS, zoneCenter } from './api'

// 정답 존 맵: 사분면 4칸(보기) + 가운데 출발점. 아바타는 0~1 좌표에 그린다.
// positions: { [team]: {x, y} } — 방송으로 받은 위치가 없으면 DB 의 칸(zone) 가운데에 둔다.
export function placeOf(t, positions) {
  if (positions[t.team]) return positions[t.team]
  // 같은 칸·출발점에 모여도 겹치지 않게 팀마다 조금씩 비켜 둔다
  const dx = (t.team - 2) * 0.09
  if (t.zone != null) { const c = zoneCenter(t.zone); return { x: c.x + dx, y: c.y + 0.04 } }
  return { x: 0.5 + dx * 0.6, y: 0.5 }
}

export default function ZoneMap({ q, teams, positions, me = null, big = false, answer = null, mapRef, ...handlers }) {
  return <div ref={mapRef} className={`rc-zmap ${big ? 'big' : ''}`} {...handlers}>
    {q.opts.map((o, i) => <div key={i} className={`rc-zone c${i} ${answer != null ? (answer === i ? 'right' : 'dim') : ''}`}>
      <span className="rc-no">{i + 1}</span><b>{o}</b></div>)}
    <div className="rc-zstart">출발</div>
    {teams.filter((t) => t.name).map((t) => { const p = me?.team === t.team ? me : placeOf(t, positions)
      return <div key={t.team} className={`rc-zava ${me?.team === t.team ? 'me' : ''}`} style={{ left: `${p.x * 100}%`, top: `${p.y * 100}%`, '--tc': TEAMS[t.team].color }}>
        <span>{t.avatar}</span>{big && <small>{TEAMS[t.team].label}</small>}</div> })}
  </div>
}
