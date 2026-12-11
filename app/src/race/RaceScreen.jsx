import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import QRCode from 'qrcode'
import { Volume2, VolumeX } from 'lucide-react'
import { fx, unlockAudio, audioReady, sfxOn, setSfxOn } from '../lib/fx'
import { startScreenFit } from '../lib/fit'
import { DEMO } from '../lib/demo'
import { BENEFITS, DRESS, ORDER, ROUNDS, TEAMS, at, joined, refreshLocal, useNow, useRace } from './api'
import { Car, Checker, HowTo, Confetti, Lights, TimingTower, bbHint, goState, lightsState, mindResult, r2dist, recordText } from './parts'
import { BananaBar, BananaFlash } from './banana'
import { PredictBars, PredKings } from './predict'
import { sfx } from './sfx'

const base = () => `${location.origin}${location.pathname}`

// 응원 이모지(떠오름) + 채팅(탄막). 빔과 응원단 폰이 같이 쓴다
export function useFeed(maxChat = 12) {
  const [floats, setFloats] = useState([])
  const [chats, setChats] = useState([])
  const lane = useRef(0)
  const onCheers = useCallback((list) => {
    const add = list.slice(-20).map((c, i) => ({ ...c, x: 4 + Math.random() * 88, d: i * 90, s: 0.8 + Math.random() * 0.6 }))
    setFloats((f) => [...f, ...add].slice(-40))
    add.forEach((c) => setTimeout(() => setFloats((f) => f.filter((x) => x.id !== c.id)), 3400 + c.d))
  }, [])
  const onChats = useCallback((list) => {
    const add = list.slice(-maxChat).map((c, i) => ({ ...c, lane: (lane.current = (lane.current + 3) % 8), d: i * 450, dur: 8 + Math.random() * 3 }))
    setChats((f) => [...f, ...add].slice(-30))
    add.forEach((c) => setTimeout(() => setChats((f) => f.filter((x) => x.id !== c.id)), c.d + c.dur * 1000 + 300))
    sfx.chat()
  }, [maxChat])
  return { floats, chats, onCheers, onChats }
}
export function FeedLayer({ floats, chats, m = false }) {
  return <>
    <div className={`gp-danmaku ${m ? 'm' : ''}`} aria-hidden>{chats.map((c) =>
      <span key={c.id} style={{ top: `${12 + c.lane * 10}%`, animationDuration: `${c.dur}s`, animationDelay: `${c.d}ms`, '--tc': TEAMS[c.team]?.color }}><b>{c.name}</b>{c.body}</span>)}</div>
    <div className="rc-floats" aria-hidden>{floats.map((c) =>
      <span key={c.id} style={{ left: `${c.x}%`, animationDelay: `${c.d}ms`, '--tc': TEAMS[c.team]?.color, fontSize: `${(m ? 34 : 56) * c.s}px` }}>{c.emoji}</span>)}</div>
  </>
}

// #/race/screen — 빔. F1 중계 화면처럼: 위 중계 바, 왼쪽 타이밍 타워, 가운데 경기
export default function RaceScreen() {
  const { floats, chats, onCheers, onChats } = useFeed()
  const { view, error } = useRace(null, 700, { withCheers: true, onCheers, onChats })
  useEffect(() => startScreenFit(), [])
  if (!view) return <div className="screen gp-screen"><h1>BRAIN ACCEL GRAND PRIX</h1><p className="lead">{error ? '연결 중…' : '불러오는 중…'}</p></div>
  const tower = ['intro', 'play', 'result'].includes(view.phase)
  let main
  switch (view.phase) {
    case 'lobby': main = <Lobby view={view} />; break
    case 'intro': main = <Intro view={view} />; break
    case 'play': main = view.stage === 'r1' ? <R1Board view={view} /> : view.stage === 'r2' ? <R2Board view={view} /> : view.stage === 'r3' ? <R3Board view={view} /> : <BaseballBoard view={view} />; break
    case 'result': main = <ResultBoard view={view} />; break
    case 'podium': main = <Podium view={view} />; break
    default: main = <Benefits view={view} />
  }
  return <div className={`screen gp-screen ph-${view.phase} st-${view.stage ?? 'none'}`}>
    <TopBar view={view} />
    <div className={`gp-main ${tower ? 'with-tower' : ''}`}>
      {tower && <TimingTower view={view} />}
      <div className="gp-stage" key={`${view.phase}:${view.stage}`}>{main}</div>
    </div>
    {error && <div className="rc-net">연결 다시 잇는 중…</div>}
    {!DEMO && <SfxChip />}
    <PhaseSfx view={view} />
    <BananaFlash view={view} />
    <FeedLayer floats={floats} chats={chats} />
  </div>
}

