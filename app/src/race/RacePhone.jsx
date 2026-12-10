import { useEffect, useRef, useState } from 'react'
import { fx, unlockAudio } from '../lib/fx'
import { rpc } from '../lib/supabase'
import { AVATARS, BENEFITS, CHEERS, DRESS, TEAMS, TOPIC, bump, demoMe, errText, joined, rankOf, sendMove, store, useClock, useMoves, useRace, zoneOf } from './api'
import ZoneMap from './ZoneMap'
import { DEMO } from '../lib/demo'
import Track from './Track'

// #/race      대표·참관 둘 다 (처음에 고른다)
// #/race/fan  참관 팀원 바로 입장
export default function RacePhone({ fanOnly = false }) {
  const [me, setMe] = useState(() => (DEMO ? demoMe() : store.get('me')))   // { role: 'racer', token } | { role: 'fan', id }
  const id = me?.role === 'racer' ? me.token : me?.id
  const { view, error, refetch } = useRace(id ?? null, me?.role === 'racer' ? 1000 : 2500)
  const save = (v) => { if (DEMO) return; store.set('me', v); setMe(v) }
  // 서버에서 지워졌으면(초기화·자리 비우기) 처음 화면으로
  useEffect(() => { if (view && id && view._for === id && !view.me) save(null) }, [view, id]) // eslint-disable-line

  let body
  if (!view) body = <div className="center"><p className="lead">{error ? '연결 중…' : '불러오는 중…'}</p></div>
  else if (!me) body = <Entry fanOnly={fanOnly} view={view} onDone={(v) => { save(v); setTimeout(refetch, 50) }} />
  else if (view._for !== id || !view.me) body = <div className="center"><p className="lead">불러오는 중…</p></div>
  else if (me.role === 'racer') body = <Racer view={view} token={me.token} refetch={refetch} />
  else body = <Fan view={view} fid={me.id} refetch={refetch} onLeave={() => save(null)} />
  return <div className="phone rc-phone" onPointerDown={unlockAudio}>
    <div className="rc-brand">🏎️ 브레인 악셀 레이스</div>
    {error && view && <div className="err">연결이 잠깐 끊겼어요. 다시 잇는 중…</div>}
    {body}
  </div>
}

// ── 입장 ───────────────────────────────────────────
function Entry({ fanOnly, view, onDone }) {
  const [mode, setMode] = useState(fanOnly ? 'fan' : null)
  if (!mode) return <div className="rc-stack">
    <h1 className="title">어떻게 오셨어요?</h1>
    <button className="rc-big" onClick={() => setMode('racer')}><span>🏁</span><b>팀 대표로 달리기</b><small>인증번호가 필요해요</small></button>
    <button className="rc-big" onClick={() => setMode('fan')}><span>📣</span><b>응원하러 왔어요</b><small>경주를 보고 응원 보내기</small></button>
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
    <div className="rc-team-tag" style={{ '--tc': TEAMS[team].color }}>{TEAMS[team].label} 대표</div>
    <h1 className="title">이름과 아바타를 골라 주세요</h1>
    <div className="field"><input maxLength={10} value={name} onChange={(e) => setName(e.target.value)} placeholder="이름 (10자까지)" aria-label="이름" /></div>
    <div className="rc-avatars">
      {AVATARS.map((a) => <button key={a} disabled={taken.includes(a)} className={avatar === a ? 'on' : ''} style={{ '--tc': TEAMS[team].color }} onClick={() => setAvatar(a)} aria-label={`아바타 ${a}`}>{a}</button>)}
    </div>
    {err && <div className="err">{err}</div>}
    <button className="primary" disabled={!name.trim() || !avatar || busy} onClick={join}>출발선에 서기</button>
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
    try { const r = await rpc('rc_join_fan', { p_name: name.trim(), p_team: team }); store.set('fan-name', name.trim()); onDone({ role: 'fan', id: r.id }) } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  return <div className="rc-stack">
    <h1 className="title">응원하러 왔어요 📣</h1>
    <div className="field"><input maxLength={10} value={name} onChange={(e) => setName(e.target.value)} placeholder="이름 (10자까지)" aria-label="이름" /></div>
    <p className="lead">응원할 팀을 골라 주세요.</p>
    <div className="rc-teams">
      {[1, 2, 3].map((t) => { const r = view.teams?.find((x) => x.team === t)
        return <button key={t} className={team === t ? 'on' : ''} style={{ '--tc': TEAMS[t].color }} onClick={() => setTeam(t)}>
          <span className="rc-ava-sm">{r?.avatar ?? '❔'}</span><b>{TEAMS[t].label}</b><small>{r?.name ?? '대표 입장 전'}</small></button> })}
    </div>
    {err && <div className="err">{err}</div>}
    <button className="primary" disabled={!name.trim() || !team || busy} onClick={join}>응원 시작</button>
    {onBack && <button className="link" onClick={onBack}>뒤로</button>}
  </div>
}

