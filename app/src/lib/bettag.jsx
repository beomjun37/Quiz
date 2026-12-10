// 올인 베팅 문제 동안 순위표 이름 옆에 붙는 태그: 이 사람이 얼마나 걸었는지
const BET = { 100: ['올인', 'all'], 50: ['반만', 'half'], 0: ['안 걸기', 'none'] }
export function BetTag({ pct }) {
  const t = BET[pct]
  return t ? <i className={`bet-tag ${t[1]}`}>{t[0]}</i> : null
}

// 추가 점수를 받은 이유를 이름 옆 태그로 보여 준다(점수 2배·역전·연속 정답)
// compact: 폰처럼 좁은 줄에선 점수 없이 짧게(이름이 덜 잘리게)
export function BonusTags({ b, compact = false }) {
  if (!b) return null
  const t = [
    b.double > 0 && (compact ? '2배' : `2배 +${b.double}`),
    b.underdog > 0 && (compact ? '역전' : `역전 +${b.underdog}`),
    b.streak >= 2 && (compact ? `🔥${b.streak}` : b.combo > 0 ? `🔥${b.streak}연속 +${b.combo}` : `🔥${b.streak}연속`),
  ].filter(Boolean)
  return <>{t.map((x) => <i key={x} className="bet-tag bonus">{x}</i>)}</>
}
