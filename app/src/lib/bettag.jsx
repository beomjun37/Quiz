// 올인 베팅 문제 동안 순위표 이름 옆에 붙는 태그: 이 사람이 얼마나 걸었는지
const BET = { 100: ['올인', 'all'], 50: ['반만', 'half'], 0: ['안 걸기', 'none'] }
export function BetTag({ pct }) {
  const t = BET[pct]
  return t ? <i className={`bet-tag ${t[1]}`}>{t[0]}</i> : null
}

// 이번 문제 TOP 5 에서 1,000점을 넘긴 이유를 보여 준다(역전·콤보·2배)
export function BonusTags({ b }) {
  if (!b) return null
  return <>{b.double > 0 && <i className="bet-tag bonus">2배</i>}{b.underdog > 0 && <i className="bet-tag bonus">역전 +{b.underdog}</i>}{b.combo > 0 && <i className="bet-tag bonus">콤보 +{b.combo}</i>}</>
}
