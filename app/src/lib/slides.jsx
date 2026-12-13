import { useEffect, useRef, useState } from 'react'
import { rpc } from './supabase'

// 진행 장표: 진행자가 버튼으로 넘기는 오늘의 순서. view.slides=[{t,d,emoji,cover?}], view.slide=지금 번호(null=끔)
// cover:true 는 표지(입장) 장표: 큰 제목 + 큰 입장 QR. 나머지는 순서만(시간 없이) 보여 준다
export const slideOn = (view) => view?.slide != null && Array.isArray(view.slides) && !!view.slides[view.slide]

const LAST = 'hq-slide-last'
const lastSlide = (n) => { try { const k = +localStorage.getItem(LAST); return Number.isInteger(k) && k >= 0 && k < n ? k : 0 } catch { return 0 } }
const remember = (k) => { try { if (k != null) localStorage.setItem(LAST, String(k)) } catch { /* 없음 */ } }

function Cover({ view, phone, bigQR }) {
  const c = view.slides[view.slide]
  if (phone) return <div className="panel cover-phone">
    <div className="cv-badge">{c.badge || '🎄 2026'}</div>
    <div className="cv-emoji">{c.emoji || '🎄'}</div>
    <h1>{c.t}</h1>
    {c.d && <p>{c.d}</p>}
    <small>입장 완료! 화면을 보면서 기다려 주세요 💛</small>
  </div>
  return <div className="screen cover-screen">
    <div className="cv-glow" aria-hidden="true" />
    <div className="cv-main">
      <div className="cv-badge">{c.badge || '🎄 2026'}</div>
      <h1><span className="cv-emoji">{c.emoji || '🎄'}</span>{c.t}</h1>
      {c.d && <p className="cv-sub">{c.d}</p>}
      {c.foot && <p className="cv-foot">{c.foot}</p>}
    </div>
    <div className="cv-qr">
      {bigQR}
      <b>QR 찍고 입장!</b>
      <span>닉네임은 <em>1팀 이름</em>처럼</span>
      <span className="num cv-count">{view.players}명 입장</span>
    </div>
  </div>
}

// 명장면 갤러리: {gallery:k, t, by, media:'img'|'video', page:'1/3', e:출품 번호}. 사진·영상은 hq_images idx=-k 에 둔다
const media = new Map()
function loadMedia(k) {
  if (!media.has(k)) media.set(k, rpc('hq_gallery_img', { p_k: k }).catch(() => { media.delete(k); return null }))
  return media.get(k)
}
const galTotal = (L) => new Set(L.filter((x) => x.gallery || x.galintro).map((x) => x.e)).size

// 출품작 제목 장표: {galintro:true, e, t, by}. 다음 장(사진·영상)을 미리 받아 둔다
function GalIntro({ view, phone }) {
  const L = view.slides, i = view.slide, cur = L[i]
  useEffect(() => { if (!phone) { const nx = L[i + 1]; if (nx?.gallery) loadMedia(nx.gallery) } }, [i, phone]) // eslint-disable-line
  const head = `🎬 그땐 그랬지 · 출품작 ${cur.e} / ${galTotal(L)}`
  if (phone) return <div className="panel gal-phone">
    <small>{head}</small><div className="sp-emoji">🎬</div><b>{cur.t}</b><p>{cur.by} 출품</p><small>빔 화면을 봐 주세요! 곧 작품이 나와요</small>
  </div>
  return <div className="screen gi-screen">
    <div className="cv-glow" aria-hidden="true" />
    <span className="gal-tag">{head}</span>
    <h1>{cur.t}</h1>
    <p className="gi-by">{cur.by} 출품</p>
  </div>
}

// 영상은 진행자가 폰에서 멈춤·재생·처음부터·소리를 조절한다 (항목의 paused·muted·seek 값)
function GalVideo({ cur, src }) {
  const ref = useRef(null)
  const start = (v) => { if (cur.paused) return; v.play().catch(() => { v.muted = true; v.play().catch(() => {}) }) }
  useEffect(() => { const v = ref.current; if (!v) return; if (cur.paused) v.pause(); else start(v) }, [cur.paused]) // eslint-disable-line
  useEffect(() => { const v = ref.current; if (v && cur.seek) { v.currentTime = 0; start(v) } }, [cur.seek]) // eslint-disable-line
  useEffect(() => {
    const v = ref.current; if (!v || cur.muted == null) return
    v.muted = !!cur.muted
    if (!v.muted && v.paused && !cur.paused) v.play().catch(() => { v.muted = true; start(v) })
  }, [cur.muted]) // eslint-disable-line
  return <video ref={ref} key={cur.gallery} className="gal-main" src={src} loop playsInline controls
    onCanPlay={(e) => { const v = e.currentTarget; if (cur.muted != null) v.muted = !!cur.muted; if (v.paused) start(v) }} />
}

