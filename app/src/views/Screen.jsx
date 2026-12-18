import { useEffect, useRef, useState } from 'react'
import QRCode from 'qrcode'
import { Beer, Flame, Gift, Maximize, MessageCircle, Minimize, Music, Trophy, Users, Vote, Volume2, VolumeX, Zap } from 'lucide-react'
import { QImage, NetBanner } from './Phone'
import { RankSwap } from '../lib/rankswap'
import { rk } from '../lib/supabase'
import { BetTag, BonusTags } from '../lib/bettag'
import ScreenSong from './ScreenSong'
import { CaptionScreen } from './Caption'
import { DEMO } from '../lib/demo'
import PrizeStage, { AwardStage } from './Prize'
import { startScreenFit } from '../lib/fit'
import { useCountdown, useView } from '../lib/useView'
import { useRoom } from '../lib/room'
import { slideOn, ScheduleSlide } from '../lib/slides'
import { fmt, options, isCorrect, REACT_EMOJI, numLabel, isNear, useRevealStep, useRankMotion, CountUp, revealScenes, scenesMs, cornerInfo, teamRank, rateOf, rateAvg, qTeam, isAward, isTeamAward, multTag } from '../lib/ui'
import { serverNow } from '../lib/clock'
import { fx, unlockAudio, audioReady, sfxOn, setSfxOn } from '../lib/fx'

// TV·빔프로젝터용. 1.5초마다 갱신해 제출 인원이 실시간으로 올라간다.
export default function Screen() {
  const { view, error } = useView(null, 1500)
  useEffect(() => startScreenFit(), [])
  const banner = error && view ? <NetBanner /> : null
  if (!view) return <div className="screen"><h1>한잔 퀴즈</h1><p className="lead">{error ? '연결 중…' : '불러오는 중…'}</p></div>
  return <>{banner}{!DEMO && <ScreenSong view={view} />}{!DEMO && <SfxChip />}{!DEMO && <FullChip />}<ScreenSfx view={view} />{['q', 'answer'].includes(view.phase) && !slideOn(view) && <JoinQR view={view} />}{slideOn(view) ? <ScheduleSlide view={view} extra={<JoinQR view={view} />} bigQR={<SlideQR />} /> : (() => { switch (view.phase) {
    case 'lobby': return <Lobby view={view} />
    case 'bet': return <BetBoard view={view} />
    case 'q': case 'answer': return <QBoard view={view} />
    case 'final': return <Final view={view} />
    case 'draw': return <Draw view={view} />
    case 'end': return <End view={view} />
    case 'prize': return <div className="screen"><PrizeStage view={view} /></div>
    default: return null
  } })()}</>
}

function Head({ left, right }) {
  return <div className="screen-head"><span className="round">{left}</span><span className="num">{right}</span></div>
}

// 전체 화면: 주소창·탭 없이 빔에 꽉 차게. 켜 두면 버튼은 흐리게 숨어 있다가 마우스를 올리면 보인다. 키보드 F 로도 켜고 끈다.
function FullChip() {
  const isFull = () => !!(document.fullscreenElement || document.webkitFullscreenElement)
  const [full, setFull] = useState(isFull)
  const can = !!(document.documentElement.requestFullscreen || document.documentElement.webkitRequestFullscreen)
  const toggle = () => {
    try {
      if (isFull()) (document.exitFullscreen || document.webkitExitFullscreen).call(document)
      else { const el = document.documentElement; (el.requestFullscreen || el.webkitRequestFullscreen).call(el) }
    } catch { /* 브라우저가 막으면 그대로 */ }
  }
  useEffect(() => {
    const f = () => setFull(isFull())
    const k = (e) => { if ((e.key === 'f' || e.key === 'F') && !e.metaKey && !e.ctrlKey && !/INPUT|TEXTAREA/.test(e.target?.tagName)) toggle() }
    document.addEventListener('fullscreenchange', f); document.addEventListener('webkitfullscreenchange', f); addEventListener('keydown', k)
    return () => { document.removeEventListener('fullscreenchange', f); document.removeEventListener('webkitfullscreenchange', f); removeEventListener('keydown', k) }
  }, [])
  if (!can) return null
  return <button className={`fs-chip ${full ? 'on' : ''}`} onClick={toggle} title="키보드 F 로도 켜고 끌 수 있어요">
    {full ? <Minimize size={16} /> : <Maximize size={18} />}{full ? '전체 화면 끄기' : '전체 화면'}</button>
}

