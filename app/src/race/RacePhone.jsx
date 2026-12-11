import { useEffect, useMemo, useRef, useState } from 'react'
import { unlockAudio, audioReady, sfxOn, setSfxOn } from '../lib/fx'
import { useWakeLock } from './wake'
import { rpc } from '../lib/supabase'
import { serverNow } from '../lib/clock'
import { DEMO } from '../lib/demo'
import { CHEERS, QUICK_CHATS, ORDER, ROUNDS, TEAMS, at, bump, demoMe, errText, joined, sendMove, standings, store, useMoves, useNow, useRace, zoneOf } from './api'
import { Car, HowTo, Lights, RaceStrip, bbHint, goState, lightsState, recordText, zoneCells } from './parts'
import { BaseballBoard, FeedLayer, Intro, Podium, R1Board, R3Board, ResultBoard, Benefits, useFeed } from './RaceScreen'
import { BananaBar, BananaFlash } from './banana'
import { PredictBars, PredictCard, PredictStatus, PredKings } from './predict'
import ZoneMap, { placeOf } from './ZoneMap'
import { Entry } from './Join'
import { RacerPick } from './Pick'
import { sfx } from './sfx'

const buzz = (p) => { try { navigator.vibrate?.(p) } catch { /* iOS 미지원 */ } }

// #/race      드라이버(대표)·응원단 둘 다 (처음에 고른다)
// #/race/fan  응원단 바로 입장
export default function RacePhone({ fanOnly = false }) {
  const [me, setMe] = useState(() => (DEMO ? demoMe() : store.get('me')))
  const id = me?.role === 'racer' ? me.token : me?.id
  // 빔 없이 각자 폰으로 본다: 경기 중엔 응원단도 자주 읽는다(1.2초), 평소엔 2.5초
  const [busy, setBusy] = useState(false)
  const { floats, chats, onCheers, onChats } = useFeed(6)
  const [flow, setFlow] = useState(() => store.get('flow') !== false)   // 채팅을 화면에 흘릴지(가리면 끌 수 있게)
  useEffect(() => { const f = () => setFlow(store.get('flow') !== false); addEventListener('rc-flow', f); return () => removeEventListener('rc-flow', f) }, [])
  const { view, error, refetch } = useRace(id ?? null, me?.role === 'racer' ? 1000 : busy ? 1200 : 2500, { withCheers: !!me, onCheers, onChats })
  useEffect(() => { setBusy(view?.phase === 'play') }, [view?.phase])
  useWakeLock(!!me)
  // 단계가 바뀌면 맨 위로(채팅 보느라 내려가 있어도 경기 화면을 놓치지 않게)
  useEffect(() => { if (me && view?.phase) try { scrollTo({ top: 0, behavior: 'smooth' }) } catch { /* noop */ } }, [view?.phase, view?.stage, view?.attempt]) // eslint-disable-line
  const save = (v) => { if (DEMO) return; store.set('me', v); setMe(v) }
  useEffect(() => { if (view && id && view._for === id && !view.me) save(null) }, [view, id]) // eslint-disable-line

  let body
  if (!view) body = <div className="center"><p className="lead">{error ? '연결 중…' : '불러오는 중…'}</p></div>
  else if (!me) body = <Entry fanOnly={fanOnly} view={view} onDone={(v) => { save(v); setTimeout(refetch, 50) }} />
  else if (view._for !== id || !view.me) body = <div className="center"><p className="lead">불러오는 중…</p></div>
  else if (me.role === 'racer') body = <Driver view={view} token={me.token} refetch={refetch} />
  else body = <Fan view={view} fid={me.id} onLeave={() => save(null)} />
  const full = view?.phase === 'play' && view?.me && (me?.role === 'racer' || view.stage === 'r2')
  return <div className={`phone rc-phone gp-phone ${full ? 'gp-full' : ''}`} onPointerDown={unlockAudio}>
    {!full && <div className="gp-topbar"><i className="gp-checker" /><b>BRAIN ACCEL GRAND PRIX</b>{me && <SoundChip />}</div>}
    {error && view && <div className="err">연결이 잠깐 끊겼어요. 다시 잇는 중…</div>}
    {body}
    {me && view?.me && !(me.role === 'racer' && view.phase === 'play') && <FeedLayer floats={floats} chats={flow ? chats : []} m />}
    {me && view?.me && <BananaFlash view={view} m />}
  </div>
}

