import { useEffect, useRef, useState } from 'react'
import { SlideControl } from '../lib/slides'
import QRCode from 'qrcode'
import { Volume2, ChevronLeft, ChevronRight, Dices, Copy, ListOrdered, Mic, Eye, Lock, RotateCcw, Save, SlidersHorizontal, Users, QrCode, Undo2, KeyRound, PencilLine, AlertTriangle, Shuffle, ClipboardCheck, PlayCircle, Square, CheckCircle2, Smartphone, RotateCw, Radio, ListChecks, Settings, SkipForward, XCircle, Music, Plus, Library, MoreHorizontal, CheckCheck, EyeOff, Share2, Download, Dumbbell, Trash2, Trophy, Gift, Scale, Swords, UsersRound, Check, Coins, ImagePlus, Search, X as Close } from 'lucide-react'
import QuestionEditor from './QuestionEditor'
import { CaptionMod } from './Caption'
import { QImage, useWakeLock, NetBanner, Hints, StopWatch } from './Phone'
import { makeClip } from '../lib/audioclip'
import { makeXlsx } from '../lib/xlsx'
import { useGiftImg, shrinkGift } from '../lib/gift'
import HostScript, { cornerLines, sceneAdlib } from './HostScript'
import { ask, ConfirmHost } from '../lib/confirm'
import YTPlayer, { withStart } from '../lib/ytplayer'
import { rk, rpc } from '../lib/supabase'
import { bump, signal, useCountdown, useView } from '../lib/useView'
import { serverNow } from '../lib/clock'
import { awardNameMs, prizeEndMs } from './Prize'
import { errText, fmt, options, trap, REACT_EMOJI, parseYouTube, isCorrect, scrollToTop, numLabel, isNear, revealScenes, scenesTotalSec, isTeamAward, teamRank, rateOf, rateAvg, qTeam } from '../lib/ui'

const savePin = (p) => { try { localStorage.setItem(rk('hq-pin'), p) } catch { /* noop */ } }