// 빔 효과음 켜기: 브라우저는 한 번 눌러야 소리를 허락한다. 노트북을 스피커(HDMI·블루투스)에 연결해 두면 끝.
function SfxChip() {
  const [, re] = useState(0)
  useEffect(() => { const t = setInterval(() => re((n) => n + 1), 1500); return () => clearInterval(t) }, [])
  const ready = audioReady(), on = sfxOn()
  if (!ready) return <button className="sfx-chip big" onClick={() => { unlockAudio(); setSfxOn(true); setTimeout(() => { fx.ding(); re((n) => n + 1) }, 80) }}><Volume2 size={18} />소리 켜기</button>
  return <button className={`sfx-chip ${on ? '' : 'off'}`} onClick={() => { setSfxOn(!on); re((n) => n + 1); if (!on) setTimeout(() => fx.ding(), 50) }}>
    {on ? <Volume2 size={16} /> : <VolumeX size={16} />}소리 {on ? '켬' : '끔 (음소거)'}</button>
}

// 단계가 바뀔 때 빔에서 나는 효과음(문제 시작·마지막 5초 째깍·땡·정답 공개·베팅·마무리·입장)
// 연습 모드(#/sim)에서도 같은 소리를 낸다.
export function ScreenSfx({ view }) {
  const prev = useRef(null)
  const left = useCountdown(view.phase === 'q' ? (view.song_wait ? 'hold' : view.q_started_at) : null, view.question?.limit_sec ?? 15)
  const lastSec = useRef(null)
  useEffect(() => {
    if (view.phase !== 'q') { lastSec.current = null; return }
    const s = Math.ceil(left)
    if (lastSec.current != null && s !== lastSec.current) {
      if (s <= 5 && s > 0) fx.urgent(s <= 2)
      else if (s > 5) fx.tickTock(s % 2 === 0)
      else if (s === 0 && lastSec.current > 0) fx.timeUp()
    }
    lastSec.current = s
  }, [Math.ceil(left), view.phase]) // eslint-disable-line
  useEffect(() => {
    const p = prev.current
    const cv = !!view.question?.cap_vote
    prev.current = { phase: view.phase, qi: view.qi, players: view.players, cv }
    if (!p) return                               // 화면을 처음 열었을 때는 조용히
    if (view.phase === 'q' && p.phase === 'q' && p.qi === view.qi && cv && !p.cv) fx.open()   // 제목학원 투표 열림
    if (p.phase !== view.phase || p.qi !== view.qi) {
      if (view.phase === 'q') fx.open()
      else if (view.phase === 'answer') { if (view.question?.type !== 'caption') fx.tada() }   // 제목학원은 두구두구 연출이 따로 낸다
      else if (view.phase === 'bet') fx.heartbeat()
      else if (view.phase === 'end') fx.bigFanfare()
      else if (view.phase === 'lobby' && p.phase !== 'lobby') fx.ding()
    } else if (view.phase === 'lobby' && view.players > p.players) fx.join()
  }, [view.phase, view.qi, view.players, view.question?.cap_vote])
  return null
}

function useJoinQR() {
  const [qr, setQr] = useState(null)
  const url = location.href.split('#')[0]
  useEffect(() => { QRCode.toDataURL(url, { width: 560, margin: 0, color: { dark: '#0d0f14' } }).then(setQr) }, [url])
  return qr
}

function SlideQR() {
  const qr = useJoinQR()
  return qr ? <img src={qr} alt="입장 QR 코드" width={300} height={300} /> : null
}

// 게임 중에도 오른쪽 아래에 작은 입장 QR + 참여 인원: 늦게 온 사람도 바로 찍고 들어온다
function JoinQR({ view }) {
  const qr = useJoinQR()
  return <div className="join-qr">
    {qr && <img src={qr} alt="입장 QR 코드" width={96} height={96} />}
    <div><b>지금 입장 OK</b><span className="num"><Users size={13} />{view.players}명</span></div>
  </div>
}

