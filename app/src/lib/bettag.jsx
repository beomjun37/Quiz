// 올인 베팅 문제 동안 순위표 이름 옆에 붙는 태그: 이 사람이 얼마나 걸었는지
const BET = { 100: ['올인', 'all'], 50: ['반만', 'half'], 0: ['안 걸기', 'none'] }
export function BetTag({ pct }) {
  const t = BET[pct]
  return t ? <i className={`bet-tag ${t[1]}`}>{t[0]}</i> : null
}
