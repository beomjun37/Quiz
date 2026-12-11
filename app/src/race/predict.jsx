import { useState } from 'react'
import { rpc } from '../lib/supabase'
import { ROUNDS, TEAMS, bump, errText, joined } from './api'
import { sfx } from './sfx'

// 🔮 응원단 우승 예측: 라운드 소개 때 '이번 라운드 1등'을 찍는다. 맞히면 +1(결승 +2), 마지막에 예측왕 호명

/** 응원단 예측 막대(모두의 화면에): 드라이버에게는 부담, 응원단에게는 눈치 */
export function PredictBars({ view, compact = false }) {
  const all = joined(view)
  const p = view.preds ?? {}
  const total = all.reduce((s, t) => s + (p[t.team] ?? 0), 0)
  if (!all.length || !all.some((t) => t.fans > 0)) return null   // 응원단이 아무도 없으면 숨긴다
  return <div className={`gp-preds ${compact ? 'compact' : ''}`}>
    <b>🔮 응원단 예측 <small>{total ? `${total}명 참여` : '아직 아무도 안 찍었어요'}</small></b>
    {all.map((t) => { const n = p[t.team] ?? 0, pct = total ? Math.round((n / total) * 100) : 0
      return <div key={t.team} className="gp-pred-row" style={{ '--tc': TEAMS[t.team].color }}>
        <span>{t.avatar} {TEAMS[t.team].label}</span><i><em style={{ width: `${pct}%` }} /></i><small className="num">{pct}%</small></div> })}
  </div>
}

/** 응원단 폰: 라운드 소개 때 예측 찍기 */
export function PredictCard({ view, fid }) {
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const mine = view.me?.pred
  const pick = async (team) => {
    setBusy(true); setErr('')
    try { await rpc('rc_predict', { p_fan: fid, p_team: team }); sfx.ding(); bump() } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  const bonus = view.stage === 'fin' ? 2 : 1
  return <div className="panel gp-predict">
    <b>🔮 {ROUNDS[view.stage].name} 1등은 누구? <small>맞히면 +{bonus}점</small></b>
    <div className="gp-predict-btns">{joined(view).map((t) => <button key={t.team} disabled={busy} className={mine === t.team ? 'on' : ''} style={{ '--tc': TEAMS[t.team].color }} onClick={() => pick(t.team)}>
      <span>{t.avatar}</span><b>{TEAMS[t.team].label}</b><small>{t.name}</small>{mine === t.team && <em>✓ 내 예측</em>}</button>)}</div>
    <p className="lead">{mine ? '경기가 시작되기 전까지 바꿀 수 있어요.' : '경기가 시작되면 잠겨요. 지금 찍으세요!'}</p>
    {err && <div className="err">{err}</div>}
    <PredictBars view={view} compact />
  </div>
}

/** 응원단 폰: 경기 중 내 예측 / 결과 때 적중 여부 */
export function PredictStatus({ view }) {
  const mine = view.me?.pred
  if (!mine || !view.stage) return null
  const t = TEAMS[mine]
  if (view.phase === 'play') return <div className="gp-predstat">🔮 내 예측: <b style={{ color: t.color }}>{t.label}</b></div>
  if (view.phase !== 'result') return null
  const win = joined(view).filter((x) => x.points?.[view.stage]?.place === 1)
  if (!win.length) return null
  const hit = win.some((x) => x.team === mine)
  return <div className={`gp-predstat ${hit ? 'hit' : 'miss'}`}>{hit ? `🔮 예측 적중! +${view.stage === 'fin' ? 2 : 1}점` : `🔮 아쉽게 빗나감 (1등 ${win.map((x) => TEAMS[x.team].label).join('·')})`}<small>내 예측 점수 {view.me.pred_pts ?? 0}</small></div>
}

/** 예측왕(결과·시상 때) */
export function PredKings({ view }) {
  const top = view.pred_top ?? []
  if (!top.length) return null
  return <div className="gp-predkings">{top.map((k, i) => <span key={k.name + i} style={{ '--tc': TEAMS[k.team]?.color }}>{i === 0 ? '🔮 예측왕' : `${i + 1}위`} <b>{k.name}</b>({TEAMS[k.team]?.label}) {k.pts}점</span>)}</div>
}