// ── 공통 ───────────────────────────────────────────
function RoundCard({ stage, compact = false }) {
  const r = ROUNDS[stage]
  return <div className={`gp-roundcard ${compact ? 'compact' : ''}`}>
    <small>{r.no} · {r.en}</small>
    <b><span>{r.icon}</span>{r.name}</b>
    <HowTo stage={stage} m />
    {!compact && <em>🏁 {r.how}</em>}
  </div>
}
function Schedule({ view }) {
  return <ol className="gp-schedule">{ORDER.map((k) => <li key={k} className={view.stage === k ? 'on' : ''}><span>{ROUNDS[k].icon}</span><b>{ROUNDS[k].name}</b><small>{k === 'fin' ? '포인트 2배' : '3·2·1점'}</small></li>)}</ol>
}
function MiniTower({ view, me }) {
  return <div className="gp-minitower">{standings(view).map((t, i) => <div key={t.team} className={t.team === me ? 'me' : ''} style={{ '--tc': TEAMS[t.team].color }}>
    <b>P{i + 1}</b><span>{t.avatar} {TEAMS[t.team].label} {t.name}</span><em className="num">{t.total}<small>pt</small></em></div>)}</div>
}
function Countdown({ n }) {
  useEffect(() => { if (n > 0) sfx.count() }, [n])
  return <div className="gp-count" key={n}>{n}</div>
}
// 소리: 폰은 한 번 눌러야 소리가 난다(브라우저 정책). 위쪽 작은 버튼으로 켜고 끈다
function SoundChip() {
  const [, re] = useState(0)
  useEffect(() => { const t = setInterval(() => re((n) => n + 1), 2000); return () => clearInterval(t) }, [])
  if (DEMO) return null
  const ready = audioReady(), on = sfxOn()
  return <button className={`gp-sound ${ready && on ? 'on' : ''}`} onClick={() => { unlockAudio(); setSfxOn(!(ready && on)); setTimeout(() => { if (!(ready && on)) sfx.ding(); re((n) => n + 1) }, 60) }}>{ready && on ? '🔊' : '🔇 소리 켜기'}</button>
}

// ── 드라이버(팀 대표) ─────────────────────────────────
function Driver({ view, token, refetch }) {
  const me = view.me
  const t = view.teams.find((x) => x.team === me.team)
  const head = <div className="gp-driverbar" style={{ '--tc': TEAMS[me.team].color }}>
    <span className="gp-dnum">{me.team}</span><span className="gp-dname"><b>{me.name}</b><small>{TEAMS[me.team].label} 드라이버</small></span>
    <span className="gp-dpts num">{t?.total ?? 0}<small>PTS</small></span>
  </div>
  switch (view.phase) {
    case 'lobby': return <>{head}<div className="gp-garage big"><Car team={me.team} avatar={me.avatar} size={1.8} /></div>
      <h1 className="title gp-title">그리드에 섰어요!</h1><p className="lead">4라운드로 서열을 가려요. 라운드마다 1등 3점 · 2등 2점 · 3등 1점, 결승은 2배!</p><Schedule view={view} /></>
    case 'intro': return <>{head}<RoundCard stage={view.stage} /><p className="lead center-t">진행자가 시작하면 이 화면이 바로 경기 화면으로 바뀌어요. 👀</p><div className="panel"><PredictBars view={view} /></div><MiniTower view={view} me={me.team} /></>
    case 'play':
      if (view.stage === 'r1') return <R1 view={view} token={token} team={me.team} />
      if (view.stage === 'r2') return <Tapper view={view} who={token} team={me.team} racer />
      if (view.stage === 'r3') return <R3 view={view} token={token} team={me.team} refetch={refetch} />
      return <Baseball view={view} token={token} team={me.team} />
    case 'result': return <>{head}<StageResult view={view} team={me.team} /><BananaBar view={view} me={me} who={token} onDone={refetch} /><div className="gp-mob"><ResultBoard view={view} m /></div><MiniTower view={view} me={me.team} /></>
    case 'podium': return <>{head}<div className="gp-mob"><Podium view={view} m /></div></>
    default: return <>{head}<RacerPick view={view} token={token} refetch={refetch} /><div className="gp-mob"><Benefits view={view} m /></div></>
  }
}

function StageResult({ view, team }) {
  const p = view.teams.find((x) => x.team === team)?.points?.[view.stage]
  const r = ROUNDS[view.stage]
  if (!p) return null
  return <div className={`gp-myresult p${p.place}`}>
    <small>{r.no} · {r.name}</small>
    <b>P{p.place}</b>
    <em>+{p.pts} PTS</em>
    <span>{recordText(view.stage, p.score)}</span>
  </div>
}