function Lobby({ view }) {
  const qr = useJoinQR()
  const team = teamRank(view.roster)
  useEffect(() => { try { localStorage.removeItem(rk('hq-rates')) } catch { /* 없음 */ } }, [])   // 새 게임이면 지난 채점 순위는 지운다
  const room = useRoom()
  return <div className="screen">
    <Head left={<><Beer size={30} />한잔 퀴즈</>} right={team ? '팀전' : '개인전'} />
    <div className="lobby">
      <div className="qr">{qr && <img src={qr} alt="입장 QR 코드" width={340} height={340} style={{ display: 'block' }} />}</div>
      <div style={{ display: 'grid', gap: 14 }}>
        <h1>QR 찍고<br />닉네임만 적으면 끝</h1>
        {team && <p className="room-code"><span>닉네임은 '1팀 이름'처럼 팀 번호부터!</span></p>}
        <div style={{ display: 'flex', alignItems: 'baseline', gap: 16 }}>
          <span className="count num">{view.players}</span>
          <span style={{ fontSize: 40, fontWeight: 700, color: 'var(--mute)' }}>명 입장</span>
        </div>
        {room && <p className="room-code">{room.name && <span>{room.name}</span>}<em>방 코드 <b>{room.code}</b></em></p>}
      </div>
    </div>
  </div>
}

function Board({ rows, limit = 10, motion = null }) {
  const m = useRankMotion(motion ?? 'none')
  return <div className="board">{rows.slice(0, limit).map((p, i) => {
    const d = p.prev_rank ? p.prev_rank - p.rank : 0
    return <div key={p.name} className={`row ${p.rank === 1 ? 'first' : ''} ${motion && m.moved && d > 0 ? 'rise-up' : ''}`} style={motion ? { ...m.style(p), animation: 'none' } : { animationDelay: `${i * 40}ms` }}>
      <span className="rk num">{p.rank}</span>
      <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{p.name} <BetTag pct={p.bet} /> <BonusTags b={p.bonus} /> {(!motion || m.moved) && (d > 0 ? <em className="mv up">▲{d}</em> : d < 0 ? <em className="mv down">▼{-d}</em> : null)}</span>
      <span className={`gain num ${p.gain < 0 ? 'neg' : ''}`}>{p.gain > 0 ? `+${fmt(p.gain)}` : p.gain < 0 ? fmt(p.gain) : ''}</span>
      <span className="sc num">{motion ? <CountUp from={p.score - (p.gain ?? 0)} to={p.score} /> : fmt(p.score)}</span>
    </div>
  })}</div>
}


function BetBoard({ view }) {
  const b = view.bets ?? {}
  return <div className="screen">
    <Head left={<><Flame size={30} />마지막 베팅</>} right={`${view.players}명`} />
    <h1>마지막 문제, 얼마나 거시겠습니까?</h1>
    <p className="screen-rule"><Flame size={30} />마지막 문제라 난이도가 높을 수 있어요. 신중하게 거세요!</p>
    <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 18 }}>
      {[['100', '올인', 'var(--x)'], ['50', '반만', 'var(--beer)'], ['0', '안 걸기', 'var(--mute)']].map(([k, l, c]) => (
        <div key={k} className="panel" style={{ textAlign: 'center', fontSize: 34, fontWeight: 700 }}>{l}
          <div className="num" style={{ fontSize: 110, fontWeight: 900, color: c, lineHeight: 1.1 }}>{b[k] ?? 0}</div></div>))}
    </div>
    <Board rows={view.ranking} limit={5} />
  </div>
}

