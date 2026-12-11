import { useCallback, useEffect, useState } from 'react'
import { ChevronLeft, ChevronRight, RotateCcw, Trash2 } from 'lucide-react'
import { rpc } from '../lib/supabase'
import { ask, ConfirmHost } from '../lib/confirm'
import { DRESS, ORDER, ROUNDS, TEAMS, bump, errText, joined, standings, useNow, useRace } from './api'
import { bbHint, goState, lightsState } from './parts'
import { BaseballBoard, Intro, R1Board, R2Board, R3Board, ResultBoard, Podium } from './RaceScreen'
import { useWakeLock } from './wake'
import { serverNow } from '../lib/clock'

const PKEY = 'rc-admin-pin'
const PHASE = { lobby: '대기', intro: '라운드 소개', play: '경기 중', result: '라운드 결과', podium: '시상대', pick: '혜택 선택', end: '끝' }

// #/race/admin — 진행자. PIN 은 송년회 퀴즈와 같은 1234(따로 저장된다)
export default function RaceAdmin() {
  const [pin, setPin] = useState(() => { try { return sessionStorage.getItem(PKEY) } catch { return null } })
  if (!pin) return <Login onOk={(p) => { try { sessionStorage.setItem(PKEY, p) } catch { /* noop */ } setPin(p) }} />
  return <><ConfirmHost /><Console pin={pin} onLogout={() => { try { sessionStorage.removeItem(PKEY) } catch { /* noop */ } setPin(null) }} /></>
}
function Login({ onOk }) {
  const [p, setP] = useState('')
  const [err, setErr] = useState('')
  const go = async () => { setErr(''); try { await rpc('rc_admin', { p_pin: p, p_action: 'info' }); onOk(p) } catch (e) { setErr(errText(e)) } }
  return <div className="phone rc-phone gp-phone"><div className="gp-topbar"><i className="gp-checker" /><b>GRAND PRIX · 진행자</b></div>
    <div className="rc-stack"><h1 className="title">진행자 PIN</h1>
      <div className="field"><input type="password" inputMode="numeric" value={p} onChange={(e) => setP(e.target.value)} onKeyDown={(e) => e.key === 'Enter' && go()} placeholder="PIN" aria-label="PIN" autoFocus /></div>
      {err && <div className="err">{err}</div>}
      <button className="primary" disabled={!p} onClick={go}>들어가기</button></div></div>
}

// 다음 버튼 글자: 지금 단계에서 누르면 무엇이 되는지
function nextLabel(v) {
  const r = v.stage && ROUNDS[v.stage]
  if (v.phase === 'lobby') return `🚦 ${ROUNDS.r1.no} 소개`
  if (v.phase === 'intro') return `▶ ${r.name} 시작${r.tries > 1 ? ` (${v.stage === 'r3' ? '판' : '출발'} 1)` : ''}`
  if (v.phase === 'play') return v.attempt < r.tries ? `▶ 다음 ${v.stage === 'r3' ? '판' : '출발'} (${v.attempt + 1}/${r.tries})` : '🏁 라운드 결과'
  if (v.phase === 'result') return v.stage === 'fin' ? '🏆 시상대 발표' : `▶ ${ROUNDS[ORDER[ORDER.indexOf(v.stage) + 1]].no} 소개`
  if (v.phase === 'podium') return '🎁 혜택 선택으로'
  if (v.phase === 'pick') return '🏁 끝내기'
  return null
}
// 경기 중 진행자 안내 멘트
function hostSay(v) {
  if (v.phase === 'lobby') return '드라이버 3명 입장을 확인하고, 응원단은 빔 QR 로 들어오게 해 주세요.'
  if (v.phase === 'intro') return `${ROUNDS[v.stage].rule}. ${ROUNDS[v.stage].how}. 응원단은 지금 폰에서 🔮 1등 예측! (${Object.values(v.preds ?? {}).reduce((a, b) => a + b, 0)}명 찍음)`
  if (v.phase === 'play') return { r1: '불이 하나씩 켜집니다. 다 꺼지면 탭! 먼저 누르면 부정출발이에요.', r2: '응원단도 같이 연타! 10초 동안 미친 듯이!', r3: '1~5 중 몰래 하나! 남과 겹치면 무효, 안 겹친 숫자 중 가장 큰 숫자를 낸 사람만 그만큼 점수. 응원단은 🤝 텔레파시로 우리 대표 숫자 맞히기!', fin: '비밀 숫자 3자리를 맞혀요! S는 숫자·자리 다 맞음, B는 숫자만 맞음. 적은 횟수로 맞힌 팀이 우승, 최대 10번 · 3분. 응원단은 힌트 보고 같이 추리!' }[v.stage]
  if (v.phase === 'result') return v.stage !== 'fin' ? '아래 순위부터 공개돼요. 꼴찌 팀은 지금 1등에게 🍌 바나나(-1점)를 던질 수 있어요. "던져! 던져!"' : '결승 결과! 포인트 2배가 더해져요.'
  if (v.phase === 'podium') return '3위 → 2위 → 챔피언 순서로 발표됩니다. 두구두구!'
  if (v.phase === 'pick') return '1등 → 2등 순서로 각자 폰에서 드레스 코드 색과 요리 차례를 골라요. 3등은 남은 것 + 마지막 설거지·정리 미션!'
  return '행사가 끝나면 [전체 초기화]로 이름을 지워 주세요.'
}