// ── 팀 대표 ─────────────────────────────────────────
function Racer({ view, token, refetch }) {
  const me = view.me
  const t = view.teams.find((x) => x.team === me.team)
  const head = <div className="statusbar">
    <div className="me-chip"><span className="rc-ava-sm" style={{ '--tc': TEAMS[me.team].color }}>{me.avatar}</span><span>{TEAMS[me.team].label} · {me.name}</span></div>
    <div className="score-chip num">{t?.pos ?? 0}<small>칸</small></div>
  </div>
  let main
  switch (view.phase) {
    case 'lobby': main = <div className="rc-stack">
      <div className="center"><div className="rc-hero-ava" style={{ '--tc': TEAMS[me.team].color }}>{me.avatar}</div>
        <h1 className="title">출발선에 섰어요!</h1><p className="lead">진행자가 시작하면 문제가 나와요.<br />정답을 빨리 맞힐수록 멀리 달려요.</p></div>
      {view.mode === 'zone' && <div className="badge-on">🕹️ 정답 존 모드: 아바타를 정답 칸으로 옮겨요</div>}
      <Rules /><BoostInfo t={t} />
    </div>; break
    case 'q': main = view.mode === 'zone' ? <RacerZone view={view} token={token} refetch={refetch} /> : <RacerQuestion view={view} token={token} refetch={refetch} />; break
    case 'answer': main = <RacerResult view={view} t={t} />; break
    case 'final': main = <div className="center"><div style={{ fontSize: 64 }}>🥁</div><h1 className="title">최종 순위 발표 중!</h1><p className="lead">빔 화면을 봐 주세요.</p></div>; break
    case 'pick': case 'end': main = <RacerPick view={view} token={token} refetch={refetch} />; break
    default: main = null
  }
  return <>{head}{main}</>
}

function Rules() {
  return <div className="panel rc-rules">
    <div>⚡ 정답자 중 <b>빨리 누른 순서</b>대로 <b>+3 / +2 / +1칸</b></div>
    <div>🔥 마지막 <b>악셀 문제</b>는 칸 수 2배</div>
    <div>⏱️ 문제당 15초 · 동점이면 정답 시간 합이 짧은 팀이 위</div>
  </div>
}
function BoostInfo({ t }) {
  if (!t) return null
  return <div className="rc-boost-info">🚀 응원 부스터 {t.boost === 'armed' ? <b>발동! 다음 정답에 +1칸</b> : t.boost === 'used' ? '사용 완료' : `참관자 투표 ${t.votes}/3`}</div>
}

function RacerQuestion({ view, token, refetch }) {
  const q = view.question
  const { left, ready } = useClock(view.q_started_at, view.limit_sec)
  const [mine, setMine] = useState(null)
  const [err, setErr] = useState('')
  const qk = `${view.qi}:${view.q_started_at}`
  useEffect(() => { setMine(null); setErr('') }, [qk])
  const chosen = view.me.choice ?? mine
  const send = async (i) => {
    if (chosen != null) return
    setMine(i); setErr('')
    try { await rpc('rc_answer', { p_token: token, p_choice: i }); fx.tick(); bump(); refetch() } catch (e) { setMine(null); setErr(errText(e)) }
  }
  const closed = left <= 0 && !ready
  return <div className="rc-stack grow">
    <QHead q={q} view={view} />
    <h1 className="title rc-q">{q.q}</h1>
    {ready > 0 ? <div className="rc-ready num">{ready}</div> : <Timer left={left} limit={view.limit_sec} />}
    <div className="rc-choices">
      {q.opts.map((o, i) => <button key={i} disabled={ready > 0 || closed || (chosen != null && chosen !== i)} className={`rc-choice c${i} ${chosen === i ? 'on' : ''}`} onClick={() => send(i)}>
        <span className="rc-no">{i + 1}</span>{o}</button>)}
    </div>
    {err && <div className="err">{err}</div>}
    {chosen != null ? <p className="lead center-t">제출 완료! 정답 공개를 기다려요.</p> : closed ? <p className="lead center-t">시간 종료!</p> : null}
  </div>
}