function QBoard({ view }) {
  const q = view.question
  const left = useCountdown(view.song_wait ? 'hold' : view.q_started_at, q.limit_sec)
  const revealed = view.phase === 'answer'
  // 초성 퀴즈는 참가자 폰처럼 보기를 5초 늦게 보여 준다
  const late = !revealed && String(q.q).startsWith('초성') ? Math.max(0, 5 - (q.limit_sec - left)) : 0
  const many = revealed && (q.alt ?? []).length > 0
  // 정답 공개 뒤 장면: 정답 → 이번 문제 TOP 5 → 누적 순위 → (절반이면) 중간 순위 → (새 코너면) 코너 소개
  const scenes = revealed ? revealScenes(view) : ['ans']
  const [stepN] = useRevealStep(revealed ? `r${q.idx}` : `q${q.idx}`, scenes.length, scenesMs(scenes), revealed ? view.phase_at : null)
  const scene = scenes[Math.min(stepN, scenes.length - 1)]
  const step = scene === 'top' ? 1 : scene === 'total' ? 2 : scene === 'ans' ? 0 : 3
  const lastScene = useRef(scene)
  useEffect(() => {
    // TOP 5 → 한 줄씩 톡톡 / 누적 순위 → 자리 바뀔 때 휙 + 점수 올라가는 동안 카운트
    if (revealed && scene !== lastScene.current) {
      if (scene === 'top') { fx.swoosh(); fx.rankPops(Math.min(5, (view.round_top ?? []).length), 0.15) }
      if (scene === 'total') { fx.swoosh(); fx.swoosh(1.8); fx.countUp(1.85, 1.4) }
      if (scene === 'mid') { fx.swoosh(); fx.pop(0.5); fx.pop(1.7); fx.drumroll(1.1, 1.9) }
      if (scene === 'corner') { fx.open() }
      if (scene === 'team') { fx.swoosh(); fx.pop(0.6) }
      if (scene === 'x2') { fx.swoosh(); fx.drumroll(0.3, 1.6) }
    }
    lastScene.current = scene
  }, [scene, revealed])
  if (revealed && scene === 'bridge') return <div className="screen bridge-screen">
    <div className="bridge-badge">연습 끝!</div>
    <h1>이제 진짜 시작합니다</h1>
    <p>지금부터 점수가 들어가요 · 모두 0점에서 출발 · 빨리 맞힐수록 최대 1,000점</p>
    {view.next_corner && <p className="bridge-first">첫 코너 · <b>{cornerInfo(view.next_corner).emoji} {view.next_corner.round}</b></p>}
  </div>
  if (revealed && scene === 'team') return <TeamBoard view={view} />
  if (revealed && scene === 'mid') return <MidRank view={view} />
  if (revealed && scene === 'corner') return <Corner view={view} />
  if (revealed && scene === 'x2') return <div className="screen bridge-screen corner-screen x2-screen">
    <div className="bridge-badge">NEXT</div>
    <div className="corner-emoji">⚡</div>
    <h1>다음 문제는 점수 2배!</h1>
    <p>맞히면 이번 문제 점수가 두 배! 난이도도 한 단계 올라가요</p>
    <p className="corner-n">역전 찬스! 집중하세요</p>
  </div>
  if (q.type === 'caption' && (!revealed || scene === 'cap')) return <CaptionScreen view={view} left={left}
    head={<Head left={<>{q.x2 && <Zap size={30} />}{q.practice ? '연습 문제 · 점수 없음' : q.round || '제목학원'}</>} right={q.practice ? `연습 ${view.pno ?? q.idx + 1}/${view.practice_n}` : `Q${view.qno ?? q.idx + 1 - (view.practice_n ?? 0)} / ${view.qn ?? view.total_q - (view.practice_n ?? 0)}`} />} />
  const award = isAward(q), hush = q.secret && revealed
  if (isTeamAward(q) && revealed) { const teams = teamRank(view.roster ?? view.ranking); if (teams) return <TeamPodium view={view} teams={teams} /> }
  return <div className="screen">
    <Head left={<>{q.is_bet && <Flame size={30} />}{q.x2 && <Zap size={30} />}{q.practice ? '연습 문제 · 점수 없음' : q.round}</>} right={q.practice ? `연습 ${view.pno ?? q.idx + 1}/${view.practice_n}` : award ? '🏆 시상' : q.type === 'poll' ? '투표' : `Q${view.qno ?? q.idx + 1 - (view.practice_n ?? 0)} / ${view.qn ?? view.total_q - (view.practice_n ?? 0)}`} />
    <h1 className={revealed && step > 0 ? 'h-small' : ''}>{q.q}</h1>
    {q.type === 'survey' && <p className="screen-rule"><Vote size={30} />다수결! 가장 많은 사람이 고른 답이 정답</p>}
    {q.type === 'minority' && <p className="screen-rule"><Vote size={30} />소수결! 가장 적은 사람이 고른 답이 정답</p>}
    {q.x2 && !revealed && <p className="screen-rule x2-rule"><Zap size={30} />점수 2배 문제! 맞히면 점수 두 배</p>}
    {award && !revealed && <p className="screen-rule x2-rule"><Trophy size={30} />두구두구… 곧 결과 공개!</p>}
    {q.type === 'poll' && !award && !hush && <p className="screen-rule"><Vote size={30} />{rateOf(q) ? `채점! 폰에서 점수를 골라 주세요${qTeam(q) ? ` · ${qTeam(q)}은 자기 팀이라 빠져요` : ''}` : '투표! 정답 없이 점수에 영향 없어요'}</p>}
    {q.music && !revealed && <p className="screen-rule"><Music size={30} />{view.song_wait ? '곧 노래가 나와요! 귀 기울여 주세요' : '노래를 잘 들어 보세요!'}</p>}
    {/* 사진 문제: 왼쪽 사진, 오른쪽 타이머·보기 (한 화면에) */}
    <div className={(q.has_image || q.reveal) && !(revealed && step > 0) ? 'img-split' : 'no-split'}>
    {(q.has_image || q.reveal) && !(revealed && step > 0) && <div className="screen-img"><QImage q={q} left={revealed ? 0 : left} /></div>}
    <div className="split-right">
    {!revealed && <div className={`screen-timer ${left <= 5 ? 'hurry' : ''}`}>
      <span className="sec num">{Math.ceil(left)}</span>
      <span className="sub num">{award ? '두구두구…' : `${view.submitted} / ${view.players}명 제출`}</span></div>}
    <div className="q-main" style={{ display: revealed && step > 0 ? 'none' : undefined }}><div>
    {(q.hints ?? []).length > 0 && <ScreenHints q={q} left={left} revealed={revealed} />}
    {isNear(q) ? <div className="screen-num">{revealed
        ? <><div className="big num">{q.type === 'unique' ? (q.answer != null ? `승리 숫자 ${q.answer}` : '모두 겹쳤어요! 승자 없음') : `정답 ${numLabel(q, q.answer)}`}</div>
            <div className="near-top">{(view.near?.top ?? []).map((t, i) => <span key={i} className="num">{['🥇', '🥈', '🥉'][i]} {t.name} · {numLabel(q, t.v)}</span>)}</div>
            {view.near && (q.type === 'unique' ? (view.near.dup ?? []).length > 0 && <small className="num">겹쳐서 탈락: {view.near.dup.map((d) => `${d.v}(${d.n}명)`).join(', ')}</small> : <small className="num">{view.near.n}명 평균 {numLabel(q, view.near.avg)}</small>)}</>
        : <div className="big">{q.type === 'stop' ? `폰에서 ${(q.answer ?? 10000) / 1000}초에 STOP! 가장 가까운 사람이 정답` : q.type === 'unique' ? '1~100 중 하나! 아무도 안 겹친 가장 작은 숫자가 승리' : '숫자로 맞혀요! 가장 가까운 사람이 정답'}</div>}</div> :
        (late > 0 ? <div className="screen-late"><b className="num">{Math.ceil(late)}</b>초성 퀴즈! 보기는 잠시 뒤에 나와요</div>
    : hush ? <div className="screen-late"><b>🤫</b>투표 마감! {view.submitted}명 참여 · 결과는 시상식에서 공개해요</div>
    : award && !revealed && (rateOf(q) || isTeamAward(q)) ? <div className="screen-late"><b>🥁</b>{isTeamAward(q) ? '퀴즈 대결 1등 팀은…' : `${qTeam(q) ?? ''} 요리 점수는…`}</div>
    : revealed && rateOf(q) ? null : <div className={`screen-choices ${(q.opts?.length ?? 0) > 8 ? 'many m5' : (q.opts?.length ?? 0) > 6 ? 'many' : ''}`}>
      {options(q).map(([label, k, bg, dark], i) => {
        const win = revealed && isCorrect(q, i)
        return <div key={i} className={`screen-choice ${q.type === 'ox' ? 'ox' : ''} ${dark ? 'dark' : ''} ${revealed && q.answer != null ? (win ? 'win' : 'dim') : ''}`} style={{ background: bg }}>
          {q.type !== 'ox' && <span className="num" style={{ opacity: 0.7 }}>{k}</span>}{label}
          {revealed && <span className="n num">{view.dist?.[i] ?? 0}명</span>}
        </div>
      })}
    </div>)}
    {revealed && <>
      {many && <div className="screen-note"><MessageCircle size={36} color="var(--soju)" />{q.type === 'poll' ? '공동 수상! 같은 표를 받았어요' : '정답이 여러 개예요! 같은 수로 동률이거나 추가로 인정된 답'}</div>}
      {rateOf(q) && !hush && <RateBoard view={view} q={q} />}
      {q.note && <div className="screen-note"><MessageCircle size={36} color="var(--beer)" />{q.note}</div>}
    </>}
    </div>
    </div>
    </div></div>
    {revealed && step === 1 && <div className="split-board big-board"><p className="board-title">⚡ 이번 문제 TOP 5</p><Board rows={(view.round_top ?? []).map((p, i) => ({ ...p, rank: i + 1, score: p.gain, gain: 0, prev_rank: null }))} limit={5} /></div>}
    {revealed && step === 2 && <div className="split-board big-board"><TotalSwap view={view} /></div>}
  </div>
}