// 진행자 노트북용. 권한은 서버(hq_admin)가 PIN으로 매번 검증한다. URL이 새도 조작 불가.
export default function Admin() {
  const [pin, setPin] = useState(() => { try { return localStorage.getItem(rk('hq-pin')) ?? sessionStorage.getItem(rk('hq-pin')) ?? '' } catch { return '' } })
  const [ok, setOk] = useState(false)
  const [msg, setMsg] = useState(null)
  const [busy, setBusy] = useState(false)
  const [retry, setRetry] = useState(null)
  const [accept, setAccept] = useState(false)
  const [addSig, setAddSig] = useState(0)
  // 나도 참여 모드: 진행자 화면에서 정답·다음 문제·문제 목록을 가린다(진행자도 다른 폰으로 같이 풀 수 있게)
  const [blind, setBlindState] = useState(() => { try { return localStorage.getItem('hq-blind') === '1' } catch { return false } })
  const setBlind = (b) => { setBlindState(b); try { localStorage.setItem('hq-blind', b ? '1' : '0') } catch { /* noop */ } }
  const { view, refetch, error: netErr } = useView(null, 2000)
  useWakeLock()
  const [qr, setQr] = useState(false)
  const [editorKey, setEditorKey] = useState(0)
  const [preview, setPreview] = useState(null)
  const [qSheet, setQSheet] = useState(null)
  const [tab, setTabState] = useState(() => { try { return sessionStorage.getItem('hq-tab') ?? 'live' } catch { return 'live' } })
  useEffect(() => { if (tab === 'live') scrollToTop() }, [view?.phase, view?.qi]) // eslint-disable-line
  const setTab = (t) => { setTabState(t); try { sessionStorage.setItem('hq-tab', t) } catch { /* noop */ } window.scrollTo(0, 0) }
  const [questions, setQuestions] = useState([])
  const refreshQuestions = () => admin('questions_get').then((r) => setQuestions(r)).catch(() => {})
  const [images, setImages] = useState([])
  const refreshImages = () => admin('images_list').then(setImages).catch(() => {})
  const [audios, setAudios] = useState([])
  const refreshAudios = () => admin('audio_list').then(setAudios).catch(() => {})
  // 노래 음원 붙이기: 내 폰의 음원 파일에서 start 초부터 20초만 잘라 올린다(진행자만 꺼낼 수 있음)
  async function onAudio(idx, file, start) {
    try {
      if (!file) { await admin('audio', { idx }); setMsg(`${idx + 1}번 음원을 뺐어요`) }
      else {
        setMsg('음원 자르는 중… (몇 초 걸려요)')
        const clip = await makeClip(file, start)
        await admin('audio', { idx, data: clip.data })
        setMsg(`${idx + 1}번에 음원 ${clip.seconds}초를 붙였어요`)
      }
      refreshAudios(); refreshQuestions()
    } catch (e) { if (!String(e?.message).match(/[A-Z_]{4,}/)) setMsg('이 파일은 읽을 수 없어요. mp3·m4a 같은 음악 파일을 골라 주세요') }
  }
  useEffect(() => { if (ok) { refreshImages(); refreshQuestions(); refreshAudios() } }, [ok]) // eslint-disable-line

  // 문제 사진: 고른 사진을 긴 변 900px JPEG 로 줄여 DB 에 넣는다(별도 저장소 설정 불필요). file 이 없으면 삭제.
  async function onImage(idx, file) {
    try {
      if (!file) { await admin('image', { idx }); setMsg(`${idx + 1}번 사진을 뺐어요`) }
      else {
        const bmp = await createImageBitmap(file)
        const k = Math.min(1, 900 / Math.max(bmp.width, bmp.height))
        const c = document.createElement('canvas')
        c.width = Math.round(bmp.width * k); c.height = Math.round(bmp.height * k)
        c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height)
        await admin('image', { idx, data: c.toDataURL('image/jpeg', 0.78) })
        setMsg(`${idx + 1}번 문제에 사진을 붙였어요`)
      }
      refreshImages(); refreshQuestions()
    } catch { /* admin() 이 메시지를 띄운다 */ }
  }

  async function admin(action, arg = {}) {
    setBusy(true); setMsg(null); setRetry(null)
    try { const r = await rpc('hq_admin', { p_pin: pin, p_action: action, p_arg: arg }); bump(); await refetch(); return r }
    catch (e) {
      console.error('[hq_admin]', action, e.message)
      const known = /^[A-Z_]{4,}$/.test(String(e.message).trim()) && errText(e.message) !== '처리 중 문제가 생겼어요'
      setMsg(errText(e.message)); setRetry(known ? null : () => () => admin(action, arg).catch(() => {}))
      throw e
    } finally { setBusy(false) }
  }
  const run = (action, arg) => admin(action, arg).catch(() => {})

  if (!ok) return <div className="admin" style={{ gridTemplateColumns: '1fr', maxWidth: 440 }}>
    <form className="panel" onSubmit={(e) => { e.preventDefault(); admin('check').then(() => { savePin(pin); setOk(true) }).catch(() => {}) }}>
      <h2><Lock size={20} />진행자 로그인</h2>
      <input type="password" inputMode="numeric" autoFocus placeholder="PIN" value={pin} onChange={(e) => setPin(e.target.value)} />
      <button className="go" disabled={busy}>들어가기<ChevronRight size={20} /></button>
      {msg && <div className="err" style={{ marginTop: 12 }}>{msg}</div>}
    </form>
  </div>

  if (!view) return <div className="admin">불러오는 중…</div>
  const last = view.qi + 1 >= view.total_q
  const next = {
    lobby: view.next_is_bet ? '베팅 열기' : view.practice_n && (questions[0]?.practice ?? true) ? '연습 문제 열기' : '첫 문제 열기',
    answer: last ? '최종 순위 공개' : view.practice_done ? '본게임 시작! 첫 문제 열기' : view.next_corner ? `'${view.next_corner.round}' 코너 첫 문제 열기` : view.next_x2 ? '⚡ 점수 2배 문제 열기' : view.next_is_bet ? '마지막 베팅 열기' : view.qi + 1 < (view.practice_n ?? 0) ? `연습 ${view.qi + 2}/${view.practice_n} 열기` : `Q${view.qi + 2 - (view.practice_n ?? 0)} 문제 열기`,
    bet: '베팅 마감 · 마지막 문제', q: view.question?.type === 'caption' ? (view.question.cap_vote ? '🥁 제목학원 결과 공개' : '🗳️ 투표 열기') : '정답 공개', final: view.awards?.length && (view.award_step ?? 0) < view.awards.length ? `🏆 ${view.awards.length - (view.award_step ?? 0)}등 공개${view.awards[view.awards.length - 1 - (view.award_step ?? 0)] ? ` · ${view.awards[view.awards.length - 1 - (view.award_step ?? 0)]}` : ''}`
      : view.awards?.length && view.award_step === view.awards.length ? '수상자 전체 보기' : view.use_prize && view.prize_n ? '랜덤 경품 추첨으로' : '마무리 화면으로', draw: '마무리 화면으로', end: null, prize: !view.prize ? '마무리 화면으로' : !view.prize.drawn_at ? `🎁 ${view.prize.name} 추첨!` : view.prize.next_name ? `다음 경품: ${view.prize.next_name}` : '추첨 끝 · 마무리 화면으로',
  }[view.phase]
  const phaseKo = { prize: '경품 추첨', lobby: '입장 대기', bet: '베팅 중', q: '문제 푸는 중', answer: '정답 공개됨', final: '최종 순위', draw: '행운상 추첨', end: '마무리' }[view.phase]
  const base = location.href.split('#')[0]

  const undo = async () => {
    const what = { q: view.question?.cap_vote ? '투표 열기 전으로 돌아갈까요?\n들어온 표는 지워지고, 20초 더 제목을 고쳐 쓸 수 있어요.' : '이전으로 갈까요?\n이 문제 열기를 취소해요. 이 문제에 낸 답은 지워지고, 다시 열 수 있어요.', answer: '정답 공개 전으로 돌아갈까요?\n점수는 공개 전으로 돌아가고, 남은 시간부터 다시 풀어요. 이미 낸 답은 그대로예요.', bet: '베팅 단계를 취소할까요?', final: view.award_step > 0 ? '시상을 한 등수 되돌릴까요?' : '최종 순위를 닫고 정답 공개 화면으로 돌아갈까요?', draw: '추첨 화면을 닫을까요? (이미 뽑힌 사람은 그대로예요)', prize: view.prize?.drawn_at ? `방금 한 '${view.prize.name}' 추첨을 취소할까요?\n당첨이 없던 일이 되고, 다시 누르면 새로 뽑아요.` : '이전 화면으로 돌아갈까요? (이미 뽑힌 사람은 그대로예요)', end: '마무리 화면을 닫고 추첨으로 돌아갈까요?' }[view.phase]
    if (await ask(what, { ok: '되돌리기' })) run('back', { from_phase: view.phase, from_qi: view.qi })
  }
  const openPreview = (list, idx, extra = {}) => setPreview({ list, idx, ...extra })

  // iOS 앱처럼 하단 탭 3개: 진행(지금 할 일만) / 문제 / 설정
  return <div className="host-app">
    <ConfirmHost />{netErr && <NetBanner />}
    {tab !== 'live' && view.phase !== 'lobby' && <MiniBar view={view} next={next} phaseKo={phaseKo} busy={busy} run={run} onOpen={() => setTab('live')} />}

    {tab === 'live' && <main className="tab-page">
      <header className="large-title"><small className="num">{view.phase === 'lobby' ? `참가 ${view.players}명` : `${(view.question ? view.question.practice : view.qi < (view.practice_n ?? 0)) ? `연습 ${view.pno ?? view.qi + 1}/${view.practice_n}` : view.question?.type === 'poll' && view.phase !== 'lobby' ? '투표' : `Q${view.qno ?? numOf(view, view.qi)} / ${view.qn ?? view.total_q - (view.practice_n ?? 0)}`} · 참가 ${view.players}명`}</small><h1>{phaseKo}</h1></header>
      {blind && <p className="blind-chip"><EyeOff size={14} /> 나도 참여 모드 · 정답을 가렸어요</p>}
      {['q', 'answer'].includes(view.phase) && view.question && <p className="live-q">{view.question.q}</p>}
      {view.phase === 'q' && view.question && <LiveTimer view={view} />}
      {view.phase === 'q' && view.question?.type === 'caption' && <CaptionMod admin={admin} view={view} />}
      {view.phase !== 'q' && <SlideControl view={view} run={run} busy={busy} />}
      <HostCard view={view} questions={questions} admin={admin} audios={audios} blind={blind} onImage={onImage} onPreview={(q, idx) => openPreview(questions, idx)} />
      {msg && <Notice msg={msg} retry={retry} onClose={() => { setMsg(null); setRetry(null) }} />}
      <div className="live-actions">
        {view.phase === 'draw' && <DrawControl view={view} run={run} busy={busy} />}
        {view.phase === 'end' && <EndControl view={view} run={run} busy={busy} admin={admin} />}
        {view.phase === 'prize' && <PrizePanel admin={admin} view={view} />}
        {view.phase === 'final' && view.use_prize && !view.prize_n && <p className="lead" style={{ fontSize: 15 }}>랜덤 경품이 아직 없어요. 설정 → 게임 끝나고에서 경품을 넣으면 추첨할 수 있어요.</p>}
      </div>
      <HostScript view={view} questions={questions} />
      {view.phase === 'lobby' && audios.length > 0 && <div className="group">
        <button className="row-btn" disabled={busy} onClick={async () => { try { await admin('sound_test', { idx: audios[0] }); signal('sound_test', { idx: audios[0] }); setMsg('소리 테스트를 보냈어요. 빔과 참가자 폰에서 노래 앞부분 6초가 나와요') } catch { /* 메시지 표시됨 */ } }}>
          <Volume2 size={20} /><span>소리 테스트 (빔 · 참가자 폰)<small>{audios[0] + 1}번 노래 앞부분 6초 · 진행자 폰에선 안 나와요{view.song_phone_on ? '' : ' · 지금은 폰 재생이 꺼져 있어 빔에서만'}</small></span><ChevronRight size={18} /></button>
      </div>}
      {view.phase === 'lobby' && <div className="group">
        <button className="row-btn" onClick={() => setQr(true)}><QrCode size={20} /><span>입장 QR 크게 보기</span><ChevronRight size={18} /></button>
        <button className="row-btn" onClick={() => shareLink(base)}><Share2 size={20} /><span>참가 링크 공유 (단톡방용)<small>카카오톡 등 공유 창이 열려요</small></span><ChevronRight size={18} /></button>
      </div>}
      {view.phase !== 'lobby' && <details className="trouble-fold">
        <summary><Settings size={18} />문제 해결 · 되돌리기<small>건너뛰기 · 교체 · 정답 추가 · 처음부터</small></summary>
      {view.phase === 'q' && <div className="group">
        <button className="row-btn" disabled={busy} onClick={async () => (await ask('이 문제를 건너뛸까요?\n낸 답은 지워지고, 점수 없이 바로 다음으로 넘어가요.', { ok: '건너뛰기' })) && run('skip', { from_phase: 'q', from_qi: view.qi })}>
          <SkipForward size={20} /><span>이 문제 건너뛰기<small>점수 없이 바로 다음 문제로</small></span><ChevronRight size={18} /></button>
        <button className="row-btn" disabled={busy} onClick={async () => (await ask('이 문제를 취소할까요?\n낸 답은 지워지고, 문제를 열기 전으로 돌아가요. (다시 열 수 있어요)', { ok: '문제 취소', danger: true })) && run('back', { from_phase: 'q', from_qi: view.qi })}>
          <XCircle size={20} /><span>이 문제 취소<small>열기 전으로 돌아가기 · 다시 열 수 있어요</small></span><ChevronRight size={18} /></button>
      </div>}
      {['q', 'answer'].includes(view.phase) && view.question && <>
        <p className="group-label">문제에 오류가 있으면</p>
        <div className="group">
          <button className="row-btn" disabled={busy} onClick={async () => {
            if (!(await ask(`이 문제를 다른 문제로 바꿀까요?\n이 문제의 답과 점수는 없던 일이 되고, 같은 영역의 새 문제가 ${view.qi + 1}번 자리에서 바로 시작돼요.`, { ok: '문제 교체' }))) return
            const r = await admin('replace', { from_phase: view.phase, from_qi: view.qi }).catch(() => null)
            if (r && !r.skipped) setMsg(r.same_cat ? '같은 영역의 새 문제로 바꿨어요' : `같은 영역에 남은 문제가 없어서 '${r.cat}' 문제로 바꿨어요`)
          }}>
            <Shuffle size={20} /><span>이 문제 교체<small>무효 처리 · 같은 영역의 다른 문제로 다시 시작</small></span><ChevronRight size={18} /></button>
          {view.phase === 'answer' && ['ox', 'mc'].includes(view.question.type) && <button className="row-btn" disabled={busy} onClick={() => setAccept(true)}>
            <CheckCheck size={20} /><span>정답 추가 인정<small>이 보기도 정답으로 · 점수를 다시 매겨요</small></span><ChevronRight size={18} /></button>}
        </div>
      </>}
      {view.phase !== 'lobby' && view.phase !== 'q' && <div className="group"><button className="row-btn" disabled={busy} onClick={undo}><Undo2 size={20} /><span>한 단계 되돌리기<small>잘못 눌렀을 때만</small></span><ChevronRight size={18} /></button></div>}
      {view.phase !== 'lobby' && <>
        <p className="group-label">게임을 처음부터 다시</p>
        <div className="group">
          <button className="row-btn" disabled={busy} onClick={async () => (await ask('지금 게임을 멈추고 처음부터 다시 할까요?\n참가자는 그대로 남고 점수만 0점이 돼요. 1번 문제부터 다시 시작해요.', { ok: '처음부터 다시' })) && run('restart')}>
            <RotateCcw size={20} /><span>처음부터 다시 (참가자 유지)<small>닉네임 그대로 · 점수 0점 · 1번부터</small></span><ChevronRight size={18} /></button>
          <button className="row-btn danger-row" disabled={busy} onClick={async () => {
            if (!(await ask('지금 게임을 멈추고 새 게임으로 갈까요?\n모든 참가자가 입장 화면으로 돌아가고 기록이 지워져요.', { ok: '모두 지우기', danger: true }))) return
            if (!(await ask('정말 모두 지울까요?\n되돌릴 수 없어요.', { ok: '지우기', danger: true }))) return
            run('reset')
          }}><RotateCcw size={20} /><span>완전히 새로 (모두 다시 입장)<small>참가자·점수 모두 지우기</small></span></button>
        </div>
      </>}
      </details>}
      {accept && view.phase === 'answer' && view.question && <div className="sheet-bg" onClick={() => setAccept(false)}>
        <div className="action-sheet" onClick={(e) => e.stopPropagation()}>
          <div className="as-group">
            <p className="as-msg"><b>어느 보기를 정답으로 더 인정할까요?</b><br />고른 사람도 맞힌 걸로 점수를 다시 매겨요.</p>
            {options(view.question).map(([label], i) => isCorrect(view.question, i) ? null
              : <button key={i} className="as-btn" onClick={async () => { setAccept(false); const r = await admin('accept', { choice: i }).catch(() => null); if (r) setMsg(`'${label}'도 정답으로 인정했어요`) }}>{label} <small className="num">{view.dist?.[i] ?? 0}명</small></button>)}
          </div>
          <button className="as-btn as-cancel" onClick={() => setAccept(false)}>취소</button>
        </div>
      </div>}
      <details className="group rank-fold" open={['final', 'draw', 'end'].includes(view.phase)}>
        <summary><Users size={18} />참가자 {view.players}명{view.humans != null && view.humans !== view.players ? ` (실제 ${view.humans} · 가상 ${view.players - view.humans})` : ''} · {view.phase === 'lobby' ? '명단' : '순위'}</summary>
        {(view.roster ?? []).map((p, i) => <div key={p.name} className="mini num"><b>{view.phase === 'lobby' ? i + 1 : p.rank}</b><span>{p.name}{p.bot && <em className="bot">가상</em>}</span><span>{view.phase === 'lobby' ? '' : fmt(p.score)}</span>
          {!p.bot && <button className="kick" aria-label={`${p.name} 닉네임 고치기`} onClick={() => { const v = window.prompt(`'${p.name}' 님 닉네임을 바꿀까요?\n팀 번호부터! 예) 2팀 나영\n(점수·답은 그대로)`, p.name)?.trim(); if (v && v !== p.name) run('rename', { name: p.name, to: v }) }}>✏️</button>}
          {!p.bot && <button className="kick" aria-label={`${p.name} 내보내기`} onClick={async () => (await ask(`'${p.name}' 님을 내보낼까요?\n점수와 답이 지워지고, 그 폰은 입장 화면으로 돌아가요.`, { ok: '내보내기', danger: true })) && run('kick', { name: p.name })}><Close size={14} /></button>}</div>)}
        {!view.players && <p className="lead" style={{ padding: '0 16px 14px', margin: 0 }}>아직 아무도 안 들어왔어요</p>}
      </details>
      {next && view.phase !== 'draw' && <div className="host-dock">
        {view.phase !== 'lobby' && <button className="dock-prev" disabled={busy} onClick={undo} aria-label="이전 단계로"><ChevronLeft size={22} />이전</button>}
        {view.phase === 'q' && view.song_wait
        ? <button className="go big song-go" disabled={busy} onClick={() => run('song_go')}><Music size={22} />노래 시작 · 타이머 시작</button>
        : <NextBtn view={view} busy={busy} label={next} onGo={() => run('next', { from_phase: view.phase, from_qi: view.qi })} />}</div>}
    </main>}

    {tab === 'questions' && <main className="tab-page">
      <header className="large-title with-action"><div><small className="num">{view.total_q}문제</small><h1>문제</h1></div>
        {!blind && <span className="title-actions"><button className="more-btn" aria-label="문제 추가" onClick={() => setQSheet('add')}><Plus size={24} /></button>
          <button className="more-btn" aria-label="문제 메뉴" onClick={() => setQSheet('menu')}><MoreHorizontal size={24} /></button></span>}</header>
      {msg && <Notice msg={msg} retry={retry} onClose={() => { setMsg(null); setRetry(null) }} />}
      {blind ? <div className="blind-card">
        <EyeOff size={34} />
        <b>나도 참여 모드예요</b>
        <p>문제와 정답을 가렸어요. 문제 세트는 랜덤으로만 뽑고, 다른 폰으로 참가해서 같이 풀어 보세요.</p>
        <button className="go" onClick={() => setQSheet('shuffle')}><Shuffle size={18} />문제 모르게 랜덤으로 뽑기</button>
        <button className="ghost" onClick={async () => (await ask('문제와 정답을 다시 볼까요?\n보는 순간 같이 푸는 재미는 없어져요.', { ok: '보기' })) && setBlind(false)}>가림 끄기</button>
      </div>
      : <QuestionEditor key={editorKey} admin={admin} phase={view.phase} setMsg={setMsg} images={images} onImage={onImage}
        onPreview={openPreview} onSaved={refreshQuestions} audios={audios} onAudio={onAudio} addSignal={addSig} />}
    </main>}
    {qSheet === 'add' && <div className="sheet-bg" onClick={() => setQSheet(null)}>
      <div className="action-sheet" onClick={(e) => e.stopPropagation()} role="menu">
        <div className="as-group">
          <p className="as-msg">문제 추가</p>
          <button className="as-btn as-row" onClick={() => { setQSheet(null); if (view.phase !== 'lobby') return setMsg('게임 시작 전(대기 화면)에만 넣을 수 있어요'); setAddSig((n) => n + 1) }}><PencilLine size={20} />직접 만들어 지금 세트에 넣기</button>
          <button className="as-btn as-row" onClick={() => setQSheet('bank')}><Library size={20} />문제 은행에서 골라 넣기</button>
        </div>
        <button className="as-btn as-cancel" onClick={() => setQSheet(null)}>취소</button>
      </div>
    </div>}
    {qSheet === 'menu' && <div className="sheet-bg" onClick={() => setQSheet(null)}>
      <div className="action-sheet" onClick={(e) => e.stopPropagation()} role="menu">
        <div className="as-group">
          {/* 메뉴는 두 개만: 확인하기 / 문제 바꾸기 */}
          {[['check', ClipboardCheck, '확인하기 · 점검 · 미리 보기', () => setQSheet('check')],
            ['shuffle', Shuffle, '문제 바꾸기 · 새로 뽑기 · 은행', () => setQSheet('shuffle')]].map(([k, Icon, l, fn]) =>
            <button key={k} className="as-btn as-row" onClick={fn}><Icon size={20} />{l}</button>)}
        </div>
        <button className="as-btn as-cancel" onClick={() => setQSheet(null)}>닫기</button>
      </div>
    </div>}
    {['shuffle', 'bank', 'check'].includes(qSheet) && <div className="sheet-bg" onClick={() => setQSheet(null)}>
      <div className="sheet page-sheet" onClick={(e) => e.stopPropagation()}>
        <div className="sheet-head"><b>{{ shuffle: '문제 바꾸기', bank: '문제 은행 둘러보기', check: '확인하기' }[qSheet]}</b>
          <button onClick={() => setQSheet(null)} aria-label="닫기"><Close size={20} /></button></div>
        <div className="sheet-list host-app-inner">
          {msg && <Notice msg={msg} retry={retry} onClose={() => { setMsg(null); setRetry(null) }} />}
          {qSheet === 'check' && <div className="group">
            <button className="row-btn" onClick={() => { setQSheet(null); openPreview(questions, 0) }}><Smartphone size={20} /><span>한 문제씩 넘겨 보기<small>참가자·진행자 화면 그대로</small></span><ChevronRight size={18} /></button>
            <button className="row-btn" onClick={() => { setQSheet(null); try { localStorage.setItem(rk('hq-pin-sim'), pin) } catch { /* noop */ } window.open(`${base}#/sim`, '_blank') }}><PlayCircle size={20} /><span>실전처럼 혼자 풀어 보기<small>가상 참가자와 끝까지 · 팀 방은 우리 이름 10명 · 새 창</small></span><ChevronRight size={18} /></button>
          </div>}
          {qSheet === 'shuffle' && <div className="group">
            <button className="row-btn" onClick={async () => {
              const on = !questions.some((q) => q.practice)
              if (view.phase !== 'lobby') return setMsg('게임 시작 전(대기 화면)에만 바꿀 수 있어요. 연습 모드는 끝내기를 먼저 눌러 주세요')
              try { await admin('practice', { on }); setEditorKey((k) => k + 1); refreshQuestions(); refreshImages(); refreshAudios(); setMsg(on ? '맨 앞에 연습 3문제를 넣었어요 (점수 없음)' : '연습 문제를 뺐어요') } catch { /* 메시지 표시됨 */ }
            }}><Dumbbell size={20} /><span>연습 3문제 (점수 없음)<small>맨 앞에 붙어요 · 켜고 끄면 바로 반영</small></span><i className={`ios-switch ${questions.some((q) => q.practice) ? 'on' : ''}`} /></button>
            <button className="row-btn" onClick={() => setQSheet('bank')}><Library size={20} /><span>문제 은행 둘러보기<small>골라서 한 문제씩 넣기</small></span><ChevronRight size={18} /></button>
          </div>}
          {qSheet === 'shuffle' && <BankPanel admin={admin} view={view} phase={view.phase} practice={questions.some((q) => q.practice)} setMsg={setMsg} onDone={() => { setEditorKey((k) => k + 1); refreshImages(); refreshQuestions(); refreshAudios(); setQSheet(null) }} />}
          {qSheet === 'bank' && <BankBrowser admin={admin} phase={view.phase} setMsg={setMsg} onPreview={openPreview} open onAdded={() => { setEditorKey((k) => k + 1); refreshQuestions(); refreshImages(); refreshAudios() }} />}
          {qSheet === 'check' && <QuestionCheck admin={admin} images={images} auto />}
        </div>
      </div>
    </div>}

    {tab === 'settings' && <main className="tab-page">
      <header className="large-title"><h1>설정</h1></header>
      {msg && <Notice msg={msg} retry={retry} onClose={() => { setMsg(null); setRetry(null) }} />}
      {/* iOS 설정 스타일: 묶음 4개, 위험한 건 맨 아래 */}
      <p className="group-label">참가자</p>
      <div className="group">
        <button className="row-btn" onClick={() => setQr(true)}><QrCode size={20} /><span>입장 QR</span><ChevronRight size={18} /></button>
        <button className="row-btn" onClick={() => shareLink(base)}><Share2 size={20} /><span>참가 링크 공유</span><ChevronRight size={18} /></button>
      </div>
      <p className="group-label">진행</p>
      <div className="group">
        <button className="row-btn" onClick={async () => blind ? (await ask('문제와 정답을 다시 볼까요?', { ok: '보기' })) && setBlind(false) : setBlind(true)}>
          <EyeOff size={20} /><span>나도 참여 모드<small>정답·문제 목록을 가리고 같이 풀기</small></span><i className={`ios-switch ${blind ? 'on' : ''}`} /></button>
        <button className="row-btn" disabled={busy} onClick={() => run('song_phone', { on: !view.song_phone_on })}>
          <Music size={20} /><span>참가자 폰에서도 노래 틀기<small>{view.song_phone_on ? '빔과 모든 참가자 폰에서 같이 나와요' : '빔(노트북 스피커)에서만 나와요'} · 진행자 폰에선 안 나와요 · 유튜브 링크만 있는 노래는 빔에서만</small></span><i className={`ios-switch ${view.song_phone_on ? 'on' : ''}`} /></button>
        <button className="row-btn" disabled={busy} onClick={async () => (await ask('한 판 더 할까요?\n닉네임은 그대로, 점수만 0점이 돼요. (가상 참가자는 빠져요)', { ok: '한 판 더' })) && run('restart')}>
          <RotateCcw size={20} /><span>한 판 더<small>닉네임 유지 · 점수만 0점</small></span><ChevronRight size={18} /></button>
        <button className="row-btn" disabled={busy} onClick={async () => (await ask('직접 고친 멘트·애드립을 모두 처음 멘트로 되돌릴까요?', { ok: '모두 원래대로', danger: true })) && run('script_reset_all')}>
          <PencilLine size={20} /><span>고친 멘트 모두 원래대로<small>진행 화면에서 고친 멘트·애드립을 전부 처음 것으로</small></span><ChevronRight size={18} /></button>
      </div>
      <p className="group-label">시상 · 경품</p>
      <div className="group">
        <button className="row-btn" onClick={() => setQSheet('prizes')}><Trophy size={20} /><span>게임 끝나고 · 시상과 경품<small>{flowSummary(view)}</small></span><ChevronRight size={18} /></button>
      </div>
      {qSheet === 'prizes' && <div className="sheet-bg" onClick={() => setQSheet(null)}>
        <div className="sheet page-sheet" onClick={(e) => e.stopPropagation()}>
          <div className="sheet-head"><b>게임 끝나고 · 시상과 경품</b><button onClick={() => setQSheet(null)} aria-label="닫기"><Close size={20} /></button></div>
          <div className="sheet-list host-app-inner">
            <FlowExtras admin={admin} view={view} setMsg={setMsg} open />
          </div>
        </div>
      </div>}
      <p className="group-label">리허설</p>
      <div className="group">
        <button className="row-btn" onClick={() => setQSheet('bots')}><Users size={20} /><span>가상 참가자 넣기<small>화면·순위 확인용</small></span><ChevronRight size={18} /></button>
        <div className="row-pad"><AutoRehearsal admin={admin} view={view} setMsg={setMsg} /></div>
      </div>
      <p className="group-label">보안</p>
      <div className="group pad"><PinChange admin={admin} busy={busy} onChanged={(p) => { setPin(p); savePin(p) }} /></div>
      <div className="group">
        <button className="row-btn danger-center" disabled={busy} onClick={async () => {
          if (!(await ask('새 게임을 시작할까요?\n모든 참가자가 입장 화면으로 돌아가고 기록이 지워져요.', { ok: '새 게임', danger: true }))) return
          if (view.phase !== 'lobby' && !(await ask('지금 게임이 진행 중이에요.\n정말 모두 지울까요?', { ok: '지우기', danger: true }))) return
          run('reset')
        }}>새 게임 (모든 기록 지우기)</button>
      </div>
      <p className="foot-note">행사가 끝나면 '새 게임'으로 참가자 기록을 지워 주세요.</p>
      {qSheet === 'bots' && <div className="sheet-bg" onClick={() => setQSheet(null)}>
        <div className="action-sheet" onClick={(e) => e.stopPropagation()}>
          <div className="as-group"><p className="as-msg">가상 참가자 몇 명을 넣을까요?</p>
            {[20, 50, 100].map((n) => <button key={n} className="as-btn" onClick={() => { setQSheet(null); run('bots', { n }) }}>{n}명</button>)}</div>
          <button className="as-btn" style={{ width: '100%', marginTop: 10 }} onClick={() => { setQSheet(null); run('bots', { team: true, n: 9 }) }}>👥 우리 이름으로 팀 3·3·3 채우기 (팀 리허설)</button>
          <button className="as-btn as-cancel" onClick={() => setQSheet(null)}>취소</button>
        </div>
      </div>}
    </main>}

    <nav className="tabbar" aria-label="진행자 메뉴">
      {[['live', '진행', Radio], ['questions', '문제', ListChecks], ['settings', '설정', Settings]].map(([k, l, Icon]) => (
        <button key={k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)} aria-current={tab === k ? 'page' : undefined}><Icon size={24} /><span>{l}</span></button>))}
    </nav>
    {qr && <QrOverlay url={base} onClose={() => setQr(false)} />}
    {preview && <PreviewModal list={preview.list} start={preview.idx} admin={admin} images={preview.bank ? [] : images} audios={preview.bank ? [] : audios}
      bank={preview.bank} onAdd={preview.onAdd} onClose={() => setPreview(null)} onSaved={refreshQuestions} />}
  </div>
}

