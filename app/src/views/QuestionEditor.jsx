import { useEffect, useState } from 'react'
import { ask } from '../lib/confirm'
import { parseYouTube } from '../lib/ui'
import { mmss } from '../lib/ytplayer'
import { ArrowDown, ArrowUp, Braces, ChevronLeft, ChevronRight, ImagePlus, Music, Plus, Save, Shuffle, Smartphone, Trash2 } from 'lucide-react'

// 회차 이름 ↔ 은행 카테고리 (이 문제만 다시 뽑기에 쓴다)
const ROUND_CAT = { '추억 소환': '추억', '학창 시절 소환': '학창시절', '게임·인터넷 추억': '게임', '요즘 트렌드': '트렌드', '요즘 인물 퀴즈': '인물', '추억의 가요': '가요',
  '노래 퀴즈': '노래', '요즘 말 테스트': '요즘 말', '예능·드라마 소환': '예능', '예능·드라마': '예능', '이모지 퀴즈': '이모지', '회사 생활': '회사', '상식 퀴즈': '상식', '과학 상식': '과학',
  '100명에게 물었습니다': '다수결', '소수가 이긴다': '소수결', '올인 베팅': '베팅', '숫자 맞히기': '숫자', '우리 부서 퀴즈': '우리 부서', '두뇌 게임': '두뇌' }

const TYPES = [['mc', '4지선다'], ['ox', 'O/X'], ['num', '숫자'], ['stop', '스톱워치'], ['unique', '눈치 숫자'], ['survey', '다수결'], ['minority', '소수결'], ['poll', '투표'], ['caption', '제목학원']]
const NO_ANSWER = ['poll', 'survey', 'minority', 'unique', 'caption']
// 보기가 없는 유형
const NO_OPTS = ['ox', 'num', 'stop', 'unique', 'caption']
const LIMITS = [10, 15, 20, 30]

const blank = () => ({ round: '', type: 'mc', q: '', opts: ['', '', '', ''], answer: 0, note: '', host: '', is_bet: false, limit_sec: 15, reveal: '', pinned: true, media: '' })

// 서버 형식 ↔ 편집 형식
const fromServer = (r) => ({
  round: r.round ?? '', type: r.type, q: r.q ?? '', note: r.note ?? '', host: r.host ?? '',
  opts: r.type === 'ox' ? ['', '', '', ''] : [...(r.opts ?? []), '', '', '', ''].slice(0, 4),
  hints: r.hints ?? [], answer: r.answer, is_bet: !!r.is_bet, x2: !!r.x2, limit_sec: r.limit_sec ?? 15, reveal: r.reveal ?? '', pinned: !!r.pinned, media: r.media ?? '', practice: !!r.practice,
})
const toServer = (e) => ({
  round: e.round.trim(), type: e.type, q: e.q.trim(), note: e.note.trim(), host: e.host.trim(),
  hints: e.hints ?? [],
  opts: ['ox', 'stop', 'unique', 'caption'].includes(e.type) ? [] : e.type === 'num' ? [e.opts[0].trim()] : e.opts.map((o) => o.trim()),
  answer: NO_ANSWER.includes(e.type) ? null : e.answer, is_bet: !['poll', 'caption'].includes(e.type) && e.is_bet, x2: !e.is_bet && !e.practice && !!e.x2, limit_sec: e.limit_sec, reveal: e.reveal, pinned: e.pinned, media: e.media.trim(), practice: !!e.practice,
})

function problems(list) {
  const out = []
  list.forEach((e, i) => {
    const n = `${i + 1}번`
    if (!e.q.trim()) out.push(`${n}: 문제를 적어 주세요`)
    if (!NO_OPTS.includes(e.type) && e.opts.some((o) => !o.trim())) out.push(`${n}: 보기 4개를 모두 채워 주세요`)
    if (e.type === 'num' && !Number.isInteger(e.answer)) out.push(`${n}: 정답 숫자를 적어 주세요`)
    if (e.type === 'stop' && !(e.answer > 0)) out.push(`${n}: 목표 초를 적어 주세요`)
    if (!NO_ANSWER.includes(e.type) && (e.answer == null || e.answer < 0)) out.push(`${n}: 정답을 골라 주세요`)
  })
  if (list.filter((e) => e.is_bet).length > 1) out.push('베팅 문제는 하나만 둘 수 있어요')
  return out
}

/**
 * 진행자용 문항 편집기. 폰에서도 고칠 수 있게 칸 채우기 방식.
 * 저장은 대기 단계에서만 된다(게임 중 문항이 바뀌면 점수가 꼬이므로 서버가 막는다).
 */