// 중간 순위 발표: 3등 → 2등 → 1등(두구두구) 순서로 올라오고, 아래에 4~8등과 '아직 역전 가능' 한 줄
function MidRank({ view }) {
  const [a, b, c] = view.ranking
  const slot = (p, cls, place) => p
    ? <div className={cls}><span className="pl num">{place}</span><span className="nm">{p.name}</span><span className="pt num">{fmt(p.score)}점</span></div>
    : <div className={cls} />
  const rest = view.ranking.slice(3, 8)
  const gap = a && rest.length ? a.score - rest[rest.length - 1].score : null
  return <div className="screen mid-rank">
    <Head left={<><Trophy size={30} />중간 순위 발표</>} right={`남은 문제 ${view.left_q}개`} />
    <h1 className="mid-title">절반 왔어요! 지금 TOP 3는?</h1>
    <div className="podium mid-podium reveal">{slot(b, 'p2', 2)}{slot(a, 'p1', 1)}{slot(c, 'p3', 3)}</div>
    {rest.length > 0 && <div className="mid-rest late-in">{rest.map((p) => <span key={p.rank + p.name} className="num"><b>{p.rank}</b> {p.name}</span>)}</div>}
    <p className="mid-foot late-in">{gap != null ? `1등과 ${rest[rest.length - 1].rank}등 차이 ${fmt(gap)}점 · ` : ''}남은 {view.left_q}문제면 충분히 뒤집혀요!</p>
  </div>
}