// 진행 탭이 아닐 때 위에 붙는 작은 막대: 남은 시간과 다음 버튼만
// 다음 버튼: 정답 공개 뒤 중간 순위·코너 소개·2배 예고·본게임 시작 화면이 아직 남았으면 남은 초를 보여 주고, 누르면 한 번 더 묻는다
function NextBtn({ view, busy, label, onGo }) {
  const [, tick] = useState(0)
  const sc = view.phase === 'answer' ? revealScenes(view) : []
  const since = (t) => (serverNow() - Date.parse(t)) / 1000
  let key = sc.find((k) => ['bridge', 'mid', 'corner', 'x2'].includes(k)) ?? (sc.includes('total') ? 'total' : null), left = 0
  if (key && view.phase_at) left = Math.ceil(scenesTotalSec(sc) - since(view.phase_at))
  else if (view.phase === 'final' && view.awards?.length && view.award_at && view.award_step >= 1 && view.award_step <= view.awards.length) { key = 'award'; left = Math.ceil(awardNameMs(view.awards.length - view.award_step) / 1000 - since(view.award_at)) }
  else if (view.phase === 'prize' && view.prize?.drawn_at) { key = 'prize'; left = Math.ceil(prizeEndMs(view.prize.cnt) / 1000 - since(view.prize.drawn_at)) }
  useEffect(() => { if (left > 0) { const t = setTimeout(() => tick((x) => x + 1), 1000); return () => clearTimeout(t) } }, [left])
  const what = { total: '이번 문제 TOP 5 · 누적 순위', bridge: '본게임 시작 · 첫 코너 소개', mid: '중간 순위 발표', corner: '다음 코너 소개 화면', x2: '점수 2배 예고 화면', award: '수상자 이름 공개', prize: '당첨자 발표' }[key]
  return <button className={`go big ${left > 0 ? 'waiting' : ''}`} disabled={busy} onClick={async () => {
    if (left > 0 && !(await ask(`아직 빔에서 ${what} 진행 중이에요(${left}초 남음).\n그래도 바로 넘어갈까요?`, { ok: '바로 넘어가기' }))) return
    onGo()
  }}>{left > 0 ? <span className="next-wait">{label}<small className="num">{what} 나오는 중 · {left}초</small></span> : label}<ChevronRight size={22} /></button>
}

function MiniBar({ view, next, phaseKo, busy, run, onOpen }) {
  const q = view.question
  const left = useCountdown(view.phase === 'q' ? (view.song_wait ? 'hold' : view.q_started_at) : null, q?.limit_sec ?? 15)
  return <div className="minibar">
    <button className="mb-info" onClick={onOpen}><b>{phaseKo}</b>{view.phase === 'q' && <span className={`num ${left <= 5 ? 'hurry' : ''}`}>{Math.ceil(left)}초 · {view.submitted}/{view.players}</span>}</button>
    <button className="mb-go" onClick={onOpen}>진행 탭으로<ChevronRight size={16} /></button>
  </div>
}

// 진행 탭의 큰 타이머
function LiveTimer({ view }) {
  const q = view.question
  const left = useCountdown(view.song_wait ? 'hold' : view.q_started_at, q.limit_sec)
  const all = view.players > 0 && view.submitted >= view.players
  return <div className={`live-timer ${left <= 5 ? 'hurry' : ''} ${left <= 0 ? 'over' : ''}`}>
    <b className="num">{left > 0 ? Math.ceil(left) : 0}</b>
    <div className="lt-side">
      <div className="track"><i style={{ width: `${(left / q.limit_sec) * 100}%` }} /></div>
      <span className="num">{left <= 0 ? `시간 끝! ${q.type === 'caption' ? (q.cap_vote ? '결과 공개' : '투표 열기') : '정답 공개'}를 눌러 주세요` : q.type === 'caption' && !q.cap_vote ? `제목 ${view.submitted}개 도착 · 참가 ${view.players}명` : all ? `전원 제출 · 바로 공개해도 돼요` : `제출 ${view.submitted} / ${view.players}명`}</span>
    </div>
  </div>
}

// 멘트·애드립 바로 고치기: 저장하면 이 단계(이 문제)에 계속 쓰이고, '원래대로'를 누르면 처음 멘트로 돌아간다
function ScriptEditor({ phase, sayEditable, say, def = '', adlib, edited, baseAdlib, onSave, onReset, onClose }) {
  const [s1, setS1] = useState(say ?? '')
  const [s2, setS2] = useState((adlib ?? []).join('\n'))
  const label = phase === 'q' ? '문제 열 때 멘트' : phase === 'answer' ? '정답 공개 뒤 한마디 (정답·맞힌 사람 수는 자동으로 앞에 붙어요)' : '멘트'
  const lines = () => s2.split('\n').map((x) => x.trim()).filter(Boolean)
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
  return <div className="hs-editor">
    {sayEditable && <label><b>{label}</b><textarea rows={4} value={s1} onChange={(e) => setS1(e.target.value)} /></label>}
    <label><b>💡 애드립 (한 줄에 하나)</b><textarea rows={3} value={s2} onChange={(e) => setS2(e.target.value)} placeholder="비워 두면 자동 애드립이 나와요" /></label>
    <div className="hs-editor-btns">
      <button type="button" className="primary" onClick={() => onSave({ say: sayEditable && s1.trim() && s1.trim() !== def.trim() ? s1 : null, adlib: same(lines(), baseAdlib) ? [] : lines() })}><Save size={16} />저장</button>
      {edited && <button type="button" className="ghost" onClick={async () => (await ask('이 멘트를 처음 멘트로 되돌릴까요?', { ok: '원래대로' })) && onReset()}><RotateCcw size={16} />원래대로</button>}
      <button type="button" className="ghost" onClick={onClose}>닫기</button>
    </div>
  </div>
}

// 제목학원 결과 멘트: 3등부터 두구두구(빔 연출과 같은 순서)
function capSay(view) {
  const caps = view.captions ?? []
  const at = (r) => caps.filter((c) => c.rank === r)
  if (!at(1).length) return '표가 하나도 없네요! 이번엔 1등 없이 넘어갈게요.'
  const line = (r) => at(r).map((c) => `'${c.t}', ${c.name}님`).join(' 그리고 ')
  return `두구두구… 제목학원 결과입니다!${at(3).length ? ` 3등은 ${line(3)}이에요!` : ''}${at(2).length ? ` 2등은 ${line(2)}이에요!` : ''} 대망의 1등은… ${line(1)}입니다! ${at(1)[0].n}표를 받았어요. 큰 박수 부탁드립니다!`
}

