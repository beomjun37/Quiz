import { useEffect, useMemo, useRef, useState } from 'react'
import { Gift, Sparkles } from 'lucide-react'
import { serverNow } from '../lib/clock'
import { fx } from '../lib/fx'

// 경품 추첨 연출(빔·폰 공통). 당첨자는 서버가 이미 뽑아 두었고, 화면은 서버 시각 기준으로 같은 타이밍에 보여 준다.
//   0 ~ MIX초: 추첨통 속 이름 공이 빠르게 섞인다
//   그다음 EACH초마다 공이 하나씩 굴러 나와 당첨자 이름이 크게 공개
const MIX = 3200, EACH = 2600
const COLORS = ['#ffb547', '#4c8dff', '#ff5a5f', '#3ddc97', '#c084fc', '#f472b6', '#22d3ee', '#facc15']
const short = (n) => (n.length > 5 ? `${n.slice(0, 5)}…` : n)

function usePrizeClock(drawnAt) {
  const [el, setEl] = useState(() => (drawnAt ? serverNow() - Date.parse(drawnAt) : -1))
  useEffect(() => {
    if (!drawnAt) { setEl(-1); return }
    const t = setInterval(() => setEl(serverNow() - Date.parse(drawnAt)), 100)
    return () => clearInterval(t)
  }, [drawnAt])
  return el
}

// 추첨통: 이름 공이 둥둥 떠다니다가(대기) 추첨 순간 빠르게 섞인다
function Drum({ names, mixing, size = 360 }) {
  const balls = useMemo(() => (names?.length ? names : ['?', '?', '?', '?', '?', '?']).slice(0, 18).map((n, i) => ({
    n, c: COLORS[i % COLORS.length], x: 15 + ((i * 37) % 70), y: 15 + ((i * 53) % 65), d: 1.6 + ((i * 7) % 10) / 10, delay: -((i * 3) % 10) / 10,
  })), [names])
  return <div className={`drum ${mixing ? 'mixing' : ''}`} style={{ width: size, height: size }}>
    {balls.map((b, i) => <span key={i} className="ball" style={{ left: `${b.x}%`, top: `${b.y}%`, background: b.c, animationDuration: `${mixing ? b.d / 3.5 : b.d}s`, animationDelay: `${b.delay}s` }}>{short(b.n)}</span>)}
    <i className="drum-shine" />
  </div>
}

export default function PrizeStage({ view, phone = false }) {
  const pz = view.prize
  const el = usePrizeClock(pz?.drawn_at)
  const winners = pz?.winners ?? []
  const shown = el < MIX ? 0 : Math.min(winners.length, 1 + Math.floor((el - MIX) / EACH))
  const done = pz?.drawn_at && shown >= winners.length && el > MIX + (winners.length - 1) * EACH + 1200
  const current = shown > 0 && !done ? winners[shown - 1] : null
  const meWon = winners.findIndex((w) => w.is_me)
  const iWonShown = meWon >= 0 && shown > meWon
  // 소리: 섞일 때 두근두근, 공이 나올 때마다 띵, 내가 당첨되면 팡파르
  const last = useRef(0)
  useEffect(() => {
    if (shown > last.current) { (meWon === shown - 1 ? fx.fanfare : fx.correct)?.(); if (meWon === shown - 1) navigator.vibrate?.([80, 60, 80, 60, 300]) }
    last.current = shown
  }, [shown]) // eslint-disable-line
  if (!pz) return null

  if (phone && iWonShown) return <div className="prize-win">
    <div className="pw-badge"><Sparkles size={20} />당첨!</div>
    <Gift size={64} />
    <h1>{pz.name}</h1>
    <p>축하해요! 앞으로 나와 주세요 🎉</p>
  </div>

  return <div className={`prize-stage ${phone ? 'phone' : ''}`}>
    <div className="ps-head"><Gift size={phone ? 20 : 30} /><span>경품 추첨 {pz.total > 1 ? `${pz.idx} / ${pz.total}` : ''}</span></div>
    <h1 className="ps-name">{pz.name} <small>{pz.cnt}명</small></h1>
    <div className="ps-body">
      {!done && <Drum names={pz.pool} mixing={pz.drawn_at && el < MIX + winners.length * EACH} size={phone ? 220 : 380} />}
      {!pz.drawn_at && <p className="ps-wait">두근두근… 곧 추첨합니다</p>}
      {current && <div key={shown} className="ps-reveal"><span className="ball big" style={{ background: COLORS[(shown - 1) % COLORS.length] }}>{shown}</span><b>{current.name}</b></div>}
    </div>
    {shown > 0 && <div className="ps-tray">{winners.slice(0, shown).map((w, i) => (
      <span key={i} className={`tray-item ${w.is_me ? 'me' : ''}`}><i style={{ background: COLORS[i % COLORS.length] }}>{i + 1}</i>{w.name}</span>))}</div>}
    {done && <p className="ps-done">🎉 축하합니다! 당첨되신 분은 앞으로 나와 주세요</p>}
    {phone && pz.drawn_at && meWon < 0 && done && <p className="ps-next">아쉽지만 다음 경품을 노려 보세요!</p>}
  </div>
}
