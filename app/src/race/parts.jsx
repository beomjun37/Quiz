import { useEffect, useRef, useState } from 'react'
import { ORDER, ROUNDS, TEAMS, at, standings } from './api'

// ── 레이스카(CSS 로 그린 옆모습). 운전석에 대표 아바타 ──
export function Car({ team, avatar, size = 1, boost = false, crash = false, className = '' }) {
  return <div className={`gp-car ${boost ? 'boost' : ''} ${crash ? 'crash' : ''} ${className}`} style={{ '--tc': TEAMS[team]?.color ?? '#888', '--s': size }}>
    <i className="gp-car-wing" /><i className="gp-car-body" /><i className="gp-car-nose" />
    <span className="gp-car-ava">{avatar}</span>
    <i className="gp-car-wheel w1" /><i className="gp-car-wheel w2" />
    <b className="gp-car-num">{team}</b>
    {boost && <i className="gp-car-flame" />}
  </div>
}

// ── F1 출발 신호(빨간불 5칸). on = 켜진 개수, out = 소등 ──
export function Lights({ on, out = false, small = false }) {
  return <div className={`gp-lights ${small ? 'sm' : ''} ${out ? 'out' : ''}`} aria-label={out ? '소등' : `빨간불 ${on}개`}>
    {[0, 1, 2, 3, 4].map((i) => <div key={i} className="gp-pod"><i /><i className={!out && i < on ? 'on' : ''} /><i className={!out && i < on ? 'on' : ''} /></div>)}
  </div>
}
/** r1 신호 상태: pre(준비, 남은 초) → on(켜진 개수) → out */
export function lightsState(view, now) {
  const l = at(view.lights_at), g = at(view.go_at)
  if (!l || !g) return { pre: 0, on: 0, out: false }
  if (now < l) return { pre: Math.ceil((l - now) / 1000), on: 0, out: false }
  if (now < g) return { pre: 0, on: Math.min(5, Math.floor((now - l) / 1000) + 1), out: false }
  return { pre: 0, on: 0, out: true }
}
/** GO 카운트다운(r2·r3·fin): 남은 초(3,2,1) → 0 이면 진행 중, ended = 끝 */
export function goState(view, now) {
  const g = at(view.go_at), e = at(view.end_at)
  if (!g) return { count: 0, live: false, ended: false, left: 0, el: 0 }
  if (now < g) return { count: Math.ceil((g - now) / 1000), live: false, ended: false, left: (e - g) / 1000, el: 0 }
  return { count: 0, live: now < e, ended: now >= e, left: Math.max(0, (e - now) / 1000), el: (now - g) / 1000 }
}

// ── 타이밍 타워(왼쪽 순위표). 순위가 바뀌면 줄이 미끄러진다 ──
export function TimingTower({ view, title = 'STANDINGS' }) {
  const rows = standings(view)
  const lead = rows[0]?.total ?? 0
  const prev = useRef({})
  const [flash, setFlash] = useState({})
  useEffect(() => {
    const f = {}
    rows.forEach((t) => { if (prev.current[t.team] != null && prev.current[t.team] !== t.total) f[t.team] = t.total - prev.current[t.team]; prev.current[t.team] = t.total })
    if (Object.keys(f).length) { setFlash(f); const k = setTimeout(() => setFlash({}), 2600); return () => clearTimeout(k) }
  }, [rows.map((t) => t.total).join()]) // eslint-disable-line
  return <aside className="gp-tower">
    <div className="gp-tower-head"><b>{title}</b><span>PTS</span></div>
    {rows.map((t, i) => <div key={t.team} className="gp-tower-row" style={{ '--tc': TEAMS[t.team].color, transform: `translateY(${0}px)`, order: i }}>
      <span className="gp-pos">{i + 1}</span>
      <i className="gp-stripe" />
      <span className="gp-ava">{t.avatar}</span>
      <span className="gp-name"><b>{TEAMS[t.team].label}</b><small>{t.name}</small></span>
      <span className="gp-pts num">{t.total}{flash[t.team] > 0 && <em>+{flash[t.team]}</em>}</span>
      <span className="gp-gap num">{i === 0 ? 'LEADER' : `-${lead - t.total}`}</span>
    </div>)}
    <div className="gp-tower-rounds">{ORDER.map((k) => <span key={k} className={`${view.stage === k ? 'on' : ''} ${view.teams?.[0]?.points?.[k] ? 'done' : ''}`}>{ROUNDS[k].icon}</span>)}</div>
  </aside>
}

export const Checker = ({ className = '' }) => <i className={`gp-checker ${className}`} aria-hidden />

// 라운드 기록을 사람이 읽는 글로
export function recordText(stage, score) {
  if (score == null) return '-'
  if (stage === 'r1') return score >= 3000 ? '기록 없음' : `${(score / 1000).toFixed(3)}초`
  if (stage === 'r2') return `${score}m`
  if (stage === 'r3') return `${score}점`
  return score >= 99999 ? '못 멈춤' : `±${(score / 1000).toFixed(2)}초`
}

// 폭죽
export function Confetti({ n = 120 }) {
  const bits = useRef(Array.from({ length: n }, (_, i) => ({
    l: Math.random() * 100, d: Math.random() * 1.8, t: 2.8 + Math.random() * 2.4, w: 8 + Math.random() * 8,
    c: ['#ffd400', '#e10600', '#ffffff', '#3b82ff', '#ff8a00', '#19e3c3'][i % 6],
  }))).current
  return <div className="aw-confetti">{bits.map((b, i) => <i key={i} style={{ left: `${b.l}%`, width: b.w, height: b.w * 0.45, background: b.c, animationDuration: `${b.t}s`, animationDelay: `${b.d}s` }} />)}</div>
}

// 눈치 존 칸: 점수와 아이콘
export const zoneCells = (zones) => (zones ?? []).map((v) => ({ value: v, icon: v === 5 ? '🏆' : v === 3 ? '🔥' : v === 2 ? '⚡' : '🛞' }))
// 풀악셀 거리 = 대표 연타 + 응원단 평균 연타의 절반
export const r2dist = (t) => (t.runs?.[0]?.val ?? 0) + Math.round((0.5 * (t.fan_taps ?? 0)) / Math.max(1, t.fan_active ?? 0))
// 폰용 미니 레이스(풀악셀 중 3팀 거리)
export function RaceStrip({ view, me }) {
  const all = (view.teams ?? []).filter((t) => t.name)
  const top = Math.max(60, ...all.map(r2dist)) * 1.08
  return <div className="gp-strip">{all.map((t) => <div key={t.team} className={t.team === me ? 'me' : ''} style={{ '--tc': TEAMS[t.team].color }}>
    <b>{TEAMS[t.team].label}</b><span><i style={{ left: `calc((100% - 28px) * ${Math.min(1, r2dist(t) / top)})` }}>{t.avatar}</i></span><em className="num">{r2dist(t)}m</em></div>)}</div>
}