// 진행자 카드: 지금 단계에서 읽을 멘트 + 정답(참가자보다 먼저) + 다음 문제 미리보기
function HostCard({ view, questions = [], admin, audios = [], onPreview, onImage, blind = false }) {
  const [cur, setCur] = useState(null)
  useEffect(() => { admin('current').then(setCur).catch(() => {}) }, [view.phase, view.qi]) // eslint-disable-line
  const q = view.question
  const label = (qq, a) => (isNear(qq) ? numLabel(qq, a) : a != null ? options(qq)[a]?.[0] : qq.type === 'survey' ? '공개할 때 결정 (가장 많이 고른 답)' : qq.type === 'minority' ? '공개할 때 결정 (가장 적게 고른 답)' : '정답 없음 (투표)')
  const top = view.ranking
  const nx = cur?.next
  const correct = q && view.dist && q.answer != null ? view.dist.reduce((a, n, i) => a + (isCorrect(q, i) ? n : 0), 0) : null
  // 진행자가 직접 고친 멘트·애드립(원래 것은 그대로, 덮어쓰기만)
  const [ovs, setOvs] = useState({})
  const [editing, setEditing] = useState(false)
  const loadOv = () => admin('script_list').then((d) => setOvs(d && typeof d === 'object' ? d : {})).catch(() => {})
  useEffect(() => { loadOv() }, []) // eslint-disable-line
  useEffect(() => { setEditing(false) }, [view.phase, view.qi])
  const skey = ['q', 'answer'].includes(view.phase) ? (q ? `${view.phase === 'q' ? 'q' : 'a'}:${q.idx}:${(q.q ?? '').slice(0, 16)}` : null) : view.phase
  const ov = (skey && ovs[skey]) || {}
  const sayEditable = !['final', 'prize'].includes(view.phase)   // 시상·추첨 멘트는 이름이 자동으로 들어가서 애드립만 고친다
  const hostText = ov.say ?? cur?.now?.host
  const note = ov.say ?? q?.note

  const sense = view.question || !['q', 'answer'].includes(view.phase) ? sceneAdlib(view, questions, { correct, trapHit: view.phase === 'answer' && view.question ? trap(view.question, view.dist) : null }) : []
  let say
  const extra = []
  switch (view.phase) {
    case 'lobby':
      if (questions.length && questions.every((x) => x.type === 'poll')) { say = `투표 시간이에요! 화면의 QR을 찍고 닉네임을 써 주세요. 닉네임은 '1팀 홍길동'처럼 팀 번호부터 써 주셔야 자기 팀 채점이 빠져요! 지금 ${view.players}명 들어오셨어요. 오늘 투표는 전부 여기서 해요. 점수는 폰에서 하나만 누르면 끝!`; break }
      say = `안녕하세요! 한 해 동안 정말 고생 많으셨습니다! 잔은 잠깐 내려놓으시고 폰을 꺼내 주세요. 화면의 QR을 찍고 닉네임만 쓰면 바로 입장돼요! 화면 밝기는 올리고, 무음은 꼭 풀어 주세요. 지금 ${view.players}명 들어오셨어요! 빨리 맞힐수록 높은 점수를 획득하고, TOP ${view.use_awards && view.awards?.length ? view.awards.length : 5} 안에 드시면 상품이 있습니다!`
      break
    case 'q':
      if (view.song_wait) extra.push(['🎵 노래는 아직 안 나와요', '"자, 다들 귀 기울여 주세요! 하나, 둘, 셋!" 하고 아래 노래 시작 버튼을 누르세요. 빔과 참가자 폰에서 노래가 나오고, 타이머도 같이 시작돼요.'])
      say = q.practice ? `${(!blind && hostText) || '연습 문제예요! 점수 없이 누르는 방법만 익혀 볼게요.'} ${q.limit_sec}초 드릴게요!` : (!blind && hostText) || `${view.qno ?? q.idx + 1 - (view.practice_n ?? 0)}번 문제입니다! ${q.limit_sec}초 드릴게요. 빨리 맞힐수록 높은 점수를 획득해요!`
      if (q.x2) extra.push(['⚡ 점수 2배 문제', '"이번 문제는 점수 2배 문제예요! 맞히면 점수를 두 배로 받습니다. 역전 찬스예요!"'])
      if (q.type === 'caption') {
        say = q.cap_vote
          ? `제목이 ${(view.captions ?? []).length}개 모였어요! 이제 투표 시간입니다. 화면에 이름 없이 섞인 제목 중에서 가장 웃긴 제목 하나를 폰에서 골라 주세요. 내 제목은 못 골라요! 30초 드릴게요.`
          : (!blind && hostText) || `제목학원 시간입니다! 화면 속 사진을 보고, 가장 웃긴 제목을 폰으로 지어 주세요. 30자까지 쓸 수 있고, ${q.limit_sec}초 드릴게요! 다 모이면 투표로 1등을 뽑아요.${q.practice ? '' : ` 1등은 ${fmt(1000 * (q.x2 ? 2 : 1))}점이에요!`}`
        extra.push(q.cap_vote ? ['🗳️ 투표 중', '이상한 제목은 아래 목록에서 눌러 숨기세요. 숨긴 제목에 들어온 표는 지워지고, 그 사람들은 다시 투표할 수 있어요. 다 됐으면 결과 공개를 누르세요.']
          : ['✍️ 제목 쓰는 중', '아래 목록에 제목이 실시간으로 들어와요. 이상한 제목은 눌러서 숨기세요. 다 모였으면 투표 열기를 누르세요.'])
      }
      break
    case 'answer':
      if (q.practice) extra.push(['💡 연습 팁', q.type === 'survey' ? '다수결은 내 취향이 아니라 "다들 뭘 고를까"를 맞히는 거예요. 본게임에도 나와요!'
        : q.type === 'minority' ? '소수결은 남들이 안 고를 답을 골라야 이겨요. 본게임에도 나와요!'
        : q.type === 'ox' ? '빨리 맞힐수록 높은 점수를 획득해요! 3문제 연속으로 맞히면 보너스도 있어요.'
        : '이런 함정 문제도 나와요. 한 번 누르면 못 바꾸니까 고민은 짧게, 신중하게!'])
      if (view.practice_done) { say = `${q.type === 'survey' && view.dist?.length ? `가장 많이 고른 답은 '${options(q)[view.dist.indexOf(Math.max(...view.dist))][0]}'입니다! ` : ''}연습은 여기까지예요! 다들 감 잡으셨죠? 지금부터는 점수가 진짜로 쌓입니다. 모두 0점에서 출발해요! 빨리 맞힐수록 높은 점수를 획득하고, 3문제 연속으로 맞히면 보너스도 있어요!${view.next_corner ? ` 첫 코너는 '${view.next_corner.round}'입니다! ${cornerLines(view.next_corner.round, { ...view.next_corner, reveal: view.next_corner.photo })[0]}` : ' 그럼 시작할게요!'}`; break }
      say = q.type === 'caption' ? capSay(view)
        : q.secret ? '투표 마감! 결과는 저녁 시상식에서 공개합니다. 누가 될지 두근두근!'
        : isTeamAward(q) ? (() => { const t = teamRank(view.roster ?? view.ranking) ?? []; return `퀴즈 대결 1등은 ${t[0]?.name ?? '-'}! 총 ${fmt(t[0]?.score ?? 0)}점입니다${t.some((x) => x.mult !== 1) ? ' (인원이 적은 팀은 ${Math.max(...t.map((x) => x.size))}명 기준으로 환산했어요)' : ''}. ${t[0]?.members?.join(', ') ?? ''} 축하합니다! 큰 박수!` })()
        : q.type === 'poll' && !view.dist?.length ? '투표 결과입니다!'
        : rateOf(q) ? `${qTeam(q) ?? ''} 요리 평균 ${rateAvg(q, view.dist)?.avg.toFixed(1) ?? '-'}점입니다! ${note || ''}`
        : q.type === 'poll'
        ? `투표 결과가 나왔습니다! 1등은 '${options(q)[view.dist.indexOf(Math.max(...view.dist))][0]}'입니다! ${note || ''}`
        : q.answer == null ? '아무도 답을 안 냈네요! 이번 문제는 점수 없이 넘어갑니다.'
        : q.type === 'unique' ? (q.answer != null ? `혼자 고른 가장 작은 숫자는 ${q.answer}입니다! ${(view.near?.top ?? [])[0]?.name ?? ''}님이 이겼어요! 지금 1등은 ${top[0]?.name ?? '-'}님이에요!` : '모두 겹쳤어요! 이번엔 승자가 없어요.')
        : isNear(q) ? `정답은 ${numLabel(q, q.answer)}입니다! 가장 가깝게 맞힌 분은 ${(view.near?.top ?? []).slice(0, 1).map((t) => `${t.name}님(${numLabel(q, t.v)})`).join('') || '-'}이에요! ${note || ''} 지금 1등은 ${top[0]?.name ?? '-'}님이에요!`
        : q.type === 'survey' ? `가장 많이 고른 답은 '${label(q, q.answer)}'입니다! ${correct}명이 골랐어요. 이걸 고르신 분들이 정답이에요! ${dot(note)}`
        : q.type === 'minority' ? `가장 적게 고른 답은 '${label(q, q.answer)}'입니다! ${correct}명만 골랐어요. 눈치 싸움에서 이기셨네요! ${dot(note)}`
        : `정답은 '${[q.answer, ...(q.alt ?? [])].map((i) => label(q, i)).join("', '")}'입니다! ${correct ? `${correct}명이 맞혔어요.` : '아무도 못 맞혔어요!'} ${trapText(q, view.dist)}${dot(note)}${q.practice ? '' : `${view.round_top?.[0] ? ` 이번 문제 최고 득점은 ${view.round_top[0].name}님이고,` : ''}${top[0] ? ` 누적 1등은 ${top[0].name}님이에요!` : ''}`}`
      if (view.mid_rank) extra.push(['⏱️ 이어서 · 중간 순위', `벌써 절반 왔습니다! 중간 순위를 발표할게요. 3등은 ${top[2]?.name ?? '-'}님, 2등은 ${top[1]?.name ?? '-'}님, 1등은… ${top[0]?.name ?? '-'}님입니다! 남은 ${view.left_q}문제면 충분히 뒤집힐 수 있어요!`])
      if (view.next_x2) extra.push(['⚡ 이어서 · 다음은 점수 2배', '빔에 "다음 문제는 점수 2배!" 화면이 나와요. "자, 다음 문제는 점수 2배 문제입니다! 맞히면 점수가 두 배가 되는 대신, 그만큼 난이도도 있어요. 역전하실 분들은 집중해 주세요!"'])
      if (view.next_corner) extra.push(['🎬 이어서 · 다음 코너', `다음은 '${view.next_corner.round}' 코너입니다! ${cornerLines(view.next_corner.round, { ...view.next_corner, reveal: view.next_corner.photo })[0]}`])
      break
    case 'bet':
      say = '마지막 문제 전에 베팅 시간입니다! 폰에서 안 걸기, 반만 걸기, 올인 중에 고르세요. 맞히면 건 점수만큼 더 받고, 틀리면 건 점수만큼 잃습니다. 마지막 문제라 난이도가 꽤 어려울 수 있어요. 신중하게 거세요! 하위권은 올인 한 방이면 역전도 가능합니다. 안 고르신 분은 안 거는 걸로 할게요!'
      if (view.humans != null) extra.push([view.bets_humans >= view.humans ? '✅ 모두 골랐어요' : '⏳ 베팅 고르는 중', view.bets_humans >= view.humans ? `${view.humans}명 전원이 베팅을 골랐어요. 바로 아래 버튼으로 마지막 문제를 여세요!` : `${view.bets_humans ?? 0} / ${view.humans}명이 골랐어요. 다 안 골라도 아래 버튼을 누르면 안 고른 분은 '안 걸기'로 넘어가요.`])
      break
    case 'final':
      if (view.use_awards && view.awards?.length && view.award_step >= 1) {
        const n = view.awards.length, st = view.award_step, i = n - st, g = view.awards[i]
        say = st > n ? `오늘의 퀴즈왕 ${n}분, 다시 한번 큰 박수 부탁드립니다!${view.use_prize && view.prize_n ? ' 이어서 랜덤 경품 추첨입니다!' : ''}`
          : i === 0 ? `대망의 1등입니다! 1등 선물은${g ? ` 바로 ${g}` : ''}! 오늘의 퀴즈왕은… 두구두구… ${top[0]?.name ?? '-'}님입니다! 축하드립니다!`
          : `${i + 1}등 선물은${g ? ` ${g}` : ' 이거예요'}! 과연 누가 받을까요? ${i + 1}등은… ${top[i]?.name ?? '-'}님입니다! 축하드려요!`
        break
      }
      const tms = teamRank(view.roster ?? view.ranking)
      say = tms && !(view.use_awards && view.awards?.length) ? `오늘의 최종 팀 순위입니다! ${tms.map((x) => `${x.rank}위 ${x.name}(${fmt(x.score)}점)`).join(', ')}! 모두 정말 고생 많으셨습니다. 큰 박수!`
        : view.use_awards && view.awards?.length ? `이제 퀴즈 시상입니다! ${view.awards.length}등부터 한 명씩, 선물을 먼저 보여 드리고 받는 분을 공개할게요. 1등은 마지막에 두구두구 하고 공개합니다!${view.use_prize && view.prize_n ? ' 시상이 끝나면 입장한 모든 분 대상으로 랜덤 경품 추첨이 이어집니다!' : ''}` : `최종 결과입니다! 1등은 ${top[0]?.name ?? '-'}님, 2등은 ${top[1]?.name ?? '-'}님, 3등은 ${top[2]?.name ?? '-'}님이에요! 선물은 끝나고 진행자에게 받아 가세요.${view.use_prize && view.prize_n ? ' 다음은 랜덤 경품 추첨입니다!' : ''}`
      break
    case 'draw':
      say = '퀴즈 수상자를 뺀 모든 분이 대상입니다. 폰 화면을 봐 주세요. 두근두근하네요!'
      break
    case 'prize':
      if (view.prize?.total) extra.push(['🎁 지금 추첨', `${view.prize.name} · ${view.prize.cnt}명 (${view.prize.idx} / ${view.prize.total}번째)`])
      say = view.prize?.drawn_at ? '축하드립니다! 당첨되신 분들은 끝나고 진행자에게 선물 받아 가세요!' : `다음은 ${String(view.prize?.name ?? '경품').replace(/^\s*(\d+등)\s*[·:-]\s*/, '$1 경품, ').replace(/^\s*특별상\s*[·:-]\s*/, '특별상, ')} 추첨입니다! 퀴즈 수상자는 빠지고, 입장한 모든 분이 대상이에요. 내 이름 공이 나오길 기도해 주세요!`
      break
    case 'end':
      if (teamRank(view.roster ?? view.ranking)) { const r = view.roster ?? view.ranking; say = `이제 참가 경품! 개인 점수 순서대로 골라 가요. 1위 ${r[0]?.name ?? '-'}님부터 손난로, 칫솔 살균기 중 하나씩 골라 주세요. 한 종류가 다 나가면 남은 분은 나머지예요! 빔에 순서가 떠 있어요.`; break }
      say = `오늘 ${view.players}명 모두 수고 많으셨습니다! 폰에 각자 오늘 기록이 떠 있으니까 캡처해서 단톡방에 올려 주세요. 다 같이 건배하고 마무리하겠습니다. 건배!`
      break
  }
  const baseSay = say, baseSense = sense
  if (ov.say && !['q', 'answer', 'final', 'prize'].includes(view.phase)) say = ov.say
  const adlib = ov.adlib ?? sense
  const sayDefault = view.phase === 'q' ? (cur?.now?.host ?? '') : view.phase === 'answer' ? (q?.note ?? '') : baseSay
  async function saveOv(v) { try { await admin('script_set', { key: skey, ...v }); await loadOv(); setEditing(false) } catch { /* 메시지 표시됨 */ } }

  return <div className="host">
    {/* 멘트는 카드 하나에: 읽을 멘트 → 이어서 할 멘트 → 💡 애드립 */}
    <div className="host-say"><Mic size={18} /><div className="hs-body">
      <p>{say}</p>
      {extra.map(([t, x]) => <p key={t} className="hs-more"><b>{t}</b>{x}</p>)}
      {adlib.length > 0 && <div className="hs-adlib"><b>💡 애드립</b>{adlib.map((t) => <span key={t}>{t}</span>)}</div>}
      {skey && !blind && !editing && <div className="hs-edit-row">
        {(ov.say || ov.adlib) && <small className="hs-edited">✏️ 고친 멘트</small>}
        <button type="button" className="ghost hs-edit-btn" onClick={() => setEditing(true)}><PencilLine size={15} />멘트·애드립 고치기</button>
      </div>}
      {editing && <ScriptEditor key={skey} phase={view.phase} sayEditable={sayEditable}
        say={ov.say ?? sayDefault} def={sayDefault} adlib={adlib} edited={!!(ov.say || ov.adlib)} baseAdlib={baseSense}
        onSave={saveOv} onReset={() => saveOv({ say: null, adlib: [] })} onClose={() => setEditing(false)} />}
    </div></div>
    {view.phase === 'answer' && (view.mid_rank || view.next_corner || view.next_x2) && (() => { const sc = revealScenes(view); const names = [sc.includes('bridge') && '본게임 시작 화면', sc.includes('mid') && '중간 순위 발표', sc.includes('corner') && '다음 코너 소개', sc.includes('x2') && '점수 2배 예고'].filter(Boolean); return <div className="host-hint">빔·폰에 {names.join(' → ') || '결과 화면'}까지 약 {scenesTotalSec(sc)}초 이어져요. 다 나온 뒤에 다음 문제를 열어 주세요.</div> })()}
    {nx && nx.reveal && !nx.has_image && ['lobby', 'answer', 'bet'].includes(view.phase) &&
      <div className="warn"><AlertTriangle size={16} />다음 {nx.idx + 1}번은 사진 문제인데 사진이 없어요. 문항 편집에서 붙이거나 건너뛰세요.</div>}
    {((view.phase === 'q' && view.question?.music) || (nx && (nx.media || audios.includes(nx.idx)) && ['lobby', 'answer', 'bet'].includes(view.phase))) && <div className="group">
      <button className="row-btn" onClick={() => admin('song_phone', { on: !view.song_phone_on }).catch(() => {})}>
        <Music size={20} /><span>참가자 폰에서도 노래 틀기<small>{view.song_phone_on ? '빔과 모든 참가자 폰에서 나와요' : '빔 스피커에서만 나와요 (권장 · 렉 걱정 없음)'}</small></span><i className={`ios-switch ${view.song_phone_on ? 'on' : ''}`} /></button>
    </div>}
    {q && view.phase === 'q' && view.question?.music && <p className="host-hint"><Music size={14} style={{ verticalAlign: -2 }} /> 노래는 빔{view.song_phone_on ? '과 참가자 폰' : ''}에서 나와요. 진행자 폰에서는 소리가 나지 않아요.</p>}

    {q && view.phase === 'q' && !audios.includes(q.idx) && cur?.now?.media && !parseYouTube(cur.now.media) && <div className="warn"><AlertTriangle size={16} />이 노래 문제는 음원·유튜브 링크가 없어 빔에서 노래가 안 나와요. 문제 탭에서 음원을 올려 주세요.</div>}
    {q && view.phase === 'q' && cur?.now && !blind && <div className="host-ans"><Eye size={16} />
      <span>정답 <b>{label(q, cur.now.answer)}</b></span></div>}
    {nx && ['lobby', 'answer', 'bet'].includes(view.phase) && <div className="host-next">
      <small>다음 {nx.idx + 1}번{nx.is_bet ? ' (베팅 문제)' : nx.x2 ? ' (⚡ 점수 2배)' : ''}</small>
      {blind ? <p>{nx.round} · 문제는 가려 뒀어요</p> : <>
      <p>{nx.q}</p>
      <span><Eye size={14} /> 정답 {label(nx, nx.answer)}</span></>}
      {(nx.media || audios.includes(nx.idx)) && <span style={{ display: 'block', marginTop: 4 }}><Music size={14} /> 노래 퀴즈 · 문제를 열면 여기서 바로 재생돼요{audios.includes(nx.idx) ? ' (음원 파일)' : ''}</span>}
      {onImage && <label className="ghost photo-up">{nx.has_image ? '📷 사진 바꾸기' : '📷 이 문제에 사진 올리기'}
        <input type="file" accept="image/*" hidden onChange={async (e) => { const f = e.target.files?.[0]; e.target.value = ''; if (f) { await onImage(nx.idx, f); admin('current').then(setCur).catch(() => {}) } }} /></label>}
      {onImage && nx.has_image && <button className="ghost photo-up" onClick={async () => { await onImage(nx.idx, null); admin('current').then(setCur).catch(() => {}) }}>사진 빼기</button>}
      {!blind && <button className="ghost" style={{ margin: '8px 0 0', display: 'block' }} onClick={() => onPreview(nx, nx.idx)}><Smartphone size={15} style={{ verticalAlign: -2 }} /> 참가자 화면 미리보기</button>}
    </div>}
  </div>
}

// 행운상: 몇 명 뽑을지 고르고 한 번에 뽑는다. 여러 번 눌러도 이미 뽑힌 사람은 빠진다.
function DrawControl({ view, run, busy }) {
  const [n, setN] = useState(1)
  return <div className="draw-ctl">
    <div className="stepper">
      <button type="button" onClick={() => setN((v) => Math.max(1, v - 1))} aria-label="줄이기">−</button>
      <b className="num">{n}명</b>
      <button type="button" onClick={() => setN((v) => Math.min(20, v + 1))} aria-label="늘리기">+</button>
    </div>
    <button className="go" disabled={busy} onClick={() => run('draw', { n, from_drawn: view.drawn_at ?? '' })}><Dices size={22} />{n}명 뽑기</button>
    <p className="lead" style={{ fontSize: 14, width: '100%' }}>1~3등과 이미 뽑힌 사람은 빼고 뽑아요. 지금까지 {view.drawn}명 당첨.
      {(view.winners ?? []).length > 0 && <> 방금: <b style={{ color: 'var(--fg)' }}>{view.winners.map((w) => w.name).join(', ')}</b></>}</p>
    <button className="go" style={{ background: 'var(--ink-3)', color: 'var(--fg)' }} disabled={busy}
      onClick={() => run('next', { from_phase: 'draw', from_qi: view.qi })}>마무리 화면으로<ChevronRight size={22} /></button>
  </div>
}

// 마무리 화면의 인사말은 진행자가 바꿀 수 있다.
function EndControl({ view, run, busy, admin }) {
  const [msg, setMsgText] = useState(view.end_msg ?? '')
  return <div style={{ display: 'grid', gap: 8 }}>
    <p className="lead" style={{ margin: 0 }}>참가자 폰에 마무리 화면(수상자 + 개인 기록)이 떠 있어요.</p>
    <label style={{ fontSize: 14, color: 'var(--mute)' }}>마무리 인사말</label>
    <input value={msg} maxLength={120} onChange={(e) => setMsgText(e.target.value)} style={{ margin: 0 }} />
    <button className="ghost" disabled={busy} onClick={() => run('end_msg', { msg })}><Save size={15} style={{ verticalAlign: -2 }} /> 인사말 바꾸기</button>
    {/^🎄/.test(view.end_msg ?? '')
      ? <button className="ghost" disabled={busy} onClick={() => { setMsgText('오늘 함께해 주셔서 고맙습니다!'); run('end_msg', { msg: '오늘 함께해 주셔서 고맙습니다!' }) }}>↩ 경품 고르는 순서로 돌아가기</button>
      : <button className="go" disabled={busy} onClick={() => { const m = '🎄 올해도 함께해 줘서 고마워요'; setMsgText(m); run('end_msg', { msg: m }) }}>🎄 빔에 마무리 장표 띄우기</button>}
    <small style={{ color: 'var(--mute)' }}>경품을 다 고르면 눌러요. 빔에 오늘의 1등 팀·개인 1위와 "2027년에도 채티 💛 · 이제 단체사진 찍어요!"가 떠요. 멘트: "올해도 함께해 줘서 고마워요! 2027년에도 채티로 또 만나요. 이제 다 같이 단체사진 찍을게요 📸"</small>
    <button className="go" disabled={busy} onClick={() => saveResults(admin)}><Download size={18} />결과 엑셀 파일 다운로드</button>
    <button className="ghost" disabled={busy} onClick={() => saveResults(admin, true)}><Share2 size={15} style={{ verticalAlign: -2 }} /> 엑셀 파일 공유하기 (카톡 등)</button>
    <small style={{ color: 'var(--mute)' }}>다운로드하면 폰의 '다운로드' 폴더(아이폰은 '파일' 앱)에 저장돼요. 카톡 '나와의 채팅'에는 거기서 파일로 첨부하면 돼요.</small>
  </div>
}

