import { useEffect, useMemo, useRef, useState } from 'react'
import { Gift, Sparkles } from 'lucide-react'
import { serverNow } from '../lib/clock'
import { fx } from '../lib/fx'
import { GiftImg } from '../lib/gift'

// 경품 추첨 연출(빔·폰 공통). 당첨자는 서버가 이미 뽑아 두었고, 화면은 서버 시각 기준으로 같은 타이밍에 보여 준다.
//   0 ~ MIX초: 추첨통 속 이름 공이 빠르게 섞인다
//   그다음 EACH초마다 공이 하나씩 굴러 나와 당첨자 이름이 크게 공개
const MIX = 3200, EACH = 2600
export const prizeEndMs = (n) => MIX + Math.max(n - 1, 0) * EACH + 1200   // 당첨자 n명 공개가 다 끝나는 시각(추첨 순간부터)
const COLORS = ['#ffb547', '#4c8dff', '#ff5a5f', '#3ddc97', '#c084fc', '#f472b6', '#22d3ee', '#facc15']
// 당첨자 칸 높이: 한 줄에 빔 3명·폰 2명(긴 닉네임 기준) 기준으로 미리 잡는다
const trayH = (cnt, phone) => { const rows = Math.ceil(Math.max(cnt ?? 1, 1) / (phone ? 2 : 3)); return rows * (phone ? 40 : 64) + (rows - 1) * 10 }
const short = (n) => (n.length > 5 ? `${n.slice(0, 5)}…` : n)

