import { useCallback, useEffect, useRef, useState } from 'react'
import QRCode from 'qrcode'
import { Volume2, VolumeX } from 'lucide-react'
import { fx, unlockAudio, audioReady, sfxOn, setSfxOn } from '../lib/fx'
import { startScreenFit } from '../lib/fit'
import { BENEFITS, DRESS, TEAMS, joined, useClock, useMoves, useRace } from './api'
import ZoneMap from './ZoneMap'
import Track from './Track'
import { QHead } from './RacePhone'
import { DEMO } from '../lib/demo'

const base = () => `${location.origin}${location.pathname}`

// #/race/screen — 빔 화면. 1초마다 갱신(제출 ✓·응원 이모지가 바로 보이게).
export default function RaceScreen() {
  const [floats, setFloats] = useState([])
  const onCheers = useCallback((list) => {
    const add = list.slice(-20).map((c, i) => ({ ...c, x: 4 + Math.random() * 88, d: i * 90, s: 0.8 + Math.random() * 0.6 }))
    setFloats((f) => [...f, ...add].slice(-40))
    add.forEach((c) => setTimeout(() => setFloats((f) => f.filter((x) => x.id !== c.id)), 3400 + c.d))
  }, [])
  const { view, error } = useRace(null, 1000, { withCheers: true, onCheers })
  useEffect(() => startScreenFit(), [])
  if (!view) return <div className="screen"><h1>브레인 악셀 레이스</h1><p className="lead">{error ? '연결 중…' : '불러오는 중…'}</p></div>
  let main
  switch (view.phase) {
    case 'lobby': main = <Lobby view={view} />; break
    case 'q': case 'answer': main = <QBoard view={view} />; break
    case 'final': main = <Final view={view} />; break
    case 'pick': case 'end': main = <Benefits view={view} />; break
    default: main = null
  }
  return <div className="screen rc-screen">
    <div className="screen-head"><span className="round">🏎️ 브레인 악셀 레이스</span><span /></div>
    {main}
    {error && <div className="rc-net">연결 다시 잇는 중…</div>}
    {!DEMO && <SfxChip />}
    <ScreenSfx view={view} />
    <BoostFlash view={view} />
    <div className="rc-floats" aria-hidden>{floats.map((c) =>
      <span key={c.id} style={{ left: `${c.x}%`, animationDelay: `${c.d}ms`, '--tc': TEAMS[c.team]?.color, fontSize: `${56 * c.s}px` }}>{c.emoji}</span>)}</div>
  </div>
}

function SfxChip() {
  const [, re] = useState(0)
  useEffect(() => { const t = setInterval(() => re((n) => n + 1), 1500); return () => clearInterval(t) }, [])
  const ready = audioReady(), on = sfxOn()
  if (!ready) return <button className="sfx-chip big" onClick={() => { unlockAudio(); setSfxOn(true); setTimeout(() => { fx.ding(); re((n) => n + 1) }, 80) }}><Volume2 size={18} />소리 켜기</button>
  return <button className={`sfx-chip ${on ? '' : 'off'}`} onClick={() => { setSfxOn(!on); re((n) => n + 1) }}>{on ? <Volume2 size={16} /> : <VolumeX size={16} />}소리 {on ? '켬' : '끔'}</button>
}

// 단계가 바뀔 때 나는 소리: 문제 시작·초읽기·땡·정답 공개
function ScreenSfx({ view }) {
  const prev = useRef(null)
  const { left, ready } = useClock(view.phase === 'q' ? view.q_started_at : null, view.limit_sec)
  const lastSec = useRef(null)
  useEffect(() => {
    if (view.phase !== 'q' || ready > 0) { lastSec.current = null; return }
    const s = Math.ceil(left)
    if (lastSec.current != null && s !== lastSec.current) {
      if (s <= 5 && s > 0) fx.urgent(s <= 2)
      else if (s > 5) fx.tickTock(s % 2 === 0)
      else if (s === 0) fx.timeUp()
    }
    lastSec.current = s
  }, [left, ready, view.phase])
  useEffect(() => {
    const k = `${view.phase}:${view.qi}`
    if (prev.current && prev.current !== k) {
      if (view.phase === 'q') fx.open()
      else if (view.phase === 'answer') { fx.tada(); fx.swoosh(0.6) }
      else if (view.phase === 'pick') fx.rankPops(3)
    }
    prev.current = k
  }, [view.phase, view.qi])
  return null
}

