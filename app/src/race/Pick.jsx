import { useState } from 'react'
import { rpc } from '../lib/supabase'
import { fx } from '../lib/fx'
import { BENEFITS, DRESS, TEAMS, bump, errText, rankOf } from './api'

// 혜택 고르기: 순위대로(1등 → 2등) 자기 차례에 드레스 코드 색 + 요리 대결 차례를 함께 고른다. 3등은 남은 것 자동
export function RacerPick({ view, token, refetch }) {
  const team = view.me.team
  const rank = rankOf(view, team)
  const teams = view.teams.filter((x) => x.name)
  const me = teams.find((x) => x.team === team)
  const takenC = teams.filter((x) => x.color).map((x) => x.color)
  const takenS = teams.filter((x) => x.slot).map((x) => x.slot)
  const turn = view.ranks.find((x) => !teams.find((y) => y.team === x)?.color)
  const [color, setColor] = useState(null)
  const [slot, setSlot] = useState(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const go = async () => {
    setBusy(true); setErr('')
    try { await rpc('rc_pick', { p_token: token, p_color: color, p_slot: slot }); fx.fanfare(); bump(); refetch() } catch (e) { setErr(errText(e)); setColor(null); setSlot(null) }
    setBusy(false)
  }
  return <div className="rc-stack">
    <div className="center" style={{ padding: '8px 0' }}>
      <div className="rc-rank-big">{rank}등</div>
      <ul className="rc-benefits">{(BENEFITS[rank - 1] ?? []).map((b) => <li key={b}>{b}</li>)}</ul>
    </div>
    {me?.color ? <div className="panel gp-mypick">
      <b>내 혜택 확정!</b>
      <div><span className="gp-dress-chip" style={{ background: DRESS[me.color].hex, color: DRESS[me.color].ink }}>👗 {DRESS[me.color].label}</span>
        <span className="gp-slot-chip">🍳 요리 {me.slot}번째</span></div>
      {rank === teams.length && <p className="gp-mission">🧽 마지막 설거지·정리 미션도 우리 팀 몫이에요!</p>}
    </div>
      : view.phase === 'pick' && (turn === team ? <div className="panel rc-stack gp-pickturn">
        <b>🎯 내 차례! 두 가지를 골라 주세요</b>
        <small className="lead">👗 드레스 코드 색</small>
        <div className="rc-colors">{Object.entries(DRESS).map(([k, d]) => { const off = takenC.includes(k)
          return <button key={k} disabled={off} className={color === k ? 'on' : ''} style={{ background: d.hex, color: d.ink }} onClick={() => setColor(k)}>{d.label}{off ? ' ✕' : ''}</button> })}</div>
        <small className="lead">🍳 요리 대결 차례 <span>먼저 할수록 빨리 끝나고, 나중일수록 다른 팀을 보고 할 수 있어요</span></small>
        <div className="gp-slots">{[1, 2, 3].map((n) => { const off = takenS.includes(n)
          return <button key={n} disabled={off} className={slot === n ? 'on' : ''} onClick={() => setSlot(n)}><b>{n}번째</b>{off && <small>{TEAMS[teams.find((x) => x.slot === n)?.team]?.label}</small>}</button> })}</div>
        <button className="primary" disabled={!color || !slot || busy} onClick={go}>확정하기</button>
        {err && <div className="err">{err}</div>}
      </div> : <div className="panel"><p className="lead">{turn ? `${TEAMS[turn].label} 대표가 색과 요리 차례를 고르는 중이에요…` : '모두 정해졌어요!'}</p></div>)}
  </div>
}