function TopBar({ view }) {
  const r = view.stage && ROUNDS[view.stage]
  const lap = view.phase === 'play' && r?.tries > 1 ? `${view.stage === 'r3' ? 'GAME' : 'START'} ${view.attempt}/${r.tries}` : null
  return <header className="gp-bar">
    <div className="gp-logo"><Checker /><b>BRAIN ACCEL</b><span>GRAND PRIX</span></div>
    <div className="gp-bar-round">{r && ['intro', 'play', 'result'].includes(view.phase) ? <><em>{r.no}</em><b>{r.icon} {r.name}</b>{lap && <span>{lap}</span>}</> : view.phase === 'podium' ? <b>🏆 PODIUM</b> : view.phase === 'lobby' ? <b>STARTING GRID</b> : <b>🎁 PRIZES</b>}</div>
    <div className="gp-live"><i />LIVE</div>
  </header>
}

function SfxChip() {
  const [, re] = useState(0)
  useEffect(() => { const t = setInterval(() => re((n) => n + 1), 1500); return () => clearInterval(t) }, [])
  const ready = audioReady(), on = sfxOn()
  if (!ready) return <button className="sfx-chip big" onClick={() => { unlockAudio(); setSfxOn(true); setTimeout(() => { fx.ding(); re((n) => n + 1) }, 80) }}><Volume2 size={18} />소리 켜기</button>
  return <button className={`sfx-chip ${on ? '' : 'off'}`} onClick={() => { setSfxOn(!on); re((n) => n + 1) }}>{on ? <Volume2 size={16} /> : <VolumeX size={16} />}소리 {on ? '켬' : '끔'}</button>
}

// 단계 전환음
function PhaseSfx({ view }) {
  const prev = useRef(null)
  useEffect(() => {
    const k = `${view.phase}:${view.stage}:${view.attempt}`
    if (prev.current && prev.current !== k) {
      if (view.phase === 'intro') { sfx.swoosh(); sfx.roar(0.2) }
      else if (view.phase === 'result') sfx.pops(3)
      else if (view.phase === 'pick') sfx.ding()
    }
    prev.current = k
  }, [view.phase, view.stage, view.attempt])
  return null
}

function QR({ url, size = 200 }) {
  const [src, setSrc] = useState('')
  useEffect(() => { QRCode.toDataURL(url, { margin: 1, width: size * 2 }).then(setSrc).catch(() => {}) }, [url, size])
  return src ? <img src={src} width={size} height={size} alt="" className="qr" /> : null
}