// 최종 순위 + 문제별 정답률을 엑셀(.xlsx) 파일로. 기본은 바로 다운로드, 공유는 고를 때만.
async function saveResults(admin, share = false) {
  let r; try { r = await admin('results') } catch { return }
  // 실제 참가자만. 리허설처럼 가상 참가자뿐이면 가상 참가자라도 넣어 빈 파일이 되지 않게 한다
  const humans = r.players.filter((p) => !p.bot), list = humans.length ? humans : r.players
  const awards = Array.isArray(r.awards) ? r.awards : []
  const players = [['순위', '닉네임', '점수', '맞힌 문제', '최고 연속 정답', '시상 선물'], ...list.map((p) => [p.rank, p.name + (p.bot ? ' (가상)' : ''), p.score, p.correct, p.max_streak, awards[p.rank - 1] ?? ''])]
  const prizes = [['경품', '당첨 순서', '당첨자'], ...(r.prizes ?? []).flatMap((z) => z.winners.length ? z.winners.map((w, i) => [z.name, i + 1, w.name + (w.bot ? ' (가상)' : '')]) : [[z.name, '-', '당첨자 없음']])]
  const qs = [['번호', '코너', '문제', '응답 수', '정답 수', '정답률(%)'],
    ...r.questions.map((q, i) => [i + 1, q.round, q.q, q.answered, q.type === 'poll' ? '-' : q.correct, q.answered && q.type !== 'poll' ? Math.round((q.correct / q.answered) * 100) : '-'])]
  const blob = makeXlsx([{ name: '최종 순위', rows: players, widths: [8, 22, 12, 12, 16, 36] }, { name: '문제별 정답률', rows: qs, widths: [8, 16, 60, 10, 10, 12] }, { name: '경품 당첨자', rows: prizes, widths: [40, 10, 24] }])
  // 파일 이름은 영문·숫자로: 한글 이름은 일부 브라우저가 무시하고 'download'로 저장해 버린다
  const d = new Date(), name = `quiz_result_${d.getFullYear()}${String(d.getMonth() + 1).padStart(2, '0')}${String(d.getDate()).padStart(2, '0')}.xlsx`
  const file = new File([blob], name, { type: blob.type })
  // 카톡·네이버 같은 앱 안 브라우저는 파일 받기가 막혀 있다: 공유하기로 먼저 시도하고, 안 되면 안내
  const inApp = /KAKAOTALK|NAVER\(|Instagram|FBAN|FBAV|Line\//i.test(navigator.userAgent)
  if (inApp && !share) {
    try { if (navigator.canShare?.({ files: [file] })) { await navigator.share({ files: [file], title: name }); return } } catch { return }
    if (!(await ask('카톡 안에서 연 화면이라 파일 저장이 막힐 수 있어요.\n오른쪽 위 메뉴 → "다른 브라우저로 열기"(크롬·사파리)에서 다시 눌러 주세요.', { ok: '그래도 받아 보기', cancel: '닫기' }))) return
  }
  if (share) { try { if (navigator.canShare?.({ files: [file] })) { await navigator.share({ files: [file], title: name }); return } } catch { return } }
  const a = document.createElement('a'); a.href = URL.createObjectURL(file); a.download = name
  a.style.display = 'none'; document.body.appendChild(a); a.click(); setTimeout(() => { a.remove(); URL.revokeObjectURL(a.href) }, 10000)
}

// 해설 끝에 마침표가 없으면 붙여서 다음 문장과 붙어 읽히지 않게
const dot = (t) => (t ? (/[.!?~)」"』]$/.test(t.trim()) ? `${t.trim()}` : `${t.trim()}.`) : '')
const trapText = (q, dist) => { const t = trap(q, dist); return t ? `'${t.label}'에 ${t.n}명이 속았네요! ` : '' }

function QrOverlay({ url, onClose }) {
  const [src, setSrc] = useState(null)
  useEffect(() => { QRCode.toDataURL(url, { width: 720, margin: 1 }).then(setSrc) }, [url])
  return <div className="qr-overlay" onClick={onClose} role="dialog" aria-label="입장 QR">
    <div className="qr-box" onClick={(e) => e.stopPropagation()}>
      <button className="qr-close" onClick={onClose} aria-label="닫기"><Close size={22} /></button>
      <h2>폰 카메라로 찍고 입장!</h2>
      <p style={{ margin: '0 0 10px', color: '#555', fontSize: 14 }}>잘 안 찍히면 이 폰의 화면 밝기를 올려 주세요</p>
      {src && <img src={src} alt="입장 QR 코드" />}
      <p>{url}</p>
      <div className="qr-actions">
        <button className="go" onClick={() => shareLink(url)}><Share2 size={18} />링크 공유</button>
        <button className="ghost" onClick={() => shareQrImage(url)}><Download size={18} />QR 이미지 저장·공유</button>
      </div>
      <p style={{ fontSize: 13, color: '#666' }}>단톡방엔 <b>링크</b>를 올리는 게 제일 편해요. 누르면 바로 입장!</p>
    </div>
  </div>
}

// 단톡방 공유: 폰의 공유 시트(카카오톡 등)를 열고, 안 되면 링크를 복사한다
async function shareLink(url) {
  const text = '한잔 퀴즈 입장 링크예요. 누르고 닉네임만 쓰면 바로 참여!'
  try { if (navigator.share) { await navigator.share({ title: '한잔 퀴즈', text, url }); return } } catch { return }
  try { await navigator.clipboard.writeText(`${text}\n${url}`); alert('링크를 복사했어요. 단톡방에 붙여 넣어 주세요') } catch { prompt('이 링크를 복사해 주세요', url) }
}
// QR 이미지: 제목과 주소를 넣은 PNG 를 만들어 공유(안 되면 내려받기)
async function shareQrImage(url) {
  const qr = await QRCode.toDataURL(url, { width: 640, margin: 2 })
  const img = await new Promise((res) => { const i = new Image(); i.onload = () => res(i); i.src = qr })
  const c = document.createElement('canvas'); c.width = 720; c.height = 900
  const g = c.getContext('2d')
  g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height)
  g.fillStyle = '#111'; g.textAlign = 'center'; g.font = 'bold 44px Pretendard, sans-serif'; g.fillText('한잔 퀴즈 입장', 360, 80)
  g.font = '26px Pretendard, sans-serif'; g.fillStyle = '#555'; g.fillText('카메라로 찍거나, 이미지를 길게 눌러 QR 인식', 360, 124)
  g.drawImage(img, 40, 150, 640, 640)
  g.font = '22px Pretendard, sans-serif'; g.fillText(url, 360, 850)
  const blob = await new Promise((res) => c.toBlob(res, 'image/png'))
  const file = new File([blob], 'quiz-qr.png', { type: 'image/png' })
  try { if (navigator.canShare?.({ files: [file] })) { await navigator.share({ files: [file], title: '한잔 퀴즈 입장 QR' }); return } } catch { return }
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = 'quiz-qr.png'; a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 5000)
}

function PinChange({ admin, busy, onChanged }) {
  const [open, setOpen] = useState(false)
  const [a, setA] = useState(''), [b, setB] = useState('')
  const [err, setErr] = useState(null)
  if (!open) return <><button className="ghost" onClick={() => setOpen(true)}><KeyRound size={15} style={{ verticalAlign: -2 }} /> 진행자 PIN 바꾸기</button></>
  return <>
    <h3>진행자 PIN 바꾸기</h3>
    <input type="password" inputMode="numeric" placeholder="새 PIN (4~12자리)" value={a} onChange={(e) => setA(e.target.value)} />
    <input type="password" inputMode="numeric" placeholder="새 PIN 한 번 더" value={b} onChange={(e) => setB(e.target.value)} />
    {err && <div className="err" style={{ marginBottom: 8 }}>{err}</div>}
    <button className="ghost" disabled={busy} onClick={async () => {
      if (a.length < 4 || a.length > 12) return setErr('4~12자리로 정해 주세요')
      if (a !== b) return setErr('두 번 입력한 PIN이 달라요')
      setErr(null)
      try { await admin('set_pin', { pin: a }); onChanged(a); setOpen(false); setA(''); setB('') } catch { /* admin() 이 메시지를 띄운다 */ }
    }}><Save size={15} style={{ verticalAlign: -2 }} /> 저장</button>
    <button className="ghost" onClick={() => setOpen(false)}>취소</button>
  </>
}

// 문제 은행에서 랜덤 세트 만들기. 지금 세트를 통째로 새로 뽑는다(사진 문제도 은행에서).
const CATS = ['사진', '우리 부서', '두뇌', '숫자', '인물', '트렌드', '추억', '학창시절', '게임', '가요', '노래', '이모지', '요즘 말', '예능', '회사', '상식', '과학', '다수결', '소수결']
// 문제 묶음: 부장님 회식용 / 94~00년생 동기 송년회용. 고른 묶음은 이 폰에 기억해 둔다.
const PACKS = [['mixed', '전 직급'], ['boss', '회식용 (부장님)'], ['peer', '동기용 (9X년생)']]
// 문제 번호: 연습 문제는 '연습 n', 본게임은 연습을 뺀 번호
const numOf = (view, qi) => (qi < 0 ? 0 : qi < (view.practice_n ?? 0) ? `연습 ${qi + 1}` : qi + 1 - (view.practice_n ?? 0))
// 상황별 추천 구성(프리셋). 전체 문제 은행(전 직급)에서 뽑는다. 베팅 1 + 연습 3 은 따로 붙는다
const PRESETS = [
  { key: 'balance', icon: Scale, title: '균형형', rec: true, sub: '모든 직급이 고르게 · 지식 + 감 + 노래', pack: 'mixed', minDiff: 2, bet: true,
    counts: { 사진: 3, '우리 부서': 1, 추억: 1, '요즘 말': 1, 트렌드: 1, 숫자: 1, 두뇌: 2, 노래: 2, 다수결: 1, 소수결: 1 } },
  { key: 'together', icon: UsersRound, title: '다 같이 참여형', sub: '지식 차이 최소 · 다수결·눈치·두뇌 위주', pack: 'mixed', minDiff: 2, bet: true,
    counts: { 사진: 3, '우리 부서': 1, 다수결: 2, 소수결: 2, 두뇌: 3, 숫자: 2, 노래: 1 } },
  { key: 'versus', icon: Swords, title: '세대 대결형', sub: '부장님 추억 vs 사원 트렌드를 번갈아', pack: 'mixed', minDiff: 2, bet: true,
    counts: { 사진: 3, '우리 부서': 1, 추억: 2, 가요: 1, 노래: 2, 트렌드: 2, '요즘 말': 1, 인물: 1, 다수결: 1 } },
]
const DEFAULT_COUNTS = {
  mixed: { 사진: 2, '우리 부서': 1, 추억: 1, '요즘 말': 1, 트렌드: 1, 숫자: 1, 두뇌: 2, 노래: 2, 다수결: 1, 소수결: 1 },
  boss: { 사진: 2, '우리 부서': 1, 두뇌: 1, 숫자: 1, 추억: 1, 가요: 1, 노래: 2, 이모지: 2, '요즘 말': 1, 예능: 1, 회사: 0, 상식: 0, 다수결: 1, 소수결: 1 },
  peer: { 사진: 2, 두뇌: 1, 숫자: 1, 인물: 2, 트렌드: 2, 학창시절: 1, 추억: 1, 게임: 1, 가요: 1, 노래: 2, 이모지: 1, '요즘 말': 1, 예능: 1, 회사: 0, 다수결: 1, 소수결: 1 },
}
function usePack() {
  const [pack, setPackState] = useState(() => { try { return localStorage.getItem('hq-pack') || 'mixed' } catch { return 'mixed' } })
  const setPack = (p) => { setPackState(p); try { localStorage.setItem('hq-pack', p) } catch { /* noop */ } }
  return [pack, setPack]
}
function PackPicker({ pack, setPack }) {
  return <div className="seg" style={{ margin: '0 0 10px' }}>{PACKS.map(([k, l]) => (
    <button type="button" key={k} className={pack === k ? 'on' : ''} onClick={() => setPack(k)}>{l}</button>))}</div>
}
function BankPanel({ admin, view, phase, setMsg, onDone, practice }) {
  const [mode, setMode] = useState('preset')
  const [preset, setPreset] = useState('balance')
  const [pack, setPack] = usePack()
  const [stats, setStats] = useState({})
  const [counts, setCounts] = useState(DEFAULT_COUNTS[pack] ?? DEFAULT_COUNTS.boss)
  const [minDiff, setMinDiff] = useState(2)
  const [bet, setBet] = useState(true)
  // 저장한 세트(고정 프리셋): 문항·사진·음원 그대로 불러온다
  const [saved, setSaved] = useState([])
  const loadSaved = () => admin('set_list').then((r) => { setSaved(r); if (r.length && preset === 'balance') setPreset(`saved:${r[0].name}`) }).catch(() => {})
  useEffect(() => { loadSaved() }, []) // eslint-disable-line
  const savedPick = mode === 'preset' && preset.startsWith('saved:') ? saved.find((x) => `saved:${x.name}` === preset) : null
  async function loadSet() {
    if (!(await ask(`'${savedPick.name}' 세트를 불러올까요?\n지금 세트는 저장해 둔 ${savedPick.n}문제로 바뀌어요. (사진·노래 포함)`, { ok: '불러오기' }))) return
    try { const r = await admin('set_load', { name: savedPick.name }); setMsg(`'${savedPick.name}' 세트를 불러왔어요 (총 ${r.total}문제)`); onDone() } catch { /* 메시지 표시됨 */ }
  }
  async function saveSet() {
    const name = window.prompt('지금 세트를 어떤 이름으로 저장할까요?\n같은 이름이 있으면 덮어써요.', '')?.trim()
    if (!name) return
    try { const r = await admin('set_save', { name }); setMsg(`지금 세트(${r.n}문제)를 '${name}'(으)로 저장했어요`); loadSaved() } catch { /* 메시지 표시됨 */ }
  }
  async function delSet(name) {
    if (!(await ask(`저장한 세트 '${name}'를 지울까요?\n지금 진행 중인 세트는 그대로예요.`, { ok: '지우기', danger: true }))) return
    try { await admin('set_delete', { name }); setPreset('balance'); loadSaved() } catch { /* 메시지 표시됨 */ }
  }
  // 묶음별 문제 수(추천 구성은 늘 전 직급 기준)
  const load = (k) => { if (!stats[k]) admin('bank_stats', { pack: k }).then((r) => setStats((v) => ({ ...v, [k]: r }))).catch(() => {}) }
  useEffect(() => { load('mixed') }, []) // eslint-disable-line
  useEffect(() => { if (mode === 'custom') { load(pack); setCounts(DEFAULT_COUNTS[pack] ?? DEFAULT_COUNTS.boss) } }, [pack, mode]) // eslint-disable-line
  const P = PRESETS.find((p) => p.key === preset) ?? PRESETS[0]
  const usePack_ = mode === 'preset' ? 'mixed' : pack
  const useCounts = mode === 'preset' ? P.counts : counts
  const useDiff = mode === 'preset' ? P.minDiff : minDiff
  const st = stats[usePack_]
  const avail = (c) => st?.[c] ? [1, 2, 3].filter((d) => d >= useDiff).reduce((a, d) => a + (st[c][d] ?? 0), 0) : 0
  const cats = CATS.filter((c) => st?.[c])
  const main = Object.entries(useCounts).reduce((a, [c, n]) => a + (st ? Math.min(n, avail(c)) : n), 0) + (bet ? 1 : 0)
  async function make() {
    const label = mode === 'preset' ? `'${P.title}'으로` : '고른 구성으로'
    if (!(await ask(`${label} ${main}문제를 새로 뽑을까요?\n지금 세트는 모두 새 문제로 바뀌어요.${practice ? '\n연습 3문제도 그대로 맨 앞에 붙어요.' : ''}`, { ok: '세트 만들기' }))) return
    try {
      const r = await admin('compose', { counts: useCounts, min_diff: useDiff, bet, pack: usePack_, practice })
      setMsg(`${mode === 'preset' ? `'${P.title}' ` : ''}세트를 만들었어요 (총 ${r.total}문제)`); onDone()
    } catch { /* 메시지 표시됨 */ }
  }
  return <div className="bank">
    <div className="seg" style={{ margin: '4px 0 12px' }}>{[['preset', '추천 구성'], ['custom', '직접 고르기']].map(([k, l]) => (
      <button type="button" key={k} className={mode === k ? 'on' : ''} onClick={() => setMode(k)}>{l}</button>))}</div>

    {mode === 'preset' && <>
      <p className="group-label">저장한 세트 <small>문제·사진·노래 그대로</small></p>
      <div className="group preset-list" role="radiogroup">{saved.map((x) => {
        const on = preset === `saved:${x.name}`
        return <button key={x.name} type="button" role="radio" aria-checked={on} className={`preset-row ${on ? 'on' : ''}`} onClick={() => setPreset(`saved:${x.name}`)}>
          <span className="pr-icon"><Save size={22} /></span>
          <span className="pr-text"><b>{x.name}<em className="pr-badge">고정</em></b><small className="num">{x.n}문제 · 저장 {new Date(x.at).toLocaleDateString('ko-KR', { month: 'numeric', day: 'numeric' })}</small>
            {on && <span className="pr-del" role="button" tabIndex={0} onClick={(e) => { e.stopPropagation(); delSet(x.name) }}>이 저장 지우기</span>}</span>
          <span className="pr-check">{on && <Check size={20} />}</span>
        </button>
      })}
        <button type="button" className="row-btn" onClick={saveSet}><Plus size={20} /><span>지금 세트 저장하기<small>문제 탭에 있는 그대로 이름 붙여 보관</small></span></button>
      </div>
      <p className="group-label">랜덤으로 새로 뽑기 · 전 직급 문제 은행에서</p>
      <div className="group preset-list" role="radiogroup">{PRESETS.map((p) => {
        const Icon = p.icon, on = preset === p.key
        return <button key={p.key} type="button" role="radio" aria-checked={on} className={`preset-row ${on ? 'on' : ''}`} onClick={() => setPreset(p.key)}>
          <span className="pr-icon"><Icon size={22} /></span>
          <span className="pr-text">
            <b>{p.title}{p.rec && <em className="pr-badge">추천</em>}</b>
            <small>{p.sub}</small>
            {on && <span className="pr-chips">{Object.entries(p.counts).map(([c, n]) => <i key={c}>{c} <b className="num">{n}</b></i>)}</span>}
          </span>
          <span className="pr-check">{on && <Check size={20} />}</span>
        </button>
      })}</div>
    </>}

    {mode === 'custom' && <>
      <p className="group-label">문제 묶음</p>
      <PackPicker pack={pack} setPack={setPack} />
      <p className="group-label">영역별 문제 수 <small>자주 나온 문제는 뒤로 밀려요</small></p>
      <div className="bank-grid">{cats.map((c) => (
        <div key={c} className="bank-cat">
          <span>{c} <small className="num">{avail(c)}개</small></span>
          <div className="stepper sm">
            <button type="button" aria-label={`${c} 줄이기`} onClick={() => setCounts((v) => ({ ...v, [c]: Math.max(0, (v[c] ?? 0) - 1) }))}>−</button>
            <b className="num">{counts[c] ?? 0}</b>
            <button type="button" aria-label={`${c} 늘리기`} onClick={() => setCounts((v) => ({ ...v, [c]: Math.min(avail(c), (v[c] ?? 0) + 1) }))}>+</button>
          </div>
        </div>))}
        {!st && <p className="lead" style={{ margin: 0, fontSize: 14 }}>불러오는 중…</p>}
      </div>
      <p className="group-label">난이도</p>
      <div className="seg">{[[1, '쉬움 포함'], [2, '보통 이상'], [3, '어려움만']].map(([d, l]) => (
        <button type="button" key={d} className={minDiff === d ? 'on' : ''} onClick={() => setMinDiff(d)}>{l}</button>))}</div>
    </>}

    <p className="group-label">옵션</p>
    <div className="group">
      <button type="button" className="row-btn" onClick={() => setBet((v) => !v)}><Coins size={20} /><span>마지막 올인 베팅 문제<small>역전의 기회 · 1문제</small></span><i className={`ios-switch ${bet ? 'on' : ''}`} /></button>
    </div>
    {view && <FlowExtras admin={admin} view={view} setMsg={setMsg} />}

    <div className="bank-cta">
      <p className="num">{savedPick ? `저장한 세트 ${savedPick.n}문제 · 약 ${Math.round(savedPick.n * 1.1 + 2)}분` : `${practice ? '연습 3 + ' : ''}본게임 ${main}문제 · 약 ${Math.round((main + (practice ? 3 : 0)) * 1.1 + 2)}분`}</p>
      {savedPick
        ? <button className="go" disabled={phase !== 'lobby'} onClick={loadSet}><Save size={18} />'{savedPick.name}' 불러오기</button>
        : <button className="go" disabled={phase !== 'lobby'} onClick={make}><Shuffle size={18} />{mode === 'preset' ? `'${P.title}'으로 세트 만들기` : '이 구성으로 세트 만들기'}</button>}
      {phase !== 'lobby' && <small>게임 시작 전(대기 화면)에만 만들 수 있어요</small>}
    </div>
  </div>
}

// 문항 점검: 회식 전에 한 번 눌러 보면 빠진 것을 한꺼번에 알려 준다.
function QuestionCheck({ admin, images, auto = false }) {
  const [res, setRes] = useState(null)
  async function check() {
    let list; try { list = await admin('questions_get') } catch { return }
    const out = []
    const n = (i) => `${i + 1}번`
    list.forEach((q, i) => {
      if (q.reveal && !images.includes(i)) out.push(['err', `${n(i)} 사진 문제인데 사진이 없어요`])
      if ((q.opts ?? []).some((o) => /^\(이름 \d\)$/.test(String(o).trim()))) out.push(['err', `${n(i)} 보기가 '(이름 1)' 같은 자리 표시예요`])
      if (!['poll', 'survey', 'minority', 'unique', 'caption'].includes(q.type) && q.answer == null) out.push(['err', `${n(i)} 정답이 없어요`])
      if (q.type === 'caption' && !images.includes(i)) out.push(['err', `${n(i)} 제목학원 문제인데 사진이 없어요`])
      if (q.type === 'mc' && new Set(q.opts).size !== q.opts.length) out.push(['err', `${n(i)} 보기가 겹쳐요`])
      if (q.q.length > 60) out.push(['warn', `${n(i)} 문제가 길어서 폰에서 3줄 이상이에요`])
    })
    const bets = list.filter((q) => q.is_bet)
    if (bets.length === 0) out.push(['warn', '마지막 올인 베팅 문제가 없어요'])
    if (bets.length > 1) out.push(['err', '베팅 문제가 2개 이상이에요'])
    // 베팅 뒤에 시상식 투표가 오는 건 괜찮다: 투표가 아닌 마지막 문제가 베팅이면 통과
    const quiz = list.filter((q) => q.type !== 'poll')
    if (bets.length === 1 && !quiz[quiz.length - 1]?.is_bet) out.push(['warn', '베팅 문제가 맨 마지막이 아니에요'])
    // 노래 문제는 문제 글이 같으므로 문제 글 + 노래 + 보기까지 같아야 중복
    const key = (q) => `${q.q}|${q.media ?? ''}|${(q.opts ?? []).join(',')}`
    // 투표는 시상식에서 같은 질문으로 결과를 공개하므로 중복 검사에서 뺀다
    const dup = quiz.map(key).filter((x, i, a) => a.indexOf(x) !== i).map((k) => k.split('|')[0])
    if (dup.length) out.push(['err', `같은 문제가 두 번 있어요: ${dup[0].slice(0, 20)}…`])
    if (quiz.length < 8) out.push(['warn', `퀴즈가 ${quiz.length}문제라 너무 짧아요 (12~15개 추천)`])
    if (quiz.length > 40) out.push(['warn', `퀴즈가 ${quiz.length}문제라 길어요 (12~15개 추천)`])
    const mins = Math.round(list.reduce((a, q) => a + q.limit_sec + 75, 0) / 60)
    setRes({ out, total: list.length, polls: list.length - quiz.length, mins })
  }
  useEffect(() => { if (auto) check() }, []) // eslint-disable-line
  return <div className="check">
    <button className="ghost" onClick={check}><ClipboardCheck size={15} style={{ verticalAlign: -2 }} /> 문항 점검하기</button>
    {res && <div className="check-res">
      <p className="num">총 {res.total}문제{res.polls ? ` (퀴즈 ${res.total - res.polls} · 투표 ${res.polls})` : ''} · 예상 진행 시간 약 {res.mins}분</p>
      {res.out.length === 0 && <p className="ok"><CheckCircle2 size={16} /> 문제 없어요. 바로 진행해도 돼요!</p>}
      {res.out.map(([lv, t], i) => <p key={i} className={lv}>{lv === 'err' ? <AlertTriangle size={15} /> : '·'} {t}</p>)}
    </div>}
  </div>
}

// 자동 리허설: 가상 참가자 30명으로 첫 문제부터 마무리 화면까지 알아서 넘긴다. 끝나면 새 게임으로 정리.
function AutoRehearsal({ admin, view, setMsg }) {
  const [running, setRunning] = useState(false)
  const stop = useRef(false)
  const live = useRef(view); live.current = view
  const wait = (ms) => new Promise((r) => setTimeout(r, ms))
  async function go() {
    if ((view.humans ?? 0) > 0) { setMsg(`실제 참가자 ${view.humans}명이 들어와 있어서 자동 리허설을 할 수 없어요 (끝나면 기록이 지워져요)`); return }
    if (!(await ask('자동 리허설을 시작할까요?\n가상 참가자 30명으로 끝까지 빠르게 진행한 뒤, 새 게임으로 정리해요.\n(실제 참가자가 있으면 그분들도 같이 진행돼요)', { ok: '시작' }))) return
    stop.current = false; setRunning(true)
    try {
      await admin('bots', { n: 30 })
      for (let guard = 0; guard < 120 && !stop.current; guard++) {
        const v = live.current
        if (v.phase === 'end') break
        if (v.phase === 'draw') { await admin('draw', { n: 2 }); await wait(4500) }
        if (v.phase === 'q' && v.song_wait) { await admin('song_go'); await wait(6000) }
        await admin('next', { from_phase: v.phase, from_qi: live.current.qi })
        const ph = live.current.phase
        await wait(ph === 'q' ? 6000 : ph === 'answer' ? 18000 : 2000)  // 정답 공개 뒤 장면(정답 → TOP 5 → 누적)을 볼 수 있게
      }
      if (!stop.current) { await wait(3000); await admin('reset'); setMsg('자동 리허설 완료! 새 게임으로 정리해 뒀어요') }
    } catch { /* admin() 이 메시지를 띄운다 */ } finally { setRunning(false) }
  }
  return running
    ? <button className="ghost" onClick={() => { stop.current = true }}><Square size={15} style={{ verticalAlign: -2 }} /> 자동 리허설 멈추기</button>
    : <button className="ghost" disabled={view.phase !== 'lobby'} onClick={go}><PlayCircle size={15} style={{ verticalAlign: -2 }} /> 자동 리허설 (끝까지 빠르게)</button>
}

// 참가자 화면 미리보기: 실제 폰 화면과 같은 모양으로 문제·타이머·사진 연출을 재생한다. 점수나 서버 상태는 건드리지 않는다.
function PreviewModal({ list, start, admin, images, audios = [], bank = false, onAdd, onClose, onSaved }) {
  const [view, setView] = useState('player')   // player | host
  const ckKey = 'hq-checked'
  const sig = (x) => `${x.q}|${(x.opts ?? []).join(',')}|${x.answer}`
  const [checked, setChecked] = useState(() => { try { return JSON.parse(localStorage.getItem(ckKey) ?? '[]') } catch { return [] } })
  const toggleCheck = (k) => setChecked((c) => { const n = c.includes(k) ? c.filter((x) => x !== k) : [...c, k]; try { localStorage.setItem(ckKey, JSON.stringify(n)) } catch { /* noop */ } return n })
  const doneCount = list.filter((x) => checked.includes(sig(x))).length
  const [idx, setIdx] = useState(start)
  const q = list[idx] ?? {}
  const [pvStop, setPvStop] = useState(null)   // 미리보기에서 스톱워치를 눌러 본 기록
  useEffect(() => { setPvStop(null) }, [idx])
  const hasImage = images.includes(idx)
  const limit = q.limit_sec ?? 15
  const [img, setImg] = useState(undefined)
  const [t0, setT0] = useState(() => Date.now())
  const [now, setNow] = useState(Date.now())
  const [reveal, setReveal] = useState(false)
  useEffect(() => {
    setImg(undefined); setReveal(false); setT0(Date.now())
    if (hasImage) admin('image_get', { idx }).then((d) => setImg(d ?? null)).catch(() => setImg(null))
  }, [idx]) // eslint-disable-line
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), 200); return () => clearInterval(t) }, [])
  const left = reveal ? 0 : Math.max(0, limit - (now - t0) / 1000)
  const pq = { ...q, idx, has_image: hasImage, limit_sec: limit }
  const opts = q.type ? options(pq) : []
  const ox = q.type === 'ox'
  return <div className="qr-overlay preview-layer" onClick={onClose} role="dialog" aria-label="참가자 화면 미리보기">
    <div className="preview" onClick={(e) => e.stopPropagation()}>
      <div className="preview-bar">
        <b className="num">{idx + 1} / {list.length}번 · <span style={{ color: 'var(--soju)' }}>{doneCount}개 확인</span></b>
        <button aria-label="닫기" onClick={onClose}><Close size={20} /></button>
      </div>
      <div className="seg review-seg">
        <button type="button" className={view === 'player' ? 'on' : ''} onClick={() => setView('player')}>참가자 화면</button>
        <button type="button" className={view === 'host' ? 'on' : ''} onClick={() => setView('host')}>진행자 화면</button>
      </div>
      {view === 'host' && <HostReview q={q} idx={idx} hasImage={hasImage} img={img} hasAudio={audios.includes(idx)} admin={admin} onSaved={bank ? null : onSaved} bank={bank} />}
      {view === 'player' && <div className="phone preview-phone">
        <div className="round">{q.round} · {idx + 1}번</div>
        {!reveal && <div className={`timer ${left <= 5 ? 'hurry' : ''}`}>
          <div className="bar"><i style={{ width: `${(left / limit) * 100}%` }} /></div><b className="num">{Math.ceil(left)}</b></div>}
        <h1 className="title">{q.q}</h1>
        {q.media && <div className="music"><span className="eq"><i /><i /><i /><i /></span>노래 퀴즈 · 진행자 폰에서 노래가 나와요</div>}
        {q.type === 'survey' && <p className="rule-hint">다수결! 가장 많은 사람이 고른 답이 정답이에요</p>}
        {q.type === 'minority' && <p className="rule-hint">소수결! 가장 적은 사람이 고른 답이 정답이에요</p>}
        {q.type === 'poll' && <p className="lead">정답 없는 투표예요. 점수엔 영향 없어요.</p>}
        {q.is_bet && <p className="rule-hint">마지막 올인 베팅 문제예요 (실전에선 이 앞에 베팅 화면)</p>}
        {hasImage && (img === undefined ? <div className="qimg"><span className="lead">사진 불러오는 중…</span></div>
          : img ? <QImage q={pq} left={reveal ? null : left} src={img} /> : null)}
        {(q.hints ?? []).length > 0 && <Hints q={{ ...q, limit_sec: limit }} left={reveal ? 0 : left} />}
        {q.type === 'stop' && (pvStop != null || reveal
          ? <div className="stopwatch"><div className="sw-time num">{pvStop != null ? `${(pvStop / 1000).toFixed(2)}초` : numLabel(q, q.answer)}</div>
              {pvStop != null && <p className="rule-hint">목표 {(q.answer ?? 10000) / 1000}초와 {(Math.abs(pvStop - (q.answer ?? 10000)) / 1000).toFixed(2)}초 차이</p>}
              <button className="ghost" onClick={() => setPvStop(null)}>다시 해 보기</button></div>
          : <StopWatch key={`sw${idx}-${t0}`} q={q} busy={false} onSubmit={setPvStop} />)}
        {q.type === 'num' && <div className="num-input"><p className="rule-hint">숫자 맞히기! 가장 가까운 사람이 정답</p>
          <div className="num-row"><input disabled placeholder={reveal ? `정답 ${numLabel(q, q.answer)}` : '숫자 입력'} /><span>{q.opts?.[0] ?? ''}</span></div></div>}
        <div className={`choices ${ox ? 'ox' : ''}`}>
          {opts.map(([lbl, k, bg, dark], i) => {
            const dim = reveal && q.answer != null && i !== q.answer
            return <div key={i} className={`choice ${dark ? 'dark' : ''}`} style={{ background: bg, opacity: dim ? 0.3 : 1, outline: reveal && i === q.answer ? '4px solid #fff' : 'none', ...(ox ? { fontSize: 56, minHeight: 120 } : {}) }}>
              {ox ? lbl : <><span className="k">{k}</span>{lbl}</>}</div>
          })}
        </div>
        {reveal && q.note && <div className="panel note"><span>{q.note}</span></div>}
      </div>}
      <div className="preview-actions">
        <button className="ghost" disabled={idx === 0} onClick={() => setIdx((v) => v - 1)} aria-label="이전 문제"><ChevronLeft size={18} style={{ verticalAlign: -3 }} /> 이전</button>
        <button className="ghost" onClick={() => setReveal((r) => !r)}>{reveal ? '문제 보기' : '정답 보기'}</button>
        <button className="ghost" onClick={() => { setReveal(false); setT0(Date.now()) }} aria-label="다시 재생"><RotateCw size={16} style={{ verticalAlign: -3 }} /></button>
        {bank && onAdd && <button className="ghost" onClick={() => onAdd(q)}><Plus size={16} style={{ verticalAlign: -3 }} /> 세트에 넣기</button>}
        <button className={`ghost ${checked.includes(sig(q)) ? 'checked' : ''}`} onClick={() => toggleCheck(sig(q))}><CheckCircle2 size={16} style={{ verticalAlign: -3 }} /> {checked.includes(sig(q)) ? '확인함' : '확인'}</button>
        <button className="go" disabled={idx >= list.length - 1} onClick={() => setIdx((v) => v + 1)} aria-label="다음 문제">다음 <ChevronRight size={18} style={{ verticalAlign: -3 }} /></button>
      </div>
    </div>
  </div>
}