// 기준 시각부터 지난 ms. 렌더할 때마다 새로 계산해서(기준이 바뀐 첫 화면에도 옛 값이 남지 않게) 0.1초마다 다시 그린다
function usePrizeClock(drawnAt) {
  const [, setT] = useState(0)
  useEffect(() => {
    if (!drawnAt) return
    const t = setInterval(() => setT((x) => x + 1), 100)
    return () => clearInterval(t)
  }, [drawnAt])
  return drawnAt ? serverNow() - Date.parse(drawnAt) : -1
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

// 1등 공개 순간 터지는 꽃가루(한 번만 떨어지고 끝)
function Confetti() {
  const bits = useMemo(() => Array.from({ length: 90 }, (_, i) => ({ l: Math.random() * 100, d: Math.random() * 0.6, t: 2.2 + Math.random() * 1.8, c: COLORS[i % COLORS.length], r: Math.random() * 360, w: 6 + Math.random() * 8 })), [])
  return <div className="aw-confetti" aria-hidden>{bits.map((b, i) => <i key={i} style={{ left: `${b.l}%`, background: b.c, width: b.w, height: b.w * 0.45, animationDelay: `${b.d}s`, animationDuration: `${b.t}s`, transform: `rotate(${b.r}deg)` }} />)}</div>
}

// 코너가 바뀔 때 잠깐 보여 주는 큰 제목 화면(시상·경품 추첨 시작)
function StageBridge({ phone, emoji, title, sub }) {
  return <div className={`stage-bridge ${phone ? 'phone' : ''}`}><span className="sb-emoji">{emoji}</span><h1>{title}</h1><p>{sub}</p></div>
}

export default function PrizeStage({ view, phone = false }) {
  const pz = view.prize
  const [intro, setIntro] = useState(() => pz?.idx === 1 && !pz?.drawn_at)
  useEffect(() => { if (!intro) return; const t = setTimeout(() => setIntro(false), 4000); return () => clearTimeout(t) }, []) // eslint-disable-line
  const el = usePrizeClock(pz?.drawn_at)
  const winners = pz?.winners ?? []
  const shown = el < MIX ? 0 : Math.min(winners.length, 1 + Math.floor((el - MIX) / EACH))
  const done = pz?.drawn_at && shown >= winners.length && el > MIX + (winners.length - 1) * EACH + 1200
  const current = shown > 0 && !done ? winners[shown - 1] : null
  const meWon = winners.findIndex((w) => w.is_me)
  const iWonShown = meWon >= 0 && shown > meWon
  // 소리(빔): 무대에 오르면 두근두근, 추첨 순간 추첨통 덜그럭, 공이 나올 때마다 뿅·띵, 다 나오면 박수
  // 소리(폰): 내 공이 나올 때만 팡파르 + 진동(62대가 한꺼번에 울리지 않게)
  const last = useRef(0)
  useEffect(() => { if (!phone && pz?.id && !pz.drawn_at) fx.heartbeat() }, [pz?.id]) // eslint-disable-line
  useEffect(() => { if (!phone && pz?.drawn_at && el >= 0 && el < MIX - 300) fx.rattle((MIX - el) / 1000) }, [pz?.drawn_at]) // eslint-disable-line
  useEffect(() => {
    if (shown > last.current) {
      const mine = meWon === shown - 1
      if (phone) { if (mine) { fx.fanfare(); navigator.vibrate?.([80, 60, 80, 60, 300]) } }
      else if (winners.length === 1) { fx.ballOut(); fx.bigFanfare(0.75) }
      else { fx.ballOut(); if (shown === winners.length) fx.applause(4.5, 0.8) }
    }
    last.current = shown
  }, [shown]) // eslint-disable-line
  if (!pz) return null
  if (intro && !pz.drawn_at) return <StageBridge phone={phone} emoji="🎁" title="랜덤 경품 추첨" sub="퀴즈 성적과 상관없이 모두에게 기회가 있어요! 폰 화면을 봐 주세요" />

  if (phone && iWonShown) return <div className="prize-win">
    <div className="pw-badge"><Sparkles size={20} />당첨!</div>
    {pz.img ? <GiftImg k={`p:${pz.id}`} ver={pz.img} className="pw-img" alt={pz.name} /> : <Gift size={64} />}
    <h1>{pz.name}</h1>
    <p>축하해요! 선물은 이번 주 안에 부서에서 전달해 드려요 🎉</p>
  </div>

  // 경품 이름 앞의 '10등 · ' / '특별상 · ' 을 떼어 위쪽 제목으로 쓴다
  const m = String(pz.name ?? '').match(/^\s*(\d+등|특별상)\s*[·:-]?\s*(.*)$/)
  const tag = m ? m[1] : /특별상|크리스마스\s*트리/.test(pz.name ?? '') ? '특별상' : null
  const title = m && m[2] ? m[2] : pz.name
  return <div className={`prize-stage ${phone ? 'phone' : ''}`}>
    <div className="ps-head"><Gift size={phone ? 20 : 30} /><span>{tag ? (tag === '특별상' ? '특별상' : `${tag} 경품`) : `경품 추첨 ${pz.total > 1 ? `${pz.idx} / ${pz.total}` : ''}`}</span></div>
    <div className={`ps-title ${pz.img ? 'has-img' : ''}`}>
      {pz.img && <GiftImg k={`p:${pz.id}`} ver={pz.img} className="ps-img" alt={pz.name} />}
      <h1 className="ps-name">{title} <small>{pz.cnt}명</small></h1>
    </div>
    <div className="ps-body">
      {!done && <Drum names={pz.pool} mixing={pz.drawn_at && el < MIX + winners.length * EACH} size={phone ? 180 : 380} />}
      {current && <div key={shown} className="ps-reveal"><span className="ball big" style={{ background: COLORS[(shown - 1) % COLORS.length] }}>{shown}</span><b>{current.name}</b></div>}
    </div>
    {/* 당첨자 칸은 처음부터 자리를 잡아 둔다: 이름이 하나씩 붙어도 추첨통이 밀려 올라가지 않게 */}
    {!done && <div className="ps-tray" style={{ minHeight: trayH(pz.cnt, phone) }}>{shown > 0 ? winners.slice(0, shown).map((w, i) => (
      <span key={i} className={`tray-item ${w.is_me ? 'me' : ''}`}><i style={{ background: COLORS[i % COLORS.length] }}>{i + 1}</i>{w.name}</span>))
      : !pz.drawn_at ? <p className="ps-wait">두근두근… 곧 추첨합니다</p> : null}</div>}
    {done && shown > 0 && <div className="ps-tray">{winners.map((w, i) => (
      <span key={i} className={`tray-item ${w.is_me ? 'me' : ''}`}><i style={{ background: COLORS[i % COLORS.length] }}>{i + 1}</i>{w.name}</span>))}</div>}
    {done && <p className="ps-done">🎉 축하합니다! 선물은 이번 주 안에 부서에서 직접 전달해 드려요</p>}
    {phone && pz.drawn_at && meWon < 0 && done && <p className="ps-next">아쉽지만 다음 경품을 노려 보세요!</p>}
  </div>
}

// 퀴즈 시상(1~N등 + 선물). 진행자 버튼 한 번에 한 등수씩(N등 → 1등): 선물 사진을 크게 띄우고(클로즈업) 잠시 뒤 아래에 받는 사람 이름.
// 1등은 선물을 띄운 채 두구두구로 뜸을 들인다. 마지막 버튼에 전체 수상자 목록.
// award_step 0=시작 화면, 1..N=N등부터 차례로, N+1=전체 목록. award_at(서버 시각) 기준이라 빔·모든 폰이 같은 박자.
export const AW_NAME = 2400, AW_DRUM = 5500
export const awardNameMs = (spot) => (spot === 0 ? AW_DRUM : AW_NAME)   // 선물이 뜬 뒤 이름이 뜨기까지
export function AwardStage({ view, phone = false }) {
  const awards = view.awards ?? []
  const n = awards.length
  const step = view.award_step ?? 0
  const el = usePrizeClock(view.award_at)
  const summary = step > n
  const spot = step >= 1 && !summary ? n - step : -1      // 지금 클로즈업 중인 등수(0=1등)
  const curOn = spot >= 0 && el >= awardNameMs(spot)
  const opened = Array.from({ length: n }, (_, i) => summary || i > spot && spot >= 0 || (i === spot && curOn))
  // 소리(빔): 시작 화면 따단, 선물이 뜰 때 휙 + 짧은 두구두구(1등은 길고 웅장하게), 이름에 뿅·띵·박수(1등은 팡! + 팡파르) / 폰: 내 이름이 나올 때만
  // 새로고침·되돌리기 때는 지난 소리를 다시 내지 않는다(방금 일어난 일만)
  useEffect(() => {
    if (phone || el < 0 || el > 1200) return
    if (step === 0) fx.tada()
    else if (spot >= 0) { fx.swoosh(); if (spot === 0) fx.epicRoll(AW_DRUM / 1000 - 0.3, 0.3); else fx.drumroll(AW_NAME / 1000 - 0.5, 0.25) }
    else if (summary) fx.applause(3, 0, 0.6)
  }, [step]) // eslint-disable-line
  useEffect(() => {
    if (!curOn || el > awardNameMs(spot) + 1500) return
    const p = view.ranking?.[spot]
    if (phone) { if (p?.is_me) { fx.fanfare(); navigator.vibrate?.([80, 60, 80, 60, 300]) } }
    else if (spot === 0) { fx.boom(); fx.bigFanfare(0.15) }
    else { fx.pop(); fx.ding(0.1); fx.applause(2.2, 0.25, 0.7) }
  }, [curOn]) // eslint-disable-line
  const mine = (view.ranking ?? []).findIndex((p, i) => i < n && p.is_me)
  if (step === 0) return <StageBridge phone={phone} emoji="🏆" title="퀴즈 시상" sub={`오늘의 퀴즈왕 ${n}명을 ${n}등부터 발표합니다!`} />
  const myBox = phone && mine >= 0 && opened[mine] && <div className="aw-mine"><b>{mine + 1}등 축하해요! 🎉</b><span>{awards[mine] ? `선물: ${awards[mine]} · ` : ''}이번 주 안에 부서에서 전달해 드려요</span></div>

  if (spot >= 0) {
    const p = view.ranking?.[spot]
    return <div className={`award-stage spot ${phone ? 'phone' : ''}`}>
      {spot === 0 && curOn && <Confetti key="c" />}
      <div className="ps-head"><Sparkles size={phone ? 20 : 30} /><span>퀴즈 시상</span></div>
      <div key={spot} className={`aw-spot r${spot + 1} ${curOn ? 'on' : ''} ${curOn && p?.is_me ? 'me' : ''}`}>
        <span className="aws-rank num">{spot + 1}<small>등</small></span>
        <div className="aws-photo">{view.awards_img?.[spot] ? <GiftImg k={`a:${spot + 1}`} ver={view.awards_img[spot]} className="aws-img" alt={awards[spot]} /> : <Gift size={phone ? 90 : 200} />}</div>
        <span className="aws-gift">{awards[spot] || `${spot + 1}등 선물`}</span>
        <span className={`aws-name ${curOn ? 'on' : spot === 0 ? 'rolling' : ''}`}>{curOn ? <>{p?.name ?? '—'}{!phone && p && <small className="num">{p.score.toLocaleString('ko-KR')}점</small>}</> : spot === 0 ? '두구두구…' : '과연 누구?'}</span>
      </div>
      {myBox}
    </div>
  }
  return <div className={`award-stage ${phone ? 'phone' : ''}`}>
    <div className="ps-head"><Sparkles size={phone ? 20 : 30} /><span>퀴즈 시상</span></div>
    <div className="aw-list">{awards.map((gift, i) => {
      const p = view.ranking?.[i]
      return <div key={i} className={`aw-row r${i + 1} on ${p?.is_me ? 'me' : ''}`}>
        <span className="aw-rank num">{i + 1}<small>등</small></span>
        <span className="aw-gift">{view.awards_img?.[i] ? <GiftImg k={`a:${i + 1}`} ver={view.awards_img[i]} className="aw-img" alt={gift} /> : <Gift size={phone ? 15 : 22} />}{gift}</span>
        <span className="aw-name">{p?.name ?? '—'}</span>
        {!phone && <span className="aw-score num">{p ? `${p.score.toLocaleString('ko-KR')}점` : ''}</span>}
      </div>
    })}</div>
    {myBox}
    {phone && mine < 0 && <p className="ps-next">아직 랜덤 경품 추첨이 남았어요!</p>}
    {!phone && <p className="ps-done">🎉 수상자 선물은 이번 주 안에 부서에서 직접 전달해 드려요</p>}
  </div>
}