// 정답 존 모드: 맵을 누르거나(그쪽으로 걸어감) 방향키를 꾹 눌러 아바타를 옮긴다. 시간이 끝날 때 서 있는 칸이 답.
const SPEED = 0.75   // 1초에 맵 폭의 75%
const DIRS = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] }
function RacerZone({ view, token, refetch }) {
  const q = view.question, team = view.me.team
  const { left, ready } = useClock(view.q_started_at, view.limit_sec)
  const closed = left <= 0 && !ready
  const active = ready === 0 && !closed
  const others = useMoves(view.qi)
  const [pos, setPos] = useState({ x: 0.5, y: 0.5 })
  const [err, setErr] = useState('')
  const P = useRef({ x: 0.5, y: 0.5 }), target = useRef(null), dir = useRef(null), map = useRef(null)
  const sent = useRef({ zone: null, at: 0, x: 0.5, y: 0.5 }), pending = useRef(null)
  const qk = `${view.qi}:${view.q_started_at}`
  useEffect(() => { P.current = { x: 0.5, y: 0.5 }; setPos(P.current); target.current = null; dir.current = null; sent.current = { zone: null, at: 0, x: 0.5, y: 0.5 }; setErr('') }, [qk])

  // 칸이 바뀌면 0.15초 머문 뒤 서버에 알린다(경계에서 왔다 갔다 할 때 요청이 몰리지 않게)
  const report = (z) => {
    clearTimeout(pending.current)
    pending.current = setTimeout(async () => {
      if (sent.current.zone === z) return
      sent.current.zone = z
      try { await rpc('rc_zone', { p_token: token, p_zone: z }, { retry: false }); if (z != null) fx.tick(); bump() } catch (e) { sent.current.zone = undefined; setErr(errText(e)) }
    }, 150)
  }
  useEffect(() => () => clearTimeout(pending.current), [])

  useEffect(() => {
    if (!active) return
    let raf, last = performance.now()
    const step = (now) => {
      const dt = Math.min(0.05, (now - last) / 1000); last = now
      let { x, y } = P.current
      if (dir.current) { x += dir.current[0] * SPEED * dt; y += dir.current[1] * SPEED * dt }
      else if (target.current) {
        const dx = target.current.x - x, dy = target.current.y - y, d = Math.hypot(dx, dy)
        if (d < 0.01) target.current = null
        else { const k = Math.min(1, (SPEED * dt) / d); x += dx * k; y += dy * k }
      }
      x = Math.min(0.96, Math.max(0.04, x)); y = Math.min(0.96, Math.max(0.04, y))
      if (x !== P.current.x || y !== P.current.y) {
        P.current = { x, y }; setPos(P.current)
        const z = zoneOf(x, y); if (z !== sent.current.zone) report(z)
      }
      // 위치 방송: 움직일 때만 0.2초에 한 번
      const s = sent.current
      if (now - s.at > 200 && (Math.abs(s.x - x) > 0.004 || Math.abs(s.y - y) > 0.004)) { s.at = now; s.x = x; s.y = y; sendMove(team, view.qi, x, y) }
      raf = requestAnimationFrame(step)
    }
    raf = requestAnimationFrame(step)
    return () => cancelAnimationFrame(raf)
  }, [active, qk]) // eslint-disable-line

  const aim = (e) => {
    if (!active || !map.current) return
    const r = map.current.getBoundingClientRect()
    target.current = { x: (e.clientX - r.left) / r.width, y: (e.clientY - r.top) / r.height }; dir.current = null
  }
  const hold = (k) => ({
    onPointerDown: (e) => { e.preventDefault(); if (active) { dir.current = DIRS[k]; target.current = null } },
    onPointerUp: () => { dir.current = null }, onPointerLeave: () => { dir.current = null }, onPointerCancel: () => { dir.current = null },
    onContextMenu: (e) => e.preventDefault(),
  })
  const z = zoneOf(pos.x, pos.y)
  return <div className="rc-stack grow">
    <QHead q={q} view={view} />
    <h1 className="title rc-q sm">{q.q}</h1>
    {ready > 0 ? <div className="rc-ready num">{ready}</div> : <Timer left={left} limit={view.limit_sec} />}
    <ZoneMap q={q} teams={view.teams} positions={others} me={{ team, ...pos }} mapRef={map}
      onPointerDown={(e) => { aim(e); e.currentTarget.setPointerCapture?.(e.pointerId) }} onPointerMove={(e) => { if (e.buttons) aim(e) }} />
    <div className="rc-zstatus">{closed ? (z != null ? `시간 종료! ${z + 1}번으로 냈어요` : '시간 종료! 칸에 못 들어갔어요')
      : z != null ? <>지금 <b>{z + 1}번</b> 칸에 있어요</> : ready > 0 ? '곧 출발! 맵을 누르면 그쪽으로 달려가요' : '정답 칸으로 달려가세요!'}</div>
    <div className="rc-dpad" aria-label="방향키">
      <button className="u" {...hold('up')} aria-label="위">▲</button>
      <button className="l" {...hold('left')} aria-label="왼쪽">◀</button>
      <button className="r" {...hold('right')} aria-label="오른쪽">▶</button>
      <button className="d" {...hold('down')} aria-label="아래">▼</button>
    </div>
    {err && <div className="err">{err}</div>}
  </div>
}