// ── R1 스타트 신호: 폰이 직접 반응 시간을 잰다(통신 지연과 무관) ──
function R1({ view, token, team }) {
  const [st, setSt] = useState(() => lightsState(view, serverNow()))
  const out = useRef(null)          // 이 폰 화면에서 불이 꺼진 순간(performance 시각)
  const [mine, setMine] = useState(null)   // { ms } | { foul } | { miss }
  const key = `${view.attempt}:${view.go_at}`
  const done = view.teams.find((x) => x.team === team)?.runs?.find((r) => r.a === view.attempt)
  useEffect(() => { out.current = null; setMine(null) }, [key])
  useEffect(() => {
    let raf, last = ''
    const loop = () => {
      const s = lightsState(view, serverNow())
      if (s.out && out.current == null) out.current = performance.now()
      const k = `${s.pre}:${s.on}:${s.out}`
      if (k !== last) { last = k; setSt(s); if (s.on && !s.out) buzz(15) }
      if (!s.out || performance.now() - out.current < 3000) raf = requestAnimationFrame(loop)
      else setMine((m) => m ?? { miss: true })
    }
    raf = requestAnimationFrame(loop)
    return () => cancelAnimationFrame(raf)
  }, [key]) // eslint-disable-line
  const tap = async (e) => {
    if (mine || done || st.pre > 0) return
    const t = e.timeStamp || performance.now()
    let res
    if (!st.out || out.current == null) res = { foul: true }
    else { const ms = Math.round(t - out.current); res = ms < 100 ? { foul: true, early: ms } : { ms } }
    setMine(res); buzz(res.foul ? [100, 50, 100] : 30)
    if (res.foul) { sfx.foul(); sfx.fail(0.6) }
    try { await rpc('rc_run', { p_token: token, p_attempt: view.attempt, p_val: res.ms ?? 0, p_foul: !!res.foul }, { retry: true }); bump() } catch { /* 기록 실패해도 화면은 유지 */ }
  }
  const r = (done ? (done.foul ? { foul: true } : done.val != null ? { ms: done.val } : null) : null) ?? mine
  return <div className={`gp-r1 ${st.out ? 'out' : ''} ${r?.foul ? 'foul' : ''}`} onPointerDown={tap}>
    <div className="gp-r1-head"><b>🚦 스타트 신호</b><span>출발 {view.attempt} / 3</span></div>
    <Lights on={st.on} out={st.out} />
    <div className="gp-r1-msg">
      {r ? (r.foul ? <><Car team={team} avatar={view.me.avatar} size={1} className="spin" /><b>부정출발!</b><small>불이 다 꺼진 뒤에 눌러야 해요</small></>
        : r.miss ? <><b>놓쳤어요</b><small>1.000초로 기록돼요</small></>
          : <><b className="num">{(r.ms / 1000).toFixed(3)}<small>초</small></b><small>{r.ms < 250 ? '번개 출발! ⚡' : r.ms < 350 ? '좋은 출발!' : '조금 늦었어요'}</small></>)
        : st.pre > 0 ? <><b>손가락 준비</b><small>화면 아무 데나 누르면 돼요 · {st.pre}</small></>
          : st.out ? <b className="gp-go">GO!</b> : <><b>빨간불 {st.on}/5</b><small>다 켜졌다가 꺼지는 순간 탭!</small></>}
    </div>
    {r ? <div className="gp-rivals">{view.teams.filter((t) => t.name).map((t) => { const x = t.runs?.find((y) => y.a === view.attempt)
      return <div key={t.team} className={t.team === team ? 'me' : ''} style={{ '--tc': TEAMS[t.team].color }}><span>{t.avatar}</span><b>{TEAMS[t.team].label}</b><em className="num">{x ? (x.foul ? 'FOUL' : x.val != null ? (x.val / 1000).toFixed(3) : '✓') : '…'}</em></div> })}</div>
      : <div className="gp-tapzone">TAP</div>}
  </div>
}