// ── 대기: 스타팅 그리드 ──
function Lobby({ view }) {
  const fans = view.fan_names ?? []
  return <div className="gp-lobby">
    <div className="gp-hero">
      <small>4 ROUNDS · 3 DRIVERS · 1 CHAMPION</small>
      <h1><span>BRAIN ACCEL</span><b>GRAND PRIX</b></h1>
      <div className="gp-sched">{ORDER.map((k, i) => <div key={k}><em>{ROUNDS[k].no}</em><b>{ROUNDS[k].icon} {ROUNDS[k].name}</b><small>{k === 'fin' ? '포인트 ×2' : `${i + 1}라운드`}</small></div>)}</div>
    </div>
    <div className="gp-grid">
      {[1, 2, 3].map((t) => { const r = view.teams.find((x) => x.team === t); const n = fans.filter((f) => f.team === t).length
        return <div key={t} className={`gp-slot ${r?.name ? 'in' : ''}`} style={{ '--tc': TEAMS[t].color }}>
          <span className="gp-slot-no">P{t}</span>
          {r?.name ? <Car team={t} avatar={r.avatar} size={1.3} /> : <div className="gp-slot-empty">EMPTY</div>}
          <b>{TEAMS[t].label}</b><span>{r?.name ?? '드라이버 대기'}</span>
          <small>📣 응원단 {n}명</small>
        </div> })}
    </div>
    <div className="gp-join">
      <QR url={`${base()}#/race/fan`} size={150} />
      <div><b>📣 응원단 입장</b><p>QR → 이름 → 응원할 팀. 💬 <em>채팅</em>은 이 화면에 흘러가고, 2라운드에선 <em>여러분의 연타</em>가 우리 차를 밀어 줘요!</p><small>드라이버는 #/race 에서 인증번호로 입장</small></div>
    </div>
  </div>
}

// ── 라운드 소개 카드 ──
export function Intro({ view, m = false }) {
  const r = ROUNDS[view.stage]
  return <div className="gp-intro">
    <div className="gp-intro-no">{r.no}</div>
    <div className="gp-intro-en">{r.en}</div>
    <h1><span>{r.icon}</span>{r.name}</h1>
    <HowTo stage={view.stage} m={m} />
    {!m && <PredictBars view={view} />}
    <p className="gp-intro-how">🏁 {r.how}{view.stage === 'fin' ? '' : ' · 1등 3점 · 2등 2점 · 3등 1점'}</p>
    <div className="gp-intro-cars">{joined(view).map((t) => <Car key={t.team} team={t.team} avatar={t.avatar} size={m ? 0.62 : 1.1} />)}</div>
  </div>
}