export function QHead({ q, view }) {
  return <div className="qhead">
    <span className="round">{q.accel ? '🔥 악셀 문제 · 2배' : `${TOPIC[q.topic]}`}</span>
    <span className="sub-live num">{view.qi + 1} / {view.nq}</span>
  </div>
}

function Timer({ left, limit }) {
  return <div className={`timer ${left <= 5 ? 'hurry' : ''}`}>
    <div className="bar"><i style={{ width: `${(left / limit) * 100}%` }} /></div>
    <b className="num" style={{ minWidth: 40, textAlign: 'right' }}>{Math.ceil(left)}</b>
  </div>
}

function RacerResult({ view, t }) {
  const r = t?.result
  const q = view.question
  const played = useRef(null)
  useEffect(() => { if (played.current === view.qi) return; played.current = view.qi; r?.correct ? fx.correct() : fx.wrong() }, [view.qi]) // eslint-disable-line
  return <div className="rc-stack">
    <div className={`verdict rc-verdict ${r?.correct ? 'ok' : 'no'}`}>
      <div style={{ fontSize: 56 }}>{r?.correct ? (r.gain > 0 ? '🏎️' : '✅') : r ? '💨' : '⏱️'}</div>
      <h1 className="title">{r?.correct ? (r.gain > 0 ? `+${r.gain}칸 전진!` : '정답! (순위 밖)') : r ? '아쉬워요, 오답' : '시간 안에 못 냈어요'}</h1>
      {r?.boost && <p className="lead">🚀 응원 부스터 +1칸 포함</p>}
      {r?.correct && <p className="lead num">{(r.ms / 1000).toFixed(2)}초 만에 정답</p>}
    </div>
    <div className="panel"><div className="lead">정답</div><b style={{ fontSize: 22 }}>{q.answer + 1}. {q.opts[q.answer]}</b></div>
    <Track view={view} compact highlight={view.me.team} />
  </div>
}

