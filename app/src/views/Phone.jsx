import { useEffect, useRef, useState } from 'react'
import {
  Users, X as CloseIcon,
  AlertCircle, ArrowDown, ArrowUp, Beer, Check, Clock, Crown, Dices, Flame, Gift, LogIn, Medal,
  MessageCircle, Minus, Volume2, VolumeX, Sparkles, Trophy, UserRound, Vote, Zap,
} from 'lucide-react'
import { rk, rpc } from '../lib/supabase'
import { useRoom } from '../lib/room'
import { useCountdown, useSignal, useView } from '../lib/useView'
import { RankSwap } from '../lib/rankswap'
import PrizeStage, { AwardStage } from './Prize'
import { BetTag, BonusTags } from '../lib/bettag'
import { startAutoFit } from '../lib/fit'
import { slideOn, ScheduleSlide } from '../lib/slides'
import { errText, fmt, options, randomNick, trap, REACT_EMOJI, revealOf, isCorrect, scrollToTop, numLabel, isNear, useRevealStep, useRankMotion, CountUp, revealScenes, scenesMs, cornerInfo, teamRank, rateOf, rateAvg, teamOf, qTeam, isAward, isTeamAward, multTag } from '../lib/ui'
import { serverNow } from '../lib/clock'
import { DEMO } from '../lib/demo'
import { fx, unlockAudio, setSfxOn, useSfxOn, sfxOn as sfxOnNow } from '../lib/fx'
import { CaptionPhone, CaptionResultPhone } from './Caption'

const KEY = rk('hq-player')

// 게임 중 화면이 꺼지지 않게(지원하는 브라우저만). 다른 앱에 다녀오면 다시 요청한다.
export function useWakeLock() {
  useEffect(() => {
    let lock = null
    const req = async () => { try { if (document.visibilityState === 'visible') lock = await navigator.wakeLock?.request('screen') } catch { /* 미지원 */ } }
    req(); document.addEventListener('visibilitychange', req)
    return () => { document.removeEventListener('visibilitychange', req); try { lock?.release() } catch { /* noop */ } }
  }, [])
}
const load = () => { if (DEMO) return 'demo'; try { return localStorage.getItem(KEY) } catch { return null } }
const store = (v) => { if (DEMO) return; try { v ? localStorage.setItem(KEY, v) : localStorage.removeItem(KEY) } catch { /* 사생활 모드 */ } }

// 스크린 없이 폰만으로 진행한다: 문제·제출 현황·응답 분포·순위·시상·추첨이 전부 여기 나온다.
export default function Phone() {
  const [pid, setPid] = useState(load)
  const { view, error, refetch } = useView(pid, 2000)
  useSongPrefetch(view)
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState(null)
  const [kicked, setKicked] = useState(false)
  const [roster, setRoster] = useState(false)

  // 진행자가 새 게임을 시작해 내 기록이 사라졌으면 입장부터 다시
  useEffect(() => { if (view && pid && view._for === pid && !view.me) { store(null); setPid(null); setKicked(true) } }, [view, pid])
  useEffect(() => { setMsg(null); scrollToTop() }, [view?.phase, view?.qi])
  useWakeLock()
  useEffect(() => startAutoFit(), [])
  useEffect(() => {
    const f = () => unlockAudio()
    addEventListener('pointerdown', f); return () => removeEventListener('pointerdown', f)
  }, [])

  async function act(fn) {
    if (busy) return
    setBusy(true); setMsg(null)
    try { await fn(); await refetch() } catch (e) { setMsg(errText(e.message)) } finally { setBusy(false) }
  }

  if (!view) return (
    <div className="phone"><div className="center"><div className="big-icon"><Beer size={38} /></div>
      <p className="title">한잔 퀴즈</p><p className="lead">{error ? '연결 중이에요…' : '불러오는 중…'}</p></div></div>
  )

  if (!pid) return <Join view={view} act={act} busy={busy} onJoined={(id) => { setKicked(false); store(id); setPid(id) }}
    msg={msg || (kicked ? '새 게임이 시작됐어요. 닉네임을 입력하고 다시 들어와 주세요' : null)} />

  const me = view.me
  if (!me) return <Waiting icon={<Beer size={38} />} title="입장하는 중…" text="잠시만요" />

  // 닉네임 바꾸기: 점수·답은 그대로, 이름만(팀 번호 빠뜨렸을 때). 문제 푸는 중엔 서버가 막는다
  const rename = () => {
    const v = window.prompt('바꿀 닉네임을 적어 주세요\n팀 번호부터! 예) 2팀 나영', me.name)
    if (v == null || !v.trim() || v.trim() === me.name) return
    act(() => rpc('hq_rename', { p_player: me.id, p_name: v }))
  }
  const body = {
    lobby: <Lobby view={view} me={me} busy={busy} rename={rename} />,
    bet: <Bet me={me} act={act} busy={busy} />,
    q: <Question view={view} me={me} act={act} busy={busy} />,
    answer: <Result view={view} me={me} />,
    final: <Final view={view} me={me} />,
    draw: <Draw view={view} />,
    end: <End view={view} me={me} />,
    prize: <PrizeStage view={view} phone />,
  }[view.phase]
  // 시간 장표가 떠 있으면(문제 푸는 중 말고) 폰에도 오늘의 시간표
  const showSlide = slideOn(view) && view.phase !== 'q'

  return (
    <div className="phone">
      {error && <NetBanner />}
      <div className="statusbar">
        <button type="button" className="me-chip" onClick={rename} disabled={busy} aria-label={`닉네임 바꾸기 (지금 ${me.name})`}><UserRound size={20} color="var(--mute)" /><span>{me.name}</span><small className="me-edit" aria-hidden="true">✏️</small>
          {me.streak >= 2 && <span className="streak"><Flame size={15} />{me.streak}</span>}</button>
        <MuteFab />
        <button className="score-chip num" onClick={() => setRoster(true)} aria-label="참가자 명단과 순위 보기">{fmt(me.score)}<small>점 · {me.rank}위 · <Users size={13} style={{ verticalAlign: -2 }} />{view.players}</small></button>
      </div>
      {roster && <RosterSheet view={view} pid={pid} onClose={() => setRoster(false)} />}
      {showSlide ? <ScheduleSlide view={view} phone /> : body}
      {msg && <div className="err" role="alert"><AlertCircle size={20} />{msg}</div>}
      <SoundTest />
    </div>
  )
}

// 음소거: 효과음과 노래를 한 번에 끄고 켠다
function MuteFab() {
  const on = useSfxOn()
  return <button className={`mute-fab ${on ? '' : 'off'}`} aria-label={on ? '소리 끄기' : '소리 켜기'} onClick={() => { unlockAudio(); setSfxOn(!on); if (!on) setTimeout(() => fx.ding(), 50) }}>{on ? <Volume2 size={20} /> : <VolumeX size={20} />}</button>
}