// 노래 바로 재생: 유튜브 공식 플레이어를 진행자 화면에 넣고, 누르면 지정 구간을 15초 재생 후 자동 정지.
// 소리는 진행자 폰(또는 연결한 스피커)에서만 난다. 참가자 폰마다 틀면 박자가 어긋나서 진행자 폰 하나로.
function SongPlayer({ media }) {
  const yt = parseYouTube(media)
  const [play, setPlay] = useState(0)
  const [len, setLen] = useState(15)
  if (!yt) return null
  const src = `https://www.youtube-nocookie.com/embed/${yt.id}?autoplay=1&start=${yt.start}&end=${yt.start + len}&controls=1&playsinline=1&rel=0`
  return <div className="song">
    {play > 0 && <iframe key={play} src={src} title="노래 재생" allow="autoplay; encrypted-media" className="song-frame" />}
    <div className="song-row">
      <button className="music-btn" onClick={() => setPlay((n) => n + 1)}><Music size={22} /><span>{play ? '다시 듣기' : '노래 바로 재생'}<small>{yt.start >= 60 ? `${Math.floor(yt.start / 60)}분 ${yt.start % 60}초부터 ` : yt.start ? `${yt.start}초부터 ` : '처음부터 '}{len}초 재생</small></span></button>
      <div className="seg song-len">{[10, 15, 30].map((n) => <button key={n} type="button" className={len === n ? 'on' : ''} onClick={() => setLen(n)}>{n}초</button>)}</div>
    </div>
    <a className="song-alt" href={`https://www.youtube.com/watch?v=${yt.id}${yt.start ? `&t=${yt.start}s` : ''}`} target="_blank" rel="noreferrer">영상이 안 나오면 유튜브 앱에서 열기</a>
  </div>
}

