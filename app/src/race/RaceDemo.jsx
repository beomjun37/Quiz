import { useEffect, useMemo, useRef, useState } from 'react'
import { ChevronLeft, ChevronRight, Pause, Play, Monitor, Smartphone, Megaphone, Volume2, VolumeX, Users, Flag, Trophy, Gift, Brain, Flame } from 'lucide-react'
import { buildSteps } from './demoScript'

// #/race/demo — 브레인 악셀 레이스 진행 미리보기. 실제 앱 화면(드라이버 폰·응원단 폰, 노트북 중계 화면)을 대본대로 재생한다.
// 화면들은 ?demo 로 열려서 서버에 붙지 않고, 이 페이지가 postMessage 로 보내는 상태만 그린다.
const CHAPTERS = [
  { name: '입장', icon: Users, desc: '드라이버는 인증번호, 응원단은 QR' },
  { name: 'R1 스타트 신호', icon: Flag, desc: '불이 꺼지는 순간 탭 · 반응속도' },
  { name: 'R2 풀악셀', icon: Flame, desc: '10초 연타 + 응원단 슬립스트림' },
  { name: 'R3 눈치 숫자', icon: Users, desc: '몰래 숫자 심리전 · 겹치면 무효' },
  { name: '결승 숫자야구', icon: Brain, desc: '뇌지컬 추리 · 2배' },
  { name: '시상 · 혜택', icon: Trophy, desc: '챔피언 · 순위대로 색·요리 차례 뽑기' },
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
  for (const k of ['lights_at', 'go_at', 'end_at']) if (typeof v[k] === 'number') v[k] = new Date(now + v[k]).toISOString()
  if (v.banana?.at) v.banana = { ...v.banana, at: `${v.banana.at}:${visit}` }
  v.phase_at = `${v.phase_at ?? v.phase}:${visit}`
  return { view: v, mes: step.mes }
}

export default function RaceDemo() {
  const steps = useMemo(() => buildSteps(), [])
  const [step, setStep] = useState(0)
  const [play, setPlay] = useState(true)
  const [tab, setTab] = useState('f')
  const [sound, setSound] = useState(false)
  const frames = useRef(new Set())
  const visit = useRef(0)
  const msg = useRef(null)
  const cur = steps[step]
  useEffect(() => { document.title = '브레인 악셀 그랑프리 · 진행 미리보기' }, [])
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
      <span className="dm-kicker">🏁 BRAIN ACCEL GRAND PRIX · 진행 미리보기</span>
      <h1>대표 3명, 4라운드로 서열을 가린다</h1>
      <p>퀴즈 대신 반응속도 · 연타 · 심리전 · 추리로 붙어요. 응원단은 폰 연타로 우리 대표 차를 밀어 주고, 결승은 포인트 2배라 마지막까지 뒤집혀요. 아래는 실제 앱 화면을 대본대로 재생한 거예요. 눌러도 실제 게임에는 영향이 없어요.</p>
      <div className="dm-stats">
        <span><b>3명</b>드라이버(팀 대표)</span><span><b>4라운드</b>약 10분</span><span><b>3·2·1점</b>라운드 순위</span><span><b>×2</b>결승 숫자야구</span><span><b>🍌</b>꼴찌 역전 바나나</span><span><b>전원</b>응원단 연타 참여</span>
      </div>
    </header>

    <section className="dm-flow rc-dm-flow gp-dm-flow" aria-label="진행 순서">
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
        {[['f', Megaphone, '응원단 폰'], ['r', Smartphone, '드라이버 폰'], ['tv', Monitor, '노트북(선택)']].map(([k, Icon, l]) =>
          <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}><Icon size={16} />{l}</button>)}
      </div>
      <div className={`rc-dm-stage show-${tab}`}>
        <figure className="dm-tv"><Frame src={`${base}#/race/screen?demo`} w={1280} h={720} kind="tv" title="중계 화면" onFrame={onFrame} /><figcaption><Monitor size={14} />노트북·TV 중계 화면 (있으면, 선택)</figcaption></figure>
        <figure className="dm-r"><Frame src={`${base}#/race?demo&as=r1`} w={390} h={800} kind="ph" title="대표 폰" onFrame={onFrame} /><figcaption><Smartphone size={14} />1팀 드라이버 폰</figcaption></figure>
        <figure className="dm-f"><Frame src={`${base}#/race/fan?demo&as=f1`} w={390} h={800} kind="ph" title="참관 폰" onFrame={onFrame} /><figcaption><Megaphone size={14} />2팀 응원단 폰</figcaption></figure>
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
        <h2><Flag size={20} />4라운드</h2>
        <ul className="dm-rules">
          <li><b>🚦 스타트 신호</b>: 빨간불이 꺼지는 순간 탭, 3번 합산(먼저 누르면 부정출발)</li>
          <li><b>🔥 풀악셀</b>: 10초 연타 + 응원단 연타 슬립스트림</li>
          <li><b>🎯 눈치 숫자</b>: 1~5 중 몰래 하나, 겹치면 무효, 안 겹친 가장 큰 숫자만 점수, 3판</li>
          <li><b>⚾ 숫자야구</b>: 비밀 숫자 3자리를 S·B 힌트로 추리, 적은 횟수로 맞힌 팀이 우승, 포인트 2배</li>
          <li><b>🍌 바나나</b>: 라운드마다 꼴찌 팀이 1등에게 한 번(-1점)</li>
        </ul>
      </div>
      <div className="dm-card">
        <h2><Megaphone size={20} />응원단</h2>
        <ul className="dm-rules">
          <li>단톡방 링크로 들어와 이름과 응원할 팀만 고르면 끝. 빔 없이 각자 폰이 중계 화면이에요</li>
          <li>💬 채팅·응원 이모지가 모두의 폰 화면에 흘러가요</li>
          <li>풀악셀 라운드에선 <b>응원단 연타</b>가 우리 차 거리에 더해져요(인원이 달라도 공평하게 평균)</li>
        </ul>
      </div>
      <div className="dm-card">
        <h2><Gift size={20} />순위별 혜택</h2>
        <ul className="dm-rules">
          <li><b>1등</b>: 드레스 코드 색 · 요리 대결 차례 1순위로 고르기</li>
          <li><b>2등</b>: 드레스 코드 색 · 요리 대결 차례 2순위로 고르기</li>
          <li><b>3등</b>: 남은 색 · 남은 차례 · 설거지·마지막 정리 미션 🧽</li>
        </ul>
      </div>
    </section>
    <footer className="dm-foot">드라이버 #/race · 응원단 #/race/fan · 진행자 #/race/admin · (선택) 노트북 중계 #/race/screen</footer>
  </div>
}