function Gallery({ view, phone }) {
  const L = view.slides, i = view.slide, cur = L[i]
  const [src, setSrc] = useState(null)
  useEffect(() => {
    if (phone) return
    let dead = false; setSrc(null)
    loadMedia(cur.gallery).then((d) => { if (!dead) setSrc(d) })
    const nx = L[i + 1] ?? {}, nn = L[i + 2] ?? {}
    if (nx.gallery) loadMedia(nx.gallery); else if (nx.galintro && nn.gallery) loadMedia(nn.gallery)   // 다음 장 미리 받기
    return () => { dead = true }
  }, [cur.gallery, phone]) // eslint-disable-line
  const head = `🎬 그땐 그랬지 · 출품작 ${cur.e} / ${galTotal(L)}`
  if (phone) return <div className="panel gal-phone">
    <small>{head}</small><div className="sp-emoji">🎬</div><b>{cur.t}{cur.page ? ` (${cur.page})` : ''}</b><p>{cur.by} 출품</p><small>빔 화면을 봐 주세요! 다 보고 나면 명장면 투표가 열려요</small>
  </div>
  const video = cur.media === 'video'
  return <div className="screen gal-screen">
    {src && !video && <img className="gal-bg" src={src} alt="" aria-hidden="true" />}
    <div className="gal-cap"><span className="gal-tag">{head}{cur.page ? ` · 사진 ${cur.page}` : ''}</span><b>{cur.t}</b><span>{cur.by} 출품</span></div>
    {src ? (video ? <GalVideo cur={cur} src={src} />
      : <img key={cur.gallery} className="gal-main" src={src} alt={cur.t} />)
      : <div className="gal-load">불러오는 중…</div>}
  </div>
}

// 순위 장표: {rank:true, emoji, t, d}. 지금 개인 누적 순위(동점은 같은 등수)대로 줄 세운다. 선물 고르는 순서 등
function RankSlide({ view, phone }) {
  const cur = view.slides[view.slide], R = (view.ranking?.length ? view.ranking : view.roster ?? []).filter((x) => !x.bot).slice(0, 12)
  const rows = <ol className={phone ? 'rk-list rk-phone' : 'rk-list'}>{R.map((x, j) => <li key={j} className={x.is_me ? 'me' : ''}>
    <span className="num rk-n">{x.rank}</span><b>{x.name}</b><span className="num rk-s">{Number(x.score).toLocaleString()}점</span></li>)}</ol>
  if (phone) return <div className="panel rk-wrap"><small>{cur.emoji} {cur.t}</small>{cur.d && <p>{cur.d}</p>}{rows}</div>
  return <div className="screen rk-screen">
    <div className="rk-head"><span className="slide-emoji">{cur.emoji}</span><h1>{cur.t}</h1>{cur.d && <p className="slide-desc">{cur.d}</p>}</div>
    {rows}
  </div>
}