// 올려 둔 음원 조각 재생(진행자 폰에서만). 유튜브 없이 바로, 오프라인 지연 없이.
function ClipPlayer({ admin, idx }) {
  const [src, setSrc] = useState(null)
  const [playing, setPlaying] = useState(false)
  const el = useRef(null)
  useEffect(() => { admin('audio_get', { idx }).then(setSrc).catch(() => {}) }, [idx]) // eslint-disable-line
  const toggle = () => {
    const a = el.current; if (!a) return
    if (playing) { a.pause(); a.currentTime = 0; setPlaying(false) } else { a.currentTime = 0; a.play().then(() => setPlaying(true)).catch(() => {}) }
  }
  return <div className="song">
    {src && <audio ref={el} src={src} preload="auto" onEnded={() => setPlaying(false)} />}
    <button className="music-btn" style={{ border: 0, width: '100%', textAlign: 'left' }} disabled={!src} onClick={toggle}>
      <Music size={22} /><span>{!src ? '음원 불러오는 중…' : playing ? '정지' : '노래 바로 재생'}<small>올려 둔 음원 · 약 20초 · 진행자 폰에서만 나와요</small></span></button>
  </div>
}

// 진행 탭의 노래 플레이어(유튜브). 다음 문제가 노래면 정답 공개 화면에서 미리 띄워 광고를 넘겨 두고,
// 문제를 열면 같은 플레이어가 그대로 이어진다(key 가 문제 번호라서 다시 만들어지지 않음).
function LiveSong({ view, questions, audios, admin, onSaved }) {
  const isSong = (i) => i != null && questions[i] && parseYouTube(questions[i].media) && !audios.includes(i)
  const cur = view.phase === 'q' ? view.qi : null
  const nxt = ['lobby', 'answer', 'bet'].includes(view.phase) ? view.qi + 1 : null
  const idx = isSong(cur) ? cur : isSong(nxt) ? nxt : null
  if (idx == null) return null
  const media = questions[idx].media
  return <div className={idx === nxt ? 'song-next' : ''}>
    {idx === nxt && <p className="lead" style={{ fontSize: 15, margin: '0 0 6px' }}>다음 {idx + 1}번은 노래 문제예요. <b>광고 먼저 넘기기</b>를 눌러 두면 문제를 열 때 바로 노래가 나와요. <b>빔 화면에서 '빔에서 노래 틀기'를 켰다면</b> 여기선 안 눌러도 돼요(빔이 알아서 틀어요).</p>}
    <YTPlayer key={`yt${idx}`} media={media} title={questions[idx].note} onSaveStart={async (sec) => { await admin('set_media', { idx, media: withStart(media, sec) }); onSaved() }} />
  </div>
}

// 점검 모드의 진행자 화면: 문제를 열었을 때 진행자가 보게 될 정보 전부(정답·멘트·해설·사진 원본·노래)
function HostReview({ q, idx, hasImage, img, hasAudio, admin, onSaved, bank = false }) {
  const label = isNear(q) ? numLabel(q, q.answer) : q.answer != null && q.type ? options({ ...q, idx })[q.answer]?.[0] : q.type === 'survey' ? '공개할 때 결정 (가장 많이 고른 답)' : q.type === 'minority' ? '공개할 때 결정 (가장 적게 고른 답)' : '정답 없음 (투표)'
  const typeKo = { mc: '4지선다', ox: 'O/X', poll: '투표', survey: '다수결', minority: '소수결' }[q.type] ?? q.type
  const revealKo = { zoom: '확대 → 점점 작게', blur: '흐림 → 선명', pixel: '모자이크 → 선명', silhouette: '흑백 윤곽 → 원본' }[String(q.reveal ?? '').split('@')[0]]
  const problems = []
  if (q.reveal && !hasImage) problems.push('사진 연출 문제인데 사진이 없어요')
  if ((q.opts ?? []).some((o) => /^\(이름 \d\)$/.test(String(o).trim()))) problems.push("보기에 '(이름 1)' 같은 자리 표시가 남아 있어요")
  if (!q.note) problems.push('해설이 비어 있어요 (정답 공개 때 할 말이 없어요)')
  return <div className="phone preview-phone host-review">
    <div className="round">{q.round} · {bank ? `난이도 ${['', '쉬움', '보통', '어려움'][q.diff]} · 출제 ${q.used}회` : `${idx + 1}번`} · {typeKo} · {q.limit_sec ?? 15}초{q.is_bet ? ' · 올인 베팅' : ''}</div>
    <h1 className="title" style={{ fontSize: 24 }}>{q.q}</h1>
    {problems.map((p) => <div key={p} className="warn"><AlertTriangle size={16} />{p}</div>)}
    <div className="host-say"><Mic size={18} /><p>{q.host || `${idx + 1}번 문제! ${q.limit_sec ?? 15}초 드립니다. 빨리 맞힐수록 높은 점수를 획득해요!`}</p></div>
    <div className="host-ans"><Eye size={16} />정답 <b>{label}</b></div>
    {q.note && <div className="panel note"><span>해설 · {q.note}</span></div>}
    {hasImage && <div className="review-img">{img ? <img src={img} alt="사진 원본" /> : <span className="lead">사진 불러오는 중…</span>}<small>사진 원본 · 연출: {revealKo ?? '그대로'}</small></div>}
    {hasAudio && <ClipPlayer admin={admin} idx={idx} key={`rc${idx}`} />}
    {!hasAudio && q.media && parseYouTube(q.media) && <YTPlayer media={q.media} title={q.note} key={`ry${idx}`} onSaveStart={onSaved ? async (sec) => { await admin('set_media', { idx, media: withStart(q.media, sec) }); onSaved() } : undefined} />}
    {!hasAudio && q.media && !parseYouTube(q.media) && <div className="warn"><AlertTriangle size={16} />노래 검색어만 있어요 ("{q.media}") · 유튜브 링크나 음원을 넣으면 바로 재생돼요</div>}
  </div>
}

// 문제 은행 둘러보기: 카테고리를 고르면 그 카테고리 전체 문제를 참가자·진행자 화면으로 넘겨 본다
const BANK_CATS = [['사진', '사진 퀴즈'], ['추억', '추억 소환'], ['학창시절', '학창 시절 소환'], ['게임', '게임·인터넷 추억'], ['트렌드', '요즘 트렌드'], ['인물', '요즘 인물 퀴즈'], ['숫자', '숫자 맞히기'], ['두뇌', '두뇌 게임'], ['우리 부서', '우리 부서 퀴즈'], ['가요', '추억의 가요'], ['노래', '노래 퀴즈'], ['요즘 말', '요즘 말 테스트'], ['예능', '예능·드라마'],
  ['이모지', '이모지 퀴즈'], ['회사', '회사 생활'], ['상식', '상식 퀴즈'], ['과학', '과학 상식'], ['다수결', '100명에게 물었습니다'], ['소수결', '소수가 이긴다'], ['베팅', '올인 베팅']]
function BankBrowser({ admin, phase, setMsg, onPreview, onAdded, open: forceOpen = false }) {
  const [pack, setPack] = usePack()
  const [stats, setStats] = useState(null)
  const [cat, setCat] = useState(null)
  const [items, setItems] = useState([])
  const [sel, setSel] = useState(() => new Set())   // 고른 문제 id
  const [making, setMaking] = useState(false)
  const loadStats = () => admin('bank_stats', { pack }).then(setStats).catch(() => {})
  const [editing, setEditing] = useState(null)   // 고치는 중인 은행 문제
  const loadAll = () => admin('bank_list', { cat: '전체', pack }).then(setItems).catch(() => {})
  // 열면 바로 전체 목록. 카테고리 칩은 거르기 용도
  useEffect(() => { setCat('전체'); setItems([]); setSel(new Set()); loadStats(); loadAll() }, [pack]) // eslint-disable-line
  const total = (c) => stats?.[c] ? (stats[c]['1'] ?? 0) + (stats[c]['2'] ?? 0) + (stats[c]['3'] ?? 0) : 0
  const all = stats ? Object.keys(stats).reduce((a, c) => a + total(c), 0) : 0
  const roundOf = (c) => BANK_CATS.find(([x]) => x === c)?.[1] ?? c
  const asQ = (b) => ({ ...b, round: roundOf(b.cat), limit_sec: b.type === 'stop' ? b.answer / 1000 + 8 : (b.hints ?? []).length ? 22 : b.media ? 25 : 15, is_bet: b.cat === '베팅', reveal: '' })
  function openCat(c) { setCat(c); setSel(new Set()) }
  async function cycleDiff(b) {
    const d = b.diff % 3 + 1
    setItems((l) => l.map((x) => (x.id === b.id ? { ...x, diff: d } : x)))
    try { await admin('bank_update', { id: b.id, diff: d }) } catch { loadAll() }
  }
  const add = async (q) => {
    if (phase !== 'lobby') return setMsg('문제는 게임 시작 전(대기 단계)에만 넣을 수 있어요')
    try { await admin('bank_add', { id: q.id }); setMsg(`"${q.q.slice(0, 18)}…"을(를) 지금 세트에 넣었어요 (베팅 문제 앞)`); onAdded() } catch { /* 메시지 표시됨 */ }
  }
  const toggle = (id) => setSel((v) => { const n = new Set(v); n.has(id) ? n.delete(id) : n.add(id); return n })
  async function addSelected() {
    if (phase !== 'lobby') return setMsg('문제는 게임 시작 전(대기 단계)에만 넣을 수 있어요')
    let ok = 0
    for (const id of sel) { try { await admin('bank_add', { id }); ok++ } catch { /* 이미 세트에 있으면 건너뜀 */ } }
    setMsg(`${ok}문제를 지금 세트에 넣었어요 (베팅 문제 앞)`); setSel(new Set()); onAdded()
  }
  async function deleteSelected() {
    if (!(await ask(`고른 ${sel.size}문제를 문제 은행에서 지울까요?\n지금 세트에 이미 들어간 문제는 그대로 남아요.`, { ok: '지우기', danger: true }))) return
    try { await admin('bank_delete', { ids: [...sel] }); setMsg(`${sel.size}문제를 은행에서 지웠어요`); setSel(new Set()); loadStats(); loadAll() } catch { /* 메시지 표시됨 */ }
  }
  const list = cat && cat !== '전체' ? items.filter((b) => b.cat === cat) : items
  return <details className="group fold bank-browse" open={forceOpen || undefined}>
    {!forceOpen && <summary><Library size={18} />문제 은행 둘러보기 <small className="num" style={{ color: 'var(--mute)', fontWeight: 500 }}>· {all}문제</small></summary>}
    <PackPicker pack={pack} setPack={setPack} />
    <div className="cat-chips">
      <button type="button" className={cat === '전체' ? 'on' : ''} onClick={() => openCat('전체')}>전체 <b className="num">{all}</b></button>
      {BANK_CATS.filter(([c]) => stats?.[c]).map(([c]) => <button key={c} type="button" className={cat === c ? 'on' : ''} onClick={() => openCat(c)}>{c} <b className="num">{total(c)}</b></button>)}
    </div>
    <button className="row-btn" onClick={() => setMaking((v) => !v)}><Plus size={20} /><span>새 문제 만들기<small>은행에 저장 · 랜덤 뽑기에 나와요</small></span><ChevronRight size={18} /></button>
    {making && <NewBankQuestion admin={admin} pack={pack} onDone={() => { setMaking(false); loadStats(); loadAll() }} />}
    {editing && <NewBankQuestion admin={admin} pack={pack} edit={editing} onDone={() => { setEditing(null); loadAll() }} />}
    {<div className="bank-items">
      <div className="bank-tools">
        <button className="ghost" onClick={() => setSel(sel.size === list.length ? new Set() : new Set(list.map((b) => b.id)))}>{sel.size === list.length && list.length ? '선택 해제' : '모두 선택'}</button>
        <button className="ghost" onClick={() => onPreview(list.map(asQ), 0, { bank: true, onAdd: add })}><Smartphone size={15} style={{ verticalAlign: -2 }} /> 넘겨 보기</button>
      </div>
      {list.map((b, i) => <div key={b.id} className={`bank-item ${sel.has(b.id) ? 'picked' : ''}`}>
        <button className="pick" aria-label="고르기" onClick={() => toggle(b.id)}>{sel.has(b.id) ? <CheckCircle2 size={22} /> : <span className="ring" />}</button>
        <button className="bank-main" onClick={() => onPreview(list.map(asQ), i, { bank: true, onAdd: add })}>
          <span className="bq"><small className="bcat">{b.cat}</small>{b.q}</span>
        </button>
        <button className={`diff d${b.diff}`} aria-label="난이도 바꾸기" onClick={() => cycleDiff(b)}>{['', '쉬움', '보통', '어려움'][b.diff]}</button>
        <button className="edit-btn" aria-label="고치기" onClick={() => { setMaking(false); setEditing(b) }}><PencilLine size={16} /></button>
      </div>)}
    </div>}
    {sel.size > 0 && <div className="bank-actionbar">
      <b className="num">{sel.size}개 선택</b>
      <button className="go" onClick={addSelected}><Plus size={16} />세트에 넣기</button>
      <button className="danger-btn" onClick={deleteSelected}><Trash2 size={16} />삭제</button>
    </div>}
  </details>
}