// 경기가 아직 진행 중인가(진행자 [다음] 실수 방지)
function stillRunning(v) {
  const now = serverNow(), end = v.end_at ? Date.parse(v.end_at) : 0
  if (v.stage === 'fin') {
    const all = joined(v); if (all.length && all.every((t) => t.runs?.length)) return false
    return now < end
  }
  if (v.stage === 'r1') return now < end && joined(v).some((t) => !t.runs?.find((r) => r.a === v.attempt))
  return now < end
}
// 진행자 폰에서도 참가자와 같은 중계 화면
function AdminBoard({ view }) {
  if (view.phase === 'intro') return <Intro view={view} m />
  if (view.phase === 'result') return <ResultBoard view={view} m />
  if (view.phase === 'podium') return <Podium view={view} m />
  return view.stage === 'r1' ? <R1Board view={view} m /> : view.stage === 'r2' ? <R2Board view={view} m /> : view.stage === 'r3' ? <R3Board view={view} m /> : <BaseballBoard view={view} m />
}

function Console({ pin, onLogout }) {
  useWakeLock()
  const { view, refetch } = useRace(null, 1000)
  const [info, setInfo] = useState(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const loadInfo = useCallback(async () => { try { setInfo(await rpc('rc_admin', { p_pin: pin, p_action: 'info' })) } catch (e) { if (/BAD_PIN/.test(e.message)) onLogout() } }, [pin, onLogout])
  useEffect(() => { loadInfo() }, [loadInfo, view?.phase, view?.stage])
  // 숫자야구 중엔 추측이 들어올 때마다 진행자용 기록(숫자 포함)도 새로
  const bbCount = view?.stage === 'fin' ? (view.teams ?? []).reduce((a, t) => a + (t.bb?.length ?? 0), 0) : 0
  useEffect(() => { if (bbCount) loadInfo() }, [bbCount, loadInfo])
  const fanCount = (view?.teams ?? []).reduce((a, t) => a + (t.fans ?? 0), 0)
  useEffect(() => { loadInfo() }, [fanCount, loadInfo])
  const act = async (action, arg = {}) => {
    setBusy(true); setErr('')
    try { await rpc('rc_admin', { p_pin: pin, p_action: action, p_arg: arg }); bump(); await refetch(); await loadInfo() } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  if (!view) return <div className="rc-admin"><p>불러오는 중…</p></div>
  const step = (dir) => act(dir, { from_phase: view.phase, from_stage: view.stage ?? '', from_attempt: view.attempt })
  // 실수 방지: 경기가 아직 진행 중인데 [다음]을 누르면 한 번 더 묻는다 / 드라이버가 3명이 아닌데 시작하면 묻는다
  const next = async () => {
    const n = joined(view).length
    if (view.phase === 'lobby' && n < 3 && !(await ask(`드라이버가 ${n}명뿐이에요.\n그래도 시작할까요?`, { ok: '시작' }))) return
    if (view.phase === 'play' && stillRunning(view) && !(await ask('아직 경기가 진행 중이에요.\n지금 넘기면 이번 시도가 끝나요. 넘길까요?', { ok: '넘기기', danger: true }))) return
    step('next')
  }
  const nl = nextLabel(view)
  return <div className="rc-admin gp-admin">
    <header className="rc-admin-head">
      <b>🏁 브레인 악셀 그랑프리 · 진행자</b>
      <span>지금: <b>{PHASE[view.phase]}</b>{view.stage && ['intro', 'play', 'result'].includes(view.phase) && ` · ${ROUNDS[view.stage].icon} ${ROUNDS[view.stage].name}`}</span>
      <a href="#/race/screen" target="_blank" rel="noreferrer">중계 화면(노트북용·선택) ↗</a>
    </header>

    <section className="panel rc-ctl">
      <div className="gp-progress">{['lobby', ...ORDER, 'podium', 'pick'].map((k) => {
        const on = k === view.stage && ['intro', 'play', 'result'].includes(view.phase) || k === view.phase
        return <span key={k} className={on ? 'on' : ''}>{ROUNDS[k]?.icon ?? { lobby: '🅿️', podium: '🏆', pick: '🎁' }[k]}</span> })}</div>
      <div className="host-say"><span>🎤</span><span>{hostSay(view)}</span></div>
      <div className="rc-ctl-btns">
        <button className="rc-ghost" disabled={busy || view.phase === 'lobby'} onClick={() => step('prev')}><ChevronLeft size={20} />이전</button>
        {nl && <button className={`primary ${view.phase === 'play' && stillRunning(view) ? 'gp-wait' : ''}`} disabled={busy} onClick={next}>{nl}<ChevronRight size={22} /></button>}
      </div>
      {view.phase === 'play' && <button className="rc-ghost" disabled={busy} onClick={async () => { if (await ask('지금 시도를 처음부터 다시 할까요?\n이번 시도 기록만 지워요.', { ok: '다시 하기' })) act('retry') }}><RotateCcw size={16} />이번 {view.stage === 'r3' ? '판' : '시도'} 다시 하기</button>}
      {err && <div className="err">{err}</div>}
      {view.phase === 'play' && <Live view={view} info={info} />}
      {['intro', 'play', 'result', 'podium'].includes(view.phase) && <details className="gp-admin-view" open><summary>📺 참가자 화면 같이 보기</summary><div className="gp-mob"><AdminBoard view={view} /></div></details>}
      {view.phase === 'result' && view.stage !== 'fin' && <div className="lead">🍌 {view.banana ? `${view.banana.name}(${TEAMS[view.banana.from].label}) → ${TEAMS[view.banana.to].label} -1점` : view.banana_from ? `${TEAMS[view.banana_from].label}이 던질 수 있어요(1등 ${TEAMS[view.banana_to].label})` : '이번엔 던질 팀 없음(동점)'}</div>}
      {joined(view).length > 0 && view.phase !== 'lobby' && <div className="gp-admin-tower">{standings(view).map((t, i) => <span key={t.team} style={{ '--tc': TEAMS[t.team].color }}>P{i + 1} {t.avatar} {TEAMS[t.team].label} <b>{t.total}</b>pt</span>)}</div>}
    </section>

    <section className="panel">
      <h3>드라이버(팀 대표) · 인증번호</h3>
      <Codes info={info} view={view} act={act} busy={busy} />
    </section>

    <FanList info={info} act={act} busy={busy} ask={ask} />

    <section className="panel">
      <h3>응원단</h3>
      <div className="rc-fanstat">{view.teams.map((t) => <div key={t.team} style={{ '--tc': TEAMS[t.team].color }}><b>{TEAMS[t.team].label}</b> 응원단 {t.fans}명</div>)}</div>
      <ShareLinks />
      <div className="rc-row2">
        <button className={`rc-ghost ${view.chat_on === false ? '' : 'on'}`} disabled={busy} onClick={() => act('chat', { on: view.chat_on === false })}>💬 채팅 {view.chat_on === false ? '꺼짐 → 켜기' : '켜짐 → 끄기'}</button>
        <button className="rc-ghost" disabled={busy} onClick={async () => { if (await ask('빔에 쌓인 채팅을 모두 지울까요?', { ok: '지우기', danger: true })) act('chat_clear') }}>채팅 지우기</button>
      </div>
    </section>

    <section className="panel rc-danger">
      <button className="rc-ghost" disabled={busy} onClick={async () => { if (await ask('다시 시작할까요?\n드라이버·응원단은 그대로 두고 기록만 지워요.', { ok: '다시 시작' })) act('restart') }}>다시 시작</button>
      <button className="rc-ghost danger" disabled={busy} onClick={async () => { if (await ask('전체 초기화할까요?\n드라이버·응원단 이름까지 모두 지워요(행사 후).', { ok: '전체 초기화', danger: true })) act('wipe') }}>전체 초기화</button>
      <button className="link" onClick={onLogout}>로그아웃</button>
    </section>
  </div>
}

// 경기 중 실시간 현황(진행자만 피트스톱 기록을 미리 본다)
function Live({ view, info }) {
  const now = useNow(200)
  const g = view.stage === 'r1' ? null : goState(view, now)
  const l = view.stage === 'r1' ? lightsState(view, now) : null
  return <div className="rc-curq">
    <div className="lead">{l ? (l.pre ? `준비 ${l.pre}` : l.out ? '소등! 반응 기록 중' : `빨간불 ${l.on}/5`) : g.count ? `시작까지 ${g.count}` : g.live ? `남은 시간 ${g.left.toFixed(1)}초` : '시간 종료 → 다음으로'}</div>
    <div className="rc-curq-teams">{joined(view).map((t) => {
      const r = t.runs?.find((x) => x.a === view.attempt)
      const txt = view.stage === 'r1' ? (r ? (r.foul ? '부정출발' : `${(r.val / 1000).toFixed(3)}초`) : '…')
        : view.stage === 'r2' ? `대표 ${t.runs?.[0]?.val ?? 0} + 응원 ${t.fan_taps ?? 0}(${t.fan_active ?? 0}명)`
          : view.stage === 'r3' ? (r ? (r.val != null ? `${r.val} 냄` : '✅ 골랐음') : '🤔 고르는 중')
            : r ? (r.foul ? '💥 실패' : `⚾ ${r.val}번 만에`) : `${t.bb?.length ?? 0}번 던짐`
      const last = view.stage === 'fin' ? info?.guesses?.[t.team]?.at(-1) : null
      return <span key={t.team} style={{ '--tc': TEAMS[t.team].color }}>{t.avatar} {TEAMS[t.team].label} {txt}{last ? ` · 최근 ${last.slice(0, 3)} ${bbHint(+last[4], +last[6])}` : ''}</span> })}</div>
    {view.stage === 'fin' && info?.secret && <div className="rc-secret">🔒 정답 <b>{info.secret.split('').join(' ')}</b> <small>진행자만 보여요 · 참가자 화면엔 결과 때 공개</small></div>}
    {view.stage !== 'r1' && view.stage !== 'r2' && <div className="lead">{view.stage === 'r3' ? '셋 다 고르면 3초 뒤 공개돼요. 공개를 보고 다음 판으로!' : '모두 맞히거나 10번을 다 쓰면 바로 끝나요. 그다음 [라운드 결과]로.'}</div>}
  </div>
}

// 📣 응원단 명단: 잘못 들어온 사람·중복·장난 이름을 진행자가 ✕ 로 내보낸다
function FanList({ info, act, busy, ask }) {
  const fans = info?.fans ?? []
  const dup = (f) => fans.filter((x) => x.name === f.name && x.team === f.team).length > 1
  return <section className="panel rc-fans">
    <h3>📣 응원단 {fans.length}명</h3>
    {[1, 2, 3].map((t) => { const list = fans.filter((f) => f.team === t)
      return <div key={t} className="rc-fans-row" style={{ '--tc': TEAMS[t].color }}>
        <b>{TEAMS[t].label} <small>{list.length}명</small></b>
        <div>{list.length ? list.map((f) => <span key={f.id} className={dup(f) ? 'dup' : ''}>{f.name}{dup(f) && <em>중복</em>}
          <button aria-label={`${f.name} 내보내기`} disabled={busy} onClick={async () => { if (await ask(`${TEAMS[t].label} 응원단 "${f.name}"을(를) 내보낼까요?\n그 폰은 입장 화면으로 돌아가요.`, { ok: '내보내기', danger: true })) act('kick_fan', { id: f.id }) }}>✕</button></span>)
          : <small className="muted">아직 없음</small>}</div>
      </div> })}
    <p className="muted">같은 사람이 폰을 바꿔 두 번 들어오면 <b>중복</b>으로 표시돼요. 하나만 남기고 ✕ 로 정리하세요.</p>
  </section>
}

function Codes({ info, view, act, busy }) {
  const [codes, setCodes] = useState(null)
  useEffect(() => { if (info?.codes) setCodes(info.codes) }, [info?.codes])
  if (!codes) return null
  const dirty = JSON.stringify(codes) !== JSON.stringify(info.codes)
  const rand = () => { const s = new Set(); while (s.size < 3) s.add(String(1000 + Math.floor(Math.random() * 9000))); const a = [...s]; setCodes({ 1: a[0], 2: a[1], 3: a[2] }) }
  return <div className="rc-stack">
    <div className="rc-codes">{[1, 2, 3].map((t) => { const r = view.teams.find((x) => x.team === t)
      return <div key={t} style={{ '--tc': TEAMS[t].color }}>
        <b>{TEAMS[t].label}</b>
        <input inputMode="numeric" maxLength={4} value={codes[t] ?? ''} onChange={(e) => setCodes({ ...codes, [t]: e.target.value.replace(/\D/g, '') })} aria-label={`${TEAMS[t].label} 인증번호`} />
        <span>{r?.name ? <>{r.avatar} {r.name}{r.color && <i className="rc-dot" style={{ background: DRESS[r.color].hex }} />}</> : '입장 전'}</span>
        {r?.name && <button className="rc-x" disabled={busy} onClick={async () => { if (await ask(`${TEAMS[t].label} 드라이버 자리를 비울까요?`, { ok: '비우기', danger: true })) act('kick', { team: t }) }} aria-label="자리 비우기"><Trash2 size={16} /></button>}
      </div> })}</div>
    <div className="rc-row2">
      <button className="rc-ghost" onClick={rand}>무작위 번호</button>
      <button className="primary sm" disabled={!dirty || busy} onClick={() => act('set_codes', { codes })}>인증번호 저장</button>
    </div>
  </div>
}

// 빔이 없으니 링크를 단톡방에 공유한다
function ShareLinks() {
  const [done, setDone] = useState('')
  const base = `${location.origin}${location.pathname}`
  const links = [['📣 응원단(팀원)', `${base}#/race/fan`], ['🏎️ 드라이버(팀 대표)', `${base}#/race`]]
  const copy = async (u, k) => { try { await navigator.clipboard.writeText(u); setDone(k) } catch { window.prompt('복사해서 공유하세요', u) } setTimeout(() => setDone(''), 1500) }
  return <div className="gp-share">{links.map(([k, u]) => <div key={k}><b>{k}</b><code>{u}</code><button className="rc-ghost" onClick={() => copy(u, k)}>{done === k ? '복사됨 ✓' : '링크 복사'}</button></div>)}
    <p className="lead">빔 없이 각자 폰으로 봐요. 이 링크를 단톡방에 올려 주세요. 드라이버에게는 인증번호도 같이 알려 주세요.</p></div>
}