// 코너 소개: 다음 문제부터 새 코너. 이름 + 한 줄 설명 + 몇 문제인지
function Corner({ view }) {
  const c = cornerInfo(view.next_corner)
  return <div className="screen bridge-screen corner-screen">
    <div className="bridge-badge">NEXT 코너</div>
    <div className="corner-emoji">{c.emoji}</div>
    <h1>{c.round}</h1>
    <p>{c.desc}</p>
    <p className="corner-n num">{c.count} · 진행자가 문제를 열면 바로 시작!</p>
  </div>
}

function Final({ view }) {
  const teams = teamRank(view.roster ?? view.ranking)
  if (teams) return <TeamPodium view={view} teams={teams} />
  return view.awards?.length ? <div className="screen"><AwardStage view={view} /></div> : <Podium view={view} />
}
function Podium({ view }) {
  const [a, b, c] = view.ranking
  const slot = (p, cls, place) => p
    ? <div className={cls}><span className="pl num">{place}</span><span className="nm">{p.name}</span><span className="pt num">{fmt(p.score)}점</span></div>
    : <div className={cls} />
  return <div className="screen">
    <Head left={<><Trophy size={30} />최종 순위</>} right={`${view.players}명 참여`} />
    <div className="podium reveal">{slot(b, 'p2', 2)}{slot(a, 'p1', 1)}{slot(c, 'p3', 3)}</div>
    <Board rows={view.ranking.slice(3)} limit={innerHeight < 800 ? 3 : 5} />
  </div>
}

// 팀전 최종: 팀 점수 합산 시상대
function TeamPodium({ view, teams }) {
  const [a, b, c] = teams
  const slot = (t, cls) => t
    ? <div className={cls}><span className="pl num">{t.rank}위</span><span className="nm">{t.name}</span><span className="pt num">{fmt(t.score)}점</span><span className="tm">{t.members.join(' · ')}{multTag(t) && ` · ${t.size}명이라 ${multTag(t)}`}</span></div>
    : <div className={cls} />
  return <div className="screen">
    <Head left={<><Trophy size={30} />팀 최종 순위</>} right={`${teams.length}팀 · ${view.players}명`} />
    <div className="podium reveal">{slot(b, 'p2')}{slot(a, 'p1')}{slot(c, 'p3')}</div>
    {teams.length > 3 && <div className="team-strip">{teams.slice(3).map((t) => <span key={t.name}><b>{t.rank}위 {t.name}</b> {fmt(t.score)}점 {multTag(t)}</span>)}</div>}
  </div>
}

