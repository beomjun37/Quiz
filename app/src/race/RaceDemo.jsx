import { useEffect, useMemo, useRef, useState } from 'react'
import { ChevronLeft, ChevronRight, Pause, Play, Monitor, Smartphone, Megaphone, Volume2, VolumeX, Users, Flag, Trophy, Gift } from 'lucide-react'
import { buildSteps } from './demoScript'

// #/race/demo — 브레인 악셀 레이스 진행 미리보기. 실제 앱 화면(빔·대표 폰·참관 폰)을 대본대로 재생한다.
// 화면들은 ?demo 로 열려서 서버에 붙지 않고, 이 페이지가 postMessage 로 보내는 상태만 그린다.
const CHAPTERS = [
  { name: '입장', icon: Users, desc: '대표 3명은 인증번호, 참관 팀원은 QR' },
  { name: '레이스', icon: Flag, desc: '4지선다 10문제 · 빨리 맞힐수록 멀리' },
  { name: '최종 순위', icon: Trophy, desc: '3등 → 2등 → 1등 발표' },
  { name: '혜택', icon: Gift, desc: '드레스 코드 색 · 요리 대결 순서' },
]

function useScale(ref, w) {
  const [s, setS] = useState(0.5)
  useEffect(() => {
    const el = ref.current; if (!el) return
    const ro = new ResizeObserver(() => setS(el.clientWidth / w)); ro.observe(el)
    return () => ro.disconnect()
  }, [ref, w])
  return s
}
function Frame({ src, w, h, kind, title, onFrame }) {
  const box = useRef(null)
  const s = useScale(box, w)
  return <div ref={box} className={`dm-frame ${kind}`} style={{ height: h * s }}>
    <iframe title={title} src={src} width={w} height={h} style={{ transform: `scale(${s})` }} onLoad={(e) => onFrame(e.currentTarget)} />
  </div>
}

// 대본의 시각 값(ms 오프셋)을 지금 기준으로 바꾸고, 연출(부스터·순위 발표)이 단계에 들어올 때마다 다시 돌게 한다
function live(step, visit) {
  const now = Date.now(), v = { ...step.view, server_now: new Date(now).toISOString() }
  if (typeof v.q_started_at === 'number') v.q_started_at = new Date(now + v.q_started_at).toISOString()
  if (v.flash?.at) v.flash = { ...v.flash, at: `${v.flash.at}:${visit}` }
  v.phase_at = `${v.phase_at ?? v.phase}:${visit}`
  return { view: v, mes: step.mes }
}

