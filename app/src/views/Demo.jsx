import { useEffect, useMemo, useRef, useState } from 'react'
import { ChevronLeft, ChevronRight, Pause, Play, Monitor, Smartphone, Gift, Trophy, Clock, Users, Sparkles, Target, Volume2, VolumeX } from 'lucide-react'
import { loadDemo } from '../lib/demo'

// CA 공유용 데모: 부서 송년회 진행을 한눈에. 실제 서버와 분리된 녹화본(demo.json)을 빔·폰 화면 그대로 재생한다.
const CHAPTERS = [
  { name: '입장 · 연습', time: '5분', icon: Users, desc: 'QR 찍고 닉네임만 · 연습 3문제(점수 없음)' },
  { name: '퀴즈 본게임', time: '약 20분', icon: Clock, desc: '16문제 내외 + 마지막 올인 베팅' },
  { name: '퀴즈 시상', time: '3분', icon: Trophy, desc: '5등 → 1등 순서로 선물과 함께 공개' },
  { name: '랜덤 경품 추첨', time: '5분', icon: Gift, desc: '8명 · 입장한 사람 중 퀴즈 수상자 제외' },
  { name: '마무리', time: '', icon: Sparkles, desc: '감사 인사 · 참가상(전원) 전달' },
]
// 12/9 송년 행사 경품 구성(금액은 부가세 포함, 품목은 재고에 따라 바뀔 수 있음)
const QUIZ = [10, 8, 6, 5, 3]
const DRAW = [[10, 1], [6, 2], [5, 3], [4, 2]]   // 추첨 1등~4등: [금액(만원), 인원]
const PEOPLE = 62, LIMIT = 142
const sumQuiz = QUIZ.reduce((a, b) => a + b, 0), sumDraw = DRAW.reduce((a, [m, n]) => a + m * n, 0), nDraw = DRAW.reduce((a, [, n]) => a + n, 0)
const won = (n) => `${n}만원`

function useScale(ref, w) {
  const [s, setS] = useState(0.5)
  useEffect(() => {
    const el = ref.current; if (!el) return
    const ro = new ResizeObserver(() => setS(el.clientWidth / w)); ro.observe(el)
    return () => ro.disconnect()
  }, [ref, w])
  return s
}

function Frame({ src, w, h, kind, onFrame }) {
  const box = useRef(null)
  const s = useScale(box, w)
  return <div ref={box} className={`dm-frame ${kind}`} style={{ height: h * s }}>
    <iframe title={kind === 'tv' ? '빔 화면' : '참가자 폰'} src={src} width={w} height={h} style={{ transform: `scale(${s})` }}
      onLoad={(e) => onFrame(e.currentTarget)} />
  </div>
}