// 소리 테스트: 진행자가 대기 화면에서 누르면 이 폰에서도 노래 앞부분 6초가 나온다
function SoundTest() {
  const [msg, setMsg] = useState(null)
  const on = useSfxOn()
  const onRef = useRef(on); onRef.current = on
  useSignal(async (kind, p) => {
    if (kind !== 'sound_test') return
    unlockAudio()
    const c = window.__hqAudio?.ctx
    if (!c || c.state !== 'running') { setMsg('화면을 한 번 눌러 주시면 소리가 나요'); setTimeout(() => setMsg(null), 5000); return }
    if (!onRef.current) { setMsg('🔇 음소거 중이에요 · 오른쪽 아래 버튼으로 켜 주세요'); setTimeout(() => setMsg(null), 5000); return }
    try {
      const d = await rpc('hq_song', { p_idx: p.idx })
      if (!d) { fx.fanfare(); setMsg('🔊 효과음 테스트 · 노래는 빔에서 나와요'); setTimeout(() => setMsg(null), 4000); return }
      const raw = Uint8Array.from(atob(String(d).split(',')[1]), (ch) => ch.charCodeAt(0)).buffer
      const buf = await new Promise((ok, no) => c.decodeAudioData(raw, ok, no))
      const s = c.createBufferSource(), g = c.createGain()
      s.buffer = buf; g.gain.setValueAtTime(1, c.currentTime); g.gain.setValueAtTime(1, c.currentTime + 5.5); g.gain.linearRampToValueAtTime(0, c.currentTime + 6)
      s.connect(g).connect(c.destination); s.start(0, 0); s.stop(c.currentTime + 6.1)
      setMsg('🔊 소리 테스트 중이에요 · 노래가 들리나요?'); setTimeout(() => setMsg(null), 6000)
    } catch { setMsg('노래를 못 불러왔어요'); setTimeout(() => setMsg(null), 4000) }
  })
  return msg ? <div className="sound-test-toast" onClick={() => unlockAudio()}>{msg}</div> : null
}

function Waiting({ icon, title, text, children }) {
  return <div className="center" style={{ flex: 1, alignContent: 'center' }}>
    <div className="big-icon">{icon}</div><p className="title">{title}</p>{text && <p className="lead">{text}</p>}{children}
  </div>
}

function Join({ view, act, msg, busy, onJoined }) {
  const room = useRoom()
  const [name, setName] = useState('')
  const ref = useRef(null)
  const joinId = useRef(crypto.randomUUID())
  const [taken, setTaken] = useState(null)      // 이미 있는 닉네임 → '내 닉네임이에요, 이어서 하기'
  const live = { lobby: '곧 시작해요', bet: '마지막 베팅 중', q: `${view.qi + 1}번 문제 푸는 중`, answer: `${view.qi + 1}번 정답 공개 중`, final: '퀴즈 시상 중', draw: '행운상 추첨 중', prize: '경품 추첨 중', end: '게임이 끝났어요' }[view.phase]

  function submit(e) {
    e.preventDefault()
    unlockAudio()
    act(async () => {
      // 한글 조합 중에 눌러도 비지 않게 입력창 값을 직접 읽는다
      const n = (ref.current?.value ?? name).trim()
      if (!n) { ref.current?.focus(); throw new Error('BAD_NAME') }
      try {
        const r = await rpc('hq_join', { p_name: n, p_id: joinId.current })
        onJoined(r.id)
      } catch (err) {
        if (err.message?.includes('NAME_TAKEN')) { ref.current?.select() }   // 같은 닉네임은 받지 않는다(남의 기록에 들어가지 않게)
        throw err
      }
    })
  }
  function resume() {
    act(async () => { const r = await rpc('hq_resume', { p_name: taken }); onJoined(r.id) })
  }

  return (
    <form className="phone" onSubmit={submit}>
      <div className="live" style={{ paddingTop: 6 }}><i className="dot" /><span>지금 <b>{live}</b> · <b className="num">{view.players}</b>명 참여 중</span></div>
      <div style={{ display: 'grid', gap: 10, marginTop: 24 }}>
        <div className="big-icon"><Beer size={38} /></div>
        <h1 className="title">한잔 퀴즈</h1>
        {room && <p className="room-name">{room.name}</p>}
        <p className="lead">닉네임 하나면 바로 참여해요. 오늘은 개인전! TOP {view.awards?.length || 5} 안에 들면 상품이 있어요.</p>
      </div>
      <label style={{ display: 'grid', gap: 8, marginTop: 8 }}>
        <span style={{ fontWeight: 700 }}>내 닉네임</span>
        <div className="field">
          <input ref={ref} autoFocus maxLength={12} autoComplete="off" enterKeyHint="go"
            placeholder="예: 소맥 비율 연구소장" value={name} onChange={(e) => setName(e.target.value)} />
          <button type="button" className="icon-btn" aria-label="닉네임 추천" onClick={() => { setName((v) => randomNick(v)); ref.current?.focus() }}><Dices size={28} /></button>
        </div>
        <span className="lead" style={{ fontSize: 15 }}>고민되면 주사위를 눌러 보세요</span>
      </label>
      {view.phase !== 'lobby' && view.phase !== 'end' && <div className="panel late">
        <Clock size={20} /><span>게임이 이미 시작됐어요. 지금 들어오면 <b>{(() => { const n = (view.phase === 'q' ? view.qi : view.qi + 1) - (view.practice_n ?? 0); return n < 0 ? '연습 문제' : `Q${n + 1}` })()}부터</b> 참여해요. 점수는 0점에서 시작하지만, 남은 문제로 충분히 따라잡을 수 있어요!</span>
      </div>}
      {taken && <div className="panel resume">
        <p><b>'{taken}'</b> 닉네임은 이미 들어와 있어요.</p>
        <p className="lead">잠깐 나갔다 왔거나 다른 브라우저로 열었다면, 내 기록 그대로 이어서 할 수 있어요.</p>
        <button type="button" className="primary" disabled={busy} onClick={resume}><LogIn size={22} />내 닉네임이에요 · 이어서 하기</button>
        <button type="button" className="ghost" onClick={() => { setTaken(null); setName(''); ref.current?.focus() }}>다른 닉네임 쓸게요</button>
      </div>}
      {msg && <div className="err" role="alert"><AlertCircle size={20} />{msg}</div>}
      {!taken && <button className="primary" style={{ marginTop: 'auto' }} disabled={busy}><LogIn size={24} />{busy ? '들어가는 중…' : '입장하기'}</button>}
    </form>
  )
}

// 대기 화면: 규칙을 미리 알려 준다(진행자가 말로 설명하지 않아도 되게)
// 명단: 작은 방은 view 에 들어 있고, 큰 방은 열 때만 서버에서 받는다
function useRoster(view, want, pid) {
  const [list, setList] = useState(null)
  useEffect(() => {
    if (!want || view?.roster) return
    let dead = false
    rpc('hq_roster', { p_player: pid ?? null }).then((r) => { if (!dead) setList(r ?? []) }).catch(() => {})
    return () => { dead = true }
  }, [want, view?.roster, view?.phase, view?.qi, view?.players, pid])
  return view?.roster ?? list ?? []
}

