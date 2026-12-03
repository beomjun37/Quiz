import { serverNow } from './clock'
export const OPT_COLORS = ['var(--c1)', 'var(--c2)', 'var(--c3)', 'var(--c4)']
const DARK = [false, false, true, true] // 앰버·초록 위엔 어두운 글자(대비 확보)

/** 선택지 목록: [표시글, 키, 배경, 어두운글자여부] */
export function options(q) {
  if (q.type === 'ox') return [['O', 'O', 'var(--o)', false], ['X', 'X', 'var(--x)', false]]
  if (q.type === 'num' || q.type === 'stop' || q.type === 'unique') return []
  // 보기 기호는 A·B·C·D (답이 숫자인 문제에서 1·2·3·4와 헷갈리지 않게)
  return q.opts.map((o, i) => [o, 'ABCD'[i] ?? String(i + 1), OPT_COLORS[i], DARK[i]])
}

export const ERR = {
  BAD_IMAGE: '사진 파일만 올릴 수 있어요',
  NAME_TAKEN: '이미 있는 닉네임이에요. 다른 걸로 해볼까요?',
  BAD_NAME: '닉네임을 1~12자로 적어 주세요',
  TOO_LATE: '시간이 지났어요',
  NOT_OPEN: '지금은 답을 낼 수 없어요',
  NO_PLAYER: '다시 입장해 주세요',
  CARD_USED: '찬스 카드는 한 게임에 한 장만 쓸 수 있어요',
  CARD_NOT_NOW: '이 문제에서는 그 카드를 쓸 수 없어요',
  IMAGE_TOO_BIG: '사진이 너무 커요. 다른 사진을 골라 주세요',
  BAD_NEW_PIN: 'PIN은 4~12자리로 정해 주세요',
  ALREADY_IN_SET: '이미 지금 세트에 있는 문제예요',
  NOT_LOBBY: '게임이 시작된 뒤에는 닉네임을 바꿀 수 없어요',
  BAD_PIN: 'PIN이 틀렸어요',
  PIN_LOCKED: 'PIN을 여러 번 틀려서 5분 동안 잠겼어요',
  NO_SPARE: '바꿔 넣을 문제가 은행에 없어요. 건너뛰기를 써 주세요',
  NOT_REVEALED: '정답을 공개한 뒤에 쓸 수 있어요',
  TOO_EARLY: '보기가 나온 뒤에 골라 주세요',
  BAD_QUESTION: '문제 글과 유형을 확인해 주세요',
  DUP_QUESTION: '같은 문구의 사진 문제가 이미 있어요. 문구를 조금 바꿔 주세요 (예: 이 배우는 누구일까요?)',
  NO_CANDIDATE: '더 뽑을 사람이 없어요 (퀴즈 시상자와 이미 당첨된 사람은 빠져요)',
  NOT_DRAW: '추첨은 최종 순위 다음에 할 수 있어요',
  ONLY_IN_LOBBY: '문항은 시작 전(대기 단계)에만 바꿀 수 있어요',
}
export const errText = (m) => ERR[Object.keys(ERR).find((k) => m?.includes(k))] ?? (/fetch|network|load failed|timeout/i.test(m ?? '') ? '연결이 잠깐 끊겼어요. 다시 눌러 주세요' : '처리 중 문제가 생겼어요')

// 닉네임 주사위: 조합형은 어색해서, 회식 자리에서 웃길 만한 완성형만 골라 둔다(12자 이내).
const NICKS = [
  '검토해 보겠습니다', '긍정적으로 검토 중', '일단 킵하시죠', '다음 주에 다시 봅시다', 'ASAP 수신자',
  '참조로만 사는 사람', '회의록 안 읽은 자', '컨펌 대기 중', '읽씹 장인', '퇴근 5분 전',
  '월요병 말기', '연차 소진 장인', '주 52시간 수호자', '법카의 수호자', '점심 메뉴 결정권자',
  '칼퇴 요정', '오늘 안주 담당', '막차 사수대', '숙취는 내일의 몫', '소맥 비율 연구소장',
  '건배사 준비 안 함', '노래방 예약 담당', '오늘은 안 취함', '사실 정답 앎', '찍기의 신',
  '감으로 푸는 사람', 'PC방 고인물', '도토리 부자', '삐삐 세대 대표', '2002의 함성',
]
export const randomNick = (prev) => {
  let n
  do n = NICKS[Math.floor(Math.random() * NICKS.length)]; while (n === prev && NICKS.length > 1)
  return n
}

export const fmt = (n) => (n ?? 0).toLocaleString('ko-KR')

export const REACT_EMOJI = { clap: '👏', lol: '😂', beer: '🍺', fire: '🔥' }

// 가장 많이 고른 오답이 20% 이상이면 "오늘의 함정"
export function trap(q, dist) {
  if (!dist || q.answer == null) return null
  const total = dist.reduce((a, b) => a + b, 0)
  let best = -1
  dist.forEach((n, i) => { if (i !== q.answer && (best < 0 || n > dist[best])) best = i })
  if (best < 0 || total === 0 || dist[best] / total < 0.2) return null
  return { label: options(q)[best][0], n: dist[best] }
}