// 서버가 뽑은 당첨자를 3초간 이름 룰렛으로 돌린 뒤 공개
function Draw({ view: v }) {
  const view = { ...v, winner: v.winners?.[0] ?? null }
  const [shown, setShown] = useState(null)
  useEffect(() => {
    if (!view.winner) { setShown(null); return }
    const names = view.spin?.length ? view.spin : [view.winner.name]
    const started = Date.parse(view.drawn_at)
    let k = 0
    const t = setInterval(() => {
      if (serverNow() - started > 3000) { setShown('done'); clearInterval(t) } else setShown(names[k++ % names.length])
    }, 85)
    return () => clearInterval(t)
  }, [view.drawn_at]) // eslint-disable-line
  const done = shown === 'done'
  return <div className="screen">
    <Head left={<><Gift size={30} />행운의 추첨</>} right={`${view.drawn}명 당첨`} />
    <div style={{ flex: 1, display: 'grid', alignContent: 'center' }}>
      <div className={`wheel ${done ? 'done' : ''}`}>{!view.winner ? '두근두근' : done ? (v.winners ?? []).map((w) => w.name).join(' · ') : shown}</div>
      {done && <p className="title" style={{ textAlign: 'center' }}>축하합니다! 선물은 끝나고 진행자에게 받아 가세요</p>}
    </div>
  </div>
}

// 마무리: 진행자가 쓴 인사말만 크게 (순위는 시상에서 이미 발표)
function End({ view }) {
  // 팀전: 개인 점수 순서 = 참가 경품 고르는 순서
  const rows = view.roster ?? view.ranking ?? []
  const teams = teamRank(rows)
  // 마무리 장표: 진행자가 '마무리 장표 띄우기'를 누르면(인사말이 🎄로 시작) 오늘을 정리하는 한 장
  if (/^🎄/.test(view.end_msg ?? '')) return <div className="screen outro-screen">
    <div className="outro-badge">🎄 2026 채티 송년회</div>
    <h1>{view.end_msg.replace(/^🎄\s*/, '') || '올해도 함께해 줘서 고마워요'}</h1>
    <div className="outro-stats">
      {teams && <div><span>🏆 퀴즈 1등 팀</span><b>{teams[0].name}</b><small>{teams[0].members.join(' · ')}</small></div>}
      {rows[0] && <div><span>👑 개인 1위</span><b>{String(rows[0].name).replace(/^\s*\d{1,2}\s*팀\s*/, '')}</b><small className="num">{fmt(rows[0].score)}점</small></div>}
      <div><span>💛 함께한 시간</span><b className="num">525,600분</b><small>그중 오늘이 최고였길</small></div>
    </div>
    <p className="outro-foot">2027년에도 채티 💛 · 📸 이제 단체사진 찍어요!</p>
  </div>
  if (teams) return <div className="screen">
    <Head left={<><Gift size={30} />참가 경품 고르는 순서</>} right={`${view.players}명 · 개인 점수 순`} />
    <p className="screen-rule"><Gift size={30} />1위부터 하나씩! 손난로 · 칫솔 살균기 중 골라 가세요</p>
    <div className="pick-order">{rows.map((p, i) => <div key={i} className={i < 3 ? 'top' : ''}><b className="num">{i + 1}</b><span>{p.name}</span><em className="num">{fmt(p.score)}점</em></div>)}</div>
  </div>
  return <div className="screen">
    <Head left={<><Beer size={30} />한잔 퀴즈</>} right={`${view.players}명 참여`} />
    <div className="end-screen-msg">
      <div className="corner-emoji">🍻</div>
      <h1>{view.end_msg}</h1>
      <p>퀴즈는 끝났지만 본타임은 이제부터! 🍻</p>
    </div>
  </div>
}