function RacerPick({ view, token, refetch }) {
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

// 1등 대표: 요리 대결 순서 정하기 → 확정하면 빔에 표시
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
      <p className="lead">확정! 빔 화면에 떴어요.</p>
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

// ── 참관 팀원 ───────────────────────────────────────
function Fan({ view, fid, refetch, onLeave }) {
  const me = view.me
  const t = view.teams.find((x) => x.team === me.team)
  const q = view.question
  const [sent, setSent] = useState(null)
  const [err, setErr] = useState('')
  const last = useRef(0)
  const cheer = async (e) => {
    const now = Date.now(); if (now - last.current < 900) return
    last.current = now; setSent({ e, k: now })
    try { await rpc('rc_cheer', { p_fan: fid, p_emoji: e }, { retry: false }) } catch { /* 응원은 놓쳐도 괜찮다 */ }
  }
  const boost = async () => { setErr(''); try { await rpc('rc_boost', { p_fan: fid }); fx.pop(); bump(); refetch() } catch (e) { setErr(errText(e)) } }
  const canBoost = ['lobby', 'q', 'answer'].includes(view.phase)
  return <>
    <div className="statusbar">
      <div className="me-chip"><span>📣 {me.name}</span></div>
      <div className="rc-team-tag sm" style={{ '--tc': TEAMS[me.team].color }}>{TEAMS[me.team].label} 응원</div>
    </div>
    <FanStage view={view} q={q} />
    <Track view={view} compact highlight={me.team} />
    {view.phase !== 'end' && <div className="panel rc-stack">
      <b>{TEAMS[me.team].label}에게 응원 보내기</b>
      <div className="rc-cheers">{CHEERS.map((e) => <button key={e} onClick={() => cheer(e)} aria-label={`응원 ${e}`}>{e}</button>)}</div>
      {sent && <p key={sent.k} className="rc-sent">{sent.e} 빔 화면으로 날아갔어요!</p>}
    </div>}
    {canBoost && t && <div className="panel rc-stack">
      <b>🚀 응원 부스터 <small className="lead">팀당 1번</small></b>
      <p className="lead">같은 팀 참관자 3명이 누르면, 대표가 다음 문제를 맞힐 때 <b>+1칸</b>!</p>
      <div className="rc-meter"><i style={{ width: `${Math.min(1, t.votes / 3) * 100}%`, background: TEAMS[me.team].color }} /><span className="num">{Math.min(t.votes, 3)}/3</span></div>
      {t.boost === 'armed' ? <div className="badge-on">🚀 발동! 다음 정답에 +1칸</div>
        : t.boost === 'used' ? <div className="lead">이미 썼어요</div>
          : me.boosted ? <div className="lead">투표했어요. 팀원들에게 알려 주세요!</div>
            : <button className="primary" onClick={boost}>부스터 투표하기</button>}
      {err && <div className="err">{err}</div>}
    </div>}
    <button className="link" onClick={onLeave}>이름·응원 팀 바꾸기</button>
  </>
}

function FanStage({ view, q }) {
  const { left, ready } = useClock(view.phase === 'q' ? view.q_started_at : null, view.limit_sec)
  if (view.phase === 'lobby') return <div className="panel"><b>곧 출발해요!</b><p className="lead">대표 {joined(view).length}/3명 입장 · 빔 화면을 같이 봐 주세요.</p></div>
  if ((view.phase === 'q' || view.phase === 'answer') && q) return <div className="panel rc-stack">
    <QHead q={q} view={view} />
    <b style={{ fontSize: 20 }}>{q.q}</b>
    {view.phase === 'q' ? (ready > 0 ? <div className="lead">준비… {ready}</div> : <Timer left={left} limit={view.limit_sec} />)
      : <div className="badge-on">정답 {q.answer + 1}. {q.opts[q.answer]}</div>}
  </div>
  if (view.phase === 'final') return <div className="panel"><b>🥁 최종 순위 발표 중!</b><p className="lead">빔 화면을 봐 주세요.</p></div>
  return <div className="panel rc-stack"><b>🏆 최종 순위</b>
    {view.ranks.map((tm, i) => { const r = view.teams.find((x) => x.team === tm)
      return <div key={tm} className="rc-final-row" style={{ '--tc': TEAMS[tm].color }}><b>{i + 1}등</b><span>{r?.avatar} {TEAMS[tm].label} {r?.name}</span>{r?.color && <i style={{ background: DRESS[r.color].hex }} title={DRESS[r.color].label} />}</div> })}
  </div>
}