// 사진 연출 값: 'zoom', 'zoom@0.35,0.53'(확대 시작 위치), 'blur', 'pixel', 'silhouette'
export function revealOf(q) {
  const [mode = '', at] = String(q?.reveal ?? '').split('@')
  const [x, y] = (at ?? '0.5,0.5').split(',').map(Number)
  return { mode, x: Number.isFinite(x) ? x : 0.5, y: Number.isFinite(y) ? y : 0.5 }
}

// 노래 문제 media: 유튜브 링크면 영상 id 와 시작 초를 뽑는다(진행자 화면에서 바로 재생). 아니면 검색어.
export function parseYouTube(media) {
  const m = String(media ?? '').trim()
  const id = m.match(/(?:youtu\.be\/|youtube\.com\/(?:watch\?(?:.*&)?v=|shorts\/|embed\/|live\/))([A-Za-z0-9_-]{11})/)?.[1]
  if (!id) return null
  const ms = m.match(/[?&]t=(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?(?=&|$|#)/)
  const plain = m.match(/[?&](?:t|start)=(\d+)(?=&|$|#)/)?.[1]
  const t = plain ?? (ms && (ms[1] || ms[2] || ms[3]) ? (Number(ms[1] || 0) * 3600 + Number(ms[2] || 0) * 60 + Number(ms[3] || 0)) : 0)
  return { id, start: Number(t) || 0 }
}

// 정답 + 진행자가 추가로 인정한 보기
export const isCorrect = (q, i) => !isNear(q) && q?.answer != null && (i === q.answer || (q.alt ?? []).includes(i))

// 다음 단계(새 문제·정답 공개 등)로 넘어가면 맨 위로: 스크롤해 둔 위치 그대로면 문제와 보기가 한눈에 안 보인다
export function scrollToTop() {
  try {
    window.scrollTo({ top: 0, behavior: 'instant' })
    document.querySelectorAll('.skin-body, .sim-frame, .preview-phone').forEach((el) => { el.scrollTop = 0 })
  } catch { /* noop */ }
}

// 숫자 맞히기 표시: 12,345 + 단위(opts[0])
export const numLabel = (q, v) => (v == null ? '-' : q?.type === 'stop' ? `${(v / 1000).toFixed(2)}초` : `${Number(v).toLocaleString('ko-KR')}${q?.opts?.[0] ?? ''}`)
// 숫자 맞히기처럼 '가장 가까운 사람' 방식인 유형
export const isNear = (q) => q?.type === 'num' || q?.type === 'stop' || q?.type === 'unique'

// 정답 공개 뒤 장면 넘기기: 0 정답 → 1 이번 문제 TOP 5 → 2 누적 순위 (6초씩, 같은 문제면 유지)
import { useEffect as _ue, useState as _us } from 'react'
export const REVEAL_MS = 5000   // 정답 · 이번 문제 TOP 5 장면을 각각 5초씩
// startIso(서버의 단계 시작 시각)가 있으면 서버 시계 기준으로 계산해 모든 폰·빔이 같은 순간에 넘어간다
export function useRevealStep(key, steps = 3, each = REVEAL_MS, startIso = null) {
  const calc = () => {
    if (!startIso) return null
    const el = serverNow() - Date.parse(startIso)
    return Math.max(0, Math.min(steps - 1, Math.floor(el / each)))
  }
  const [step, setStep] = _us(() => calc() ?? 0)
  _ue(() => {
    if (startIso) {
      setStep(calc())
      const t = setInterval(() => setStep(calc()), 250)
      return () => clearInterval(t)
    }
    setStep(0)
    const ts = Array.from({ length: steps - 1 }, (_, i) => setTimeout(() => setStep(i + 1), each * (i + 1)))
    return () => ts.forEach(clearTimeout)
  }, [key, startIso, steps, each]) // eslint-disable-line
  return [step, setStep]
}

// 순위 모션: 처음엔 직전 순위 자리에서 시작해 지금 순위 자리로 미끄러져 간다(행 높이 기준 %)
export function useRankMotion(key) {
  const [moved, setMoved] = _us(false)
  _ue(() => { setMoved(false); const t = setTimeout(() => setMoved(true), 700); return () => clearTimeout(t) }, [key]) // eslint-disable-line
  const style = (p) => {
    const d = p.prev_rank ? Math.max(-6, Math.min(6, p.prev_rank - p.rank)) : 0
    return { transform: moved || !d ? 'none' : `translateY(${d * 100}%)`, transition: moved ? 'transform 1.4s cubic-bezier(0.16, 1, 0.3, 1)' : 'none', position: 'relative', zIndex: d > 0 ? 2 : 1 }
  }
  return { moved, style }
}

// 점수 올라가는 숫자: from → to 를 1.4초 동안
export function CountUp({ from, to, start = 700 }) {
  const [v, setV] = _us(from)
  _ue(() => {
    setV(from); let raf, t0
    const t = setTimeout(() => {
      const step = (ts) => { t0 ??= ts; const k = Math.min(1, (ts - t0) / 1400); setV(Math.round(from + (to - from) * (1 - Math.pow(1 - k, 3)))); if (k < 1) raf = requestAnimationFrame(step) }
      raf = requestAnimationFrame(step)
    }, start)
    return () => { clearTimeout(t); cancelAnimationFrame(raf) }
  }, [from, to]) // eslint-disable-line
  return v.toLocaleString('ko-KR')
}