// ── R2 풀악셀 연타(드라이버·응원단 공용) ──
function Tapper({ view, who, team, racer = false }) {
  const now = useNow(100)
  const g = goState(view, now)
  const startN = racer ? (view.teams.find((x) => x.team === team)?.runs?.[0]?.val ?? 0) : (view.me?.taps ?? 0)
  const n = useRef(startN), sent = useRef(startN), stamps = useRef([])
  const [count, setCount] = useState(startN)
  const [rate, setRate] = useState(0)
  const key = view.go_at
  const firstKey = useRef(key)
  useEffect(() => { if (key === firstKey.current) return; firstKey.current = null; n.current = 0; sent.current = 0; setCount(0); stamps.current = [] }, [key])
  // 묶어서 보낸다: 드라이버 0.5초, 응원단 1초마다(50명이 몰려도 가볍게)
  useEffect(() => {
    const push = () => { if (n.current !== sent.current) { sent.current = n.current; rpc('rc_tap', { p_me: who, p_n: n.current }, { retry: false }).catch(() => { sent.current = -1 }) } }
    const k = setInterval(push, racer ? 500 : 1000)
    const r = setInterval(() => { const t = performance.now(); stamps.current = stamps.current.filter((x) => t - x < 1000); setRate(stamps.current.length) }, 250)   // 내 속도(화면용)
    return () => { clearInterval(k); clearInterval(r) }
  }, [key, who, racer])
  useEffect(() => { if (g.ended) { const k = setTimeout(() => rpc('rc_tap', { p_me: who, p_n: n.current }).catch(() => {}), 200); return () => clearTimeout(k) } }, [g.ended]) // eslint-disable-line
  // 연타 입력: 터치는 손가락마다 1번(두 손가락 동시 OK), 화면 갱신은 한 프레임에 한 번, 소리·진동은 가볍게
  const btn = useRef(null), num = useRef(null), live = useRef(false), raf = useRef(0), lastFx = useRef(0)
  live.current = g.live
  useEffect(() => {
    const el = btn.current; if (!el) return
    // 탭 손맛: 누른 자리에 +1 이 튀어 오르고, 버튼이 꾹 눌리고 숫자가 통통.
    // 미리 만든 4개를 돌려 쓰고 transform 만 움직인다(느린 폰에서도 끊기지 않게)
    const pool = Array.from({ length: 4 }, () => {
      const plus = document.createElement('i'); plus.className = 'gp-tapplus'; plus.textContent = '+1'
      el.append(plus); return { plus, a: null }
    })
    let pi = 0, box = null, press = null
    const pop = (x, y) => {
      press?.cancel(); press = el.animate?.([{ transform: 'translateY(6px) scale(0.96)' }, { transform: 'none' }], { duration: 140, easing: 'ease-out' })
      if (!box) { box = el.getBoundingClientRect(); setTimeout(() => { box = null }, 500) }
      const px = (x ?? box.left + box.width / 2) - box.left, py = (y ?? box.top + box.height / 2) - box.top
      const f = pool[pi = (pi + 1) % pool.length], dx = (Math.random() - 0.5) * 60
      f.a?.cancel()
      f.a = f.plus.animate?.([{ transform: `translate(${px}px, ${py}px) translate(-50%, -50%) scale(0.6)`, opacity: 1 }, { transform: `translate(${px + dx}px, ${py - 90}px) translate(-50%, -50%) scale(1.3)`, opacity: 0 }], { duration: 450, easing: 'ease-out', fill: 'forwards' })
    }
    const hit = (k, pts) => {
      if (!live.current) return
      const t = performance.now()
      stamps.current = stamps.current.filter((x) => t - x < 1000)
      for (let i = 0; i < k && stamps.current.length < 16; i++) { stamps.current.push(t); n.current++ }   // 1초 16번까지(오토클릭 방지)
      if (!raf.current) raf.current = requestAnimationFrame(() => { raf.current = 0; setCount(n.current); num.current?.animate?.([{ transform: 'scale(1.25)' }, { transform: 'scale(1)' }], { duration: 120 }) })
      pts.forEach(([x, y]) => pop(x, y))
      if (t - lastFx.current > 70) { lastFx.current = t; sfx.tap(); buzz(6) }
    }
    const onTouch = (e) => { e.preventDefault(); hit(e.changedTouches.length, [...e.changedTouches].map((p) => [p.clientX, p.clientY])) }
    const onPointer = (e) => { if (e.pointerType === 'touch') return; e.preventDefault(); hit(1, [[e.clientX, e.clientY]]) }
    el.addEventListener('touchstart', onTouch, { passive: false })
    el.addEventListener('pointerdown', onPointer)
    return () => { el.removeEventListener('touchstart', onTouch); el.removeEventListener('pointerdown', onPointer); cancelAnimationFrame(raf.current); raf.current = 0; pool.forEach((f) => f.plus.remove()) }
  }, [])
  const tc = TEAMS[team].color
  return <div className={`gp-r2 ${g.live ? 'racing' : ''}`} style={{ '--tc': tc }}>
    <div className="gp-r2-head"><b>{racer ? '🔥 풀악셀' : `🔥 ${TEAMS[team].label} 슬립스트림`}</b><span className="num">{g.live ? `${g.left.toFixed(1)}초` : g.ended ? '종료' : '곧 출발'}</span></div>
    <div className="gp-r2-bar"><i style={{ transform: `scaleX(${g.live ? g.left / 10 : g.ended ? 0 : 1})` }} /></div>
    <RaceStrip view={view} me={team} />
    <div className="gp-gauge sm" style={{ '--rpm': Math.min(1, rate / 12) }}><div className="gp-gauge-arc" /><i className="gp-needle" /><b ref={num} className="num">{Math.max(count, racer ? (view.teams.find((x) => x.team === team)?.runs?.[0]?.val ?? 0) : (view.me?.taps ?? 0))}</b><small>{racer ? 'TAPS' : '응원 연타'}</small></div>
    <div className={`gp-combo ${rate >= 12 ? 'max' : rate >= 8 ? 'hot' : rate >= 4 ? 'on' : ''}`}>{!g.live ? '\u00a0' : rate >= 12 ? '🚀 MAX 스피드!' : rate >= 8 ? '🔥 불붙었다!' : rate >= 4 ? `⚡ 초당 ${rate}번` : '더 빨리! 👆'}</div>
    {g.count > 0 && <Countdown n={g.count} />}
    <button ref={btn} className={`gp-tapbtn ${g.live ? '' : 'off'}`} aria-disabled={!g.live} aria-label="연타">{g.ended ? '🏁 FINISH' : g.live ? 'TAP!' : 'READY'}</button>
    <p className="gp-r2-tip">{racer ? '팀원들 연타가 슬립스트림으로 더해져요!' : '내 연타가 우리 대표 차를 밀어 줘요!'}</p>
  </div>
}

