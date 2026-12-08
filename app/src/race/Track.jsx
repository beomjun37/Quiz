import { TEAMS } from './api'

// 가로 트랙. 아바타(팀 색 테두리)가 칸 수만큼 오른쪽으로 달린다(CSS transition).
// 결승선 칸 수는 문제 수로 정한다(평균적으로 1등이 끝 근처에 오도록). 넘으면 늘린다.
export function trackLength(view) {
  const nq = view?.nq || 10
  const maxPossible = 3 * (nq - 1) + 6
  const top = Math.max(0, ...(view?.teams ?? []).map((t) => t.pos))
  return Math.max(12, Math.ceil(maxPossible * 0.6), top)
}

export default function Track({ view, compact = false, highlight = null }) {
  const L = trackLength(view)
  const teams = view?.teams ?? []
  const showGain = view?.phase === 'answer'
  const showSubmit = view?.phase === 'q'
  return <div className={`rc-track ${compact ? 'compact' : ''}`} style={{ '--cells': L }}>
    {teams.map((t) => {
      const c = TEAMS[t.team].color
      const pct = Math.min(1, t.pos / L) * 100
      const r = t.result
      return <div key={t.team} className={`rc-lane ${highlight === t.team ? 'hl' : ''}`} style={{ '--tc': c }}>
        <div className="rc-lane-label"><b style={{ color: c }}>{TEAMS[t.team].label}</b>{!compact && <span>{t.name ?? '대기 중'}</span>}</div>
        <div className="rc-road">
          <div className="rc-cells" />
          <div className="rc-finish">🏁</div>
          {t.name && <div className="rc-runner" style={{ left: `calc((100% - var(--ava)) * ${pct / 100})` }}>
            <div className={`rc-avatar ${t.boost === 'armed' ? 'boosted' : ''}`}>{t.avatar}</div>
            {showSubmit && t.submitted && <i className="rc-check">✓</i>}
            {showGain && <i className={`rc-gain ${r?.gain > 0 ? 'up' : ''} ${pct > 72 ? 'left' : ''}`}>{!r ? '미제출' : r.gain > 0 ? `+${r.gain}칸${r.boost ? ' 🚀' : ''}` : r.correct ? '+0' : '✗ 오답'}</i>}
          </div>}
        </div>
        <div className="rc-pos num">{t.pos}<small>칸</small></div>
      </div>
    })}
  </div>
}
