import { useEffect, useState } from 'react'

// 시간 장표: 진행자가 버튼으로 넘기는 오늘의 시간표. view.slides=[{s,e,t,d,emoji}], view.slide=지금 번호(null=끔)
export const slideOn = (view) => view?.slide != null && Array.isArray(view.slides) && !!view.slides[view.slide]

const hm = (d) => `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`
function useClock() {
  const [t, setT] = useState(() => new Date())
  useEffect(() => { const i = setInterval(() => setT(new Date()), 15000); return () => clearInterval(i) }, [])
  return t
}
// 지금 시각에 해당하는 장표 번호(시작 시각이 지난 것 중 마지막)
export function slideForNow(slides, d = new Date()) {
  const m = hm(d); let k = 0
  ;(slides ?? []).forEach((x, i) => { if (x.s && x.s <= m) k = i })
  return k
}

export function ScheduleSlide({ view, phone = false, extra = null }) {
  const now = useClock()
  const L = view.slides, i = view.slide, cur = L[i], nx = L[i + 1]
  const range = `${cur.s}${cur.e ? ` ~ ${cur.e}` : ''}`
  const list = (cls) => <ol className={cls}>{L.map((x, k) => <li key={k} className={k < i ? 'past' : k === i ? 'cur' : ''}>
    <span className="num">{x.s}</span><span>{x.emoji} {x.t}</span></li>)}</ol>
  if (phone) return <div className="slide-phone">
    <div className="panel sp-now"><small>지금 · <b className="num">{range}</b></small><div className="sp-emoji">{cur.emoji}</div><b>{cur.t}</b>{cur.d && <p>{cur.d}</p>}</div>
    {nx && <div className="panel sp-next"><small>다음</small><b><span className="num">{nx.s}</span> {nx.emoji} {nx.t}</b></div>}
    <div className="panel"><small>🕐 오늘의 시간표</small>{list('sp-list')}</div>
  </div>
  return <div className="screen slide-screen">
    <div className="screen-head"><span className="round">🕐 오늘의 시간표</span><span className="num">지금 {hm(now)}</span></div>
    <div className="slide-grid">
      <div className="slide-now">
        <span className="slide-tag">지금 · <b className="num">{range}</b></span>
        <div className="slide-emoji">{cur.emoji}</div>
        <h1>{cur.t}</h1>
        {cur.d && <p className="slide-desc">{cur.d}</p>}
        {nx && <p className="slide-next">다음 · <b className="num">{nx.s}</b> {nx.emoji} {nx.t}</p>}
      </div>
      {list('slide-list')}
    </div>
    {extra}
  </div>
}

// 진행자: 장표 띄우기·넘기기·내리기
export function SlideControl({ view, run, busy }) {
  const [open, setOpen] = useState(false)
  const L = view.slides ?? []
  if (!L.length) return null
  const i = view.slide, on = slideOn(view), auto = slideForNow(L)
  return <div className={`slide-ctl ${on ? 'on' : ''}`}>
    <div className="sc-head"><b>🕐 시간 장표</b><span>{on ? `빔·폰에 띄움 · ${L[i].s} ${L[i].t}` : '꺼짐'}</span></div>
    {on ? <div className="sc-btns">
      <button className="ghost" disabled={busy || i <= 0} onClick={() => run('slide', { i: i - 1 })}>◀ 이전</button>
      <button className="go" disabled={busy || i >= L.length - 1} onClick={() => run('slide', { i: i + 1 })}>다음 장표 ▶</button>
      <button className="ghost" disabled={busy} onClick={() => run('slide', { i: null })}>✕ 내리기</button>
    </div>
      : <button className="go" disabled={busy} onClick={() => run('slide', { i: auto })}>🕐 장표 띄우기 · {L[auto].s} {L[auto].t}</button>}
    <button className="sc-more" onClick={() => setOpen(!open)}>{open ? '목록 닫기 ▲' : '다른 시간 장표 고르기 ▼'}</button>
    {open && <div className="sc-list">{L.map((x, k) => <button key={k} className={k === i ? 'cur' : ''} disabled={busy} onClick={() => { run('slide', { i: k }); setOpen(false) }}>
      <span className="num">{x.s}</span> {x.emoji} {x.t}</button>)}</div>}
    <small>문제를 열면 장표는 자동으로 내려가요. 다시 띄우려면 위 버튼을 누르세요.</small>
  </div>
}
