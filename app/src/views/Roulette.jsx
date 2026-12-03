import { useEffect, useRef, useState } from 'react'
import { X } from 'lucide-react'
import { serverNow } from '../lib/clock'
import { fx } from '../lib/fx'

// 룰렛: 진행자가 아무 때나 돌리는 한 명 뽑기(건배사·벌칙·즉석 선물).
// 서버가 이미 뽑아 둔 사람을 향해, 모든 화면이 서버 시각 기준으로 같은 박자에 돌다가 멈춘다.
const SPIN = 6500, TURNS = 7
const COLORS = ['#ffb547', '#4c8dff', '#ff5a5f', '#3ddc97', '#c084fc', '#f472b6', '#22d3ee', '#facc15', '#fb923c', '#a3e635']
const ease = (x) => 1 - Math.pow(1 - x, 4)
const short = (n) => (n.length > 6 ? `${n.slice(0, 6)}…` : n)

function Wheel({ names, angle }) {
  const n = names.length, seg = 360 / n, R = 100
  const pt = (deg, r = R) => [r * Math.sin((deg * Math.PI) / 180), -r * Math.cos((deg * Math.PI) / 180)]
  return <svg viewBox="-110 -110 220 220" className="rl-wheel">
    <g style={{ transform: `rotate(${angle}deg)` }}>
      {names.map((nm, i) => {
        const [x1, y1] = pt(i * seg), [x2, y2] = pt((i + 1) * seg)
        const mid = (i + 0.5) * seg
        return <g key={i}>
          <path d={n === 1 ? `M0,-${R}A${R},${R} 0 1,1 -0.01,-${R}Z` : `M0,0L${x1},${y1}A${R},${R} 0 ${seg > 180 ? 1 : 0},1 ${x2},${y2}Z`} fill={COLORS[i % COLORS.length]} stroke="#0b0d12" strokeWidth="1.2" />
          <text transform={`rotate(${mid}) translate(0,-62) rotate(90)`} textAnchor="middle" dominantBaseline="middle" fontSize={n > 8 ? 9 : 11} fontWeight="800" fill="#141414">{short(nm)}</text>
        </g>
      })}
    </g>
    <circle r="16" fill="#0b0d12" stroke="#fff" strokeWidth="3" />
    <path d="M0,-96 L-9,-114 L9,-114 Z" fill="#fff" stroke="#0b0d12" strokeWidth="2" />
  </svg>
}

export default function RouletteOverlay({ view, phone = false }) {
  const rl = view.roulette
  const [closed, setClosed] = useState(null)
  const [angle, setAngle] = useState(0)
  const [done, setDone] = useState(false)
  const names = rl?.pool?.length ? rl.pool : []
  const w = Math.max(0, names.indexOf(rl?.name))
  const lastSeg = useRef(-1)
  useEffect(() => {
    if (!rl) return
    setDone(false); lastSeg.current = -1
    const at = Date.parse(rl.at), seg = 360 / Math.max(1, names.length)
    // 당첨 칸 한가운데(살짝 흔들어서)에 바늘이 오도록. 바늘은 맨 위.
    const jitter = ((at % 1000) / 1000 - 0.5) * seg * 0.5
    const final = 360 * TURNS - (w + 0.5) * seg + jitter
    let raf
    const t0 = serverNow() - at
    const tick = () => {
      const t = Math.min(1, (serverNow() - at) / SPIN)
      const a = final * ease(Math.max(0, t))
      setAngle(a)
      const s = Math.floor(a / seg)
      if (s !== lastSeg.current) { if (!phone && lastSeg.current >= 0 && t < 1) fx.clock(); lastSeg.current = s }
      if (t < 1) raf = requestAnimationFrame(tick)
      else {
        setDone(true)
        if (phone) { if (rl.is_me) fx.fanfare() } else if (t0 < SPIN) fx.bigFanfare()
      }
    }
    raf = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(raf)
  }, [rl?.at]) // eslint-disable-line
  if (!rl || closed === rl.at) return null
  const me = phone && rl.is_me
  return <div className={`rl-overlay ${phone ? 'phone' : ''}`}>
    {phone && done && <button className="rl-close" aria-label="닫기" onClick={() => setClosed(rl.at)}><X size={22} /></button>}
    <p className="rl-label">🎯 {rl.label ? `${rl.label}, 누가 할까요?` : '룰렛 뽑기'}</p>
    <div className={`rl-wrap ${done ? 'stop' : ''}`}><Wheel names={names} angle={angle} /></div>
    <div className={`rl-result ${done ? 'on' : ''} ${me ? 'me' : ''}`}>
      {done ? <><b>{me ? '바로 나!' : rl.name}</b>{me ? <span>{rl.label ? `${rl.label} 부탁해요 🎉` : '당첨! 🎉'}</span> : rl.label && <span>{rl.label} 당첨 🎉</span>}</> : <span className="rl-spin">두구두구두구…</span>}
    </div>
  </div>
}
