import { TEAMS, zoneCenter } from './api'

// 눈치 존 맵: 사분면 4칸(점수) + 가운데 피트. 아바타는 0~1 좌표에 그린다.
// positions: { [team]: {x, y} } — 방송으로 받은 위치가 없으면 DB 의 칸(이번 랩 기록) 가운데에 둔다.
export function placeOf(t, positions, lap) {
  if (positions[t.team]) return positions[t.team]
  const dx = (t.team - 2) * 0.09            // 같은 칸에 모여도 겹치지 않게
  const z = t.runs?.find((r) => r.a === lap)?.val
  if (z != null) { const c = zoneCenter(z); return { x: c.x + dx * 0.8 + (z % 2 ? -0.03 : 0.03), y: c.y + (z < 2 ? 0.08 : -0.08) } }   // 점수 숫자(모서리)에서 비켜서
  return { x: 0.5 + dx * 0.6, y: 0.5 }
}

// cells: [{ value, icon }] × 4, reveal: 랩 결과 표시(충돌한 칸)
export default function ZoneMap({ cells, teams, positions, me = null, big = false, lap, reveal = null, mapRef, ...handlers }) {
  return <div ref={mapRef} className={`rc-zmap gp-zmap ${big ? 'big' : ''}`} {...handlers}>
    {cells.map((c, i) => <div key={i} className={`rc-zone gp-zone v${c.value} ${reveal?.crash?.includes(i) ? 'crash' : ''} ${reveal?.win?.includes(i) ? 'win' : ''}`}>
      <span className="gp-zval"><i>{c.icon}</i><b className="num">{c.value}</b><small>점</small></span>
      {reveal?.crash?.includes(i) && <em className="gp-boom">💥 CRASH</em>}
    </div>)}
    <div className="rc-zstart">PIT</div>
    {teams.filter((t) => t.name).map((t) => { const p = me?.team === t.team ? me : placeOf(t, positions, lap)
      return <div key={t.team} className={`rc-zava ${me?.team === t.team ? 'me' : ''}`} style={{ left: `${p.x * 100}%`, top: `${p.y * 100}%`, '--tc': TEAMS[t.team].color }}>
        <span>{t.avatar}</span>{big && <small>{TEAMS[t.team].label}</small>}</div> })}
  </div>
}