// ── R3 눈치 존: 아바타를 점수 칸으로. 겹치면 충돌 0점 ──
const SPEED = 0.8
const DIRS = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] }
function R3({ view, token, team }) {
  const now = useNow(100)
  const g = goState(view, now)
  const active = g.live
  const others = useMoves(view.attempt)
  const [pos, setPos] = useState({ x: 0.5, y: 0.5 })
  const [err, setErr] = useState('')
  const P = useRef({ x: 0.5, y: 0.5 }), target = useRef(null), dir = useRef(null), map = useRef(null)
  const sent = useRef({ zone: null, at: 0, x: 0.5, y: 0.5 }), pending = useRef(null)
  const key = `${view.attempt}:${view.go_at}`
  useEffect(() => { P.current = { x: 0.5, y: 0.5 }; setPos(P.current); target.current = null; dir.current = null; sent.current = { zone: null, at: 0, x: 0.5, y: 0.5 }; setErr('') }, [key])
  const report = (z) => {
    clearTimeout(pending.current)
    pending.current = setTimeout(async () => {
      if (sent.current.zone === z) return
      sent.current.zone = z
      try { await rpc('rc_zone', { p_token: token, p_zone: z }, { retry: false }); if (z != null) buzz(12); bump() } catch (e) { sent.current.zone = undefined; setErr(errText(e)) }
    }, 120)
  }
  useEffect(() => () => clearTimeout(pending.current), [])
  useEffect(() => {
    if (!active) return
    let raf, last = performance.now()
    const step = (t) => {
      const dt = Math.min(0.05, (t - last) / 1000); last = t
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
      const s = sent.current
      if (t - s.at > 200 && (Math.abs(s.x - x) > 0.004 || Math.abs(s.y - y) > 0.004)) { s.at = t; s.x = x; s.y = y; sendMove(team, view.attempt, x, y) }
      raf = requestAnimationFrame(step)
    }
    raf = requestAnimationFrame(step)
    return () => cancelAnimationFrame(raf)
  }, [active, key]) // eslint-disable-line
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
  const myT = view.teams.find((t) => t.team === team)
  const shown = DEMO && myT?.runs?.find((r) => r.a === view.attempt) ? placeOf(myT, {}, view.attempt) : pos   // 데모는 대본 위치로
  const z = zoneOf(shown.x, shown.y)
  // 랩이 끝나면 결과: 같은 칸에 다른 대표가 있으면 충돌
  const rivals = view.teams.filter((t) => t.team !== team && t.runs?.find((r) => r.a === view.attempt)?.val === z)
  const cells = zoneCells(view.zones)
  return <div className="gp-r3">
    <div className="gp-r3-head"><b>🧠 눈치 존</b><span>LAP {view.attempt} / 3</span><span className="num">{g.live ? `${Math.ceil(g.left)}초` : g.ended ? '종료' : ''}</span></div>
    <ZoneMap cells={cells} teams={view.teams} positions={others} me={{ team, ...shown }} mapRef={map} lap={view.attempt}
      onPointerDown={(e) => { aim(e); e.currentTarget.setPointerCapture?.(e.pointerId) }} onPointerMove={(e) => { if (e.buttons) aim(e) }} />
    {g.count > 0 && <Countdown n={g.count} />}
    <div className={`gp-r3-status ${g.ended ? (z == null ? 'zero' : rivals.length ? 'crash' : 'win') : ''}`}>
      {g.ended ? (z == null ? '피트에 남았어요 · 0점' : rivals.length ? `💥 ${rivals.map((r) => TEAMS[r.team].label).join('·')}와 충돌! 0점` : `+${cells[z]?.value}점 획득!`)
        : z != null ? <>지금 <b>{cells[z]?.icon} {cells[z]?.value}점</b> 칸</> : g.count > 0 ? '높은 점수 칸을 노리되, 겹치면 충돌!' : '칸으로 달려가세요!'}
    </div>
    <div className="rc-dpad" aria-label="방향키">
      <button className="u" {...hold('up')} aria-label="위">▲</button>
      <button className="l" {...hold('left')} aria-label="왼쪽">◀</button>
      <button className="r" {...hold('right')} aria-label="오른쪽">▶</button>
      <button className="d" {...hold('down')} aria-label="아래">▼</button>
    </div>
    {err && <div className="err">{err}</div>}
  </div>
}

