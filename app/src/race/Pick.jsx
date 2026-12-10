import { useState } from 'react'
import { rpc } from '../lib/supabase'
import { fx } from '../lib/fx'
import { BENEFITS, DRESS, TEAMS, bump, errText, joined, rankOf } from './api'

export function RacerPick({ view, token, refetch }) {
  const team = view.me.team
  const rank = rankOf(view, team)
  const teams = view.teams
  const taken = teams.filter((x) => x.color).map((x) => x.color)
  const myColor = teams.find((x) => x.team === team)?.color
  const turn = view.ranks.find((x) => !teams.find((y) => y.team === x)?.color)
  const [err, setErr] = useState('')
  const pick = async (c) => { setErr(''); try { await rpc('rc_pick', { p_token: token, p_color: c }); fx.ding(); bump(); refetch() } catch (e) { setErr(errText(e)) } }
  return <div className="rc-stack">
    <div className="center" style={{ padding: '8px 0' }}>
      <div className="rc-rank-big">{rank}등</div>
      <ul className="rc-benefits">{(BENEFITS[rank - 1] ?? []).map((b) => <li key={b}>{b}</li>)}</ul>
    </div>
    {view.phase === 'pick' && <div className="panel rc-stack">
      <b>👗 드레스 코드 색</b>
      {myColor ? <div className="rc-color-done" style={{ '--dc': DRESS[myColor].hex }}><i />{DRESS[myColor].label} 확정!</div>
        : turn === team ? <>
          <p className="lead">내 차례예요. 색을 골라 주세요.</p>
          <div className="rc-colors">{Object.entries(DRESS).filter(([k]) => !taken.includes(k)).map(([k, d]) =>
            <button key={k} style={{ background: d.hex, color: d.ink }} onClick={() => pick(k)}>{d.label}</button>)}</div>
        </> : <p className="lead">{TEAMS[turn]?.label ?? ''} 대표가 고르는 중이에요…</p>}
      {err && <div className="err">{err}</div>}
    </div>}
    {rank === 1 && <CookOrder view={view} token={token} refetch={refetch} />}
    {view.phase === 'end' && myColor && <div className="rc-color-done" style={{ '--dc': DRESS[myColor].hex }}><i />드레스 코드 {DRESS[myColor].label}</div>}
  </div>
}

// 1등 대표: 요리 대결 순서 정하기 → 확정하면 모두의 화면에 표시
function CookOrder({ view, token, refetch }) {
  const [order, setOrder] = useState(view.cook_order?.length === 3 ? view.cook_order : [])
  const [err, setErr] = useState('')
  const done = view.cook_order?.length === 3
  const tap = (t) => setOrder((o) => (o.includes(t) ? o.filter((x) => x !== t) : [...o, t]))
  const confirm = async () => { setErr(''); try { await rpc('rc_order', { p_token: token, p_order: order }); fx.fanfare(); bump(); refetch() } catch (e) { setErr(errText(e)) } }
  return <div className="panel rc-stack">
    <b>🍳 요리 대결 순서 정하기</b>
    {done ? <>
      <div className="rc-order">{view.cook_order.map((t, i) => <div key={t} style={{ '--tc': TEAMS[t].color }}><small>{i + 1}번째</small><b>{TEAMS[t].label}</b></div>)}</div>
      <p className="lead">확정! 모두의 화면에 떴어요.</p>
    </> : <>
      <p className="lead">먼저 할 팀부터 차례로 눌러 주세요.</p>
      <div className="rc-order pick">{[1, 2, 3].map((t) => { const i = order.indexOf(t)
        return <button key={t} className={i >= 0 ? 'on' : ''} style={{ '--tc': TEAMS[t].color }} onClick={() => tap(t)}>
          <small>{i >= 0 ? `${i + 1}번째` : '–'}</small><b>{TEAMS[t].label}</b><span>{joined(view).find((x) => x.team === t)?.avatar ?? ''}</span></button> })}</div>
      {err && <div className="err">{err}</div>}
      <div className="rc-row2">
        <button className="rc-ghost" onClick={() => setOrder([])} disabled={!order.length}>다시 고르기</button>
        <button className="primary" disabled={order.length !== 3} onClick={confirm}>순서 확정</button>
      </div>
    </>}
  </div>
}