function Lobby({ view, me, busy, rename }) {
  // 한 화면에 다 들어오게: 안내를 탭으로 나눠 하나씩 보여 준다
  const [tab, setTab] = useState('how')
  const names = useRoster(view, tab === 'who', me?.id)
  return <>
    <div className="center" style={{ paddingBottom: 0, gap: 4 }}>
      <p className="title">입장 완료!</p>
      <p className="lead" style={{ margin: 0 }}><b className="num" style={{ color: 'var(--fg)' }}>{view.players}명</b>이 함께하고 있어요. 곧 첫 문제가 열려요.</p>
    </div>
    <div className="step-tabs" style={{ marginTop: 0 }}>{[['how', '하는 법'], ['practice', '연습'], ['rules', '점수'], ['who', `참가자 ${view.players}`]].map(([k, l]) => (
      <button key={k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>{l}</button>))}</div>
    {tab === 'how' && <div className="panel howto">
      <ol>
        <li>문제가 뜨면 <b>보기 버튼 하나만 꾹</b> 누르세요</li>
        <li>정답은 <b>내 폰</b>에 바로 떠요 (초록색이 정답)</li>
        <li>빨리 맞힐수록 높은 점수 획득 · 한 번 누르면 못 바꿔요</li>
      </ol>
    </div>}
    {tab === 'practice' && <div className="panel howto"><Practice /></div>}
    {tab === 'rules' && <div className="panel rules">
      <div><Zap size={20} /><span><b>빨리 맞힐수록</b> 최대 1,000점</span></div>
      <div><Flame size={20} /><span><b>3연속 정답</b>부터 맞힐 때마다 +200</span></div>
      <div><Sparkles size={20} /><span>중간에 <b>점수 2배 문제</b>가 나와요</span></div>
      <div><Trophy size={20} /><span><b>TOP {view.awards?.length || 5}</b> 안에 들면 상품 + 나머지 중 <b>랜덤 경품</b> 추첨</span></div>
    </div>}
    {tab === 'who' && <div className="panel who">
      <div className="who-list">{names.slice(-24).map((p) => <span key={p.name} className={p.is_me ? 'me' : ''}>{p.name}</span>)}</div>
      {names.length > 24 && <small style={{ color: 'var(--mute)' }}>최근 들어온 24명만 보여요</small>}
    </div>}
    <button className="link" disabled={busy} onClick={rename}>✏️ 닉네임 바꾸기 (팀 번호 고치기)</button>
  </>
}

// 사진 연출(제한 시간 동안 점점 쉬워진다). 정답 공개 화면에서는 원본 그대로.
//   zoom 4배 확대 → 원래 크기 / blur 흐림 → 선명 / pixel 모자이크 → 선명 / silhouette 그림자 → 원본
export function QImage({ q, left, src: given }) {
  const [fetched, setSrc] = useState(null)
  const src = given ?? fetched
  const canvas = useRef(null)
  useEffect(() => {
    let dead = false
    setSrc(null)
    if (q.has_image && given === undefined) rpc('hq_image', { p_idx: q.idx }).then((d) => { if (!dead) setSrc(d) }).catch(() => {})
    return () => { dead = true }
  }, [q.idx, q.has_image])
  const t = left == null ? 0 : Math.max(0, Math.min(1, left / q.limit_sec))  // 1 → 0
  const rv = revealOf(q)
  const pixel = rv.mode === 'pixel' && t > 0
  // 모자이크: 작은 캔버스에 그린 뒤 부드럽게 하지 않고 키운다. 칸 크기 48px → 1px
  useEffect(() => {
    if (!pixel || !src || !canvas.current) return
    const img = new Image()
    img.onload = () => {
      const c = canvas.current; if (!c) return
      const w = img.width, h = img.height, block = Math.max(1, Math.round(72 * t * t))
      c.width = w; c.height = h
      const sw = Math.max(1, Math.round(w / block)), sh = Math.max(1, Math.round(h / block))
      const tmp = document.createElement('canvas'); tmp.width = sw; tmp.height = sh
      tmp.getContext('2d').drawImage(img, 0, 0, sw, sh)
      const ctx = c.getContext('2d'); ctx.imageSmoothingEnabled = false
      ctx.drawImage(tmp, 0, 0, sw, sh, 0, 0, w, h)
    }
    img.src = src
  }, [pixel, src, Math.round(t * 40)]) // eslint-disable-line
  if (!q.has_image) return null
  if (!src) return <div className="qimg"><span className="lead">사진 불러오는 중…</span></div>
  if (pixel) return <div className="qimg"><canvas ref={canvas} data-zoom="1" aria-label="모자이크 문제 사진" /><span className="img-hint">누르면 크게</span></div>
  // 확대: 8배에서 시작해 진행자가 고른 부위(귀·눈 등)만 보이다가, 시간이 갈수록 천천히 전체가 드러난다
  const style = rv.mode === 'zoom' ? { transform: `scale(${1 + 7 * Math.pow(t, 1.4)})`, transformOrigin: `${rv.x * 100}% ${rv.y * 100}%` }
    // 흐림: 처음엔 많이 흐리다가 빠르게 걷히고, 남은 시간 25% 지점에서 완전히 선명해진다
    : rv.mode === 'blur' ? { filter: `blur(${(26 * Math.pow(Math.max(0, (t - 0.25) / 0.75), 1.8)).toFixed(1)}px)` }
    // 그림자: 흑백 고대비로 윤곽만 보이다가(처음 60%), 남은 시간 동안 원래 색으로 돌아온다
    : rv.mode === 'silhouette' && t > 0 ? (() => { const k = t > 0.4 ? 1 : t / 0.4
        return { filter: `grayscale(${k}) contrast(${1 + 11 * k}) brightness(${1 - 0.35 * k})` } })() : undefined
  // 효과 없는 사진은 누르면 전체 화면으로 크게(대화 캡처처럼 글자가 작은 사진용). 다시 누르면 닫힘
  return <div className="qimg"><img src={src} alt="문제 사진" style={style} data-zoom="1" />
    <span className="img-hint">누르면 크게</span></div>
}

// 노래 문제: 진행자가 올린 음원(약 20초)을 각자 폰에서 바로 튼다.
// 모든 폰이 서버 시각 기준으로 문제가 열린 순간부터 같은 지점을 재생한다(늦게 받은 폰은 그만큼 건너뛰고 시작).
// 노래 조각 미리 받기: 정답 공개 중에 다음 문제가 노래면 0~4초 흩어서 받아 둔다(문제가 열리는 순간 100대가 몰리지 않게)
const songCache = new Map()   // idx → Promise<ArrayBuffer|null>
function loadSong(idx) {
  if (!songCache.has(idx)) {
    const p = rpc('hq_song', { p_idx: idx }).then((d) => d ? Uint8Array.from(atob(String(d).split(',')[1]), (ch) => ch.charCodeAt(0)).buffer : null)
      .catch(() => null)
    p.then((b) => { if (!b) songCache.delete(idx) })   // 실패하면 다음에 다시
    songCache.set(idx, p)
  }
  return songCache.get(idx)
}
export function useSongPrefetch(view) {
  useEffect(() => {
    if (view?.phase === 'lobby' || view?.phase === 'end') songCache.clear()   // 새 게임에 옛 노래가 남지 않게
    if (view?.phase !== 'answer' || !view.next_song) return
    const t = setTimeout(() => loadSong(view.qi + 1), Math.random() * 4000)
    return () => clearTimeout(t)
  }, [view?.phase, view?.qi, view?.next_song])
}

function PhoneSong({ view }) {
  const [st, setSt] = useState('load')          // load | play | tap | done | fail
  const [vol, setVol] = useState(true)
  const src = useRef(null), gain = useRef(null), buf = useRef(null)
  const ctx = () => { unlockAudio(); return window.__hqAudio?.ctx ?? null }
  function start() {
    const c = ctx(); if (!c || !buf.current) return setSt('fail')
    if (c.state !== 'running') { c.resume?.(); if (c.state !== 'running') return setSt('tap') }
    const off = (serverNow() - Date.parse(view.q_started_at)) / 1000
    if (off >= buf.current.duration - 0.3) return setSt('done')
    try { src.current?.stop() } catch { /* noop */ }
    const s = c.createBufferSource(), g = c.createGain()
    s.buffer = buf.current; g.gain.value = vol && sfxOnNow() ? 1 : 0
    s.connect(g).connect(c.destination); s.start(0, Math.max(0, off))
    s.onended = () => setSt((x) => (x === 'play' ? 'done' : x))
    src.current = s; gain.current = g; setSt('play')
  }
  useEffect(() => {
    let dead = false
    ;(async () => {
      try {
        const raw = await loadSong(view.qi)
        if (dead) return
        if (!raw) return setSt('fail')
        const c = ctx(); if (!c) return setSt('fail')
        buf.current = await new Promise((ok, no) => c.decodeAudioData(raw.slice(0), ok, no))
        if (!dead) { if (view.song_wait) setSt('wait'); else start() }
      } catch { if (!dead) setSt('fail') }
    })()
    return () => { dead = true; try { src.current?.stop() } catch { /* noop */ } }
  }, [view.qi]) // eslint-disable-line
  useEffect(() => { if (!view.song_wait && buf.current && (st === 'wait' || st === 'load')) start() }, [view.song_wait, view.q_started_at]) // eslint-disable-line
  const sfx = useSfxOn()
  useEffect(() => { if (gain.current) gain.current.gain.value = vol && sfx ? 1 : 0 }, [vol, sfx])
  if (view.song_wait && st !== 'tap') return null   // 기다리는 동안엔 아래 '곧 노래가 나와요' 안내 하나만
  if (st === 'tap') return <button className="music tap" onClick={start}><Volume2 size={20} />눌러서 노래 듣기</button>
  return <div className="music"><span className={`eq ${st === 'play' && vol ? '' : 'still'}`}><i /><i /><i /><i /></span>
    {st === 'wait' ? '노래 준비 완료! 곧 나와요' : st === 'load' ? '노래 불러오는 중…' : st === 'play' ? '노래가 나오고 있어요! 귀 기울여 주세요' : st === 'done' ? '노래 끝! 이제 골라 주세요' : '빔에서 나오는 노래를 잘 들어 보세요!'}
    {st === 'play' && <button className="music-mute" aria-label={vol ? '소리 끄기' : '소리 켜기'} onClick={() => setVol((v) => !v)}>{vol ? <Volume2 size={18} /> : <VolumeX size={18} />}</button>}
  </div>
}

function Question({ view, me, act, busy }) {
  const q = view.question
  const left = useCountdown(view.song_wait ? 'hold' : view.q_started_at, q.limit_sec)
  const late = String(q.q).startsWith('초성') ? Math.max(0, 5 - (q.limit_sec - left)) : 0
  const last = useRef(null)
  useEffect(() => { const s = Math.ceil(left); if (s <= 3 && s > 0 && s !== last.current && me.answer == null) fx.tick(); last.current = s }, [left, me.answer])

  const progress = <div className="sub-live num"><Check size={16} />{q.type === 'caption' && !q.cap_vote ? `제목 ${view.submitted}개` : `${view.submitted} / ${view.players}명 제출`}</div>
  if (q.type === 'caption') return <CaptionPhone view={view} me={me} act={act} busy={busy} left={left} top={<>
    <div className="qhead"><span className="round">{q.practice ? `연습 ${view.pno ?? q.idx + 1}/${view.practice_n}` : `Q${view.qno ?? q.idx + 1 - (view.practice_n ?? 0)}/${view.qn ?? view.total_q - (view.practice_n ?? 0)} · ${q.round}`}</span>{progress}</div>
    <div className={`timer ${left <= 5 ? 'hurry' : ''}`}><div className="bar"><i style={{ width: `${(left / q.limit_sec) * 100}%` }} /></div><b className="num">{Math.ceil(left)}</b></div>
    {q.x2 && <div className="badge-on"><Zap size={18} />점수 2배 문제! 1등은 {fmt(2000)}점</div>}</>} />
  if (isAward(q)) return <Waiting icon={<b style={{ fontSize: 40 }}>🥁</b>} title={isTeamAward(q) ? '퀴즈 대결 1등 팀은…' : q.q} text="두구두구… 빔 화면을 봐 주세요! 곧 결과가 공개돼요">{q.has_image && <div className="result-img" style={{ marginTop: 16 }}><QImage q={q} /></div>}</Waiting>
  if (me.answer != null) {
    const label = isNear(q) ? numLabel(q, me.answer) : options(q)[me.answer][0]
    return <Waiting icon={<Check size={40} />} title="제출 완료" text={`'${label}'(으)로 냈어요.${me.double_now ? ' 2배 카드 적용 중!' : ''}`}>{progress}</Waiting>
  }
  if (left <= 0) return <Waiting icon={<Clock size={38} />} title="시간 종료" text="정답 공개를 기다려 주세요">{progress}</Waiting>

  const ox = q.type === 'ox', poll = q.type === 'poll'
  const hide = me.hide ?? []
  return <>
    <div className="qhead">
      <span className="round">{q.x2 ? <Zap size={18} /> : q.is_bet ? <Flame size={18} /> : poll ? <Vote size={18} /> : null}{q.practice ? `연습 ${view.pno ?? q.idx + 1}/${view.practice_n}` : poll ? q.round : `Q${view.qno ?? q.idx + 1 - (view.practice_n ?? 0)}/${view.qn ?? view.total_q - (view.practice_n ?? 0)} · ${q.round}`}</span>
      {progress}
    </div>
    <div className={`timer ${left <= 5 ? 'hurry' : ''}`}>
      <div className="bar"><i style={{ width: `${(left / q.limit_sec) * 100}%` }} /></div>
      <b className="num">{Math.ceil(left)}</b>
    </div>
    {q.practice && <p className="practice-tag">연습 문제 · 점수 없음 · 방법만 익혀요</p>}
    <h1 className="title q-title">{q.q}</h1>
    {poll && <p className="lead" style={{ marginTop: -8 }}>{rateOf(q) ? '점수 하나를 골라 주세요. 퀴즈 점수와는 상관없어요.' : '정답 없는 투표예요. 점수엔 영향 없어요.'}</p>}
    {q.music && (view.song_phone ? <PhoneSong view={view} /> : !view.song_wait && <div className="music"><span className="eq"><i /><i /><i /><i /></span>빔에서 노래가 나와요. 잘 들어 보세요!</div>)}
    {q.type === 'survey' && <p className="rule-hint"><Vote size={16} />다수결! 가장 많은 사람이 고른 답이 정답이에요</p>}
    {q.type === 'minority' && <p className="rule-hint"><Vote size={16} />소수결! 가장 적은 사람이 고른 답이 정답이에요</p>}
    <div className="qimg-wrap"><QImage q={q} left={left} /></div>
    {q.x2 && <div className="badge-on"><Zap size={18} />점수 2배 문제! 맞히면 점수 두 배</div>}
    {(q.hints ?? []).length > 0 && <Hints q={q} left={left} />}
    {rateOf(q) && qTeam(q) && qTeam(q) === teamOf(me.name) ? <div className="late-box"><b>🙅</b><span>{qTeam(q)}은 우리 팀이라 채점할 수 없어요.<br />다른 분들 채점을 기다려 주세요</span></div> :
    q.type === 'stop' ? <StopWatch q={q} busy={busy} onSubmit={(v) => act(() => rpc('hq_answer', { p_player: me.id, p_choice: v }))} /> :
    q.type === 'num' || q.type === 'unique' ? <NumInput q={q} busy={busy} onSubmit={(v) => act(() => rpc('hq_answer', { p_player: me.id, p_choice: v }))} /> :
    (view.song_wait ? <div className="late-box"><b>🎵</b><span>곧 노래가 나와요!<br />귀 기울이고 기다려 주세요. 노래가 나오면 바로 고를 수 있어요</span></div> :
    late > 0 ? <div className="late-box"><b className="num">{Math.ceil(late)}</b><span>초성 퀴즈! 보기는 잠시 뒤에 나와요.<br />머릿속으로 먼저 떠올려 보세요 🤔</span></div> :
    <div className={`choices ${ox ? 'ox' : ''} ${!ox && options(q).every(([l]) => String(l).length <= 7) ? 'two' : ''}`}>
      {options(q).map(([label, k, bg, dark], i) => hide.includes(i) || isSelf(q, label, me)
        ? <div key={i} className="choice gone"><span className="k">{k}</span>{label}{isSelf(q, label, me) ? ' (나)' : ''}</div>
        : <button key={i} className={`choice ${dark ? 'dark' : ''}`} style={{ background: bg }} disabled={busy}
            onClick={() => act(() => rpc('hq_answer', { p_player: me.id, p_choice: i }))}>
            {ox ? label : <><span className="k">{k}</span>{label}</>}
          </button>)}
    </div>)}
  </>
}

// 사람 이름 투표(산타상 등)에서 내 이름 보기는 못 누르게: 닉네임('1팀 홍길동')에 보기 글자(2자 이상)가 들어 있으면 나
function isSelf(q, label, me) {
  if (q.type !== 'poll' || rateOf(q)) return false
  const nm = String(me?.name ?? '').replace(/^\s*\d{1,2}\s*팀\s*/, '').replace(/\s/g, '')
  const l = String(label).replace(/\s/g, '')
  return l.length >= 2 && nm.length >= 2 && nm.includes(l)
}

function RankDelta({ me }) {
  const d = me.prev_rank ? me.prev_rank - me.rank : 0
  if (d > 0) return <span className="up"><ArrowUp size={22} />{d}</span>
  if (d < 0) return <span className="down"><ArrowDown size={22} />{-d}</span>
  return <span style={{ color: 'var(--mute)' }}><Minus size={22} /></span>
}

function Dist({ view, me }) {
  const q = view.question, total = Math.max(1, (view.dist ?? []).reduce((a, b) => a + b, 0))
  return <div className="dist">
    {options(q).map(([label, k, bg], i) => {
      const n = view.dist?.[i] ?? 0, win = isCorrect(q, i)
      return <div key={i} className={`dist-row ${win ? 'win' : q.answer != null ? 'dim' : ''}`}>
        <div className="dist-label"><span>{win && <Check size={18} className="win-check" />}{q.type !== 'ox' && <b className="num">{k}</b>} {label}{win && <strong className="win-tag">{q.type === 'poll' ? '🏆 수상' : '정답'}</strong>}{me.answer === i && <em>내 선택</em>}</span><b className="num">{n}명</b></div>
        <div className="dist-bar"><i style={{ width: `${(n / total) * 100}%`, background: bg }} /></div>
      </div>
    })}
  </div>
}

// 누적 순위 TOP 5 (순위가 몇 계단 오르내렸는지 화살표로)
function Top5({ view, title = '누적 순위 TOP 5', motion = false }) {
  const [ph, setPh] = useState('before')
  if (motion) return <div className="panel top5">
    <h3><Crown size={18} />{title}</h3>
    <RankSwap rows={view.ranking} keyId={`${view.qi}`} rowH={46} gap={4} onPhase={setPh} render={(p, r) =>
      <div className={`mini-row ${p.is_me ? 'me' : ''}`}>
        <b className="num">{r.rank}</b><span className="nm"><em>{p.name}</em><BetTag pct={p.bet} />{r.phase === 'after' && <BonusTags b={p.bonus} compact />}{r.phase === 'after' && (r.d > 0 ? <em className="mv up">▲{r.d}</em> : r.d < 0 ? <em className="mv down">▼{-r.d}</em> : null)}</span>
        <small /><b className="num">{r.score}</b>
      </div>} />
  </div>
  return <div className="panel top5">
    <h3><Crown size={18} />{title}</h3>
    {view.ranking.slice(0, 5).map((p) => {
      const d = p.prev_rank ? p.prev_rank - p.rank : 0
      return <div key={p.name} className={`mini-row ${p.is_me ? 'me' : ''}`}>
        <b className="num">{p.rank}</b><span className="nm"><em>{p.name}</em><BetTag pct={p.bet} /><BonusTags b={p.bonus} compact />{d > 0 ? <em className="mv up">▲{d}</em> : d < 0 ? <em className="mv down">▼{-d}</em> : null}</span>
        <small className={`num ${p.gain < 0 ? 'neg' : ''}`}>{p.gain > 0 ? `+${fmt(p.gain)}` : p.gain < 0 ? fmt(p.gain) : ''}</small><b className="num">{fmt(p.score)}</b>
      </div>
    })}
  </div>
}

// 이번 문제 TOP 5: 이번 문제를 맞힌 사람 중 점수가 가장 높은(빨리 맞힌) 사람
function RoundTop({ view }) {
  const r = view.round_top ?? []
  if (!r.length) return <div className="panel top5 round-top"><h3><Zap size={18} />이번 문제 TOP 5</h3><p className="rt-few">이번 문제는 아무도 정답을 맞히지 못했어요!</p></div>
  return <div className="panel top5 round-top">
    <h3><Zap size={18} />이번 문제 TOP 5</h3>
    {r.map((p, i) => <div key={p.name} className={`mini-row ${p.is_me ? 'me' : ''}`}>
      <b className="num">{i + 1}</b><span className="nm"><em>{p.name}</em><BetTag pct={p.bet} /><BonusTags b={p.bonus} compact /></span><small /><b className="num">+{fmt(p.gain)}</b></div>)}
    {r.length < 5 && <p className="rt-few">이번 문제는 {r.length}명만 정답을 맞혔어요{r.length === 1 ? '. 혼자 맞힌 주인공!' : ''}</p>}
  </div>
}

function Result({ view, me }) {
  const q = view.question
  const poll = q.type === 'poll'
  const num = isNear(q)
  const none = me.answer == null, ok = !none && (num ? (me.bonus ?? {}).streak != null : isCorrect(q, me.answer))
  const played = useRef(null)
  useEffect(() => {
    if (poll || q.type === 'caption' || none || played.current === q.idx) return
    played.current = q.idx
    ok ? fx.correct() : fx.wrong()
  }, [q.idx]) // eslint-disable-line

  const b = me.bonus ?? {}
  const chips = [
    b.combo && [<Flame size={16} key="i" />, `${b.streak}연속 +${fmt(b.combo)}`],
    b.double && [<Zap size={16} key="i" />, `점수 2배 +${fmt(b.double)}`],
    b.underdog && [<ArrowUp size={16} key="i" />, `역전 보너스 +${fmt(b.underdog)}`],
    b.bet != null && [<Flame size={16} key="i" />, `베팅 ${b.bet > 0 ? '+' : ''}${fmt(b.bet)}`],
  ].filter(Boolean)

  // 정답 공개 뒤 3장면(스크롤 없이 한 화면씩): 정답 → 이번 문제 TOP 5 → 누적 순위
  const multi = !poll && !q.practice
  const scenes = revealScenes(view)
  const [stepN] = useRevealStep(`${q.idx}`, scenes.length, scenesMs(scenes), view.phase_at)
  const scene = scenes[Math.min(stepN, scenes.length - 1)]
  const step = scene === 'top' ? 1 : scene === 'total' ? 2 : scene === 'ans' ? 0 : 3
  useEffect(() => { scrollToTop() }, [scene])
  // 연습 마지막 문제 뒤: 본게임 시작 브릿지 / 절반 지점: 중간 순위 / 다음이 새 코너: 코너 소개
  if (scene === 'bridge') return <Bridge view={view} />
  if (scene === 'team') return <TeamNow view={view} me={me} />
  if (scene === 'mid') return <MidRank view={view} me={me} />
  if (scene === 'corner') return <Corner view={view} />
  if (scene === 'x2') return <X2Bridge />
  // 장면은 시간에 따라 자동으로 넘어간다(아래 탭 없음). 지금 몇 번째 장면인지만 점으로
  const tabs = multi && scenes.length > 1 && <div className="step-dots">{scenes.map((k, i) => <i key={k} className={stepN === i ? "on" : ""} />)}</div>
  if (scene === 'cap') return <><CaptionResultPhone view={view} me={me} />{tabs}</>
  if (multi && step === 1) return <>
    <RoundTop view={view} />
    <div className="stat-row"><div className="stat"><small>이번 문제 내 점수</small><b className="num">{me.gain > 0 ? '+' : ''}{fmt(me.gain)}</b></div>
      <div className="stat"><small>연속 정답</small><b className="num">{me.streak > 0 ? <><Flame size={22} color="var(--beer)" />{me.streak}</> : '-'}</b></div></div>
    {tabs}
  </>
  if (multi && step === 2) return <>
    <Top5 view={view} motion />
    <div className={`panel my-final ${me.rank <= 3 ? 'win' : ''}`}><small>내 누적 순위</small><b className="num">{view.players}명 중 {me.rank}위 <RankDelta me={me} /></b><span className="num">{fmt(me.score)}점</span></div>
    {tabs}
  </>
  if (q.secret) return <>
    <div className="verdict none"><h2>🤫 투표 완료!</h2><p className="verdict-sub">결과는 저녁 시상식에서 공개돼요</p></div>
    {tabs}
  </>
  if (isTeamAward(q)) { const teams = teamRank(view.roster ?? view.ranking); if (teams) return <TeamFinal teams={teams} me={me} /> }
  return <>
    {poll
      ? <div className="verdict none"><h2>{rateOf(q) ? `${qTeam(q) ?? ''} 평균 ${rateAvg(q, view.dist)?.avg.toFixed(1) ?? '-'}점` : '투표 결과'}</h2></div>
      : <div className={`verdict compact ${none ? 'none' : ok ? 'ok' : 'no'}`}>
          <h2>{none ? '시간 초과' : ok ? '정답!' : '아쉽다'}</h2>
          {q.answer != null && <div className="answer-pill"><Check size={20} /><span className="ap-label">{q.type === 'unique' ? '승리 숫자' : '정답'}</span> <b>{num ? numLabel(q, q.answer) : [q.answer, ...(q.alt ?? [])].map((i) => options(q)[i][0]).join(' · ')}</b></div>}
          {q.type === 'unique' && !none && <p className="verdict-sub">내 숫자: {me.answer}{ok ? ' · 혼자 고른 가장 작은 숫자!' : (view.near?.dup ?? []).some((d) => d.v === me.answer) ? ' · 다른 사람과 겹쳤어요' : ''}</p>}
          {num && q.type !== 'unique' && !none && <p className="verdict-sub">내 답: {numLabel(q, me.answer)} ({q.type === 'stop' ? `${(Math.abs(me.answer - q.answer) / 1000).toFixed(2)}초` : Math.abs(me.answer - q.answer).toLocaleString('ko-KR')} 차이){ok ? ' · 가장 가까웠어요!' : ''}</p>}
          {!num && !ok && !none && q.answer != null && <p className="verdict-sub">내 답: {options(q)[me.answer][0]}</p>}
          <div className="gain num">{me.gain > 0 ? '+' : ''}{fmt(me.gain)}</div>
          {chips.length > 0 && <div className="chips">{chips.map(([icon, t], i) => <span key={i}>{icon}{t}</span>)}</div>}
        </div>}
    {q.has_image && <div className="result-img"><QImage q={q} /></div>}
    {num ? <NearList view={view} q={q} /> : <Dist view={view} me={me} />}
    {!q.practice && (() => { const t = trap(q, view.dist); return t && <div className="trap"><AlertCircle size={18} />오늘의 함정: <b>'{t.label}'</b>에 {t.n}명이 속았어요</div> })()}
    {q.note && <div className="panel note"><MessageCircle size={22} color="var(--beer)" /><span>{q.note}</span></div>}
    {tabs}
  </>
}

// 정답 공개 때 리액션. 누를 때마다 서버에 1씩 쌓이고 모두의 폰·진행자 화면에 숫자가 오른다.
function Reactions({ view }) {
  const [mine, setMine] = useState({})
  const r = view.reactions ?? {}
  return <div className="reacts">
    {Object.entries(REACT_EMOJI).map(([k, e]) => (
      <button key={k} aria-label={`리액션 ${e}`} onClick={() => {
        try { navigator.vibrate?.(15) } catch { /* noop */ }
        setMine((m) => ({ ...m, [k]: (m[k] ?? 0) + 1 }))
        rpc('hq_react', { p_kind: k }, { retry: false }).catch(() => {})
      }}><span>{e}</span><b className="num">{Math.max(r[k] ?? 0, mine[k] ?? 0)}</b></button>
    ))}
  </div>
}

function Bet({ me, act, busy }) {
  const opts = [[0, '안 걸기', '점수 그대로'], [50, '반만 걸기', `${fmt(Math.round(me.score / 2))}점`], [100, '올인', `${fmt(me.score)}점 전부`]]
  return <>
    <div className="round"><Flame size={18} />마지막 베팅</div>
    <h1 className="title">내 점수, 얼마나 걸까요?</h1>
    <div className="panel bet-explain">
      <p><b>⚠️ 마지막 문제라 어려울 수 있어요!</b></p>
      <p>맞히면 <b>건 점수만큼 더</b>, 틀리면 <b>건 점수만큼 잃어요.</b> 문제 점수는 따로 받아요.</p>
      <p className="num">예) 지금 {fmt(me.score)}점에서 올인 → 맞히면 <b className="up">{fmt(me.score * 2)}점 + 문제 점수</b>, 틀리면 <b className="down">0점</b></p>
    </div>
    <p className="lead" style={{ fontSize: 15, margin: 0 }}>마감 전까지 바꿀 수 있어요. 안 고르면 '안 걸기'예요.</p>
    <div className="bet">
      {opts.map(([v, l, sub]) => (
        <button key={v} disabled={busy} className={`${me.bet === v ? 'on' : ''} ${v === 100 ? 'allin' : ''}`}
          onClick={() => act(() => rpc('hq_bet', { p_player: me.id, p_pct: v }))}>
          <span>{l}</span><small className="num">{me.bet === v ? '선택함' : sub}</small>
        </button>
      ))}
    </div>
  </>
}