// ── 결승 숫자야구: 키패드로 3자리 추측 → 서버가 S·B 힌트. 메모판으로 숫자 지우기 ──
function Baseball({ view, token, team }) {
  const now = useNow(250)
  const g = goState(view, now)
  const mine = view.teams.find((x) => x.team === team)
  const bb = mine?.bb ?? [], done = mine?.runs?.[0]
  const [inp, setInp] = useState('')
  const [memo, setMemo] = useState({})        // 숫자 → 1(✕ 없음) · 2(○ 있음)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState('')
  const [last, setLast] = useState(null)      // 방금 받은 힌트(서버 반영 전에도 바로 보이게)
  const key = view.go_at
  useEffect(() => { setInp(''); setMemo({}); setLast(null); setErr('') }, [key])
  const rows = last && !bb.some((x) => x.n === last.n) ? [...bb, last] : bb
  const solved = done ? !done.foul : rows.some((x) => x.s === 3)
  const over = done || solved || rows.length >= 10 || g.ended
  const press = (d) => { if (busy || over || !g.live) return; setErr(''); if (inp.includes(d) || inp.length >= 3) return; setInp(inp + d); sfx.tap(); buzz(8) }
  const submit = async () => {
    if (inp.length !== 3 || busy || over) return
    setBusy(true); setErr('')
    try {
      const r = await rpc('rc_guess', { p_token: token, p_guess: inp }, { retry: false })
      setLast({ n: r.n, s: r.s, b: r.b, g: inp }); setInp('')
      if (r.solved) { sfx.fanfare(); buzz([60, 40, 60, 40, 200]) } else if (r.n >= 10) { sfx.fail(); buzz([120, 60, 120]) } else { r.s === 2 ? sfx.ding() : sfx.lap(); buzz(20) }
      bump()
    } catch (e) { setErr(errText(e)); if (/SAME_GUESS|BAD_GUESS/.test(String(e?.message))) setInp('') }
    setBusy(false)
  }
  const mark = (d) => setMemo((m) => ({ ...m, [d]: ((m[d] ?? 0) + 1) % 3 }))
  const head = <div className="gp-r3-head"><b>⚾ 숫자야구 · FINAL</b><span className="num">{g.count ? '' : g.ended ? '종료' : `${Math.floor(g.left / 60)}:${String(Math.floor(g.left % 60)).padStart(2, '0')}`}</span><span className="num">{rows.length}/10번</span></div>
  const log = <ol className="gp-bblog">{rows.slice().reverse().map((x) => <li key={x.n} className={x.s === 3 ? 'hr' : x.s === 2 ? 'hot' : x.s + x.b === 0 ? 'out' : ''}>
    <span className="num">{x.n}</span><code>{x.g ?? '●●●'}</code><b>{bbHint(x.s, x.b)}</b></li>)}</ol>
  if (over) return <div className={`gp-bb over ${solved ? 'win' : 'dead'}`}>
    {head}
    <div className="gp-brain-res"><b>{solved ? '⚾ 홈런!' : g.ended && !rows.length ? '⏱ 시간 종료' : '💥 아웃!'}</b>
      <em className="num">{solved ? `${rows.length}번 만에 맞혔어요` : '이번엔 못 맞혔어요'}</em></div>
    {log}
    <p className="lead center-t">다른 드라이버가 끝날 때까지 기다려요 🥁</p>
  </div>
  return <div className="gp-bb">
    {head}
    {g.count > 0 && <Countdown n={g.count} />}
    <p className="gp-bb-rule"><b>S</b> 숫자·자리 다 맞음 · <b>B</b> 숫자만 맞음 · <b>OUT</b> 하나도 없음</p>
    <div className="gp-bb-slots">{[0, 1, 2].map((i) => <b key={i} className={inp[i] ? 'on' : ''}>{inp[i] ?? ''}</b>)}</div>
    <div className="gp-bb-keys">{'123456789'.split('').map((d) => <button key={d} className={`m${memo[d] ?? 0}`} disabled={!g.live || inp.includes(d)} onClick={() => press(d)}>{d}</button>)}
      <button className="del" disabled={!inp} onClick={() => setInp(inp.slice(0, -1))} aria-label="지우기">⌫</button>
      <button className="go" disabled={inp.length !== 3 || busy || !g.live} onClick={submit}>{busy ? '…' : '던지기!'}</button>
    </div>
    {err && <div className="err">{err}</div>}
    <div className="gp-bb-memo"><small>📝 메모 (눌러서 ✕ 없음 → ○ 있음)</small><div>{'123456789'.split('').map((d) => <button key={d} className={`m${memo[d] ?? 0}`} onClick={() => mark(d)}>{d}</button>)}</div></div>
    {rows.length > 0 && log}
  </div>
}

