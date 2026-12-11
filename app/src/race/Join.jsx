import { useState } from 'react'
import { rpc } from '../lib/supabase'
import { AVATARS, TEAMS, bump, errText, store } from './api'
import { Car } from './parts'

// ── 입장 ───────────────────────────────────────────
export function Entry({ fanOnly, view, onDone }) {
  const [mode, setMode] = useState(fanOnly ? 'fan' : null)
  if (!mode) return <div className="rc-stack">
    <div className="gp-entry-hero"><small>BRAIN ACCEL</small><b>GRAND PRIX</b></div>
    <button className="rc-big gp-big" onClick={() => setMode('racer')}><span>🏎️</span><b>드라이버로 출전</b><small>팀 대표 · 인증번호가 필요해요</small></button>
    <button className="rc-big gp-big" onClick={() => setMode('fan')}><span>📣</span><b>응원단으로 입장</b><small>연타로 우리 팀에 슬립스트림!</small></button>
  </div>
  if (mode === 'racer') return <RacerJoin onBack={fanOnly ? null : () => setMode(null)} onDone={onDone} />
  return <FanJoin view={view} onBack={fanOnly ? null : () => setMode(null)} onDone={onDone} />
}

function RacerJoin({ onBack, onDone }) {
  const [code, setCode] = useState('')
  const [team, setTeam] = useState(null)
  const [taken, setTaken] = useState([])
  const [name, setName] = useState('')
  const [avatar, setAvatar] = useState(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const check = async () => {
    setBusy(true); setErr('')
    try { const r = await rpc('rc_join_racer', { p_code: code, p_name: null, p_avatar: null }); setTeam(r.team); setTaken(r.taken ?? []) } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  const join = async () => {
    setBusy(true); setErr('')
    try { const r = await rpc('rc_join_racer', { p_code: code, p_name: name.trim(), p_avatar: avatar }); bump(); onDone({ role: 'racer', token: r.token }) } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  if (!team) return <div className="rc-stack">
    <h1 className="title">팀 인증번호</h1>
    <p className="lead">진행자에게 받은 4자리 숫자를 넣어 주세요.</p>
    <div className="field"><input inputMode="numeric" maxLength={4} value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))} placeholder="0000" aria-label="인증번호" autoFocus /></div>
    {err && <div className="err">{err}</div>}
    <button className="primary" disabled={code.length !== 4 || busy} onClick={check}>확인</button>
    {onBack && <button className="link" onClick={onBack}>뒤로</button>}
  </div>
  return <div className="rc-stack">
    <div className="rc-team-tag" style={{ '--tc': TEAMS[team].color }}>{TEAMS[team].label} 드라이버</div>
    <div className="gp-garage"><Car team={team} avatar={avatar ?? '❔'} size={1.5} /></div>
    <h1 className="title">이름과 헬멧을 골라 주세요</h1>
    <div className="field"><input maxLength={10} value={name} onChange={(e) => setName(e.target.value)} placeholder="이름 (10자까지)" aria-label="이름" /></div>
    <div className="rc-avatars">
      {AVATARS.map((a) => <button key={a} disabled={taken.includes(a)} className={avatar === a ? 'on' : ''} style={{ '--tc': TEAMS[team].color }} onClick={() => setAvatar(a)} aria-label={`아바타 ${a}`}>{a}</button>)}
    </div>
    {err && <div className="err">{err}</div>}
    <button className="primary" disabled={!name.trim() || !avatar || busy} onClick={join}>그리드에 서기</button>
    <button className="link" onClick={() => { setTeam(null); setCode('') }}>인증번호 다시 넣기</button>
  </div>
}

function FanJoin({ view, onBack, onDone }) {
  const [name, setName] = useState(() => store.get('fan-name') ?? '')
  const [team, setTeam] = useState(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const join = async () => {
    setBusy(true); setErr('')
    try { const r = await rpc('rc_join_fan', { p_name: name.trim(), p_team: team, p_id: store.get('fan-id') }); store.set('fan-name', name.trim()); store.set('fan-id', r.id); onDone({ role: 'fan', id: r.id }) } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  return <div className="rc-stack">
    <h1 className="title">응원단 입장 📣</h1>
    <div className="field"><input maxLength={10} value={name} onChange={(e) => setName(e.target.value)} placeholder="이름 (10자까지)" aria-label="이름" /></div>
    <p className="lead">응원할 팀을 골라 주세요.</p>
    <div className="rc-teams">
      {[1, 2, 3].map((t) => { const r = view.teams?.find((x) => x.team === t)
        return <button key={t} className={team === t ? 'on' : ''} style={{ '--tc': TEAMS[t].color }} onClick={() => setTeam(t)}>
          <span className="rc-ava-sm">{r?.avatar ?? '❔'}</span><b>{TEAMS[t].label}</b><small>{r?.name ?? '대표 입장 전'}</small></button> })}
    </div>
    {err && <div className="err">{err}</div>}
    <button className="primary" disabled={!name.trim() || !team || busy} onClick={join}>응원석으로</button>
    {onBack && <button className="link" onClick={onBack}>뒤로</button>}
  </div>
}