function Final({ view, me }) {
  const teams = teamRank(view.roster ?? view.ranking)
  if (teams) return <TeamFinal teams={teams} me={me} />
  return view.awards?.length ? <AwardStage view={view} phone /> : <Podium view={view} me={me} />
}
function TeamFinal({ teams, me }) {
  useEffect(() => { const t = setTimeout(() => fx.fanfare(), 1500); return () => clearTimeout(t) }, [])
  const mine = teams.find((t) => String(me?.name ?? '').replace(/^\s*(\d{1,2})\s*팀.*$/, (_, n) => `${+n}팀`) === t.name)
  return <>
    <div className="round"><Trophy size={18} />팀 최종 순위</div>
    {mine && <div className={`panel my-final ${mine.rank === 1 ? 'win' : ''}`}>
      <small>우리 팀</small>
      <b className="num">{mine.name} · {teams.length}팀 중 {mine.rank}위</b>
      <span>{mine.rank === 1 ? '축하해요! 퀴즈 1등 팀이에요 🏆' : `${fmt(mine.score)}점 · 수고했어요!`}</span>
    </div>}
    <div className="panel" style={{ display: 'grid', gap: 8 }}>{teams.map((t) => <div key={t.name} style={{ display: 'flex', justifyContent: 'space-between', gap: 8 }}>
      <b>{t.rank}위 {t.name} <small style={{ opacity: 0.7, fontWeight: 500 }}>{t.members.join(' · ')}{multTag(t) && ` · ${multTag(t)}`}</small></b><span className="num">{fmt(t.score)}</span></div>)}</div>
  </>
}
function Podium({ view, me }) {
  const [a, b, c] = view.ranking
  const done = useRef(false)
  // 3등 → 2등 → 1등 순서로 하나씩 공개(빔·모든 폰 같은 타이밍: CSS 지연), 1등이 뜰 때 팡파르
  useEffect(() => { if (done.current) return; done.current = true; const t = setTimeout(() => fx.fanfare(), 3000); return () => clearTimeout(t) }, []) // eslint-disable-line
  const slot = (p, cls, place) => <div className={`pod ${cls} ${p?.is_me ? 'me' : ''}`}>
    {p ? <><Medal size={26} /><span className="pl num">{place}</span><span className="nm">{p.name}</span><span className="pt num">{fmt(p.score)}</span></> : null}
  </div>
  return <>
    <div className="round"><Trophy size={18} />최종 순위</div>
    <div className="podium-phone reveal">{slot(b, 'p2', 2)}{slot(a, 'p1', 1)}{slot(c, 'p3', 3)}</div>
    <div className={`panel my-final late-in ${me.rank <= 3 ? 'win' : ''}`}>
      <small>내 순위</small>
      <b className="num">{view.players}명 중 {me.rank}위</b>
      <span>{me.rank <= (view.awards?.length || 3) ? `축하해요! ${me.rank}등 상품의 주인공이에요` : '아직 랜덤 경품 추첨이 남았어요!'}</span>
    </div>
    {view.ranking.length > 3 && <Top5 title="4등부터" view={{ ...view, ranking: view.ranking.slice(3, 6) }} />}
  </>
}

