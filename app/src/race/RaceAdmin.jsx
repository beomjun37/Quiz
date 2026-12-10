import { useCallback, useEffect, useState } from 'react'
import { ArrowDown, ArrowUp, ChevronLeft, ChevronRight, Plus, Trash2 } from 'lucide-react'
import { rpc } from '../lib/supabase'
import { ask, ConfirmHost } from '../lib/confirm'
import { DRESS, TEAMS, TOPIC, bump, errText, joined, useClock, useRace } from './api'
import Track from './Track'

const PKEY = 'rc-admin-pin'
const NEXT_LABEL = { lobby: '1번 문제 시작', q: '정답 공개', final: '혜택 선택으로', pick: '끝내기', end: null }
const PHASE_LABEL = { lobby: '대기', q: '문제', answer: '정답 공개', final: '최종 순위', pick: '혜택 선택', end: '끝' }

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
  return <div className="phone rc-phone"><div className="rc-brand">🏎️ 브레인 악셀 레이스 · 진행자</div>
    <div className="rc-stack"><h1 className="title">진행자 PIN</h1>
      <div className="field"><input type="password" inputMode="numeric" value={p} onChange={(e) => setP(e.target.value)} onKeyDown={(e) => e.key === 'Enter' && go()} placeholder="PIN" aria-label="PIN" autoFocus /></div>
      {err && <div className="err">{err}</div>}
      <button className="primary" disabled={!p} onClick={go}>들어가기</button></div></div>
}