// 응원 부스터 발동 연출(3초)
function BoostFlash({ view }) {
  const [show, setShow] = useState(null)
  const seen = useRef(view.flash?.at ?? null)
  const timer = useRef(null)
  useEffect(() => () => clearTimeout(timer.current), [])
  useEffect(() => {
    const f = view.flash
    if (!f?.at || f.at === seen.current) return
    seen.current = f.at
    setShow(f.team); fx.swoosh(); fx.rankPops(5, 0.2); fx.ding(0.7)
    clearTimeout(timer.current); timer.current = setTimeout(() => setShow(null), 3200)   // 다음 갱신에 지워지지 않게(연출은 끝까지)
  }, [view.flash?.at]) // eslint-disable-line
  if (!show) return null
  const r = view.teams.find((x) => x.team === show)
  return <div className="rc-flash" style={{ '--tc': TEAMS[show].color }}>
    <div><span className="rc-flash-ico">🚀</span><b>{TEAMS[show].label} 응원 부스터 발동!</b><small>{r?.avatar} {r?.name ?? ''} 대표가 다음 문제를 맞히면 +1칸</small></div>
  </div>
}

function QR({ url, size = 200 }) {
  const [src, setSrc] = useState('')
  useEffect(() => { QRCode.toDataURL(url, { margin: 1, width: size * 2 }).then(setSrc).catch(() => {}) }, [url, size])
  return src ? <img src={src} width={size} height={size} alt="" className="qr" /> : null
}

function Lobby({ view }) {
  const fans = view.fan_names ?? []
  return <>
    <div className="rc-lobby">
      <div className="rc-lobby-qr">
        <QR url={`${base()}#/race/fan`} />
        <b>📣 응원하러 들어오기</b>
        <small>팀 대표는 #/race 에서 인증번호로 입장</small>
      </div>
      <div className="rc-lobby-main">
        <h1 className="rc-title">문제를 풀어 트랙을 달려라!</h1>
        <div className="rc-lobby-rules">
          <span>⚡ 빨리 맞힌 순서대로 <b>+3 · +2 · +1칸</b></span>
          <span>🔥 마지막 <b>악셀 문제</b>는 2배</span>
          <span>🚀 참관자 3명이 부스터를 누르면 <b>+1칸</b></span>
          {view.mode === 'zone' && <span>🕹️ <b>정답 존 모드</b>: 아바타를 정답 칸으로 옮겨요. 시간이 끝날 때 서 있는 칸이 답!</span>}
        </div>
        <div className="rc-fanrow">{[1, 2, 3].map((t) => { const list = fans.filter((f) => f.team === t)
          return <div key={t} style={{ '--tc': TEAMS[t].color }}><b>{TEAMS[t].label} 응원단 {list.length}명</b>
            <p>{list.slice(-12).map((f, i) => <span key={i}>{f.name}</span>)}</p></div> })}</div>
      </div>
    </div>
    <Track view={view} />
  </>
}

function QBoard({ view }) {
  const q = view.question
  const { left, ready } = useClock(view.phase === 'q' ? view.q_started_at : null, view.limit_sec)
  const ans = view.phase === 'answer'
  const subs = joined(view).filter((t) => t.submitted).length
  const moves = useMoves(view.qi)
  const zone = view.mode === 'zone' && !ans
  return <>
    <div className={`rc-qcard ${zone ? 'zone' : ''}`}>
      <QHead q={q} view={view} />
      <h1 className="rc-qtext">{q.q}</h1>
      {zone ? <ZoneMap q={q} teams={view.teams} positions={moves} big /> : <div className="rc-sopts">{q.opts.map((o, i) => <div key={i} className={`rc-sopt c${i} ${ans ? (i === q.answer ? 'right' : 'dim') : ''}`}><span className="rc-no">{i + 1}</span>{o}
        {ans && <em>{view.teams.filter((t) => t.result?.choice === i).map((t) => <i key={t.team} style={{ '--tc': TEAMS[t.team].color }}>{t.avatar}</i>)}</em>}</div>)}</div>}
      {!ans && <div className="rc-sclock">
        {ready > 0 ? <span className="rc-ready num">준비 {ready}</span> : <><span className={`num rc-left ${left <= 5 ? 'hurry' : ''}`}>{Math.ceil(left)}</span><div className="rc-sbar"><i style={{ width: `${(left / view.limit_sec) * 100}%` }} /></div></>}
        <span className="rc-subs">{zone ? `칸 안 ${subs}/${joined(view).length}` : `제출 ${subs}/${joined(view).length}`}</span>
      </div>}
    </div>
    <Track view={view} compact={zone} />
  </>
}