// 서버가 뽑은 당첨자를 모든 폰에서 동시에 3초간 룰렛으로 돌린 뒤 공개
function Draw({ view }) {
  const [shown, setShown] = useState(null)
  const ws = view.winners ?? []
  useEffect(() => {
    if (!ws.length) { setShown(null); return }
    const names = view.spin?.length ? view.spin : ws.map((w) => w.name)
    const started = Date.parse(view.drawn_at)
    let k = 0
    const t = setInterval(() => {
      if (serverNow() - started > 3000) { setShown('done'); clearInterval(t); if (ws.some((w) => w.is_me)) fx.fanfare() }
      else setShown(names[k++ % names.length])
    }, 85)
    return () => clearInterval(t)
  }, [view.drawn_at]) // eslint-disable-line
  const done = shown === 'done'
  const mine = ws.some((w) => w.is_me)
  return <div className="center" style={{ flex: 1, alignContent: 'center' }}>
    <div className="big-icon"><Gift size={38} /></div>
    <p className="round" style={{ justifyContent: 'center' }}>행운상 추첨 · 4등 이하 대상</p>
    {!ws.length && <><div className="wheel-phone">두근두근</div><p className="lead">진행자가 곧 추첨을 시작해요</p></>}
    {ws.length > 0 && !done && <div className="wheel-phone">{shown}</div>}
    {ws.length > 0 && done && <>
      <div className="winners">{ws.map((w) => <span key={w.name} className={w.is_me ? 'me' : ''}>{w.name}</span>)}</div>
      <p className="title" style={{ fontSize: 24 }}>{mine ? '당첨! 끝나고 진행자에게 선물 받아 가세요' : `${ws.length}명 당첨, 축하합니다!`}</p>
    </>}
    {view.drawn > 0 && <p className="lead num">지금까지 행운상 {view.drawn}명</p>}
  </div>
}

