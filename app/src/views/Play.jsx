import { useEffect, useState } from 'react'
import { rpc } from '../lib/supabase'

// #/play — 게임 고르기(진행자용 첫 화면). 참가자는 QR 로 각 게임에 바로 들어가므로 여기를 거치지 않는다.
const GAMES = [
  {
    id: 'quiz', emoji: '🍻', name: '한잔 퀴즈', tag: '송년회·워크숍',
    desc: '폰으로 다 같이 푸는 실시간 퀴즈. 순위 발표, 시상, 경품 추첨까지 한 번에.',
    meta: ['10~60명 검증', '30~40분'],
    host: '#/host', screen: '#/screen', join: '#/', demo: '#/demo', rooms: true,
  },
  {
    id: 'race', emoji: '🏎️', name: '브레인 악셀 그랑프리', tag: '팀 대항전',
    desc: '팀별 드라이버가 문제를 풀어 차를 달리게 하고, 나머지는 응원단으로 함께 뛰는 레이스.',
    meta: ['팀 대항', '20~30분'],
    host: '#/race/admin', screen: '#/race/screen', join: '#/race', demo: '#/race/demo',
  },
]

const ROOT = location.origin + location.pathname          // ?r= 없는 주소
const roomUrl = (code, hash) => `${ROOT}?r=${code}${hash}`
const ERR = { BAD_PIN_FORMAT: 'PIN은 4~12자로 정해 주세요', BAD_NAME: '방 이름을 적어 주세요', TOO_MANY_ROOMS: '방이 너무 많이 만들어졌어요. 잠시 뒤에 다시 해 주세요' }
const MINE = 'hq-my-rooms'
const loadMine = () => { try { return JSON.parse(localStorage.getItem(MINE) ?? '[]') } catch { return [] } }

// 새 방 만들기 → 코드·링크
function NewRoom({ onMade }) {
  const [name, setName] = useState('')
  const [pin, setPin] = useState('')
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState('')
  const submit = async (e) => {
    e.preventDefault(); setErr('')
    if (!name.trim()) return setErr(ERR.BAD_NAME)
    if (pin.length < 4 || pin.length > 12) return setErr(ERR.BAD_PIN_FORMAT)
    setBusy(true)
    try { const r = await rpc('hq_room_create', { p_name: name.trim(), p_pin: pin }); onMade(r) }
    catch (x) { setErr(ERR[x.message] ?? '잠시 뒤에 다시 해 주세요') }
    finally { setBusy(false) }
  }
  return <form className="play-form" onSubmit={submit}>
    <label>방 이름<input value={name} maxLength={30} placeholder="예: 채티 송년회" onChange={(e) => setName(e.target.value)} /></label>
    <label>진행자 PIN<input value={pin} maxLength={12} inputMode="numeric" placeholder="4~12자, 진행할 때 필요해요" onChange={(e) => setPin(e.target.value)} /></label>
    {err && <p className="play-err">{err}</p>}
    <button className="play-go" disabled={busy}>{busy ? '만드는 중…' : '방 만들기'}</button>
  </form>
}

function RoomLinks({ r }) {
  const [copied, setCopied] = useState(false)
  const copy = async () => {
    const url = roomUrl(r.code, '#/')
    try { await navigator.clipboard.writeText(url) } catch { prompt('참가 주소를 복사하세요', url); return }
    setCopied(true); setTimeout(() => setCopied(false), 1800)
  }
  return <div className="play-room">
    <div className="play-room-top"><span>{r.name}</span><b>{r.code}</b></div>
    <a className="play-go" href={roomUrl(r.code, '#/host')}>진행 시작하기</a>
    <div className="play-row">
      <a href={roomUrl(r.code, '#/screen')} target="_blank" rel="noreferrer">빔 화면 열기</a>
      <button type="button" onClick={copy}>{copied ? '복사했어요 ✓' : '참가 링크'}</button>
      <a href={roomUrl(r.code, '#/')} target="_blank" rel="noreferrer">참가 화면</a>
    </div>
  </div>
}