// ── R1 스타트 신호 ──
export function R1Board({ view, m = false }) {
  const now = useNow(50)
  const st = lightsState(view, now)
  const last = useRef('')
  useEffect(() => {
    const k = `${view.go_at}:${st.on}:${st.out}`
    if (k === last.current) return
    last.current = k
    if (st.on > 0 && !st.out) sfx.light()
    if (st.out) setTimeout(() => sfx.roar(), 900)    // 폰보다 먼저 들려서 신호가 되지 않게 조금 늦게
  }, [st.on, st.out, view.go_at])
  const seen = useRef(new Set())
  useEffect(() => {
    view.teams.forEach((t) => t.runs?.forEach((r) => { const k = `${view.go_at}:${t.team}:${r.a}`; if (r.a === view.attempt && !seen.current.has(k)) { seen.current.add(k); r.foul ? (sfx.foul(), sfx.fail(0.7)) : sfx.stop() } }))
  })
  const all = joined(view)
  const fastest = Math.min(...all.map((t) => t.runs?.find((r) => r.a === view.attempt && !r.foul)?.val ?? 9999))
  return <div className={`gp-r1b ${st.out ? 'out' : ''}`}>
    <Lights on={st.on} out={st.out} />
    <div className="gp-r1b-msg">{st.pre > 0 ? `출발 ${view.attempt}/3 · 준비 ${st.pre}` : st.out ? 'LIGHTS OUT! 탭!' : `빨간불 ${st.on}/5 … 다 꺼지면 탭!`}</div>
    <div className="gp-r1b-cards">{all.map((t) => <div key={t.team} className="gp-r1card" style={{ '--tc': TEAMS[t.team].color }}>
      <div className="gp-r1card-head"><span>{t.avatar}</span><b>{TEAMS[t.team].label}</b><small>{t.name}</small></div>
      <div className="gp-tries">{[1, 2, 3].map((a) => { const r = t.runs?.find((x) => x.a === a)
        return <div key={a} className={`gp-try ${a === view.attempt ? 'cur' : ''} ${r?.foul ? 'foul' : ''} ${r && !r.foul && r.val === fastest && a === view.attempt ? 'best' : ''}`}>
          <small>#{a}</small><b className="num">{r ? (r.foul ? 'FOUL' : (r.val / 1000).toFixed(3)) : a === view.attempt && st.out ? '…' : '-'}</b></div> })}</div>
    </div>)}</div>
  </div>
}

// ── R2 풀악셀: 3차선 트랙에서 차가 달린다 ──
const dist = r2dist
export function R2Board({ view, m = false }) {
  const now = useNow(100)
  const g = goState(view, now)
  const all = joined(view)
  const d = Object.fromEntries(all.map((t) => [t.team, dist(t)]))
  const top = Math.max(0, ...Object.values(d))
  const len = Math.max(80, top * 1.12)
  const eng = useRef(null), prevTop = useRef(0), lastT = useRef(now)
  useEffect(() => {
    if (g.live && !eng.current && !m) eng.current = sfx.engine()
    if (!g.live && eng.current) { eng.current.stop(); eng.current = null }
  }, [g.live])
  useEffect(() => () => eng.current?.stop(), [])
  useEffect(() => { const dt = (now - lastT.current) / 1000 || 1; const rate = (top - prevTop.current) / dt; eng.current?.set(Math.min(1, rate / 14)); prevTop.current = top; lastT.current = now }, [top]) // eslint-disable-line
  const cnt = useRef(null)
  useEffect(() => { if (g.count && g.count !== cnt.current) { cnt.current = g.count; sfx.count() } else if (!g.count && cnt.current) { cnt.current = 0; sfx.count(true) } }, [g.count])
  const lead = all.slice().sort((a, b) => d[b.team] - d[a.team])[0]
  return <div className={`gp-r2b ${g.live ? 'racing' : ''} ${g.ended ? 'ended' : ''}`}>
    <div className="gp-r2b-head">
      <span className="gp-clock num">{g.live ? g.left.toFixed(1) : g.ended ? 'FINISH' : '10.0'}</span>
      <span className="gp-r2b-tip">{g.ended ? `🏁 ${lead ? TEAMS[lead.team].label : ''} 선두로 골인!` : '대표 연타 + 응원단 연타 = 슬립스트림'}</span>
    </div>
    <div className="gp-track3">
      <div className="gp-asphalt" />
      {all.map((t) => { const x = Math.min(1, d[t.team] / len)
        return <div key={t.team} className="gp-lane" style={{ '--tc': TEAMS[t.team].color }}>
          <div className="gp-lane-name"><b>{TEAMS[t.team].label}</b><small>{t.name}</small></div>
          <div className="gp-lane-road">
            <div className="gp-lane-car" style={{ left: `calc((100% - ${m ? 70 : 150}px) * ${x})` }}><Car team={t.team} avatar={t.avatar} size={m ? 0.47 : 1} boost={g.live && t === lead} /></div>
            <i className="gp-finishline" />
          </div>
          <div className="gp-lane-num num"><b>{d[t.team]}<small>m</small></b><span>🙋 {t.runs?.[0]?.val ?? 0} + 📣 {d[t.team] - (t.runs?.[0]?.val ?? 0)}</span></div>
        </div> })}
    </div>
    {g.count > 0 && <div className="gp-bigcount" key={g.count}>{g.count}</div>}
    {g.count === 0 && g.live && g.el < 0.8 && <div className="gp-bigcount go">GO!</div>}
  </div>
}

// ── R3 눈치 숫자(관전): 고르는 중엔 ✅ 만, 시간이 끝나면 한꺼번에 공개 ──
export function R3Board({ view, m = false }) {
  const now = useNow(100)
  const g = goState(view, now)
  const all = joined(view)
  const res = mindResult(all, view.attempt)
  const picked = (t) => !!t.runs?.find((r) => r.a === view.attempt)
  const shown = g.ended && Object.keys(res.picks).length >= all.filter(picked).length   // 서버가 숫자를 풀어 준 뒤 공개
  const allIn = all.length > 0 && all.every(picked)
  const done = useRef({})
  useEffect(() => {   // 공개 순간 이 화면만 다시 읽기 + 소리
    const k = view.go_at
    if (g.ended && !done.current[k]) { done.current[k] = 'asked'; refreshLocal() }
    if (shown && done.current[k] !== 'shown') { done.current[k] = 'shown'; res.win ? (sfx.boom(), sfx.score()) : (sfx.crash(), sfx.fail(0.8)) }
  })
  const rolled = useRef('')
  useEffect(() => { if (allIn && g.live && rolled.current !== view.go_at) { rolled.current = view.go_at; sfx.drumroll(Math.min(3, g.left)) } }, [allIn, g.live, view.go_at]) // eslint-disable-line
  const cnt = useRef(null)
  useEffect(() => { if (g.count && g.count !== cnt.current) { cnt.current = g.count; sfx.count() } else if (!g.count && cnt.current) { cnt.current = 0; sfx.count(true) } }, [g.count])
  const msg = g.count ? '곧 시작! 1~5 중 몰래 하나' : !g.ended ? (allIn ? '🥁 모두 골랐다! 곧 공개…' : '고르는 중… 겹치면 무효!')
    : !shown ? '🥁 공개!' : res.win ? `🏆 ${TEAMS[res.win].label} ${res.winVal}${res.winVal === 3 ? '으로' : '로'} 승리! +${res.winVal}` : '💥 전부 겹쳤다! 이번 판 무승부'
  return <div className={`gp-mind ${m ? 'm' : ''}`}>
    <div className="gp-mind-top"><span className="gp-clock num">{g.count ? g.count : g.live ? Math.ceil(g.left) : 'END'}</span><span>{msg}</span></div>
    <div className="gp-mind-cards">{all.map((t) => {
      const v = res.picks[t.team], sum = (t.runs ?? []).filter((r) => r.a < view.attempt).reduce((a2, r) => a2 + (r.pts ?? 0), 0)
      const st = !shown ? (picked(t) ? 'in' : 'wait') : v == null ? 'none' : res.win === t.team ? 'win' : res.dup(v) ? 'dup' : 'lose'
      return <div key={t.team} className={`gp-mcard ${st}`} style={{ '--tc': TEAMS[t.team].color }}>
        <div className="gp-mcard-head"><span>{t.avatar}</span><b>{TEAMS[t.team].label}</b></div>
        <div className="gp-mcard-num num" key={st}>{shown ? (v ?? '–') : picked(t) ? '✅' : '🤔'}</div>
        <small>{shown ? (st === 'win' ? `+${v}점` : st === 'dup' ? '💥 겹침' : v == null ? '안 고름' : '0점') : picked(t) ? '골랐다!' : '고르는 중'}</small>
        <em className="num">누적 {sum + (shown && st === 'win' ? v : 0)}점</em>
        {t.tele?.n > 0 && <i className="gp-mcard-tele">🤝 {t.tele.hit != null ? `텔레파시 ${t.tele.hit}/${t.tele.n}명 적중` : `응원단 ${t.tele.n}명 찍음`}</i>}
      </div> })}</div>
    {!m && <p className="gp-mind-rule">남과 안 겹친 숫자 중 <b>가장 큰 숫자</b>를 낸 사람만 그 숫자만큼 점수!</p>}
  </div>
}

// ── 결승 숫자야구(관전): 팀별 힌트가 실시간으로 뜬다. 숫자는 경기가 끝나야 공개 ──
const fmtClock = (sec) => `${Math.floor(sec / 60)}:${String(Math.floor(sec % 60)).padStart(2, '0')}`
export function BaseballBoard({ view, m = false }) {
  const now = useNow(250)
  const g = goState(view, now)
  const all = joined(view)
  const done = (t) => t.runs?.[0]
  const seen = useRef({})
  useEffect(() => {   // 새 힌트 소리: 홈런 팡파르, 2S 긴장음, 그 외 딸깍
    all.forEach((t) => { const bb = t.bb ?? [], k = seen.current[t.team] ?? bb.length; seen.current[t.team] = bb.length
      bb.slice(k).forEach((x) => { x.s === 3 ? sfx.fanfare() : x.s === 2 ? sfx.ding() : sfx.lap() })
      if (done(t)?.foul && k < bb.length) sfx.fail() })
  })
  const ended = g.ended || (all.length > 0 && all.every(done))
  const secret = view.bb_secret
  return <div className={`gp-bbb ${m ? 'm' : ''}`}>
    <div className="gp-bbb-top">
      <span className="gp-clock num">{g.count ? g.count : ended ? 'END' : fmtClock(g.left)}</span>
      <span>{g.count ? '곧 시작! 비밀 숫자 3자리를 맞혀라' : ended ? '🏁 숫자야구 종료!' : `최대 10번 · 적게 맞힐수록 1등`}</span>
    </div>
    <div className="gp-bbb-secret">{(secret ?? '???').split('').map((d, i) => <b key={i} className={secret ? 'open' : ''}>{d}</b>)}<small>{secret ? '정답 공개!' : '비밀 숫자'}</small></div>
    <div className="gp-bbb-cols">{all.map((t) => { const r = done(t), bb = t.bb ?? []
      return <div key={t.team} className={`gp-bbc ${r ? (r.foul ? 'dead' : 'win') : ''}`} style={{ '--tc': TEAMS[t.team].color }}>
        <div className="gp-bbc-head"><span className="ava">{t.avatar}</span><b>{TEAMS[t.team].label}</b><em className="num">{m ? `${bb.length}번` : `${bb.length}/10`}</em></div>
        {r && <div className="gp-bbc-done">{r.foul ? '💥 실패' : m ? `⚾ ${r.val}번 만에` : `⚾ 홈런! ${r.val}번 만에`}</div>}
        <ol>{bb.slice().reverse().slice(0, m ? 4 : 10).map((x) => <li key={x.n} className={x.s === 3 ? 'hr' : x.s === 2 ? 'hot' : x.s + x.b === 0 ? 'out' : ''}>
          <span className="num">{x.n}</span>{(!m || x.g) && <code>{x.g ?? '●●●'}</code>}<b>{m && x.s === 3 ? '⚾' : bbHint(x.s, x.b)}</b></li>)}</ol>
        {!bb.length && !r && <p className="gp-bbc-wait">{g.live ? '생각 중… 🤔' : '대기'}</p>}
      </div> })}</div>
  </div>
}

// 라운드별 이름 호명(웃음 포인트): 번개 출발·부정출발왕·응원 MVP·충돌왕·브레인왕
function awards(view) {
  const all = joined(view), out = [], L = (t) => TEAMS[t.team].label
  if (view.stage === 'r1') {
    const best = all.flatMap((t) => (t.runs ?? []).filter((r) => !r.foul && r.val != null).map((r) => ({ t, v: r.val }))).sort((a, b) => a.v - b.v)[0]
    if (best) out.push(`⚡ 번개 출발 ${best.t.avatar} ${L(best.t)} ${(best.v / 1000).toFixed(3)}초`)
    const fouls = all.map((t) => ({ t, n: (t.runs ?? []).filter((r) => r.foul).length })).filter((x) => x.n).sort((a, b) => b.n - a.n)[0]
    if (fouls) out.push(`🌀 부정출발왕 ${fouls.t.avatar} ${L(fouls.t)} (${fouls.n}회)`)
  } else if (view.stage === 'r2') {
    if (view.mvp) out.push(`📣 응원 MVP ${view.mvp.name}(${TEAMS[view.mvp.team].label}) ${view.mvp.n}연타`)
    const top = all.slice().sort((a, b) => (b.runs?.[0]?.val ?? 0) - (a.runs?.[0]?.val ?? 0))[0]
    if (top) out.push(`💪 연타왕 ${top.avatar} ${L(top)} ${top.runs?.[0]?.val ?? 0}회`)
  } else if (view.stage === 'r3') {
    const wins = all.map((t) => ({ t, n: (t.runs ?? []).filter((r) => r.pts > 0).length })).filter((x) => x.n).sort((a, b) => b.n - a.n)[0]
    if (wins) out.push(`🎯 눈치왕 ${wins.t.avatar} ${L(wins.t)} (${wins.n}판 승)`)
    const dups = all.map((t) => ({ t, n: (t.runs ?? []).filter((r) => r.val != null && all.some((o) => o !== t && o.runs?.some((x) => x.a === r.a && x.val === r.val))).length })).filter((x) => x.n).sort((a, b) => b.n - a.n)[0]
    if (dups) out.push(`💥 겹침왕 ${dups.t.avatar} ${L(dups.t)} (${dups.n}번 겹침)`)
  } else {
    if (view.bb_secret) out.push(`🔓 정답 ${view.bb_secret.split('').join(' ')}`)
    const best = all.filter((t) => t.runs?.[0] && !t.runs[0].foul).sort((a, b) => a.runs[0].val - b.runs[0].val || a.runs[0].pts - b.runs[0].pts)[0]
    if (best) out.push(`⚾ 홈런왕 ${best.avatar} ${L(best)} ${best.runs[0].val}번 만에`)
  }
  return out
}

export function ResultBoard({ view, m = false }) {
  const r = ROUNDS[view.stage]
  const rows = joined(view).map((t) => ({ ...t, p: t.points?.[view.stage] })).filter((t) => t.p).sort((a, b) => b.p.place - a.p.place || b.team - a.team)
  const fin = view.stage === 'fin'
  // 아래 순위부터 한 줄씩(결승은 더 천천히)
  const [shown, setShown] = useState(0)
  useEffect(() => {
    setShown(0)
    const gap = fin ? 2400 : 900, T = []
    if (fin) sfx.drumroll(1.8)
    rows.forEach((_, i) => T.push(setTimeout(() => { setShown(i + 1); i === rows.length - 1 ? (fin ? (sfx.boom(), sfx.fanfare()) : sfx.score()) : sfx.pops(2) }, (fin ? 1800 : 500) + i * gap)))
    return () => T.forEach(clearTimeout)
  }, [view.stage, view.phase_at, rows.length]) // eslint-disable-line
  return <div className="gp-result">
    <h1><em>{r.no}</em> {r.icon} {r.name} 결과</h1>
    <div className="gp-result-rows">{rows.map((t, i) => { const vis = i < shown
      return <div key={t.team} className={`gp-result-row p${t.p.place} ${vis ? 'in' : ''}`} style={{ '--tc': TEAMS[t.team].color, order: t.p.place }}>
        <span className="gp-rpos">P{t.p.place}</span>
        <Car team={t.team} avatar={t.avatar} size={m ? 0.55 : 0.8} />
        <span className="gp-rname"><b>{TEAMS[t.team].label}</b><small>{t.name}</small></span>
        <span className="gp-rrec num">{vis ? recordText(view.stage, t.p.score) : '???'}</span>
        <span className="gp-rpts num">{vis ? `+${t.p.pts}` : ''}</span>
      </div> })}</div>
    {shown >= rows.length && rows.length > 0 && <div className="gp-awards">{awards(view).map((a) => <span key={a}>{a}</span>)}</div>}
    {!m && <BananaBar view={view} />}
    <p className="gp-result-next">{view.stage === 'fin' ? '🏆 이제 종합 시상대!' : `NEXT ▶ ${ROUNDS[ORDER[ORDER.indexOf(view.stage) + 1]].icon} ${ROUNDS[ORDER[ORDER.indexOf(view.stage) + 1]].name}`}</p>
  </div>
}

// ── 시상대: 3위 → 2위 → 우승 ──
export function Podium({ view, m = false }) {
  const [step, setStep] = useState(0)
  const ranks = view.ranks
  const n = ranks.length
  useEffect(() => {
    const T = [], later = (ms, f) => T.push(setTimeout(f, ms))
    sfx.drumroll(1.6)
    for (let k = 1; k <= n; k++) {
      const ms = k === n ? 2200 + (k - 1) * 2600 + 1800 : 2200 + (k - 1) * 2600
      if (k === n) { later(ms - 3800, () => sfx.epicRoll(3.6)); later(ms, () => { setStep(k); sfx.boom(); sfx.fanfare() }) }
      else later(ms, () => { setStep(k); fx.pop(); fx.ding(0.1) })
    }
    return () => T.forEach(clearTimeout)
  }, [view.phase_at, n])
  const shown = ranks.slice(n - step)
  const win = step >= n && n > 0
  return <div className="gp-podium-wrap">
    <h1 className="gp-podium-title">{win ? <>🏆 CHAMPION</> : 'FINAL STANDINGS 🥁'}</h1>
    <div className="rc-podium gp-podium">
      {[2, 1, 3].map((place) => { const tm = ranks[place - 1]; const r = view.teams.find((x) => x.team === tm)
        const vis = tm && shown.includes(tm)
        return <div key={place} className={`rc-pod p${place} ${vis ? 'in' : ''}`} style={{ '--tc': tm ? TEAMS[tm].color : '#555' }}>
          {vis ? <><Car team={tm} avatar={r?.avatar} size={(place === 1 ? 1.6 : 1.1) * (m ? 0.42 : 1)} /><b>{TEAMS[tm].label}</b><span>{r?.name}</span><small className="num">{r?.total} PTS</small></> : <div className="rc-pod-ava q">?</div>}
          <div className="rc-pod-base">{place === 1 ? '1st' : place === 2 ? '2nd' : '3rd'}</div>
        </div> })}
    </div>
    {win && <PredKings view={view} />}
    {win && <><Confetti n={m ? 50 : 120} /><div className="gp-champagne">🍾</div></>}
  </div>
}

// ── 혜택 · 드레스 코드 · 요리 순서 ──
export function Benefits({ view, m = false }) {
  const ranks = view.ranks
  const turn = ranks.find((x) => !view.teams.find((y) => y.team === x)?.color)
  return <div className="rc-benefit-wrap gp-benefits">
    <h1 className="rc-title">{view.phase === 'end' ? '🏁 수고하셨습니다!' : '🎁 순위별 혜택'}</h1>
    <div className="rc-bcards">{ranks.map((tm, i) => { const r = view.teams.find((x) => x.team === tm); const d = r?.color && DRESS[r.color]
      return <div key={tm} className={`rc-bcard r${i + 1}`} style={{ '--tc': TEAMS[tm].color }}>
        <div className="rc-bhead"><span className="rc-brank">{i + 1}등</span><span className="rc-pod-ava sm">{r?.avatar}</span><b>{TEAMS[tm].label}</b><span className="rc-bname">{r?.name}</span></div>
        <ul>{BENEFITS[i].map((b) => <li key={b}>{b}</li>)}</ul>
        <div className={`rc-dress ${d ? 'set' : ''}`} style={d ? { background: d.hex, color: d.ink } : {}}>
          {d ? <>👗 {d.label}</> : turn === tm && view.phase === 'pick' ? '🎯 고르는 중…' : '👗 대기'}</div>
        {r?.slot && <div className="gp-bslot">🍳 요리 {r.slot}번째</div>}
      </div> })}</div>
    {view.cook_order?.length === 3 ? <div className="rc-cook">
      <b>🍳 요리 대결 순서</b>
      {view.cook_order.map((t, i) => { const r = view.teams.find((x) => x.team === t)
        return <span key={t} style={{ '--tc': TEAMS[t].color }}><small>{i + 1}</small>{r?.avatar} {TEAMS[t].label}</span> })}
    </div> : <div className="rc-cook wait">🍳 요리 대결 차례는 1등 → 2등 순서로 고르는 중…</div>}
  </div>
}