function Console({ pin, onLogout }) {
  const { view, refetch } = useRace(null, 1500)
  const [info, setInfo] = useState(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const loadInfo = useCallback(async () => { try { setInfo(await rpc('rc_admin', { p_pin: pin, p_action: 'info' })) } catch (e) { if (/BAD_PIN/.test(e.message)) onLogout() } }, [pin, onLogout])
  useEffect(() => { loadInfo() }, [loadInfo, view?.phase, view?.qi])
  const act = async (action, arg = {}) => {
    setBusy(true); setErr('')
    try { await rpc('rc_admin', { p_pin: pin, p_action: action, p_arg: arg }); bump(); await refetch(); await loadInfo() } catch (e) { setErr(errText(e)) }
    setBusy(false)
  }
  if (!view) return <div className="admin"><p>불러오는 중…</p></div>
  const step = (dir) => act(dir, { from_phase: view.phase, from_qi: view.qi })
  const nextLabel = view.phase === 'answer' ? (view.qi + 1 < view.nq ? `${view.qi + 2}번 문제${view.qi + 2 === view.nq ? ' (🔥 악셀)' : ''}` : '최종 순위 발표') : NEXT_LABEL[view.phase]
  const cur = info?.questions?.[view.qi]
  return <div className="rc-admin">
    <header className="rc-admin-head">
      <b>🏎️ 브레인 악셀 레이스 · 진행자</b>
      <span>지금: <b>{PHASE_LABEL[view.phase]}</b>{['q', 'answer'].includes(view.phase) && ` · ${view.qi + 1}/${view.nq}번`}</span>
      <a href="#/race/screen" target="_blank" rel="noreferrer">빔 화면 열기 ↗</a>
    </header>

    <section className="panel rc-ctl">
      <div className="rc-ctl-btns">
        <button className="rc-ghost" disabled={busy || view.phase === 'lobby'} onClick={() => step('prev')}><ChevronLeft size={20} />이전</button>
        {nextLabel && <button className="primary" disabled={busy} onClick={() => step('next')}>{nextLabel}<ChevronRight size={22} /></button>}
      </div>
      {err && <div className="err">{err}</div>}
      {['q', 'answer'].includes(view.phase) && cur && <CurrentQ view={view} cur={cur} info={info} />}
      {view.phase === 'pick' && <p className="lead">대표 폰에서 1등 → 2등 순서로 드레스 코드 색을 고르고, 1등은 요리 대결 순서를 정해요. 다 끝나면 [끝내기].</p>}
      <Track view={view} compact />
    </section>

    <section className="panel">
      <h3>답 방식</h3>
      <div className="rc-seg">
        {[['button', '보기 누르기'], ['zone', '🕹️ 정답 존 (아바타 이동)']].map(([k, l]) =>
          <button key={k} className={(view.mode ?? 'button') === k ? 'on' : ''} disabled={busy || view.phase === 'q'} onClick={() => act('set_mode', { mode: k })}>{l}</button>)}
      </div>
      <p className="lead">{view.mode === 'zone' ? '대표가 폰에서 아바타를 정답 칸으로 옮겨요. 시간이 끝날 때 서 있는 칸이 답이고, 그 칸에 마지막으로 들어간 시각이 빠를수록 멀리 가요.' : '대표가 보기 4개 중 하나를 눌러요(한 번 내면 못 바꿔요).'} 문제가 열려 있을 땐 바꿀 수 없어요.</p>
    </section>

    <section className="panel">
      <h3>팀 대표 · 인증번호</h3>
      <Codes info={info} view={view} act={act} busy={busy} />
    </section>

    <section className="panel">
      <h3>참관 · 응원</h3>
      <div className="rc-fanstat">{view.teams.map((t) => <div key={t.team} style={{ '--tc': TEAMS[t.team].color }}><b>{TEAMS[t.team].label}</b> 응원 {t.fans}명 · 부스터 {t.boost === 'armed' ? '🚀 발동' : t.boost === 'used' ? '사용함' : `${t.votes}/3`}</div>)}</div>
      <p className="lead">참관 링크: <code>{`${location.origin}${location.pathname}#/race/fan`}</code></p>
    </section>

    <section className="panel">
      <h3>문제 ({info?.questions?.length ?? 0}개) <small className="lead">마지막 문제가 🔥 악셀 문제(2배)</small></h3>
      {view.phase === 'lobby' ? <Editor key={JSON.stringify(info?.questions)} qs={info?.questions ?? []} act={act} busy={busy} />
        : <p className="lead">문제 고치기·순서 바꾸기는 대기 단계에서만 돼요. (다시 시작을 누르면 대기로 돌아가요)</p>}
    </section>

    <section className="panel rc-danger">
      <button className="rc-ghost" disabled={busy} onClick={async () => { if (await ask('다시 시작할까요?\n대표·참관자는 그대로 두고 점수·투표·색만 지워요.', { ok: '다시 시작' })) act('restart') }}>다시 시작</button>
      <button className="rc-ghost danger" disabled={busy} onClick={async () => { if (await ask('전체 초기화할까요?\n대표·참관자 이름까지 모두 지워요(행사 후).', { ok: '전체 초기화', danger: true })) act('wipe') }}>전체 초기화</button>
      <button className="link" onClick={onLogout}>로그아웃</button>
    </section>
  </div>
}

function CurrentQ({ view, cur, info }) {
  const { left, ready } = useClock(view.phase === 'q' ? view.q_started_at : null, view.limit_sec)
  const by = Object.fromEntries((info?.answers ?? []).map((a) => [a.team, a]))
  return <div className="rc-curq">
    <div className="lead">{view.qi + 1 === view.nq ? '🔥 악셀 문제 · 2배' : TOPIC[cur.topic]}{view.phase === 'q' && <b className="num"> · {ready > 0 ? `준비 ${ready}` : `${Math.ceil(left)}초`}</b>}</div>
    <b className="rc-curq-q">{cur.q}</b>
    <div className="rc-curq-ans">정답: <b>{cur.answer + 1}. {cur.opts[cur.answer]}</b></div>
    <div className="rc-curq-teams">{joined(view).map((t) => { const a = by[t.team]
      return <span key={t.team} style={{ '--tc': TEAMS[t.team].color }}>{t.avatar} {TEAMS[t.team].label} {a ? `✓ ${a.choice + 1}번 ${(a.ms / 1000).toFixed(1)}초 ${a.correct ? '⭕' : '❌'}` : '…'}</span> })}</div>
  </div>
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
        {r?.name && <button className="rc-x" disabled={busy} onClick={async () => { if (await ask(`${TEAMS[t].label} 대표 자리를 비울까요?`, { ok: '비우기', danger: true })) act('kick', { team: t }) }} aria-label="자리 비우기"><Trash2 size={16} /></button>}
      </div> })}</div>
    <div className="rc-row2">
      <button className="rc-ghost" onClick={rand}>무작위 번호</button>
      <button className="primary sm" disabled={!dirty || busy} onClick={() => act('set_codes', { codes })}>인증번호 저장</button>
    </div>
  </div>
}

