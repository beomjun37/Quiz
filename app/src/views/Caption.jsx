// 제목학원(caption): 사진 한 장에 각자 폰으로 제목을 짓고 → 이름 없이 섞인 제목 중 가장 웃긴 하나에 투표 → 3등·2등·1등 두구두구 공개.
// 단계는 그대로 q → answer. q 안에서 view.question.cap_vote 가 false 면 쓰기, true 면 투표(타이머는 서버가 투표 기준으로 내려 준다).
import { useEffect, useRef, useState } from 'react'
import { Check, Clock, Eye, EyeOff, PenLine, Send, Vote } from 'lucide-react'
import { rpc } from '../lib/supabase'
import { serverNow } from '../lib/clock'
import { fmt } from '../lib/ui'
import { fx } from '../lib/fx'
import { QImage } from './Phone'

export const CAP_MAX = 30
export const CAP_POINTS = { 1: 1000, 2: 500, 3: 300 }
const MEDAL = { 1: '🥇', 2: '🥈', 3: '🥉' }

// 공개 연출: 정답 공개 시각(phase_at)부터 3등 → 2등 → 1등. 서버 시계 기준이라 빔·폰이 같은 순간에 열린다
const STEPS = [2200, 5200, 8800]
export const CAP_REVEAL_MS = 12000
export function useCapStep(view) {
  const calc = () => (view.phase_at ? STEPS.filter((t) => serverNow() - Date.parse(view.phase_at) >= t).length : 3)
  const [n, setN] = useState(calc)
  useEffect(() => { setN(calc()); const t = setInterval(() => setN(calc()), 200); return () => clearInterval(t) }, [view.phase_at]) // eslint-disable-line
  return n   // 0 두구두구 · 1 3등 · 2 2등 · 3 1등
}
const byRank = (view, r) => (view.captions ?? []).filter((c) => c.rank === r)
// 같은 등수가 많으면(표 1개씩 받은 3등 등) 화면엔 3개까지만, 나머지는 '외 N개'
const shown = (view, r) => byRank(view, r).slice(0, 3)
const more = (view, r) => Math.max(0, byRank(view, r).length - 3)
// 몇 번째 단계에 이 등수가 열리는지(3등 → 1, 2등 → 2, 1등 → 3)
const openAt = (r) => 4 - r

// ---------------- 빔 ----------------
export function CaptionScreen({ view, left, head }) {
  const q = view.question
  const revealed = view.phase === 'answer'
  if (revealed) return <CaptionReveal view={view} head={head} />
  const caps = view.captions ?? []
  const vote = !!q.cap_vote
  const n = caps.length
  const size = n <= 5 ? 'l' : n <= 10 ? 'm' : n <= 14 ? 's' : n <= 24 ? 'xs' : 'xxs'
  return <div className="screen cap-screen">
    {head}
    {!vote && <h1 className="h-small">{q.q}</h1>}
    <div className={`cap-split ${vote ? 'voting' : ''}`}>
      <div className="screen-img cap-img"><QImage q={q} /></div>
      <div className="cap-side">
        <div className={`screen-timer ${left <= 5 ? 'hurry' : ''}`}>
          <span className="sec num">{Math.ceil(left)}</span>
          <span className="sub num">{vote ? `${view.submitted} / ${view.players}명 투표` : `제목 ${view.submitted}개 도착`}</span>
        </div>
        {vote
          ? n === 0 ? <p className="cap-big">아직 들어온 제목이 없어요</p>
            : <><p className="screen-rule"><Vote size={30} />가장 웃긴 제목 하나에 투표! 내 제목은 못 골라요</p>
              <ol className={`cap-grid ${size}`}>{caps.map((c, i) => <li key={c.id}><b className="num">{i + 1}</b><span>{c.t}</span></li>)}</ol></>
          : <div className="cap-write">
              <p className="cap-big"><PenLine size={40} />폰으로 제목을 써 주세요!</p>
              <p className="cap-sub">폰으로 {CAP_MAX}자까지 · 가장 웃긴 제목 1등은 {fmt(CAP_POINTS[1] * (q.x2 ? 2 : 1))}점</p>
            </div>}
      </div>
    </div>
  </div>
}