export default function QuestionEditor({ admin, phase, setMsg, images, onImage, onPreview, onSaved, audios = [], onAudio, addSignal = 0 }) {
  const [list, setList] = useState(null)
  const [dirty, setDirty] = useState(false)
  const [json, setJson] = useState(null)
  const [busy, setBusy] = useState(false)
  const [open, setOpen] = useState(null)   // 편집 중인 문제 번호(null 이면 목록)

  const load = () => admin('questions_get').then((r) => { setList(r.map(fromServer)); setDirty(false) }).catch(() => {})
  useEffect(() => { load() }, []) // eslint-disable-line
  // 위쪽 '+' 버튼에서 '직접 만들기'를 누르면 빈 문제를 만들고 바로 편집 화면으로
  useEffect(() => { if (addSignal && list) { setList((l) => [...l, blank()]); setDirty(true); setOpen(list.length) } }, [addSignal]) // eslint-disable-line

  const edit = (i, patch) => { setList((l) => l.map((e, k) => (k === i ? { ...e, ...patch } : e))); setDirty(true) }
  const move = (i, d) => { setList((l) => { const c = [...l]; [c[i], c[i + d]] = [c[i + d], c[i]]; return c }); setDirty(true); setOpen((o) => (o === i ? i + d : o)) }
  // 이 문제만 같은 카테고리의 다른 은행 문제로 바꾼다(편집 중인 내용에만 반영, 저장해야 적용)
  async function reroll(i) {
    const e = list[i]
    if (images.includes(i) || audios.includes(i)) return setMsg('사진·음원이 붙은 문제는 바꿀 수 없어요. 직접 고치거나 지워 주세요')
    const cat = e.is_bet ? '베팅' : ROUND_CAT[e.round]
    if (!cat) return setMsg('이 문제는 은행 카테고리를 알 수 없어서 다시 뽑을 수 없어요')
    let pack = 'boss'; try { pack = localStorage.getItem('hq-pack') || 'boss' } catch { /* noop */ }
    let items; try { items = await admin('bank_list', { cat, pack }) } catch { return }
    const taken = new Set(list.map((x) => `${x.q}|${x.media}`))
    const pool = items.filter((b) => !taken.has(`${b.q}|${b.media ?? ''}`))
    if (!pool.length) return setMsg(`'${cat}'에 바꿀 문제가 더 없어요`)
    const least = Math.min(...pool.map((b) => b.used ?? 0))
    const fresh = pool.filter((b) => (b.used ?? 0) <= least + 1)
    const b = fresh[Math.floor(Math.random() * fresh.length)]
    edit(i, { ...fromServer({ ...b, round: e.round, is_bet: e.is_bet, limit_sec: b.media ? 25 : 15, reveal: '', pinned: false }), pinned: false })
    setMsg(`${i + 1}번을 다른 '${cat}' 문제로 바꿨어요. 저장을 눌러야 적용돼요`)
  }
  const remove = async (i) => { if (await ask(`${i + 1}번 문제를 지울까요?`, { ok: '지우기', danger: true })) { setOpen(null); setList((l) => l.filter((_, k) => k !== i)); setDirty(true) } }

  async function save() {
    const bad = problems(list)
    if (bad.length) return setMsg(bad.slice(0, 3).join(' · '))
    // 사진 문제의 '(이름 1)' 같은 자리 표시는 막지 않고 한 번 확인만 한다(나중에 채워도 되게)
    const todo = list.map((e, i) => (e.opts.some((o) => /^\(이름 \d\)$/.test(o.trim())) ? i + 1 : 0)).filter(Boolean)
    if (todo.length && !(await ask(`${todo.join(', ')}번 문제의 보기가 아직 '(이름 1)' 같은 자리 표시예요.\n그대로 저장할까요? (게임 전에 채우거나 지워 주세요)`, { ok: '그대로 저장' }))) return
    setBusy(true)
    try { await admin('questions', { list: list.map(toServer) }); setMsg(`${list.length}개 문항을 저장했어요`); setDirty(false); onSaved?.() }
    catch { /* admin() 이 메시지를 띄운다 */ } finally { setBusy(false) }
  }

  if (!list) return <p className="lead">문항 불러오는 중…</p>
  const locked = phase !== 'lobby'

  if (json != null) return <div className="qe">
    <div className="qe-bar"><b>JSON 직접 편집</b>
      <button className="ghost" onClick={() => { try { setList(JSON.parse(json).map(fromServer)); setDirty(true); setJson(null) } catch { setMsg('JSON 형식이 잘못됐어요') } }}>폼으로 돌아가기</button></div>
    <textarea value={json} onChange={(e) => setJson(e.target.value)} />
  </div>

  return <div className="qe">
    {locked && <p className="err">게임 중에는 문항을 바꿀 수 없어요. 새 게임이나 한 판 더를 누르면 다시 편집할 수 있어요.</p>}
    {open == null && <div className="group qe-list">
      {list.map((e, i) => <button key={i} type="button" className="qe-row" onClick={() => setOpen(i)}>
        <b className="num">{i + 1}</b>
        <span className="qe-row-main"><small>{e.round || '라운드 없음'}{e.is_bet ? ' · 베팅' : e.x2 ? ' · ⚡2배' : ''}</small>{e.q || '(문제를 적어 주세요)'}</span>
        <span className="qe-tags">{images.includes(i) && <i>사진</i>}{audios.includes(i) ? <i>노래 · 클립</i> : e.media && <i className={parseYouTube(e.media)?.start ? 'start' : 'nostart'}>{parseYouTube(e.media) ? (parseYouTube(e.media).start ? `노래 ${mmss(parseYouTube(e.media).start)}부터` : '노래 · 처음부터') : '노래'}</i>}{e.practice && <i>연습</i>}</span>
        <ChevronRight size={18} />
      </button>)}
    </div>}
    {open != null && list[open] && <div className="qe-detail-bar">
      <button type="button" className="ghost" onClick={() => setOpen(null)}><ChevronLeft size={16} style={{ verticalAlign: -3 }} /> 목록</button>
      <span className="num">{open + 1} / {list.length}</span>
      <span>
        <button type="button" className="ghost" disabled={open === 0} onClick={() => setOpen(open - 1)} aria-label="이전 문제"><ChevronLeft size={16} /></button>
        <button type="button" className="ghost" disabled={open >= list.length - 1} onClick={() => setOpen(open + 1)} aria-label="다음 문제"><ChevronRight size={16} /></button>
      </span>
    </div>}
    {open != null && list[open] && <button type="button" className="ghost qe-reroll" disabled={phase !== 'lobby'} onClick={() => reroll(open)}>
      <Shuffle size={16} style={{ verticalAlign: -3 }} /> 이 문제만 같은 카테고리에서 다시 뽑기{phase !== 'lobby' && ' (게임 시작 전에만)'}</button>}
    {list.map((e, i) => i === open && (
      <fieldset key={i} className="qe-card" disabled={locked}>
        {e.reveal && !images.includes(i) && !dirty && <div className="warn">사진 연출 문제인데 사진이 아직 없어요. 아래 '사진 붙이기'를 눌러 주세요.</div>}
        <div className="qe-head">
          <b className="num">{i + 1}</b>
          <input className="qe-round" placeholder="라운드 이름 (예: R1 추억 소환)" value={e.round} onChange={(ev) => edit(i, { round: ev.target.value })} />
          <button type="button" aria-label="위로" disabled={i === 0} onClick={() => move(i, -1)}><ArrowUp size={16} /></button>
          <button type="button" aria-label="아래로" disabled={i === list.length - 1} onClick={() => move(i, 1)}><ArrowDown size={16} /></button>
          <button type="button" aria-label="삭제" onClick={() => remove(i)}><Trash2 size={16} /></button>
        </div>
        <div className="seg">{TYPES.map(([v, l]) => (
          <button type="button" key={v} className={e.type === v ? 'on' : ''} onClick={() => edit(i, { type: v, answer: NO_ANSWER.includes(v) ? null : v === 'stop' ? 10000 : v === 'num' ? (e.type === 'num' ? e.answer : null) : (['num', 'stop'].includes(e.type) ? 0 : e.answer ?? 0), limit_sec: v === 'stop' ? 18 : v === 'caption' ? 60 : e.type === 'caption' ? 15 : e.limit_sec, is_bet: ['poll', 'caption'].includes(v) ? false : e.is_bet })}>{l}</button>))}
        </div>
        {e.type === 'survey' && <p className="lead" style={{ fontSize: 13, margin: 0 }}>다수결: 정답은 공개할 때 가장 많이 고른 보기로 정해져요</p>}
        {e.type === 'minority' && <p className="lead" style={{ fontSize: 13, margin: 0 }}>소수결: 정답은 공개할 때 가장 적게 고른 보기로 정해져요</p>}
        <textarea className="qe-q" rows={2} placeholder="문제" value={e.q} onChange={(ev) => edit(i, { q: ev.target.value })} />
        {e.type === 'stop' && <div className="qe-num"><label>목표 초 (예: 10)<input inputMode="decimal" value={e.answer != null ? e.answer / 1000 : ''} onChange={(ev) => { const t = parseFloat(ev.target.value); edit(i, { answer: Number.isFinite(t) ? Math.round(t * 1000) : null, limit_sec: Number.isFinite(t) ? Math.ceil(t) + 8 : e.limit_sec }) }} /></label>
          <p className="lead" style={{ fontSize: 13, margin: 0 }}>각자 폰에서 시간을 재요. 숫자는 3초 뒤 사라지고, 가장 가까운 사람이 정답</p></div>}
        {e.type === 'mc' && !e.media && !audios.includes(i) && <label className="qe-hints">연상 퀴즈 힌트 (선택 · 한 줄에 하나, 시간에 따라 하나씩 공개)
          <textarea rows={3} value={(e.hints ?? []).join('\n')} placeholder="비워 두면 힌트 없음" onChange={(ev) => edit(i, { hints: ev.target.value.split('\n').map((x) => x.trim()).filter(Boolean).slice(0, 6), limit_sec: ev.target.value.trim() ? Math.max(e.limit_sec, 20) : e.limit_sec })} /></label>}
        {e.type === 'unique' && <p className="lead" style={{ fontSize: 13, margin: 0 }}>눈치 숫자: 1~100 중 하나를 내고, 아무도 안 겹친 숫자 중 가장 작은 숫자를 낸 사람이 승리(정답은 공개할 때 정해져요)</p>}
        {e.type === 'caption' && <p className="lead" style={{ fontSize: 13, margin: 0 }}>제목학원: 아래에서 사진을 꼭 붙여 주세요. 제한 시간 동안 각자 폰으로 제목(30자)을 쓰고, 진행자가 투표를 열면 30초 동안 가장 웃긴 제목에 투표해요. 1등 1,000점 · 2등 500점 · 3등 300점</p>}
        {e.type === 'stop' || e.type === 'unique' || e.type === 'caption' ? null : e.type === 'num'
          ? <div className="qe-num"><label>정답 숫자<input inputMode="numeric" value={e.answer ?? ''} onChange={(ev) => { const t = ev.target.value.replace(/[^0-9-]/g, ''); edit(i, { answer: t === '' || t === '-' ? null : Number(t) }) }} /></label>
              <label>단위(선택)<input placeholder="예: 층, 원, 년" value={e.opts[0]} onChange={(ev) => edit(i, { opts: [ev.target.value, '', '', ''] })} /></label>
              <p className="lead" style={{ fontSize: 13, margin: 0 }}>가장 가까운 숫자를 쓴 사람이 정답, 가까울수록 점수가 높아요(빠르기 무관)</p></div>
          : e.type === 'ox'
          ? <div className="qe-ox">{['O', 'X'].map((l, k) => (
              <button type="button" key={l} className={e.answer === k ? 'on' : ''} onClick={() => edit(i, { answer: k })}>{l}{e.answer === k && ' · 정답'}</button>))}</div>
          : <div className="qe-opts">{e.opts.map((o, k) => (
              <div key={k} className={`qe-opt ${e.type === 'mc' && e.answer === k ? 'on' : ''}`}>
                {e.type === 'mc'
                  ? <button type="button" aria-label={`${k + 1}번을 정답으로`} onClick={() => edit(i, { answer: k })}>{e.answer === k ? '정답' : k + 1}</button>
                  : <span>{k + 1}</span>}
                <input placeholder={`보기 ${k + 1}`} value={o} onChange={(ev) => edit(i, { opts: e.opts.map((x, j) => (j === k ? ev.target.value : x)) })} />
              </div>))}</div>}
        {e.reveal.startsWith('zoom') && images.includes(i) && !dirty && <FocusPicker admin={admin} idx={i} value={e.reveal} onPick={(v) => edit(i, { reveal: v })} />}
        <input placeholder="해설 (정답 공개 때 보여요)" value={e.note} onChange={(ev) => edit(i, { note: ev.target.value })} />
        <input placeholder="🎵 노래 퀴즈: 유튜브 링크(바로 재생) 또는 검색어 · 진행자에게만 보여요" value={e.media} onChange={(ev) => edit(i, { media: ev.target.value })} />
        <input placeholder="진행자 멘트 (문제 열 때 읽을 말, 선택)" value={e.host} onChange={(ev) => edit(i, { host: ev.target.value })} />
        <div className="qe-foot">
          <label>제한 시간 <select value={e.limit_sec} onChange={(ev) => edit(i, { limit_sec: +ev.target.value })}>
            {(e.type === 'caption' ? [30, 45, 60, 90] : LIMITS).map((s) => <option key={s} value={s}>{s}초</option>)}</select></label>
          <label>사진 연출 <select value={e.reveal.split('@')[0]} onChange={(ev) => edit(i, { reveal: ev.target.value })}>
            <option value="">그대로</option><option value="zoom">확대 → 점점 작게</option><option value="blur">흐림 → 점점 선명</option><option value="pixel">모자이크 → 점점 선명</option><option value="silhouette">그림자 → 원본</option></select></label>
          {!['poll', 'caption'].includes(e.type) && <label><input type="checkbox" checked={e.is_bet} onChange={(ev) => edit(i, { is_bet: ev.target.checked })} /> 베팅 문제</label>}
          {!e.is_bet && !e.practice && <label><input type="checkbox" checked={!!e.x2} onChange={(ev) => edit(i, { x2: ev.target.checked })} /> ⚡ 점수 2배 문제</label>}
          {!dirty && <label className="qe-img"><ImagePlus size={16} /> {images.includes(i) ? '사진 바꾸기' : '사진 붙이기'}
            <input type="file" accept="image/*" hidden onChange={(ev) => { onImage(i, ev.target.files?.[0]); ev.target.value = '' }} /></label>}
          {!dirty && images.includes(i) && <button type="button" className="qe-img" onClick={() => onImage(i, null)}><Trash2 size={14} /> 사진 빼기</button>}
          {!dirty && <AudioPick has={audios.includes(i)} onPick={(f, st) => onAudio(i, f, st)} onRemove={() => onAudio(i, null)} />}
          <button type="button" className="qe-img" onClick={() => onPreview(list.map(toServer), i)}><Smartphone size={14} /> 미리보기</button>
        </div>
      </fieldset>
    ))}
    <div className="qe-bar">
      <button className="ghost" disabled={locked} onClick={() => { setList((l) => [...l, blank()]); setDirty(true); setOpen(list.length) }}><Plus size={15} style={{ verticalAlign: -2 }} /> 문제 추가</button>
      <button className="go" disabled={locked || busy || !dirty} onClick={save}><Save size={18} />{busy ? '저장 중…' : dirty ? '저장하기' : '저장됨'}</button>
      <button className="ghost" onClick={() => setJson(JSON.stringify(list.map(toServer), null, 1))}><Braces size={15} style={{ verticalAlign: -2 }} /> JSON</button>
    </div>
    {dirty && <p className="lead" style={{ fontSize: 13 }}>사진은 저장한 뒤에 붙일 수 있어요(문항 번호가 정해져야 해서요).</p>}
  </div>
}

