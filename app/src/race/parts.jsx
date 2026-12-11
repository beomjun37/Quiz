import { memo, useEffect, useRef, useState } from 'react'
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
    {[0, 1, 2, 3, 4].map((i) => <div key={i} className="gp-pod"><i className={!out && i < on ? 'on' : ''} /></div>)}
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
export function recordText(stage, score, short = false) {
  if (score == null) return '-'
  if (stage === 'r1') return score >= 3000 ? '기록 없음' : `${(score / 1000).toFixed(3)}초`
  if (stage === 'r2') return `${score}m`
  if (stage === 'r3') return `${score}점`
  return bbRecord(score, short)
}
/** 눈치 숫자 한 판 결과: 겹친 숫자는 무효, 안 겹친 숫자 중 가장 큰 숫자를 낸 팀이 승 */
export function mindResult(teams, attempt) {
  const picks = {}
  teams.forEach((t) => { const r = t.runs?.find((x) => x.a === attempt); if (r?.val != null) picks[t.team] = r.val })
  const cnt = {}; Object.values(picks).forEach((v) => { cnt[v] = (cnt[v] ?? 0) + 1 })
  const uniq = Object.entries(picks).filter(([, v]) => cnt[v] === 1)
  const best = uniq.sort((a, b) => b[1] - a[1])[0]
  return { picks, dup: (v) => cnt[v] > 1, win: best ? +best[0] : null, winVal: best ? best[1] : 0 }
}
/** 숫자야구 점수 풀기: 맞힘 = 1000000 - 횟수×10000 - 초 / 못 맞힘 = (S+B)×10 + S */
export function bbRecord(score, short = false) {
  if (score >= 100000) { const x = 1000000 - score; return short ? `${Math.floor(x / 10000)}번·${x % 10000}초` : `${Math.floor(x / 10000)}번 만에 · ${x % 10000}초` }
  const best = bbHint(score % 10, Math.floor(score / 10) - (score % 10))
  return score > 0 ? (short ? `실패·${best}` : `실패 · 최고 ${best}`) : '실패'
}
/** 힌트 글자: 0S 0B 는 OUT */
export const bbHint = (s, b) => (s === 3 ? '⚾ 홈런!' : s + b === 0 ? 'OUT' : [s && `${s}S`, b && `${b}B`].filter(Boolean).join(' '))

// 폭죽
export function Confetti({ n = 120 }) {
  const bits = useRef(Array.from({ length: n }, (_, i) => ({
    l: Math.random() * 100, d: Math.random() * 1.8, t: 2.8 + Math.random() * 2.4, w: 8 + Math.random() * 8,
    c: ['#ffd400', '#e10600', '#ffffff', '#3b82ff', '#ff8a00', '#19e3c3'][i % 6],
  }))).current
  return <div className="aw-confetti">{bits.map((b, i) => <i key={i} style={{ left: `${b.l}%`, width: b.w, height: b.w * 0.45, background: b.c, animationDuration: `${b.t}s`, animationDelay: `${b.d}s` }} />)}</div>
}

// 눈치 존 칸: 점수와 아이콘
// 풀악셀 거리 = 대표 연타 + 응원 보너스. 응원단이 없는(또는 아무도 안 누른) 팀은 응원단 있는 팀 중 가장 낮은 보너스를 받는다(0점 손해 방지)
const ownBonus = (t) => t.fan_bonus ?? null   // 서버 계산: 응원단 상위 3명 평균의 절반
export const r2bonus = (t, all = []) => ownBonus(t) ?? Math.min(...all.map(ownBonus).filter((b) => b != null).concat(all.some((x) => ownBonus(x) != null) ? [] : [0]))
export const r2dist = (t, all) => (t.runs?.[0]?.val ?? 0) + r2bonus(t, all)
// 폰용 미니 레이스(풀악셀 중 3팀 거리)
export const RaceStrip = memo(function RaceStrip({ view, me }) {
  const all = (view.teams ?? []).filter((t) => t.name)
  const top = Math.max(60, ...all.map((t) => r2dist(t, all))) * 1.08
  return <div className="gp-strip">{all.map((t) => <div key={t.team} className={t.team === me ? 'me' : ''} style={{ '--tc': TEAMS[t.team].color }}>
    <b>{TEAMS[t.team].label}</b><span><i style={{ left: `calc((100% - 28px) * ${Math.min(1, r2dist(t, all) / top)})` }}>{t.avatar}</i></span><em className="num">{r2dist(t, all)}m</em></div>)}</div>
}, (a, b) => a.view.teams === b.view.teams && a.me === b.me)   // 연타할 때마다 다시 그리지 않게


// 라운드 방법 그림 3단계(처음 보는 사람도 바로 이해하게)
export const HOWTO = {
  r1: [['🔴', '빨간불이 하나씩 켜져요', '5개까지'], ['⚫', '한꺼번에 꺼져요', '타이밍은 랜덤'], ['👆', '그 순간 화면 탭!', '먼저 누르면 부정출발']],
  r2: [['3️⃣', '3·2·1 카운트다운', ''], ['👆', '10초 동안 미친 듯이 연타', '드라이버'], ['📣', '응원단 연타도 더해져요', '우리 팀 차가 쭉쭉']],
  r3: [['🤫', '몰래 1~5 고르기', '20초 · 바꿔도 돼요'], ['💥', '겹치면 무효', '같은 숫자끼리 꽝'], ['🏆', '안 겹친 최고 숫자 승', '그 숫자만큼 점수']],
  fin: [['🔒', '비밀 숫자 3자리', '1~9 · 서로 다른 숫자'], ['⚾', '추측하면 힌트', 'S 자리까지 맞음 · B 숫자만'], ['🏆', '적은 횟수로 맞히기', '같으면 빨리 · 2배']],
}
export function HowTo({ stage, m = false }) {
  const steps = HOWTO[stage]; if (!steps) return null
  return <ol className={`gp-howto ${m ? 'm' : ''}`}>{steps.map(([ic, t, sub], i) => <li key={i} style={{ animationDelay: `${0.25 + i * 0.35}s` }}>
    <span className="gp-howto-n">{i + 1}</span><span className="gp-howto-ic">{ic}</span><b>{t}</b>{sub && <small>{sub}</small>}</li>)}</ol>
}
