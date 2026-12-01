import { useEffect, useState } from 'react'
import { CountUp } from './ui'

/**
 * 누적 순위 교체 연출.
 *  ① 직전 순위(이번 문제 전 점수 기준)를 1.8초 동안 그대로 보여 주고
 *  ② 줄들이 위아래로 미끄러지며 새 순위 자리로 바뀐다(1.2초). 점수는 올라가며 바뀌고,
 *     새로 TOP 5에 든 사람은 아래에서 올라오고, 밀려난 사람은 아래로 사라진다.
 * 줄은 절대 위치라 화면 높이가 변하지 않는다(스크롤 없음).
 */
export function RankSwap({ rows, limit = 5, rowH = 52, gap = 6, keyId, render, onPhase }) {
  const [phase, setPhase] = useState('before')
  useEffect(() => {
    setPhase('before'); onPhase?.('before')
    const t = setTimeout(() => { setPhase('after'); onPhase?.('after') }, 1800)
    return () => clearTimeout(t)
  }, [keyId]) // eslint-disable-line
  // 직전 순위: 이번 문제 전 점수(score - gain) 순서
  const before = [...rows].sort((a, b) => (b.score - (b.gain ?? 0)) - (a.score - (a.gain ?? 0)))
  const prevIdx = new Map(before.map((p, i) => [p.name, i]))
  const nowIdx = new Map(rows.map((p, i) => [p.name, i]))
  const show = rows.filter((p) => nowIdx.get(p.name) < limit || prevIdx.get(p.name) < limit)
  const step = rowH + gap
  return <div className="rankswap" style={{ height: limit * step - gap }}>
    {show.map((p) => {
      const i = phase === 'before' ? prevIdx.get(p.name) : nowIdx.get(p.name)
      const out = i >= limit
      const d = prevIdx.get(p.name) - nowIdx.get(p.name)   // +면 올라감
      const prevRank = before.findIndex((x) => (x.score - (x.gain ?? 0)) === (p.score - (p.gain ?? 0))) + 1
      return <div key={p.name} className={`rs-row ${phase === 'after' && d > 0 ? 'rs-up' : ''} ${phase === 'after' && d < 0 ? 'rs-down' : ''}`}
        style={{ height: rowH, transform: `translateY(${Math.min(i, limit) * step}px)`, opacity: out ? 0 : 1, zIndex: d > 0 ? 3 : 1 }}>
        {render(p, { phase, rank: phase === 'before' ? prevRank : p.rank, d, score: phase === 'before'
          ? (p.score - (p.gain ?? 0)).toLocaleString('ko-KR')
          : <CountUp from={p.score - (p.gain ?? 0)} to={p.score} start={0} /> })}
      </div>
    })}
  </div>
}