// ── 응원단 ─────────────────────────────────────────
function Fan({ view, fid, onLeave }) {
  const me = view.me
  const [sent, setSent] = useState(null)
  const last = useRef(0)
  const cheer = async (e) => {
    const t = Date.now(); if (t - last.current < 900) return
    last.current = t; setSent({ e, k: t })
    try { await rpc('rc_cheer', { p_fan: fid, p_emoji: e }, { retry: false }) } catch { /* 응원은 놓쳐도 괜찮다 */ }
  }
  if (view.phase === 'play' && view.stage === 'r2') return <Tapper view={view} who={fid} team={me.team} />
  const ourT = view.teams.find((t) => t.team === me.team)
  const board = view.phase === 'lobby' ? <FanStage view={view} team={me.team} />
    : view.phase === 'intro' ? <Intro view={view} m />
      : view.phase === 'play' ? (view.stage === 'r1' ? <R1Board view={view} m /> : view.stage === 'r3' ? <R3Board view={view} m /> : <BaseballBoard view={view} m />)
        : view.phase === 'result' ? <ResultBoard view={view} m />
          : view.phase === 'podium' ? <Podium view={view} m /> : <Benefits view={view} m />
  return <>
    <div className="gp-driverbar fan" style={{ '--tc': TEAMS[me.team].color }}>
      <span className="gp-dnum">📣</span><span className="gp-dname"><b>{me.name} {me.pred_pts > 0 && <em className="gp-predbadge">🔮{me.pred_pts}</em>}</b><small>{TEAMS[me.team].label} 응원단 · 드라이버 {ourT?.name ?? '입장 전'}</small></span>
      <span className="gp-dpts num">{ourT?.total ?? 0}<small>PTS</small></span>
    </div>
    {view.phase === 'intro' && <PredictCard view={view} fid={fid} />}
    {['play', 'result'].includes(view.phase) && <PredictStatus view={view} />}
    {view.phase !== 'lobby' && <div className="gp-mob" key={`${view.phase}:${view.stage}`}>{board}</div>}
    {['pick', 'end'].includes(view.phase) && <PredKings view={view} />}
    {view.phase === 'lobby' && board}
    <BananaBar view={view} me={me} who={fid} />
    {['intro', 'play', 'result'].includes(view.phase) && <MiniTower view={view} me={me.team} />}
    <FanChat view={view} fid={fid} />
    {view.phase !== 'end' && <div className="panel rc-stack">
      <b>{TEAMS[me.team].label}에게 응원 보내기</b>
      <div className="rc-cheers">{CHEERS.map((e) => <button key={e} onClick={() => cheer(e)} aria-label={`응원 ${e}`}>{e}</button>)}</div>
      {sent && <p key={sent.k} className="rc-sent">{sent.e} 모두의 화면에 날아갔어요!</p>}
    </div>}
    <button className="link" onClick={onLeave}>이름·응원 팀 바꾸기</button>
  </>
}

