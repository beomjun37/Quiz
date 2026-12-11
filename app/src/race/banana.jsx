import { useEffect, useRef, useState } from 'react'
import { rpc } from '../lib/supabase'
import { TEAMS, bump, errText } from './api'
import { Car } from './parts'
import { sfx } from './sfx'

// 🍌 꼴찌 역전 아이템. 라운드 결과 화면에서 꼴찌 팀(드라이버·응원단 누구나)이 1등에게 한 번 던진다(-1점)

/** 결과 화면 아래 띠: 던질 수 있는 팀에겐 버튼, 나머지에겐 상황 안내 */
export function BananaBar({ view, me, who, onDone }) {
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  if (view.phase !== 'result' || !['r1', 'r2', 'r3'].includes(view.stage)) return null
  const b = view.banana, from = view.banana_from, to = view.banana_to
  if (b) return <div className="gp-banana done"><span>🍌</span><p><b>{b.name}</b>({TEAMS[b.from].label})이 <b style={{ color: TEAMS[b.to].color }}>{TEAMS[b.to].label}</b>에게 바나나! <em>-1점</em></p></div>
  if (!from) return null
  const mine = me && me.team === from
  const toT = view.teams.find((t) => t.team === to)
  const go = async () => {
    setBusy(true); setErr('')
    try { await rpc('rc_banana', { p_me: who }); bump(); onDone?.() } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  if (mine) return <div className="gp-banana mine">
    <p><b>꼴찌 역전 찬스!</b> 1등 {toT?.avatar} <b style={{ color: TEAMS[to].color }}>{TEAMS[to].label}</b>에게 바나나를 던질 수 있어요(-1점, 우리 팀 누구든 한 번).</p>
    <button onClick={go} disabled={busy}>🍌 바나나 던지기!</button>
    {err && <div className="err">{err}</div>}
  </div>
  return <div className="gp-banana wait"><span>🍌</span><p>꼴찌 <b style={{ color: TEAMS[from].color }}>{TEAMS[from].label}</b>이 1등 <b style={{ color: TEAMS[to].color }}>{TEAMS[to].label}</b>에게 바나나를 만지작…</p></div>
}

/** 바나나가 날아가면 모든 화면에 3초 연출: 바나나가 날아가 차가 빙글빙글 */
export function BananaFlash({ view, m = false }) {
  const seen = useRef(view?.banana?.at ?? null)
  const [show, setShow] = useState(null)
  const timer = useRef(null)
  useEffect(() => () => clearTimeout(timer.current), [])
  useEffect(() => {
    const b = view?.banana
    if (!b?.at || b.at === seen.current) return
    seen.current = b.at
    setShow(b); sfx.slip(0.5); sfx.fail(1.0)
    clearTimeout(timer.current); timer.current = setTimeout(() => setShow(null), 3600)
  }, [view?.banana?.at]) // eslint-disable-line
  if (!show) return null
  const t = view.teams.find((x) => x.team === show.to)
  return <div className={`gp-bflash ${m ? 'm' : ''}`} style={{ '--tc': TEAMS[show.to].color }}>
    <div className="gp-bflash-peel">🍌</div>
    <div className="gp-bflash-car"><Car team={show.to} avatar={t?.avatar} size={m ? 1.2 : 2} className="spin" /></div>
    <b>{TEAMS[show.to].label} 미끄덩! <em>-1</em></b>
    <small>{show.name}({TEAMS[show.from].label})의 바나나 🍌</small>
  </div>
}