function Rooms() {
  const [mine, setMine] = useState(loadMine)
  const [open, setOpen] = useState(false)
  const made = (r) => {
    const n = [{ ...r, at: Date.now() }, ...mine.filter((x) => x.code !== r.code)].slice(0, 8)
    setMine(n); setOpen(false); try { localStorage.setItem(MINE, JSON.stringify(n)) } catch { /* noop */ }
  }
  return <div className="play-rooms">
    {mine.length > 0 && <p className="play-label">내가 만든 방</p>}
    {mine.slice(0, 3).map((r) => <RoomLinks key={r.code} r={r} />)}
    {open ? <NewRoom onMade={made} /> : <button type="button" className="play-new" onClick={() => setOpen(true)}>＋ 새 방 만들기</button>}
  </div>
}

// 참가자: 방 코드로 들어가기
function EnterCode() {
  const [code, setCode] = useState('')
  const [err, setErr] = useState('')
  const go = async (e) => {
    e.preventDefault(); setErr('')
    const c = code.trim().toUpperCase()
    if (!/^[A-Z0-9]{6}$/.test(c)) return setErr('방 코드 6자리를 적어 주세요')
    const r = await rpc('hq_room_info', { p_code: c }).catch(() => null)
    if (!r) return setErr('그런 방이 없어요. 코드를 다시 확인해 주세요')
    location.href = roomUrl(c, '#/')
  }
  return <form className="play-code" onSubmit={go}>
    <input value={code} maxLength={6} placeholder="방 코드 6자리" autoCapitalize="characters" onChange={(e) => setCode(e.target.value)} />
    <button>입장</button>
    {err && <p className="play-err">{err}</p>}
  </form>
}

export default function Play() {
  const [copied, setCopied] = useState('')
  useEffect(() => { document.title = '팀CA 게임존' }, [])
  const copy = async (g) => {
    const url = ROOT + g.join
    try { await navigator.clipboard.writeText(url) } catch { prompt('참가 주소를 복사하세요', url); return }
    setCopied(g.id); setTimeout(() => setCopied(''), 1800)
  }
  return (
    <div className="play">
      <header className="play-head">
        <p className="play-kicker">팀CA</p>
        <h1>게임존</h1>
        <p className="play-sub">오늘 할 게임을 고르세요. 참가자는 빔 화면의 QR로 바로 들어와요.</p>
        <EnterCode />
      </header>
      <div className="play-list">
        {GAMES.map((g) => (
          <section key={g.id} className={`play-card play-${g.id}`}>
            <div className="play-top">
              <span className="play-emoji" aria-hidden>{g.emoji}</span>
              <div>
                <span className="play-tag">{g.tag}</span>
                <h2>{g.name}</h2>
              </div>
            </div>
            <p className="play-desc">{g.desc}</p>
            <p className="play-meta">{g.meta.join(' · ')}</p>
            {g.rooms ? <>
              <Rooms />
              <p className="play-label">기본 방 (회사 행사용)</p>
              <div className="play-row">
                <a href={ROOT + g.host}>진행</a>
                <a href={ROOT + g.screen} target="_blank" rel="noreferrer">빔 화면</a>
                <a href={ROOT + g.demo}>미리보기</a>
              </div>
            </> : <>
              <a className="play-go" href={ROOT + g.host}>진행 시작하기</a>
              <div className="play-row">
                <a href={ROOT + g.screen} target="_blank" rel="noreferrer">빔 화면 열기</a>
                <button type="button" onClick={() => copy(g)}>{copied === g.id ? '복사했어요 ✓' : '참가 링크'}</button>
                <a href={ROOT + g.demo}>미리보기</a>
              </div>
            </>}
          </section>
        ))}
        <section className="play-card play-soon" aria-label="준비 중인 게임">
          <span className="play-emoji" aria-hidden>🎲</span>
          <p>다음 게임 준비 중</p>
        </section>
      </div>
    </div>
  )
}