// 누적 순위: 직전 순위를 먼저 보여 주고 위아래로 자리를 바꾼다
function TotalSwap({ view }) {
  const [ph, setPh] = useState('before')
  return <>
    <p className="board-title">👑 누적 순위</p>
    <TeamStrip view={view} />
    <RankSwap rows={view.ranking} keyId={`${view.qi}`} rowH={Math.max(40, Math.min(62, Math.floor((innerHeight - 280) / 5) - 10))} gap={10} onPhase={setPh} render={(p, r) =>
      <div className={`row ${r.rank === 1 ? 'first' : ''}`} style={{ animation: 'none', height: '100%' }}>
        <span className="rk num">{r.rank}</span>
        <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{p.name} <BetTag pct={p.bet} /> {r.phase === 'after' && <BonusTags b={p.bonus} />} {r.phase === 'after' && (r.d > 0 ? <em className="mv up">▲{r.d}</em> : r.d < 0 ? <em className="mv down">▼{-r.d}</em> : null)}</span>
        <span className={`gain num ${p.gain < 0 ? 'neg' : ''}`}>{r.phase === 'after' && p.gain ? `${p.gain > 0 ? '+' : ''}${fmt(p.gain)}` : ''}</span>
        <span className="sc num">{r.score}</span>
      </div>} />
  </>
}

// 채점 투표 결과: 이번 평균 + 같은 코너에서 앞서 채점한 팀들과 순위(빔 브라우저에 기억)
function RateBoard({ view, q }) {
  const r = rateAvg(q, view.dist)
  const key = rk('hq-rates')
  const name = qTeam(q) ?? q.q
  let all = {}
  try { all = JSON.parse(localStorage.getItem(key) || '{}') } catch { /* 없음 */ }
  const mine = { ...(all[q.round] ?? {}) }
  if (r) mine[name] = r.avg
  useEffect(() => {
    if (!r) return
    try { localStorage.setItem(key, JSON.stringify({ ...all, [q.round]: mine })) } catch { /* 저장 못 해도 화면은 그대로 */ }
  }, [r?.avg, r?.n]) // eslint-disable-line
  const rows = Object.entries(mine).sort((a, b) => b[1] - a[1])
  return <div className="rate-board">
    <div className="rate-now"><small>{name} 평균</small><b className="num">{r ? r.avg.toFixed(1) : '-'}<em>점</em></b><small className="num">{r ? `${r.n}명 채점` : '채점 없음'}</small></div>
    {rows.length > 1 && <div className="rate-rank">{rows.map(([n, v], i) => <span key={n} className={i === 0 ? 'first' : ''}><b>{i + 1}위 {n}</b> {v.toFixed(1)}점</span>)}</div>}
  </div>
}

// 팀전이면 누적 순위 위에 팀 합산 한 줄
// 팀 순위 크게: 코너가 끝날 때 마지막 장면. 1등 팀은 금색, 팀원·인원 보정까지
function TeamBoard({ view }) {
  const teams = teamRank(view.roster ?? view.ranking) ?? []
  const gap = teams.length > 1 ? teams[0].score - teams[1].score : 0
  return <div className="screen team-board">
    <Head left={<><Trophy size={30} />팀 순위</>} right={view.left_q ? `남은 문제 ${view.left_q}개` : '최종'} />
    <div className="tb-list">{teams.map((t, i) => <div key={t.name} className={`tb-row ${t.rank === 1 ? 'first' : ''}`} style={{ animationDelay: `${(teams.length - 1 - i) * 0.35}s` }}>
      <span className="tb-rk num">{t.rank}위</span>
      <span className="tb-nm"><b>{t.name}</b><small>{t.members.join(' · ')}{multTag(t) && ` · ${t.size}명이라 ${multTag(t)}`}</small></span>
      <span className="tb-sc num">{fmt(t.score)}점</span>
    </div>)}</div>
    {teams.length > 1 && <p className="tb-foot">{gap > 0 ? `1위와 2위 차이 ${fmt(gap)}점 · 아직 뒤집을 수 있어요!` : '공동 1위! 다음 코너에서 갈려요'}</p>}
  </div>
}

function TeamStrip({ view }) {
  const teams = teamRank(view.roster ?? view.ranking)
  return teams && <div className="team-strip">{teams.map((t) => <span key={t.name} className={t.rank === 1 ? 'first' : ''}><b>{t.rank}위 {t.name}</b> {fmt(t.score)}점{multTag(t) && <small> {multTag(t)}</small>}</span>)}</div>
}

function ScreenHints({ q, left, revealed }) {
  const hs = q.hints ?? []
  const each = Math.max(2, (q.limit_sec - 4) / hs.length)
  const n = revealed ? hs.length : Math.min(hs.length, 1 + Math.floor((q.limit_sec - left) / each))
  return <div className="hints screen-hints">{hs.map((h, i) => <span key={i} className={i < n ? 'on' : ''}>{i < n ? h : '?'}</span>)}</div>
}