// 응원단 채팅: 모두의 화면에 탄막처럼 흘러간다(30자, 2초에 한 번)
function FanChat({ view, fid }) {
  const [text, setText] = useState('')
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const [mine, setMine] = useState([])     // 방금 보낸 것(서버 반영 전에도 바로 보이게)
  const send = async (t) => {
    const body = (t ?? text).trim(); if (!body || busy) return
    setBusy(true); setErr('')
    try { await rpc('rc_say', { p_fan: fid, p_text: body }, { retry: false }); if (t == null) setText(''); setMine((m) => [...m, { id: `m${Date.now()}`, team: view.me.team, name: view.me.name, body }].slice(-3)); buzz(10) } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  const feed = [...(view.chat_recent ?? [])]
  mine.forEach((m) => { if (!feed.some((f) => f.body === m.body && f.name === m.name)) feed.push(m) })
  return <div className="panel gp-chat">
    <div className="gp-chat-head"><b>💬 응원 채팅 <small>모두의 화면에 흘러가요</small></b><FlowToggle /></div>
    <div className="gp-chat-feed">{feed.slice(-6).map((c) => <p key={c.id}><b style={{ color: TEAMS[c.team]?.color }}>{c.name}</b>{c.body}</p>)}
      {!feed.length && <p className="gp-chat-empty">첫 응원을 남겨 보세요!</p>}</div>
    {view.chat_on === false ? <p className="lead">지금은 채팅이 꺼져 있어요.</p> : <>
      <div className="gp-chat-quick">{QUICK_CHATS.map((q) => <button key={q} disabled={busy} onClick={() => send(q)}>{q}</button>)}</div>
      <form className="gp-chat-input" onSubmit={(e) => { e.preventDefault(); send() }}>
        <input value={text} maxLength={30} onChange={(e) => setText(e.target.value)} placeholder="응원 한마디 (30자)" aria-label="채팅" enterKeyHint="send" />
        <button type="submit" disabled={!text.trim() || busy}>보내기</button>
      </form>
      {err && <div className="err">{err}</div>}
    </>}
  </div>
}

function FlowToggle() {
  const [on, setOn] = useState(() => store.get('flow') !== false)
  return <button className={`gp-flow ${on ? 'on' : ''}`} onClick={() => { store.set('flow', !on); setOn(!on); dispatchEvent(new Event('rc-flow')) }}>{on ? '흘리기 켬' : '흘리기 끔'}</button>
}

function FanStage({ view, team }) {
  if (view.phase === 'lobby') return <div className="panel"><b>🏁 곧 출발해요!</b><p className="lead">드라이버 {joined(view).length}/3명 입장. 라운드마다 <b>🔮 1등 예측</b>(맞히면 점수), 2라운드 <b>풀악셀</b>에서는 응원단 연타가 우리 차를 밀어 줘요!</p><Schedule view={view} /></div>
  if (view.phase === 'intro') return <RoundCard stage={view.stage} compact />
  if (view.phase === 'play') return <div className="panel gp-watching"><b>{ROUNDS[view.stage].icon} {ROUNDS[view.stage].name} 진행 중</b><p className="lead">응원 이모지로 기 살려 주세요 🔥</p></div>
  if (view.phase === 'result') { const p = view.teams.find((t) => t.team === team)?.points?.[view.stage]
    return <div className="panel"><b>{ROUNDS[view.stage].name} 결과</b><p className="lead">우리 팀 <b>P{p?.place ?? '-'}</b> · +{p?.pts ?? 0}점 · {recordText(view.stage, p?.score)}</p></div> }
  if (view.phase === 'podium') return <div className="panel"><b>🥁 시상대 발표 중!</b></div>
  return <div className="panel"><b>🏆 최종 순위</b><p className="lead">{view.ranks.map((t, i) => `${i + 1}등 ${TEAMS[t].label}`).join(' · ')}</p></div>
}