// 확대 문제의 시작 위치 고르기: 사진에서 처음에 크게 보여 줄 부위(귀, 눈, 입꼬리 등)를 누른다
function FocusPicker({ admin, idx, value, onPick }) {
  const [src, setSrc] = useState(null)
  useEffect(() => { admin('image_get', { idx }).then(setSrc).catch(() => {}) }, [idx]) // eslint-disable-line
  const [, at] = value.split('@'); const [x, y] = (at ?? '0.5,0.5').split(',').map(Number)
  if (!src) return null
  return <div className="focus">
    <small>확대 시작 위치: 사진에서 처음에 보여 줄 부위를 눌러 주세요 (귀·눈·입꼬리처럼 작은 부위일수록 어려워요)</small>
    <div className="focus-img" onClick={(ev) => {
      const r = ev.currentTarget.getBoundingClientRect()
      onPick(`zoom@${((ev.clientX - r.left) / r.width).toFixed(2)},${((ev.clientY - r.top) / r.height).toFixed(2)}`)
    }}>
      <img src={src} alt="확대 시작 위치 고르기" />
      <i style={{ left: `${x * 100}%`, top: `${y * 100}%` }} />
    </div>
  </div>
}

// 노래 음원 붙이기: 내 폰의 음악 파일 + 시작 초(후렴이 나오는 지점) → 20초만 잘라 저장
function AudioPick({ has, onPick, onRemove }) {
  const [start, setStart] = useState(0)
  return <span className="audio-pick">
    <label className="qe-img"><Music size={14} /> {has ? '음원 바꾸기' : '음원 붙이기'}
      <input type="file" accept="audio/*" hidden onChange={(ev) => { const f = ev.target.files?.[0]; if (f) onPick(f, Number(start) || 0); ev.target.value = '' }} /></label>
    <label className="audio-start">시작 <input type="number" min="0" inputMode="numeric" value={start} onChange={(e) => setStart(e.target.value)} />초</label>
    {has && <button type="button" className="qe-img" onClick={onRemove}><Trash2 size={14} /> 음원 빼기</button>}
  </span>
}