function CaptionReveal({ view, head }) {
  const q = view.question
  const step = useCapStep(view)
  const fresh = useRef(view.phase_at && serverNow() - Date.parse(view.phase_at) < 2000)
  const played = useRef(step)
  useEffect(() => {
    if (!fresh.current) return
    if (step === 0 && played.current === 0) fx.drumroll(2, 0)
    if (step > played.current) {
      if (step === 3) { fx.drumroll(1.2, 0); fx.tada() } else fx.pop()
      if (step < 3) setTimeout(() => fresh.current && fx.drumroll(1.6, 0), 900)
    }
    played.current = step
  }, [step])
  const caps = view.captions ?? []
  const votes = caps.reduce((a, c) => a + (c.n ?? 0), 0)
  const none = !caps.some((c) => c.rank)
  return <div className="screen cap-screen cap-reveal">
    {head}
    <h1 className="h-small">제목학원 결과 · 제목 {caps.length}개 · {votes}표</h1>
    <div className="cap-split">
      <div className="screen-img cap-img"><QImage q={q} /></div>
      <div className="cap-podium">
        {none ? <p className="cap-big">표가 하나도 없어요! 이번엔 1등 없이 넘어가요</p>
          : step === 0 ? <p className="cap-big drum">🥁 두구두구… 가장 웃긴 제목은?</p>
          : [3, 2, 1].map((r) => step >= openAt(r) && byRank(view, r).length > 0 && <div key={r} className={`cap-card r${r}`}>
              <span className="medal">{MEDAL[r]}</span>
              <div className="cc-body">{shown(view, r).map((c) => <div key={c.id} className="cc-one">
                <p className="cc-t">“{c.t}”</p><p className="cc-who num">{c.name} · {c.n}표{q.practice ? '' : ` · +${fmt(CAP_POINTS[r] * (q.x2 ? 2 : 1))}`}</p></div>)}
                {more(view, r) > 0 && <p className="cc-who num">같은 {r}등 {more(view, r)}개 더</p>}</div>
            </div>)}
      </div>
    </div>
  </div>
}

// ---------------- 참가자 폰 ----------------
export function CaptionPhone({ view, me, act, busy, left, top }) {
  const q = view.question
  const [draft, setDraft] = useState(me.caption ?? '')
  const [editing, setEditing] = useState(me.caption == null)
  useEffect(() => { if (me.caption == null) setEditing(true) }, [me.caption])
  const vote = !!q.cap_vote
  const caps = view.captions ?? []

  if (vote) {
    if (me.answer != null) {
      const picked = caps.find((c) => c.id === me.answer)
      return <div className="center cap-wait"><div className="big-icon"><Check size={40} /></div><p className="title">투표 완료</p>
        {picked && <p className="lead">‘{picked.t}’에 한 표!</p>}<p className="lead">결과는 빔에서 두구두구 공개돼요</p></div>
    }
    if (left <= 0) return <div className="center cap-wait"><div className="big-icon"><Clock size={38} /></div><p className="title">투표 마감</p><p className="lead">결과 공개를 기다려 주세요</p></div>
    return <>
      {top}
      <h1 className="title q-title">가장 웃긴 제목에 투표!</h1>
      <p className="rule-hint"><Vote size={16} />하나만 고를 수 있고, 내 제목은 못 골라요</p>
      {caps.length === 0 ? <p className="lead">아직 들어온 제목이 없어요</p>
        : <div className="cap-list">{caps.map((c, i) => c.mine
          ? <div key={c.id} className="cap-opt mine"><b className="num">{i + 1}</b><span>{c.t}</span><em>내 제목</em></div>
          : <button key={c.id} className="cap-opt" disabled={busy} onClick={() => act(() => rpc('hq_answer', { p_player: me.id, p_choice: c.id }))}>
              <b className="num">{i + 1}</b><span>{c.t}</span></button>)}</div>}
    </>
  }

  const send = () => { const t = draft.replace(/\s+/g, ' ').trim(); if (t) act(async () => { await rpc('hq_caption', { p_player: me.id, p_text: t }); setEditing(false) }) }
  if (left <= 0 && me.caption == null) return <div className="center cap-wait"><div className="big-icon"><Clock size={38} /></div><p className="title">시간 종료</p><p className="lead">곧 투표가 열려요. 남의 제목에 투표는 할 수 있어요!</p></div>
  return <>
    {top}
    <h1 className="title q-title">{q.q}</h1>
    <div className="qimg-wrap"><QImage q={q} /></div>
    {me.caption != null && !editing
      ? <div className="panel cap-mine">
          {me.cap_hidden ? <p className="cap-warn">진행자가 이 제목을 가렸어요. 다른 제목으로 고쳐 주세요</p> : <small>내가 낸 제목</small>}
          <p className="cap-t">“{me.caption}”</p>
          {left > 0 && <button className="ghost" onClick={() => { setDraft(me.caption); setEditing(true) }}><PenLine size={16} />고치기</button>}
          <p className="lead" style={{ fontSize: 15, margin: 0 }}>투표가 열리면 빔과 폰에 제목들이 이름 없이 떠요</p>
        </div>
      : <form className="cap-form" onSubmit={(e) => { e.preventDefault(); send() }}>
          <textarea rows={2} maxLength={CAP_MAX} value={draft} placeholder="이 사진의 제목은?" enterKeyHint="send"
            onChange={(e) => setDraft(e.target.value.replace(/\n/g, ' ').slice(0, CAP_MAX))}
            onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); send() } }} />
          <div className="cap-form-row"><small className="num">{draft.length} / {CAP_MAX}</small>
            <button className="go" type="submit" disabled={busy || !draft.trim() || left <= 0}><Send size={18} />{me.caption != null ? '고쳐서 내기' : '제목 내기'}</button></div>
        </form>}
  </>
}