// 마무리 장표: 감사 인사 + 수상자 + 내 기록. 이 화면을 캡처해 단톡방에 올리기 좋게.
function End({ view, me }) {
  const st = view.end_stats ?? {}
  const total = st.questions ?? 0
  const [tab, setTab] = useState('me')   // 한 화면에: 내 기록 / 오늘의 수상자를 탭으로
  return <>
    <div className="end-hero">
      <Beer size={34} />
      <h1>{view.end_msg}</h1>
      <p className="num">{view.players}명 참여 · {fmt(st.answers)}번 답했어요</p>
    </div>
    <div className="step-tabs" style={{ marginTop: 0 }}>{[['me', '내 기록'], ['awards', '오늘의 수상자']].map(([k, l]) => (
      <button key={k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>{l}</button>))}</div>
    {tab === 'awards' && <div className="panel end-awards">
      <h3><Trophy size={18} />오늘의 수상자</h3>
      {(view.ranking ?? []).slice(0, view.awards?.length || 3).map((p, i) => p && <div key={i} className={`award ${p.is_me ? 'me' : ''}`}><Medal size={20} /><b>{i + 1}등</b><span>{p.name}</span><em className="num">{fmt(p.score)}</em></div>)}
      {st.streak_king && st.streak_king.n >= 2 && <div className="award"><Flame size={20} /><b>연속 정답왕</b><span>{st.streak_king.name}</span><em className="num">{st.streak_king.n}연속</em></div>}
      {(view.lucky_all ?? []).length > 0 && <div className="award lucky"><Gift size={20} /><b>행운상</b><span>{view.lucky_all.join(', ')}</span></div>}
    </div>}
    {tab === 'me' && teamRank(view.roster ?? view.ranking) && (() => { const i = (view.roster ?? view.ranking ?? []).findIndex((p) => p.is_me); return i >= 0 && <div className="panel pick-me"><Gift size={22} /><span>참가 경품 고르는 순서 <b className="num">{i + 1}번째</b></span></div> })()}
    {tab === 'me' && <div className="panel end-me">
      <h3><UserRound size={18} />{me.name} 님의 기록</h3>
      <div className="stat-row">
        <div className="stat"><small>최종 순위</small><b className="num">{me.rank}위</b></div>
        <div className="stat"><small>점수</small><b className="num">{fmt(me.score)}</b></div>
        <div className="stat"><small>맞힌 문제</small><b className="num">{me.correct} / {total}</b></div>
        <div className="stat"><small>최고 연속</small><b className="num">{me.max_streak}연속</b></div>
      </div>
    </div>}
    <p className="lead" style={{ textAlign: 'center', fontSize: 15 }}>이 화면을 캡처해서 단톡방에 자랑해 보세요</p>
  </>
}


// 참가자 명단 + 순위(누구나 볼 수 있음). 내 자리를 강조한다.
function RosterSheet({ view, pid, onClose }) {
  const list = useRoster(view, true, pid)
  const started = list.some((p) => p.score > 0)
  return <div className="sheet-bg" onClick={onClose}>
    <div className="sheet" onClick={(e) => e.stopPropagation()} role="dialog" aria-label="참가자 명단">
      <div className="sheet-head"><b>{started ? '지금 순위' : '참가자 명단'} · <span className="num">{list.length}명</span></b>
        <button onClick={onClose} aria-label="닫기"><CloseIcon size={20} /></button></div>
      <div className="sheet-list">
        {list.map((p, i) => <div key={p.name} className={`roster-row ${p.is_me ? 'me' : ''}`}>
          <b className="num">{started ? p.rank : i + 1}</b><span>{p.name}{p.is_me && <em>나</em>}</span>{started && <small className="num">{fmt(p.score)}</small>}
        </div>)}
      </div>
    </div>
  </div>
}

// 대기 중 연습 한 문제(점수 없음, 서버에 안 보냄): 누르는 법과 정답 화면을 미리 익힌다
function Practice() {
  const [pick, setPick] = useState(null)
  const opts = [['O', 'var(--o)'], ['X', 'var(--x)']]
  return <div className="panel practice">
    <p style={{ margin: '0 0 10px', fontWeight: 800 }}>연습 문제 · 점수 없음</p>
    <p style={{ margin: '0 0 12px', fontSize: 20 }}>"오늘 퀴즈 이름은 한잔 퀴즈다"</p>
    {pick == null
      ? <div className="choices ox" style={{ marginTop: 0 }}>{opts.map(([l, c], i) => <button key={l} className="choice" style={{ background: c, minHeight: 90, fontSize: 44 }} onClick={() => { setPick(i); i === 0 ? fx.correct() : fx.wrong() }}>{l}</button>)}</div>
      : <div className={`verdict ${pick === 0 ? 'ok' : 'no'}`} style={{ padding: '18px 12px' }}>
          <h2 style={{ fontSize: 30 }}>{pick === 0 ? '정답! 이렇게 하면 돼요' : '아쉽다! 정답은 O'}</h2>
          <button className="link" style={{ color: 'inherit' }} onClick={() => setPick(null)}>다시 해 보기</button>
        </div>}
  </div>
}

// 숫자 맞히기 입력: 큰 숫자 칸 + 제출
function NumInput({ q, busy, onSubmit }) {
  const [v, setV] = useState('')
  const n = Number(v.replace(/[^0-9-]/g, ''))
  return <form className="num-input" onSubmit={(e) => { e.preventDefault(); if (v !== '' && Number.isFinite(n)) onSubmit(Math.round(n)) }}>
    <p className="rule-hint">{q.type === 'unique' ? '눈치 숫자! 1~100 중 하나. 아무도 안 겹친 숫자 중 가장 작은 숫자를 낸 사람이 승리' : '숫자 맞히기! 가장 가까운 사람이 정답, 가까울수록 점수가 높아요'}</p>
    <div className="num-row"><input inputMode="numeric" pattern="-?[0-9,]*" placeholder="숫자 입력" value={v} autoFocus
      onChange={(e) => setV(e.target.value.replace(/[^0-9,-]/g, ''))} /><span>{q.opts?.[0] ?? ''}</span></div>
    <button className="go big" disabled={busy || v === ''}>이 숫자로 제출</button>
  </form>
}

function NearList({ view, q }) {
  const nr = view.near
  if (!nr) return null
  return <div className="panel near">
    <b>{q.type === 'unique' ? '혼자 고른 숫자 (작은 순)' : '가장 가까운 사람'}</b>
    {nr.top.map((t, i) => <div key={i} className="near-row num"><span>{i + 1}</span><span>{t.name}</span><span>{numLabel(q, t.v)}</span></div>)}
    {q.type === 'unique' ? (nr.dup ?? []).length > 0 && <small className="num">겹쳐서 탈락: {nr.dup.map((d) => `${d.v}(${d.n}명)`).join(', ')}</small>
      : <small className="num">{nr.n}명 평균 {numLabel(q, nr.avg)}</small>}
  </div>
}

function Bridge({ view }) {
  useEffect(() => { fx.fanfare() }, [])
  return <div className="bridge">
    <div className="bridge-badge">연습 끝!</div>
    <h1>이제 진짜<br />시작합니다</h1>
    <p>지금부터 <b>점수가 들어가요</b>. 모두 0점에서 출발!</p>
    <div className="bridge-rules">
      <span><Zap size={18} />빨리 맞힐수록 최대 1,000점</span>
      <span><Flame size={18} />3연속 정답부터 +200</span>
      <span><Sparkles size={18} />중간에 점수 2배 문제가 나와요</span>
    </div>
    {view.next_corner && <p className="bridge-first">첫 코너 · <b>{cornerInfo(view.next_corner).emoji} {view.next_corner.round}</b></p>}
    <p className="lead num">{view.players}명 · 진행자가 첫 문제를 열면 바로 시작!</p>
  </div>
}

// 중간 순위: 내 순위·한 칸 위까지 몇 점·1등까지 몇 점, 남은 문제 수
function MidRank({ view, me }) {
  useEffect(() => { fx.pop() }, [])
  const lead = view.ranking?.[0]
  const toTop = lead ? lead.score - me.score : 0
  return <div className="bridge mid-phone">
    <div className="bridge-badge">중간 순위 발표</div>
    <h1>절반 왔어요!</h1>
    <div className={`panel my-final ${me.rank <= 3 ? 'win' : ''}`}><small>지금 내 순위</small><b className="num">{view.players}명 중 {me.rank}위</b><span className="num">{fmt(me.score)}점</span></div>
    <div className="bridge-rules">
      {me.rank === 1 ? <span><Flame size={18} />지금 1등! 끝까지 지켜 보세요</span>
        : <>{me.above != null && <span><ArrowUp size={18} />한 계단 위까지 {fmt(me.above)}점</span>}
            {lead && <span><Zap size={18} />1등 {lead.name}님까지 {fmt(toTop)}점</span>}</>}
      <span><Sparkles size={18} />남은 문제 {view.left_q}개 · {me.rank <= 3 ? '방심 금지!' : '충분히 뒤집혀요!'}</span>
    </div>
  </div>
}

// 다음 문제가 점수 2배 문제: 예고 화면
function X2Bridge() {
  useEffect(() => { fx.pop() }, [])
  return <div className="bridge x2-bridge">
    <div className="bridge-badge">NEXT</div>
    <div className="corner-emoji">⚡</div>
    <h1>다음 문제는<br />점수 2배!</h1>
    <p>맞히면 이번 문제 점수가 두 배! 난이도도 한 단계 올라가요</p>
    <p className="lead">역전 찬스! 집중하세요</p>
  </div>
}

// 코너 소개: 다음 문제부터 새 코너
function Corner({ view }) {
  const c = cornerInfo(view.next_corner)
  useEffect(() => { fx.tick() }, [])
  return <div className="bridge corner-phone">
    <div className="bridge-badge">NEXT 코너</div>
    <div className="corner-emoji">{c.emoji}</div>
    <h1>{c.round}</h1>
    <p>{c.desc}</p>
    <p className="lead num">{c.count} · 곧 시작!</p>
  </div>
}

// 연결이 끊겼을 때: 화면이 멈춘 게 아니라는 걸 알려 준다(자동으로 다시 붙으면 사라짐)
export function NetBanner() {
  const [show, setShow] = useState(false)
  useEffect(() => { const t = setTimeout(() => setShow(true), 2500); return () => clearTimeout(t) }, [])   // 순간 끊김엔 안 띄운다
  return show ? <div className="net-banner" role="status"><span className="spin" />연결이 불안정해요 · 다시 연결하는 중…</div> : null
}

// 스톱워치: 내 폰에서 '시작'이 뜬 순간부터 STOP 누를 때까지(네트워크와 무관). 숫자는 3초만 보이고 사라진다
export function StopWatch({ q, busy, onSubmit }) {
  const t0 = useRef(performance.now())
  const [ms, setMs] = useState(0)
  const [done, setDone] = useState(false)
  useEffect(() => { const t = setInterval(() => setMs(performance.now() - t0.current), 30); return () => clearInterval(t) }, [])
  const shown = ms < 3000
  return <div className="stopwatch">
    <p className="rule-hint">목표 {(q.answer ?? 10000) / 1000}초! 숫자는 3초 뒤 사라져요. 감으로 STOP!</p>
    <div className={`sw-time num ${shown ? '' : 'hidden'}`}>{shown ? (ms / 1000).toFixed(2) : '?.??'}<small>초</small></div>
    <button className="sw-stop" disabled={busy || done} onClick={() => { setDone(true); onSubmit(Math.round(performance.now() - t0.current)) }}>STOP</button>
  </div>
}

// 연상 퀴즈 힌트: 제한 시간 동안 하나씩 열린다(일찍 맞힐수록 고득점)
export function Hints({ q, left }) {
  const hs = q.hints ?? []
  const each = Math.max(2, (q.limit_sec - 4) / hs.length)
  const n = Math.min(hs.length, 1 + Math.floor((q.limit_sec - left) / each))
  return <div className="hints">{hs.map((h, i) => <span key={i} className={i < n ? 'on' : ''}>{i < n ? h : '?'}</span>)}</div>
}

// 팀 순위(코너 끝 마지막 장면): 우리 팀을 맨 위에 크게, 아래에 전체 팀 순위
function TeamNow({ view, me }) {
  const teams = teamRank(view.roster ?? view.ranking) ?? []
  const k = String(me?.name ?? '').match(/^\s*(\d{1,2})\s*팀/); const mt = k && teams.find((t) => t.name === `${+k[1]}팀`)
  return <div className="team-now">
    {mt && <div className={`panel tn-mine ${mt.rank === 1 ? 'win' : ''}`}><small>우리 팀</small><b className="num">{mt.name} · {teams.length}팀 중 {mt.rank}위</b><span className="num">{fmt(mt.score)}점{multTag(mt) && ` (${multTag(mt)})`}</span></div>}
    <div className="panel tn-list"><small>🏆 팀 순위</small>{teams.map((t) => <div key={t.name} className={t === mt ? 'mine' : ''}><b>{t.rank}위 {t.name}</b><span className="num">{fmt(t.score)}점{multTag(t) && ` ${multTag(t)}`}</span></div>)}</div>
  </div>
}
