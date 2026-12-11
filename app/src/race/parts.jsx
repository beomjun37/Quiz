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
export function recordText(stage, score) {
  if (score == null) return '-'
  if (stage === 'r1') return score >= 3000 ? '기록 없음' : `${(score / 1000).toFixed(3)}초`
  if (stage === 'r2') return `${score}m`
  if (stage === 'r3') return `${score}점`
  return score < 0 ? '기록 없음' : `${Math.ceil(score / 100000)}랩 통과`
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
export const RaceStrip = memo(function RaceStrip({ view, me }) {
  const all = (view.teams ?? []).filter((t) => t.name)
  const top = Math.max(60, ...all.map(r2dist)) * 1.08
  return <div className="gp-strip">{all.map((t) => <div key={t.team} className={t.team === me ? 'me' : ''} style={{ '--tc': TEAMS[t.team].color }}>
    <b>{TEAMS[t.team].label}</b><span><i style={{ left: `calc((100% - 28px) * ${Math.min(1, r2dist(t) / top)})` }}>{t.avatar}</i></span><em className="num">{r2dist(t)}m</em></div>)}</div>
}, (a, b) => a.view.teams === b.view.teams && a.me === b.me)   // 연타할 때마다 다시 그리지 않게

// ── 결승 브레인 랩(청기백기 서바이벌) ──
// 모든 폰이 같은 seed 로 같은 지시 순서·시간표를 만든다. 지시는 갈수록 짧아진다.
export const COLORS = [
  { k: 'r', name: '빨강', hex: '#ff3b3b' }, { k: 'y', name: '노랑', hex: '#ffd400' },
  { k: 'g', name: '초록', hex: '#22d36b' }, { k: 'b', name: '파랑', hex: '#3b82ff' },
]
export const BRAIN_LAPS = 25
function mulberry32(a) { return () => { a |= 0; a = (a + 0x6D2B79F5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296 } }
/**
 * kind: tap(그 색 눌러) · dont(그 색만 누르지 마, 안 눌러도 통과) · except(그 색 말고 아무거나)
 *       ink(글자의 '색깔'을 눌러) · word(글자의 '뜻'대로 눌러)
 * valid: 눌러서 통과하는 색들, needTap: 시간 안에 안 누르면 탈락
 */
export function brainCommands(seed) {
  const rnd = mulberry32(seed || 1), out = []
  let t = 0
  for (let i = 0; i < BRAIN_LAPS; i++) {
    const win = Math.max(800, Math.round(2300 * Math.pow(0.92, i)))
    const c = Math.floor(rnd() * 4)
    let kind = 'tap'
    if (i >= 2) { const r = rnd(); kind = r < 0.3 ? 'tap' : r < 0.5 ? 'dont' : r < 0.65 ? 'except' : r < 0.83 ? 'ink' : 'word' }
    let w = c
    if (kind === 'ink' || kind === 'word') { w = (c + 1 + Math.floor(rnd() * 3)) % 4 }   // 글자 뜻(w) ≠ 글자 색(c)
    const all = [0, 1, 2, 3]
    const valid = kind === 'tap' ? [c] : kind === 'dont' || kind === 'except' ? all.filter((x) => x !== c) : kind === 'ink' ? [c] : [w]
    out.push({ i, t0: t, t1: t + win, kind, c, w, valid, needTap: kind !== 'dont' })
    t += win + 450
  }
  return out
}
export const brainEnd = (cmds) => cmds[cmds.length - 1].t1 + 300

// 지시 카드(드라이버 폰·관전 화면 공용)
export function CmdCard({ cmd, big = false }) {
  if (!cmd) return <div className={`gp-cmd ${big ? 'big' : ''} idle`}><b>●●●</b><small>다음 지시</small></div>
  const C = COLORS[cmd.c], W = COLORS[cmd.w]
  let prompt, main
  if (cmd.kind === 'tap') { prompt = '눌러!'; main = <b style={{ color: C.hex }}>{C.name}</b> }
  else if (cmd.kind === 'dont') { prompt = '✋ 이 색만 누르지 마!'; main = <b style={{ color: C.hex }}>{C.name}</b> }
  else if (cmd.kind === 'except') { prompt = '말고 아무거나!'; main = <b style={{ color: C.hex }}>{C.name}</b> }
  else if (cmd.kind === 'ink') { prompt = '글자 색깔을 눌러!'; main = <b style={{ color: C.hex }}>{W.name}</b> }
  else { prompt = '글자 뜻대로 눌러!'; main = <b style={{ color: C.hex }}>{W.name}</b> }
  return <div className={`gp-cmd ${big ? 'big' : ''} k-${cmd.kind}`} key={cmd.i}>{main}<small>{prompt}</small></div>
}

// 라운드 방법 그림 3단계(처음 보는 사람도 바로 이해하게)
export const HOWTO = {
  r1: [['🔴', '빨간불이 하나씩 켜져요', '5개까지'], ['⚫', '한꺼번에 꺼져요', '타이밍은 랜덤'], ['👆', '그 순간 화면 탭!', '먼저 누르면 부정출발']],
  r2: [['3️⃣', '3·2·1 카운트다운', ''], ['👆', '10초 동안 미친 듯이 연타', '드라이버'], ['📣', '응원단 연타도 더해져요', '우리 팀 차가 쭉쭉']],
  r3: [['🗺️', '4칸에 점수가 있어요', '5·3·2·1점'], ['🕹️', '맵을 누르거나 방향키로 이동', '12초'], ['💥', '혼자 선 칸만 점수!', '겹치면 둘 다 0점']],
  fin: [['📢', '지시가 번쩍 떠요', '"빨강 눌러!" 등'], ['🎨', '지시대로 색 버튼', '"누르지 마" 함정 주의'], ['💀', '틀리면 리타이어', '오래 버틴 순 · 2배']],
}
export function HowTo({ stage, m = false }) {
  const steps = HOWTO[stage]; if (!steps) return null
  return <ol className={`gp-howto ${m ? 'm' : ''}`}>{steps.map(([ic, t, sub], i) => <li key={i} style={{ animationDelay: `${0.25 + i * 0.35}s` }}>
    <span className="gp-howto-n">{i + 1}</span><span className="gp-howto-ic">{ic}</span><b>{t}</b>{sub && <small>{sub}</small>}</li>)}</ol>
}