// 은행에 새 문제 만들기: 카테고리·묶음·유형·문제·보기·정답·해설
// 사진을 900px 이하 JPEG 로 줄인다(데이터가 가벼워야 62명이 동시에 받아도 빠르다)
async function shrinkImage(file) {
  const bmp = await createImageBitmap(file)
  const k = Math.min(1, 900 / Math.max(bmp.width, bmp.height))
  const c = document.createElement('canvas')
  c.width = Math.round(bmp.width * k); c.height = Math.round(bmp.height * k)
  c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height)
  return c.toDataURL('image/jpeg', 0.78)
}
function NewBankQuestion({ admin, pack, onDone, edit = null }) {
  const [f, setF] = useState(() => edit
    ? { cat: edit.cat, pack: edit.pack ?? pack, type: edit.type, q: edit.q, opts: edit.type === 'num' ? ['', '', '', ''] : [...(edit.opts ?? []), '', '', '', ''].slice(0, 4), answer: edit.answer, note: edit.note ?? '', diff: edit.diff, unit: edit.type === 'num' ? (edit.opts?.[0] ?? '') : '', hints: edit.hints ?? [], reveal: edit.reveal ?? '', credit: edit.credit ?? '', img: null, hasImg: !!edit.has_img }
    : { cat: '추억', pack: pack, type: 'mc', q: '', opts: ['', '', '', ''], answer: 0, note: '', diff: 2, unit: '', hints: [], reveal: 'zoom', credit: '', img: null, hasImg: false })
  const set = (p) => setF((v) => ({ ...v, ...p }))
  async function save() {
    const opts = f.type === 'ox' || f.type === 'stop' ? [] : f.type === 'num' ? [f.unit.trim()] : f.opts.map((o) => o.trim())
    if (!f.q.trim()) return alert('문제를 적어 주세요')
    if (['mc', 'survey', 'minority'].includes(f.type) && opts.some((o) => !o)) return alert('보기 4개를 모두 채워 주세요')
    if (f.type === 'num' && !Number.isInteger(f.answer)) return alert('정답 숫자를 적어 주세요')
    if (f.type === 'stop' && !(f.answer > 0)) return alert('목표 초를 적어 주세요')
    const photo = f.cat === '사진'
    if (photo && !f.img && !f.hasImg) return alert('사진을 골라 주세요')
    const body = { cat: f.cat, pack: f.pack, type: photo ? 'mc' : f.type, q: f.q, opts, answer: ['survey', 'minority', 'unique'].includes(f.type) ? null : f.answer, note: f.note, diff: f.diff, hints: f.type === 'mc' && !photo ? (f.hints ?? []).map((x) => x.trim()).filter(Boolean) : [],
      reveal: photo ? f.reveal : '', ...(photo ? { credit: f.credit.trim() } : {}), ...(photo && f.img ? { img: f.img } : {}) }
    try { await admin(edit ? 'bank_update' : 'bank_new', edit ? { ...body, id: edit.id } : body); onDone(f.cat) } catch { /* 메시지 표시됨 */ }
  }
  return <div className="new-bank">
    {edit && <b className="nb-title">은행 문제 고치기</b>}
    <div className="nb-row"><label>카테고리<select value={f.cat} onChange={(e) => set({ cat: e.target.value })}>{BANK_CATS.map(([c]) => <option key={c}>{c}</option>)}</select></label>
      <label>묶음<select value={f.pack} onChange={(e) => set({ pack: e.target.value })}><option value="boss">회식용</option><option value="peer">동기용</option><option value="all">둘 다</option></select></label>
      <label>난이도<select value={f.diff} onChange={(e) => set({ diff: +e.target.value })}><option value={1}>쉬움</option><option value={2}>보통</option><option value={3}>어려움</option></select></label></div>
    {f.cat === '사진' && <div className="nb-photo">
      <label className="nb-pick">{f.img ? <img src={f.img} alt="고른 사진" /> : <span><ImagePlus size={22} />{f.hasImg ? '사진 바꾸기' : '사진 고르기'}</span>}
        <input type="file" accept="image/*" hidden onChange={async (e) => { const file = e.target.files?.[0]; e.target.value = ''; if (file) set({ img: await shrinkImage(file) }) }} /></label>
      <label>사진 연출<select value={f.reveal} onChange={(e) => set({ reveal: e.target.value })}>
        <option value="zoom">확대 → 점점 작게</option><option value="blur">흐림 → 점점 선명</option><option value="pixel">모자이크 → 점점 선명</option><option value="silhouette">그림자 → 원본</option><option value="">그대로</option></select></label>
      <input value={f.credit} placeholder="사진 출처 (예: 홍길동 · CC BY 4.0) · 마무리 화면에 작게 표시" onChange={(e) => set({ credit: e.target.value })} />
    </div>}
    {f.cat !== '사진' && <div className="seg">{[['mc', '4지선다'], ['ox', 'O/X'], ['num', '숫자'], ['stop', '스톱워치'], ['unique', '눈치 숫자'], ['survey', '다수결'], ['minority', '소수결']].map(([v, l]) =>
      <button type="button" key={v} className={f.type === v ? 'on' : ''} onClick={() => set({ type: v, answer: v === 'num' ? null : v === 'stop' ? 10000 : 0 })}>{l}</button>)}</div>}
    <textarea rows={2} placeholder={f.cat === '사진' ? '문제 (예: 확대 사진! 이 배우는 누구일까요?)' : '문제'} value={f.q} onChange={(e) => set({ q: e.target.value })} />
    {f.type === 'ox' && <div className="seg">{['O', 'X'].map((l, k) => <button type="button" key={l} className={f.answer === k ? 'on' : ''} onClick={() => set({ answer: k })}>{l}{f.answer === k ? ' · 정답' : ''}</button>)}</div>}
    {f.type === 'stop' && <div className="nb-row"><label>목표 초<input inputMode="decimal" value={f.answer != null ? f.answer / 1000 : ''} onChange={(e) => { const t = parseFloat(e.target.value); set({ answer: Number.isFinite(t) ? Math.round(t * 1000) : null }) }} /></label></div>}
    {f.type === 'mc' && f.cat !== '사진' && <textarea rows={2} placeholder={'연상 퀴즈 힌트(선택) · 한 줄에 하나'} value={(f.hints ?? []).join('\n')} onChange={(e) => set({ hints: e.target.value.split('\n') })} />}
    {f.type === 'num' && <div className="nb-row"><label>정답 숫자<input inputMode="numeric" value={f.answer ?? ''} onChange={(e) => { const t = e.target.value.replace(/[^0-9-]/g, ''); set({ answer: t === '' || t === '-' ? null : Number(t) }) }} /></label>
      <label>단위<input value={f.unit} placeholder="층, 원, 년" onChange={(e) => set({ unit: e.target.value })} /></label></div>}
    {['mc', 'survey', 'minority'].includes(f.type) && f.opts.map((o, k) => <div key={k} className="nb-opt">
      {f.type === 'mc' ? <button type="button" className={f.answer === k ? 'on' : ''} onClick={() => set({ answer: k })}>{f.answer === k ? '정답' : 'ABCD'[k]}</button> : <span>{'ABCD'[k]}</span>}
      <input value={o} placeholder={`보기 ${'ABCD'[k]}`} onChange={(e) => set({ opts: f.opts.map((x, i) => (i === k ? e.target.value : x)) })} /></div>)}
    <input value={f.note} placeholder="해설 한 줄 (선택)" onChange={(e) => set({ note: e.target.value })} />
    <div className="nb-row"><button className="go" onClick={save}><Save size={16} />{edit ? '고친 내용 저장' : '은행에 저장'}</button>
      {edit && <button className="ghost" onClick={() => onDone()}>취소</button>}</div>
  </div>
}

// 안내·오류 한 줄. 통신 같은 일시적 오류면 "다시 시도" 버튼(iOS 알림처럼 짧게)
function Notice({ msg, retry, onClose }) {
  const ok = /했어요|붙였어요|뺐어요|넣었어요|저장|복사|완료/.test(msg)
  return <div className={`notice ${ok ? 'ok' : 'bad'}`} role={ok ? 'status' : 'alert'}>
    <span>{msg}</span>
    {retry && <button onClick={retry}>다시 시도</button>}
    <button aria-label="닫기" onClick={onClose}><Close size={16} /></button>
  </div>
}

// 퀴즈 시상 선물: 1등부터 순서대로. 최종 순위 화면에서 N등부터 1등까지 선물과 함께 공개된다.
// 게임 끝나고 할 것: 퀴즈 시상(선물 공개) · 랜덤 경품 추첨. 켜고 끄면 바로 저장되고, '선물·경품 정하기'로 펼쳐서 고친다.
const flowSummary = (v) => [
  v.use_awards ? (v.awards_list?.length ? `시상 1~${v.awards_list.length}등` : '시상 1~3등(선물 미정)') : '시상 안 함',
  v.use_prize ? (v.prize_n ? `경품 ${v.prize_n}종 ${v.prize_people}명` : '경품 미등록') : '추첨 안 함',
].join(' · ')
function FlowExtras({ admin, view, setMsg, open: open0 = false }) {
  const [open, setOpen] = useState(open0)
  const set = (k, v) => admin('flow_set', { [k]: v }).catch(() => {})
  return <>
    <p className="group-label">게임 끝나고</p>
    <div className="group">
      <button type="button" className="row-btn" onClick={() => set('awards', !view.use_awards)}><Trophy size={20} />
        <span>퀴즈 시상<small>{view.use_awards ? `1~${view.awards_list?.length || 5}등 · 선물을 보여 주고 ${view.awards_list?.length || 5}등부터 공개` : '최종 순위만 보여 줘요'}</small></span>
        <i className={`ios-switch ${view.use_awards ? 'on' : ''}`} /></button>
      <button type="button" className="row-btn" onClick={() => set('prize', !view.use_prize)}><Gift size={20} />
        <span>랜덤 경품 추첨<small>{view.use_prize ? (view.prize_n ? `${view.prize_n}종 · 모두 ${view.prize_people}명 · 시상자 빼고 입장한 사람 중` : '경품을 아직 안 넣었어요') : '시상 뒤 바로 마무리'}</small></span>
        <i className={`ios-switch ${view.use_prize ? 'on' : ''}`} /></button>
      {(view.use_awards || view.use_prize) && <button type="button" className="row-btn" onClick={() => setOpen((o) => !o)}><SlidersHorizontal size={20} />
        <span>선물 · 경품 정하기<small>등수별 선물, 경품 이름과 인원</small></span><ChevronRight size={18} style={{ transform: open ? 'rotate(90deg)' : 'none', transition: 'transform .2s' }} /></button>}
    </div>
    {open && <p className="host-hint gift-howto">📷 사진 넣기: <Search size={13} /> 누르기 → 사진 길게 눌러 저장 → <ImagePlus size={13} /> 눌러 앨범에서 고르기</p>}
    {open && view.use_awards && <AwardsEditor admin={admin} view={view} />}
    {open && view.use_prize && <PrizePanel admin={admin} view={view} setup />}
  </>
}

// 선물·경품 사진 칸: 누르면 사진 고르기, 있으면 작은 × 로 지우기
// 🔍 는 네이버 이미지 검색을 새 탭으로 연다 → 사진을 길게 눌러 저장 → 사진 칸을 눌러 앨범에서 고른다(폰에서 그대로 됨)
const giftSearchUrl = (name) => `https://m.search.naver.com/search.naver?where=image&query=${encodeURIComponent(name.replace(/^\s*\d+등\s*[·:-]?\s*/, '').trim())}`
function GiftPick({ admin, k, ver, onDone, name = '' }) {
  const src = useGiftImg(k, ver)
  const [busy, setBusy] = useState(false)
  async function pick(file) {
    if (!file) return
    setBusy(true)
    try { await admin('gift_img', { key: k, data: await shrinkGift(file) }); onDone?.() } catch { /* 메시지 표시됨 */ } finally { setBusy(false) }
  }
  return <span className="gift-pick-wrap">
    {name.trim() && <a className="gift-search" href={giftSearchUrl(name)} target="_blank" rel="noreferrer" aria-label={`${name} 사진 검색`}><Search size={16} /></a>}
    <label className="gift-pick" aria-label="선물 사진 고르기">{src ? <img src={src} alt="" /> : busy ? '…' : <ImagePlus size={18} />}
      <input type="file" accept="image/*" onChange={(e) => pick(e.target.files?.[0])} /></label>
    {src && <button type="button" className="gift-del" aria-label="사진 지우기" onClick={() => admin('gift_img', { key: k }).then(() => onDone?.()).catch(() => {})}><Close size={12} /></button>}
  </span>
}

function AwardsEditor({ admin, view }) {
  // 시상 인원과 선물 이름은 바꾸는 즉시 저장(이름은 칸을 벗어날 때). 이름이 비어 있어도 인원은 그대로 센다.
  const src = view.awards_list ?? []
  const [list, setList] = useState(() => (src.length ? src : ['', '', '', '', '']))
  const save = (l) => admin('awards_set', { list: l }).catch(() => {})
  useEffect(() => { if (!src.length) save(list) }, []) // eslint-disable-line -- 처음이면 기본 5명을 저장
  const resize = (n) => { const l = Array.from({ length: n }, (_, i) => list[i] ?? ''); setList(l); save(l) }
  return <div>
    <p className="group-label">🏆 퀴즈 시상 <small>{list.length}명 · 선물 이름과 사진 · 자동 저장</small></p>
    <div className="group aw-edit">
      {list.map((g, i) => <div key={i} className="aw-edit-row"><b className="num">{i + 1}등</b>
        <input value={g} maxLength={30} placeholder="선물 이름 (비워도 돼요)" aria-label={`${i + 1}등 선물`}
          onChange={(e) => setList((l) => l.map((x, k) => (k === i ? e.target.value : x)))} onBlur={() => save(list)} />
        <GiftPick admin={admin} k={`a:${i + 1}`} ver={view.awards_img?.[i]} name={g} /></div>)}
      <div className="aw-edit-foot">
        <span className="lead" style={{ fontSize: 15, margin: 0 }}>시상 인원</span>
        <div className="stepper sm"><button type="button" aria-label="시상 인원 줄이기" disabled={list.length <= 1} onClick={() => resize(list.length - 1)}>−</button>
          <b className="num">{list.length}명</b>
          <button type="button" aria-label="시상 인원 늘리기" disabled={list.length >= 10} onClick={() => resize(list.length + 1)}>+</button></div>
      </div>
    </div>
  </div>
}

// 경품 추첨(로또식)
//  - 정하기(setup): 경품 이름·인원을 바로 고친다(자동 저장). 행사가 끝나도 목록은 남아서 다음엔 고치기만.
//  - 진행(prize 단계): 아래 큰 버튼 한 번에 한 단계(무대에 올리기 → 추첨 → 다음 경품) · 자리에 없으면 '다시 뽑기'
//  - 추첨 대상: 입장한 사람 전원 − 퀴즈 시상자(설정한 시상 등수만큼) − 이미 당첨된 사람
// 진행자에게만 '특별상'으로 보이는 경품(화면엔 이름만, 특별상은 진행자가 말로 소개)
const SPECIAL = /특별상|크리스마스\s*트리/
function PrizePanel({ admin, view, setup = false }) {
  const [list, setList] = useState([])
  const load = () => admin('prize_list').then(setList).catch(() => {})
  useEffect(() => { load() }, [view.prize?.drawn_at, view.phase]) // eslint-disable-line
  const cur = view.phase === 'prize' ? view.prize?.id : null
  const excl = view.use_awards ? (view.awards_list?.length || 3) : 0   // 시상 인원(설정값) 그대로
  const people = list.reduce((n, p) => n + p.cnt, 0)
  const save = (p, patch) => { setList((l) => l.map((x) => (x.id === p.id ? { ...x, ...patch } : x))); admin('prize_update', { id: p.id, ...patch }).catch(() => {}) }
  async function draw(p, redraw = false) {
    if (redraw && !(await ask(`'${p.name}'을(를) 다시 뽑을까요?\n지난 당첨자는 다시 뽑히지 않아요(자리에 없을 때).`, { ok: '다시 뽑기' }))) return
    try { await admin('prize_draw', { id: p.id, redraw }); load() } catch { /* 메시지 표시됨 */ }
  }
  const rule = `입장한 사람 전원${excl ? ` · 퀴즈 시상 ${excl}명 제외` : ''} · 한 사람은 한 번만`
  if (!setup) return <div className="prize-panel">
    <p className="group-label">🎁 랜덤 경품 추첨 <small>아래 버튼으로 하나씩 · {rule}</small></p>
    <div className="group">
      {list.map((p, i) => <div key={p.id} className={`pz-row ${cur === p.id ? 'on' : ''}`}>
        <div className="pz-main">{!/^(\d+등|특별상)/.test(p.name) && <small className="num" style={{ color: 'var(--beer)', marginRight: 6 }}>{SPECIAL.test(p.name) ? '특별상' : `${list.slice(i).filter((x) => !SPECIAL.test(x.name)).length}등`}</small>}<b>{p.name}</b> <small className="num">{p.cnt}명</small>
          {p.drawn && <small className="pz-win">{p.winners.join(', ')}</small>}</div>
        <div className="pz-btns">
          {!p.drawn ? <small className="pz-win">{cur === p.id ? '지금 차례' : '대기'}</small> : <button className="ghost" onClick={() => draw(p, true)}>다시 뽑기</button>}
        </div>
      </div>)}
    </div>
  </div>
  return <div className="prize-panel">
    <p className="group-label">🎁 랜덤 경품 <small>이름·사진·인원 · 모두 {people}명 · 위에서부터 차례로 추첨</small></p>
    <div className="group pz-edit">
      {list.map((p) => <div key={p.id} className="pz-edit-row">
        <GiftPick admin={admin} k={`p:${p.id}`} ver={p.img} onDone={load} name={p.name} />
        <input defaultValue={p.name} maxLength={30} disabled={p.drawn} aria-label="경품 이름" onBlur={(e) => e.target.value.trim() && e.target.value !== p.name && save(p, { name: e.target.value })} />
        <div className="stepper sm"><button type="button" disabled={p.drawn || p.cnt <= 1} aria-label="인원 줄이기" onClick={() => save(p, { cnt: p.cnt - 1 })}>−</button>
          <b className="num">{p.cnt}명</b><button type="button" disabled={p.drawn || p.cnt >= 20} aria-label="인원 늘리기" onClick={() => save(p, { cnt: p.cnt + 1 })}>+</button></div>
        {p.drawn ? <small className="pz-win">추첨됨</small> : <button type="button" className="icon-del" aria-label="경품 지우기" onClick={() => admin('prize_remove', { id: p.id }).then(load).catch(() => {})}><Trash2 size={16} /></button>}
      </div>)}
      <button type="button" className="row-btn pz-add-row" onClick={() => admin('prize_add', { name: `경품 ${list.length + 1}`, cnt: 1 }).then(load).catch(() => {})}><Plus size={20} /><span>경품 추가</span></button>
    </div>
    <p className="pz-rule">{rule}</p>
    {list.some((p) => p.drawn) && <button type="button" className="ghost" style={{ marginTop: 6 }} onClick={async () => (await ask('추첨 결과를 지울까요?\n경품 목록은 그대로 남아요.', { ok: '지우기' })) && admin('prize_reset').then(load).catch(() => {})}>추첨 결과 지우기 (다음 행사용)</button>}
  </div>
}