// 최종 순위: 3등 → 2등 → 1등 순서로 공개. 1등은 크게(효과음·꽃가루)
function Final({ view }) {
  const [step, setStep] = useState(0)
  const ranks = view.ranks
  const n = ranks.length
  useEffect(() => {
    const T = [], at = (ms, f) => T.push(setTimeout(f, ms))
    fx.drumroll(1.6)
    for (let k = 1; k <= n; k++) {
      const ms = k === n ? 2200 + (k - 1) * 2600 + 1800 : 2200 + (k - 1) * 2600
      if (k === n) { at(ms - 3800, () => fx.epicRoll(3.6)); at(ms, () => { setStep(k); fx.boom(); fx.bigFanfare(0.3) }) }
      else at(ms, () => { setStep(k); fx.pop(); fx.ding(0.1) })
    }
    return () => T.forEach(clearTimeout)
  }, [view.phase_at, n])
  const shown = ranks.slice(n - step)       // 아래 순위부터
  const win = step >= n && n > 0
  return <div className="rc-final">
    <h1 className="rc-title">{win ? '🏆 우승!' : '최종 순위 발표 🥁'}</h1>
    <div className="rc-podium">
      {[2, 1, 3].map((place) => { const tm = ranks[place - 1]; const r = view.teams.find((x) => x.team === tm)
        const vis = tm && shown.includes(tm)
        return <div key={place} className={`rc-pod p${place} ${vis ? 'in' : ''}`} style={{ '--tc': tm ? TEAMS[tm].color : '#555' }}>
          {vis ? <><div className="rc-pod-ava">{r?.avatar}</div><b>{TEAMS[tm].label}</b><span>{r?.name}</span><small className="num">{r?.pos}칸 · 정답 {r?.correct}개</small></> : <div className="rc-pod-ava q">?</div>}
          <div className="rc-pod-base">{place}등</div>
        </div> })}
    </div>
    {win && <Confetti />}
  </div>
}

function Confetti() {
  const bits = useRef(Array.from({ length: 120 }, (_, i) => ({
    l: Math.random() * 100, d: Math.random() * 1.8, t: 2.8 + Math.random() * 2.4, w: 8 + Math.random() * 8,
    c: ['#ffd43b', '#ff5a5f', '#3ddc97', '#4c8dff', '#ff6fb5', '#a78bfa', '#ffb547'][i % 7],
  }))).current
  return <div className="aw-confetti">{bits.map((b, i) => <i key={i} style={{ left: `${b.l}%`, width: b.w, height: b.w * 0.45, background: b.c, animationDuration: `${b.t}s`, animationDelay: `${b.d}s` }} />)}</div>
}

// 혜택 안내 + 드레스 코드 색 + 요리 대결 순서
function Benefits({ view }) {
  const ranks = view.ranks
  const turn = ranks.find((x) => !view.teams.find((y) => y.team === x)?.color)
  return <div className="rc-benefit-wrap">
    <h1 className="rc-title">{view.phase === 'end' ? '🎉 수고하셨습니다!' : '🎁 순위별 혜택'}</h1>
    <div className="rc-bcards">{ranks.map((tm, i) => { const r = view.teams.find((x) => x.team === tm); const d = r?.color && DRESS[r.color]
      return <div key={tm} className={`rc-bcard r${i + 1}`} style={{ '--tc': TEAMS[tm].color }}>
        <div className="rc-bhead"><span className="rc-brank">{i + 1}등</span><span className="rc-pod-ava sm">{r?.avatar}</span><b>{TEAMS[tm].label}</b><span className="rc-bname">{r?.name}</span></div>
        <ul>{BENEFITS[i].map((b) => <li key={b}>{b}</li>)}</ul>
        <div className={`rc-dress ${d ? 'set' : ''}`} style={d ? { background: d.hex, color: d.ink } : {}}>
          {d ? <>👗 {d.label}</> : turn === tm && view.phase === 'pick' ? '👗 색 고르는 중…' : '👗 대기'}</div>
      </div> })}</div>
    {view.cook_order?.length === 3 ? <div className="rc-cook">
      <b>🍳 요리 대결 순서</b>
      {view.cook_order.map((t, i) => { const r = view.teams.find((x) => x.team === t)
        return <span key={t} style={{ '--tc': TEAMS[t].color }}><small>{i + 1}</small>{r?.avatar} {TEAMS[t].label}</span> })}
    </div> : <div className="rc-cook wait">🍳 요리 대결 순서는 1등 팀이 정하는 중…</div>}
  </div>
}