export function ScheduleSlide({ view, phone = false, extra = null, bigQR = null }) {
  const L = view.slides, i = view.slide, cur = L[i]
  if (cur.cover) return <Cover view={view} phone={phone} bigQR={bigQR} />
  if (cur.rank) return <RankSlide view={view} phone={phone} />
  if (cur.galintro) return <GalIntro view={view} phone={phone} />
  if (cur.gallery) return <Gallery view={view} phone={phone} />
  const steps = L.map((x, k) => ({ ...x, k })).filter((x) => !x.cover && !x.gallery && !x.galintro && !x.rank)
  const n = steps.findIndex((x) => x.k === i), nx = steps[n + 1]
  const list = (cls) => <ol className={cls}>{steps.map((x, j) => <li key={x.k} className={j < n ? 'past' : j === n ? 'cur' : ''}>
    <span className="num">{j < n ? '✓' : j + 1}</span><span>{x.emoji} {x.t}</span></li>)}</ol>
  if (phone) return <div className="slide-phone">
    <div className="panel sp-now"><small>지금 · <b className="num">{n + 1} / {steps.length}</b></small><div className="sp-emoji">{cur.emoji}</div><b>{cur.t}</b>{cur.d && <p>{cur.d}</p>}</div>
    {nx && <div className="panel sp-next"><small>다음</small><b>{nx.emoji} {nx.t}</b></div>}
    <div className="panel"><small>📋 오늘의 순서</small>{list('sp-list')}</div>
  </div>
  return <div className="screen slide-screen">
    <div className="screen-head"><span className="round">📋 오늘의 순서</span><span className="num">{n + 1} / {steps.length}</span></div>
    <div className="slide-grid">
      <div className="slide-now">
        <span className="slide-tag">지금 · <b className="num">{n + 1}번째</b></span>
        <div className="slide-emoji">{cur.emoji}</div>
        <h1>{cur.t}</h1>
        {cur.d && <p className="slide-desc">{cur.d}</p>}
        {nx && <p className="slide-next">다음 · {nx.emoji} {nx.t}</p>}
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
  const i = view.slide, on = slideOn(view), last = lastSlide(L.length)
  const go = (k) => { remember(k); run('slide', { i: k }) }
  const label = (x) => `${x.emoji} ${x.galintro ? '제목 · ' : ''}${x.t}${x.page ? ` (${x.page})` : ''}${x.by ? ` · ${x.by}` : ''}`
  const vid = on && L[i].media === 'video' ? L[i] : null
  const setVid = (patch) => run('slides_set', { list: L.map((x, k) => (k === i ? { ...x, ...patch } : x)) })
  const coverK = L.findIndex((x) => x.cover)
  return <div className={`slide-ctl ${on ? 'on' : ''}`}>
    <div className="sc-head"><b>📋 진행 장표</b><span>{on ? `빔·폰에 띄움 · ${label(L[i])}` : '꺼짐'}</span></div>
    {on ? <div className="sc-btns">
      <button className="ghost" disabled={busy || i <= 0} onClick={() => go(i - 1)}>◀ 이전</button>
      <button className="go" disabled={busy || i >= L.length - 1} onClick={() => go(i + 1)}>{L[i + 1] ? `다음 ▶ ${L[i + 1].emoji}` : '마지막'}</button>
      <button className="ghost" disabled={busy} onClick={() => run('slide', { i: null })}>✕ 내리기</button>
    </div>
      : <button className="go" disabled={busy} onClick={() => go(last)}>📋 장표 띄우기 · {label(L[last])}</button>}
    {!on && last !== coverK && coverK >= 0 && <button className="ghost" disabled={busy} onClick={() => go(coverK)}>🎄 표지(입장) 장표 띄우기</button>}
    {vid && <div className="sc-btns sc-vid">
      <button className="go" disabled={busy} onClick={() => setVid({ paused: !vid.paused })}>{vid.paused ? '▶ 영상 재생' : '⏸ 영상 멈춤'}</button>
      <button className="ghost" disabled={busy} onClick={() => setVid({ paused: false, seek: Date.now() })}>⏮ 처음부터</button>
      <button className="ghost" disabled={busy} onClick={() => setVid({ muted: vid.muted === false })}>{vid.muted === false ? '🔇 소리 끄기' : '🔊 소리 켜기'}</button>
    </div>}
    {on && L[i + 1] && <small>다음 장표: {label(L[i + 1])}</small>}
    <button className="sc-more" onClick={() => setOpen(!open)}>{open ? '목록 닫기 ▲' : '장표 골라 띄우기 ▼'}</button>
    {open && <div className="sc-list">{L.map((x, k) => <button key={k} className={k === i ? 'cur' : ''} disabled={busy} onClick={() => { go(k); setOpen(false) }}>
      <span className="num">{x.cover ? '표지' : x.gallery || x.galintro ? '🎬' : x.rank ? '🏅' : L.slice(0, k).filter((y) => !y.cover && !y.gallery && !y.galintro && !y.rank).length + 1}</span> {label(x)}</button>)}</div>}
    <small>문제를 열면 장표는 자동으로 내려가요. 다시 띄우면 마지막에 보던 장표부터 나와요.</small>
  </div>
}
