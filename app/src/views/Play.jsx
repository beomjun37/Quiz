import { useEffect, useState } from 'react'

// #/play — 게임 고르기(진행자용 첫 화면). 참가자는 QR 로 각 게임에 바로 들어가므로 여기를 거치지 않는다.
const GAMES = [
  {
    id: 'quiz', emoji: '🍻', name: '한잔 퀴즈', tag: '송년회·워크숍',
    desc: '폰으로 다 같이 푸는 실시간 퀴즈. 순위 발표, 시상, 경품 추첨까지 한 번에.',
    meta: ['10~60명 검증', '30~40분'],
    host: '#/host', screen: '#/screen', join: '#/', demo: '#/demo',
  },
  {
    id: 'race', emoji: '🏎️', name: '브레인 악셀 그랑프리', tag: '팀 대항전',
    desc: '팀별 드라이버가 문제를 풀어 차를 달리게 하고, 나머지는 응원단으로 함께 뛰는 레이스.',
    meta: ['팀 대항', '20~30분'],
    host: '#/race/admin', screen: '#/race/screen', join: '#/race', demo: '#/race/demo',
  },
]

export default function Play() {
  const [copied, setCopied] = useState('')
  useEffect(() => { document.title = '팀CA 게임존' }, [])
  const base = location.href.split('#')[0]
  const copy = async (g) => {
    const url = base + g.join
    try { await navigator.clipboard.writeText(url) } catch { prompt('참가 주소를 복사하세요', url); return }
    setCopied(g.id); setTimeout(() => setCopied(''), 1800)
  }
  return (
    <div className="play">
      <header className="play-head">
        <p className="play-kicker">팀CA</p>
        <h1>게임존</h1>
        <p className="play-sub">오늘 할 게임을 고르세요. 참가자는 빔 화면의 QR로 바로 들어와요.</p>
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
            <a className="play-go" href={g.host}>진행 시작하기</a>
            <div className="play-row">
              <a href={g.screen} target="_blank" rel="noreferrer">빔 화면 열기</a>
              <button type="button" onClick={() => copy(g)}>{copied === g.id ? '복사했어요 ✓' : '참가 링크'}</button>
              <a href={g.demo}>미리보기</a>
            </div>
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