export default function RaceDemo() {
  const steps = useMemo(() => buildSteps(), [])
  const [step, setStep] = useState(0)
  const [play, setPlay] = useState(true)
  const [tab, setTab] = useState('tv')
  const [sound, setSound] = useState(false)
  const frames = useRef(new Set())
  const visit = useRef(0)
  const msg = useRef(null)
  const cur = steps[step]
  useEffect(() => { document.title = '브레인 악셀 레이스 · 진행 미리보기' }, [])
  const send = (f) => { try { f.contentWindow.postMessage({ rcDemo: msg.current }, location.origin) } catch { /* noop */ } }
  useEffect(() => { visit.current++; msg.current = live(cur, visit.current); frames.current.forEach(send) }, [step]) // eslint-disable-line
  useEffect(() => {
    if (!play) return
    const t = setTimeout(() => setStep((i) => (i + 1 < steps.length ? i + 1 : (setPlay(false), i))), cur.dur)
    return () => clearTimeout(t)
  }, [play, step]) // eslint-disable-line
  function toggleSound() {
    try {
      window.__hqAudio ??= { ctx: new (window.AudioContext || window.webkitAudioContext)(), on: false }
      const a = window.__hqAudio
      if (a.ctx.state === 'suspended') a.ctx.resume()
      a.on = !sound; setSound(!sound)
    } catch { /* 미지원 */ }
  }
  const base = `${location.pathname}${location.search}`
  const onFrame = (f) => { frames.current.add(f); [60, 500, 1500].forEach((ms) => setTimeout(() => send(f), ms)) }   // 화면 코드가 늦게 뜰 때 대비
  const go = (i) => setStep(Math.max(0, Math.min(steps.length - 1, i)))

  return <div className="demo">
    <header className="dm-hero">
      <span className="dm-kicker">🏎️ 브레인 악셀 레이스 · 진행 미리보기</span>
      <h1>문제를 풀면 아바타가 달린다</h1>
      <p>팀 대표 3명이 4지선다를 풀어 트랙을 달리고, 참관 팀원은 폰으로 응원해요. 순위대로 드레스 코드 색과 요리 대결 혜택을 정해요. 아래는 실제 앱 화면을 대본대로 재생한 거예요. 눌러도 실제 게임에는 영향이 없어요.</p>
      <div className="dm-stats">
        <span><b>3명</b>팀 대표</span><span><b>10문제</b>15초씩</span><span><b>+3·+2·+1</b>빠른 정답 순</span><span><b>2배</b>마지막 악셀 문제</span><span><b>+1칸</b>응원 부스터</span>
      </div>
    </header>

    <section className="dm-flow rc-dm-flow" aria-label="진행 순서">
      {CHAPTERS.map((c, i) => {
        const Icon = c.icon, on = cur.chapter === c.name
        return <button key={c.name} className={`dm-chap ${on ? 'on' : ''}`} onClick={() => { go(steps.findIndex((s) => s.chapter === c.name)); setPlay(true) }}>
          <span className="dm-num">{i + 1}</span>
          <span className="dm-ct"><b><Icon size={16} />{c.name}</b><small>{c.desc}</small></span>
        </button>
      })}
    </section>

    <section className="dm-player">
      <div className="dm-tabs" role="tablist">
        {[['tv', Monitor, '빔 화면'], ['r', Smartphone, '대표 폰'], ['f', Megaphone, '참관 폰']].map(([k, Icon, l]) =>
          <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}><Icon size={16} />{l}</button>)}
      </div>
      <div className={`rc-dm-stage show-${tab}`}>
        <figure className="dm-tv"><Frame src={`${base}#/race/screen?demo`} w={1280} h={720} kind="tv" title="빔 화면" onFrame={onFrame} /><figcaption><Monitor size={14} />빔 프로젝터</figcaption></figure>
        <figure className="dm-r"><Frame src={`${base}#/race?demo&as=r1`} w={390} h={800} kind="ph" title="대표 폰" onFrame={onFrame} /><figcaption><Smartphone size={14} />2팀 대표 폰</figcaption></figure>
        <figure className="dm-f"><Frame src={`${base}#/race/fan?demo&as=f1`} w={390} h={800} kind="ph" title="참관 폰" onFrame={onFrame} /><figcaption><Megaphone size={14} />1팀 참관 폰</figcaption></figure>
      </div>

      <div className="dm-caption">
        <div className="dm-cap-head">
          <span className="dm-chip">{cur.chapter}</span>
          <b>{cur.title}</b>
          <span className="dm-count num">{step + 1} / {steps.length}</span>
        </div>
        <div className="dm-bar"><i key={`${step}-${play}`} style={{ animationDuration: `${cur.dur}ms`, animationPlayState: play ? 'running' : 'paused' }} className={play ? 'run' : ''} /></div>
        <div className="dm-cap-body">
          <p><em>진행자</em>{cur.host}</p>
          {cur.player && <p><em>참가자</em>{cur.player}</p>}
        </div>
        <div className="dm-ctrl">
          <button onClick={() => go(step - 1)} disabled={step === 0} aria-label="이전"><ChevronLeft size={22} /></button>
          <button className="dm-play" onClick={() => { if (!play && step === steps.length - 1) setStep(0); setPlay((p) => !p) }}>{play ? <><Pause size={18} />멈춤</> : <><Play size={18} />{step === steps.length - 1 ? '처음부터' : '자동 재생'}</>}</button>
          <button onClick={() => go(step + 1)} disabled={step === steps.length - 1} aria-label="다음"><ChevronRight size={22} /></button>
          <button className={`dm-sound ${sound ? 'on' : ''}`} onClick={toggleSound} aria-pressed={sound}>{sound ? <><Volume2 size={18} />소리 켬</> : <><VolumeX size={18} />소리 켜기</>}</button>
        </div>
        <div className="dm-dots">{steps.map((s, i) => <button key={i} className={`${i === step ? 'on' : ''} ${i < step ? 'past' : ''}`} aria-label={`${i + 1}. ${s.title}`} title={s.title} onClick={() => go(i)} />)}</div>
      </div>
    </section>

    <section className="dm-cards">
      <div className="dm-card">
        <h2><Flag size={20} />점수 규칙</h2>
        <ul className="dm-rules">
          <li>정답자 중 <b>빨리 누른 순서</b>대로 +3 / +2 / +1칸, 틀리면 0칸</li>
          <li>마지막 <b>악셀 문제</b>는 칸 수 2배(+6 / +4 / +2)</li>
          <li>문제 공개 3초 뒤 보기가 열리고, 15초 안에 답해요</li>
          <li>동점이면 정답 시간 합이 짧은 팀이 위</li>
        </ul>
      </div>
      <div className="dm-card">
        <h2><Megaphone size={20} />참관 팀원</h2>
        <ul className="dm-rules">
          <li>빔 QR로 들어와 이름과 응원할 팀만 고르면 끝</li>
          <li>응원 이모지를 보내면 빔 화면에 떠올라요</li>
          <li><b>응원 부스터</b>: 같은 팀 3명이 누르면 대표가 다음에 맞힐 때 +1칸(팀당 1번)</li>
        </ul>
      </div>
      <div className="dm-card">
        <h2><Gift size={20} />순위별 혜택</h2>
        <ul className="dm-rules">
          <li><b>1등</b>: 드레스 코드 색 1순위 · 요리 재료 1순위 · 요리 대결 순서 결정권</li>
          <li><b>2등</b>: 드레스 코드 색 2순위 · 요리 재료 2순위</li>
          <li><b>3등</b>: 남은 색 · 설거지·정리 미션 🧽</li>
        </ul>
      </div>
    </section>
    <footer className="dm-foot">빔 #/race/screen · 참가 #/race · 참관 #/race/fan · 진행자 #/race/admin</footer>
  </div>
}