// 정답 공개 첫 장면(폰): 빔과 같은 순간에 3등 → 2등 → 1등, 그리고 내 결과
export function CaptionResultPhone({ view, me }) {
  const q = view.question
  const step = useCapStep(view)
  const mine = (view.captions ?? []).find((c) => c.mine)
  const myRank = mine?.rank
  const done = step >= 3
  return <>
    <div className={`verdict compact ${done && myRank ? 'ok' : 'none'}`}>
      <h2>{!done ? '🥁 두구두구…' : myRank ? `${MEDAL[myRank]} 내 제목이 ${myRank}등!` : mine ? '아쉽다! 다음엔 1등' : '제목학원 결과'}</h2>
      {done && mine && <p className="verdict-sub">“{mine.t}” · {mine.n ?? 0}표</p>}
      {done && me.gain > 0 && <div className="gain num">+{fmt(me.gain)}</div>}
    </div>
    <div className="cap-list result">
      {[3, 2, 1].map((r) => step >= openAt(r) && [...shown(view, r), ...byRank(view, r).slice(3).filter((c) => c.mine)].map((c) => <div key={c.id} className={`cap-opt r${r} ${c.mine ? 'mine' : ''}`}>
        <b>{MEDAL[r]}</b><span>{c.t}<small>{c.name} · {c.n}표</small></span></div>))}
    </div>
    {q.has_image && <div className="result-img"><QImage q={q} /></div>}
  </>
}

// ---------------- 진행자 폰: 들어온 제목 보고 이상한 건 숨기기 ----------------
export function CaptionMod({ admin, view }) {
  const [list, setList] = useState([])
  const load = () => admin('cap_list').then((r) => Array.isArray(r) && setList(r)).catch(() => {})
  useEffect(() => { load(); const t = setInterval(load, 2500); return () => clearInterval(t) }, [view.qi]) // eslint-disable-line
  const toggle = (c) => { setList((l) => l.map((x) => (x.id === c.id ? { ...x, hidden: !c.hidden } : x))); admin('cap_hide', { id: c.id, hide: !c.hidden }).then(load).catch(load) }
  const vis = list.filter((c) => !c.hidden).length
  return <details className="group cap-mod">
    <summary><Eye size={18} />들어온 제목 {vis}개{list.length > vis ? ` · 숨김 ${list.length - vis}개` : ''}<small>눌러서 보고, 이상한 제목은 숨겨요</small></summary>
    {list.length === 0 && <p className="lead" style={{ fontSize: 15, padding: '4px 16px 12px', margin: 0 }}>아직 들어온 제목이 없어요</p>}
    {list.map((c) => <button key={c.id} className={`row-btn cap-row ${c.hidden ? 'off' : ''}`} onClick={() => toggle(c)}>
      {c.hidden ? <EyeOff size={18} /> : <Eye size={18} />}<span>{c.t}<small>{c.hidden ? '숨김 · 누르면 다시 보여요' : '누르면 숨겨요'}</small></span></button>)}
  </details>
}