const blank = () => ({ topic: 'trend', q: '', opts: ['', '', '', ''], answer: 0 })
function Editor({ qs, act, busy }) {
  const [list, setList] = useState(qs)
  const [open, setOpen] = useState(null)
  const dirty = JSON.stringify(list) !== JSON.stringify(qs)
  const upd = (i, patch) => setList((l) => l.map((q, k) => (k === i ? { ...q, ...patch } : q)))
  const move = (i, d) => setList((l) => { const a = [...l]; const j = i + d; if (j < 0 || j >= a.length) return a; [a[i], a[j]] = [a[j], a[i]]; return a })
  const valid = list.length > 0 && list.every((q) => q.q.trim() && q.opts.every((o) => o.trim()))
  return <div className="rc-editor">
    {list.map((q, i) => <div key={i} className={`rc-eq ${open === i ? 'open' : ''}`}>
      <div className="rc-eq-head">
        <span className="num">{i + 1}</span>
        <button className="rc-eq-title" onClick={() => setOpen(open === i ? null : i)}>{i === list.length - 1 && '🔥 '}<small>{TOPIC[q.topic]}</small> {q.q || '(새 문제)'}</button>
        <button className="rc-x" onClick={() => move(i, -1)} disabled={i === 0} aria-label="위로"><ArrowUp size={16} /></button>
        <button className="rc-x" onClick={() => move(i, 1)} disabled={i === list.length - 1} aria-label="아래로"><ArrowDown size={16} /></button>
        <button className="rc-x" onClick={() => setList((l) => l.filter((_, k) => k !== i))} aria-label="삭제"><Trash2 size={16} /></button>
      </div>
      {open === i && <div className="rc-eq-body">
        <div className="rc-seg">{Object.entries(TOPIC).map(([k, v]) => <button key={k} className={q.topic === k ? 'on' : ''} onClick={() => upd(i, { topic: k })}>{v}</button>)}</div>
        <textarea value={q.q} maxLength={200} rows={2} onChange={(e) => upd(i, { q: e.target.value })} placeholder="문제 (힌트는 넣지 마세요)" />
        {q.opts.map((o, k) => <label key={k} className="rc-eq-opt">
          <input type="radio" name={`ans${i}`} checked={q.answer === k} onChange={() => upd(i, { answer: k })} aria-label={`${k + 1}번을 정답으로`} />
          <input value={o} maxLength={40} onChange={(e) => upd(i, { opts: q.opts.map((x, m) => (m === k ? e.target.value : x)) })} placeholder={`보기 ${k + 1}`} />
        </label>)}
        <small className="lead">동그라미를 누른 보기가 정답이에요.</small>
      </div>}
    </div>)}
    <div className="rc-row2">
      <button className="rc-ghost" onClick={() => { setList((l) => [...l, blank()]); setOpen(list.length) }} disabled={list.length >= 30}><Plus size={16} />문제 추가</button>
      <button className="rc-ghost" onClick={() => setList(qs)} disabled={!dirty}>되돌리기</button>
      <button className="primary sm" disabled={!dirty || !valid || busy} onClick={() => act('save_questions', { questions: list.map((q) => ({ ...q, q: q.q.trim(), opts: q.opts.map((o) => o.trim()) })) })}>문제 저장</button>
    </div>
  </div>
}