export default function Demo() {
  const [data, setData] = useState(null)
  const [step, setStep] = useState(0)
  const [play, setPlay] = useState(true)
  const [mobileTab, setMobileTab] = useState('tv')
  const [sound, setSound] = useState(false)
  // 소리: 데모 안의 빔 화면이 이 페이지의 오디오로 효과음을 낸다(브라우저 정책상 한 번 눌러야 켜짐)
  function toggleSound() {
    try {
      window.__hqAudio ??= { ctx: new (window.AudioContext || window.webkitAudioContext)(), on: false }
      const a = window.__hqAudio
      if (a.ctx.state === 'suspended') a.ctx.resume()
      a.on = !sound; setSound(!sound)
    } catch { /* 미지원 */ }
  }
  const frames = useRef(new Set())
  useEffect(() => { document.title = '송년회 진행 미리보기 · 퀴즈 한잔'; loadDemo().then(setData) }, [])
  const steps = data?.steps ?? []
  const cur = steps[step]
  const send = (i, f) => { try { f.contentWindow.postMessage({ demoStep: i }, location.origin) } catch { /* noop */ } }
  useEffect(() => { frames.current.forEach((f) => send(step, f)) }, [step])
  useEffect(() => {
    if (!play || !cur) return
    const t = setTimeout(() => setStep((i) => (i + 1 < steps.length ? i + 1 : (setPlay(false), i))), cur.dur)
    return () => clearTimeout(t)
  }, [play, step, cur]) // eslint-disable-line
  const base = `${location.pathname}${location.search}`
  const src = useMemo(() => ({ tv: `${base}#/screen?demo&step=0`, ph: `${base}#/?demo&step=0` }), [base])
  const onFrame = (f) => { frames.current.add(f); setTimeout(() => send(step, f), 50) }
  const chapterStart = (c) => steps.findIndex((s) => s.chapter === c)
  const go = (i) => setStep(Math.max(0, Math.min(steps.length - 1, i)))

  return <div className="demo">
    <header className="dm-hero">
      <span className="dm-kicker">퀴즈 한잔 · CA 공유용 데모</span>
      <h1>부서 송년회 진행, 한눈에 보기</h1>
      <p>{PEOPLE}명이 각자 폰으로 참여하는 실시간 퀴즈 → 1~5등 시상 → 랜덤 경품 추첨까지. 아래 화면은 실제 앱을 녹화해 그대로 재생한 거예요. 눌러도 실제 게임에는 영향이 없어요.</p>
      <div className="dm-stats">
        <span><b>12/9 (수)</b>송년 행사</span><span><b>{PEOPLE}명</b>폰으로 참여</span><span><b>5명</b>퀴즈 시상</span><span><b>{nDraw}명</b>랜덤 추첨</span><span><b>{PEOPLE}명</b>참가상 전원</span>
      </div>
    </header>

    <section className="dm-flow" aria-label="진행 순서">
      {CHAPTERS.map((c, i) => {
        const Icon = c.icon, on = cur?.chapter === c.name
        return <button key={c.name} className={`dm-chap ${on ? 'on' : ''}`} onClick={() => { const k = chapterStart(c.name); if (k >= 0) { go(k); setPlay(true) } }}>
          <span className="dm-num">{i + 1}</span>
          <span className="dm-ct"><b><Icon size={16} />{c.name}</b>{c.time && <em>{c.time}</em>}<small>{c.desc}</small></span>
        </button>
      })}
    </section>

    <section className="dm-player">
      <div className="dm-tabs" role="tablist">
        <button role="tab" aria-selected={mobileTab === 'tv'} className={mobileTab === 'tv' ? 'on' : ''} onClick={() => setMobileTab('tv')}><Monitor size={16} />빔 화면</button>
        <button role="tab" aria-selected={mobileTab === 'ph'} className={mobileTab === 'ph' ? 'on' : ''} onClick={() => setMobileTab('ph')}><Smartphone size={16} />참가자 폰</button>
      </div>
      <div className={`dm-stage show-${mobileTab}`}>
        <figure className="dm-tv"><Frame src={src.tv} w={1280} h={720} kind="tv" onFrame={onFrame} /><figcaption><Monitor size={14} />빔 프로젝터</figcaption></figure>
        <figure className="dm-ph"><Frame src={src.ph} w={390} h={800} kind="ph" onFrame={onFrame} /><figcaption><Smartphone size={14} />참가자 폰 (나: 한잔해요)</figcaption></figure>
      </div>

      {cur && <div className="dm-caption">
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
      </div>}
      {!data && <p className="dm-loading">불러오는 중…</p>}
    </section>

    <section className="dm-cards">
      <div className="dm-card">
        <h2><Trophy size={20} />퀴즈 시상 <small>개인전 상위 5명</small></h2>
        <table className="dm-table">
          <tbody>{QUIZ.map((m, i) => <tr key={i}><td><b className="dm-rk">{i + 1}등</b></td><td className="num">{won(m)} × 1</td><td className="num">{won(m)}</td></tr>)}</tbody>
          <tfoot><tr><td>소계</td><td className="num">5명</td><td className="num">{won(sumQuiz)}</td></tr></tfoot>
        </table>
        <p className="dm-note">최종 순위 화면에서 선물을 먼저 보여 주고, 5등부터 1등까지 이름을 한 명씩 공개해요.</p>
      </div>
      <div className="dm-card">
        <h2><Gift size={20} />랜덤 추첨 <small>앱 추첨 · {nDraw}명</small></h2>
        <table className="dm-table">
          <tbody>{DRAW.map(([m, n], i) => <tr key={i}><td><b className="dm-rk">{i + 1}등</b></td><td className="num">{won(m)} × {n}</td><td className="num">{won(m * n)}</td></tr>)}</tbody>
          <tfoot><tr><td>소계</td><td className="num">{nDraw}명</td><td className="num">{won(sumDraw)}</td></tr></tfoot>
        </table>
        <ul className="dm-rules">
          <li>대상: <b>오늘 입장한 사람</b> 중 퀴즈 수상자(1~5등) 제외</li>
          <li>한 사람은 한 번만 당첨 (중복 없음)</li>
          <li>추첨 순서: 4등 → 3등 → 2등 → <b>1등(10만원)</b>, 큰 경품은 마지막에</li>
          <li>당첨자가 자리에 없으면 그 경품만 다시 뽑기</li>
        </ul>
      </div>
      <div className="dm-card">
        <h2><Sparkles size={20} />경품 총괄 <small>부가세 포함 · 품목은 예시</small></h2>
        <table className="dm-table">
          <tbody>
            <tr><td>참가상 (전원)</td><td className="num">1만원대 × {PEOPLE}</td><td className="num">{won(PEOPLE)}</td></tr>
            <tr><td>퀴즈 시상</td><td className="num">5명</td><td className="num">{won(sumQuiz)}</td></tr>
            <tr><td>랜덤 추첨</td><td className="num">{nDraw}명</td><td className="num">{won(sumDraw)}</td></tr>
          </tbody>
          <tfoot><tr><td>총액</td><td /><td className="num">{won(PEOPLE + sumQuiz + sumDraw)}</td></tr></tfoot>
        </table>
        <p className="dm-note">선물 한도 {won(LIMIT)} · 남는 금액 {won(LIMIT - PEOPLE - sumQuiz - sumDraw)}. 품목은 재고에 따라 바뀔 수 있어요.</p>
      </div>
      <div className="dm-card">
        <h2><Target size={20} />준비물 · 진행 팁</h2>
        <ul className="dm-rules">
          <li>빔 프로젝터(노트북) 1대 + 진행자 폰 1대면 끝</li>
          <li>참가자는 앱 설치·로그인 없이 QR → 닉네임</li>
          <li>진행은 버튼 하나(다음)로. 정답 → TOP 5 → 누적 순위가 자동으로 이어져요</li>
          <li>지식 차이가 덜 나게 다수결·눈치·두뇌 문제를 섞었어요</li>
          <li>행사가 끝나면 참가자 기록을 한 번에 지워요</li>
        </ul>
      </div>
    </section>
    <footer className="dm-foot">퀴즈 한잔 · 이 페이지는 녹화된 데모예요. 실제 진행 링크는 행사 당일 따로 공유해요.</footer>
  </div>
}
