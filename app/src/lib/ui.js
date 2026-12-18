import { serverNow } from './clock'
// 5번째부터(투표 10명 등)는 보라·청록·분홍·주황·하늘·라임
export const OPT_COLORS = ['var(--c1)', 'var(--c2)', 'var(--c3)', 'var(--c4)', '#9b6bff', '#1fb5ad', '#ff6fb1', '#ff8a3d', '#4cc3ff', '#a8d84a']
const DARK = [false, false, true, true, false, false, false, true, true, true] // 앰버·초록 위엔 어두운 글자(대비 확보)

/** 선택지 목록: [표시글, 키, 배경, 어두운글자여부] */
export function options(q) {
  if (q.type === 'ox') return [['O', 'O', 'var(--o)', false], ['X', 'X', 'var(--x)', false]]
  if (q.type === 'num' || q.type === 'stop' || q.type === 'unique') return []
  // 보기 기호는 A·B·C·D (답이 숫자인 문제에서 1·2·3·4와 헷갈리지 않게)
  return q.opts.map((o, i) => [o, 'ABCDEFGHIJ'[i] ?? String(i + 1), OPT_COLORS[i % 10], DARK[i % 10]])
}

export const ERR = {
  BAD_IMAGE: '사진 파일만 올릴 수 있어요',
  NAME_TAKEN: '이미 누가 쓰고 있는 닉네임이에요. 다른 닉네임으로 들어와 주세요!',
  BAD_NAME: '닉네임을 1~12자로 적어 주세요',
  TOO_LATE: '시간이 지났어요',
  OWN_CAPTION: '내가 지은 제목에는 투표할 수 없어요',
  VOTE_OPEN: '투표가 시작돼서 이제 제목을 고칠 수 없어요',
  NOT_VOTE: '아직 투표 시간이 아니에요',
  BAD_TEXT: '제목을 1~30자로 써 주세요',
  NOT_OPEN: '지금은 답을 낼 수 없어요',
  NO_PLAYER: '다시 입장해 주세요',
  CARD_USED: '찬스 카드는 한 게임에 한 장만 쓸 수 있어요',
  CARD_NOT_NOW: '이 문제에서는 그 카드를 쓸 수 없어요',
  IMAGE_TOO_BIG: '사진이 너무 커요. 다른 사진을 골라 주세요',
  BAD_NEW_PIN: 'PIN은 4~12자리로 정해 주세요',
  ALREADY_IN_SET: '이미 지금 세트에 있는 문제예요',
  NOT_LOBBY: '게임이 시작된 뒤에는 닉네임을 바꿀 수 없어요',
  IN_QUESTION: '문제 푸는 중에는 닉네임을 못 바꿔요. 정답 공개 뒤에 다시 눌러 주세요',
  NO_PLAYER: '참가 기록을 못 찾았어요. 새로고침해 주세요',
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
  SONG_WAIT: '진행자가 노래를 틀면 그때부터 고를 수 있어요',
  EMPTY_SET: '저장할 문제가 없어요',
  SET_LOCKED_IN_GAME: '게임 중엔 문제 순서·구성을 바꿀 수 없어요. 새 게임(대기 단계)에서 바꿔 주세요',
  NO_SET: '저장한 세트를 찾지 못했어요. 목록을 새로 열어 주세요',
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
export const REVEAL_MS = 5000   // 기본 장면 길이(정답 5.5초 · TOP 5 4.5초 · 누적 7.5초는 SCENE_MS)
// startIso(서버의 단계 시작 시각)가 있으면 서버 시계 기준으로 계산해 모든 폰·빔이 같은 순간에 넘어간다
export function useRevealStep(key, steps = 3, each = REVEAL_MS, startIso = null) {
  // each: 숫자(장면마다 같은 길이) 또는 배열(장면별 길이, ms)
  const ends = Array.from({ length: steps }, (_, i) => (Array.isArray(each) ? each : []).slice(0, i + 1).reduce((a, b) => a + b, 0) || each * (i + 1))
  const at = (el) => { let k = 0; while (k < steps - 1 && el >= ends[k]) k++; return k }
  const sig = Array.isArray(each) ? each.join(',') : each
  const calc = () => {
    if (!startIso) return null
    return at(serverNow() - Date.parse(startIso))
  }
  const [step, setStep] = _us(() => calc() ?? 0)
  _ue(() => {
    if (startIso) {
      setStep(calc())
      const t = setInterval(() => setStep(calc()), 250)
      return () => clearInterval(t)
    }
    setStep(0)
    const ts = Array.from({ length: steps - 1 }, (_, i) => setTimeout(() => setStep(i + 1), ends[i]))
    return () => ts.forEach(clearTimeout)
  }, [key, startIso, steps, sig]) // eslint-disable-line
  return [step, setStep]
}

// 정답 공개 뒤 장면 순서(빔·폰 공통). 같은 서버 시각 기준이라 모두 같은 순간에 넘어간다.
//  ans 정답 → top 이번 문제 TOP 5 → total 누적 순위 → (절반 지점이면) mid 중간 순위 발표 → (다음이 새 코너면) corner 코너 소개
//  연습 마지막 문제 뒤: ans → bridge(본게임 시작, 첫 코너 소개 포함)
export const SCENE_MS = { cap: 12000, ans: 5500, top: 4500, total: 7500, mid: 10000, team: 8000, corner: 7000, bridge: 8000, x2: 6500 }
export function revealScenes(view) {
  const q = view.question
  if (!q) return ['ans']
  if (view.practice_done) return view.next_corner ? ['ans', 'bridge', 'corner'] : ['ans', 'bridge']
  // 순위(이번 문제 TOP 5 → 누적 순위)는 처음 3문제와 코너가 끝나는 문제, 올인 베팅에서만 보여 준다.
  // 문제가 많은 날 매번 순위를 넘기면 늘어지므로, 중간 문제는 정답만 보고 바로 다음으로.
  const board = (view.qno ?? 0) <= 3 || !!view.next_corner || q.is_bet || (view.qno != null && view.qno === view.qn)
  // 제목학원: 3등 → 2등 → 1등 공개(cap) 뒤 누적 순위
  const out = q.type === 'caption' ? (q.practice ? ['cap'] : ['cap', 'total']) : q.practice ? ['ans'] : q.type === 'poll' ? ['ans'] : board ? ['ans', 'top', 'total'] : ['ans']
  // 팀전이면 순위 장면 끝에 팀 순위를 크게 한 장 더(결국 팀 대결이니까 마지막에 강조)
  if (board && out.includes('total') && teamRank(view.roster ?? view.ranking)) out.push('team')
  if (view.mid_rank) out.push('mid')
  if (view.next_corner) out.push('corner')
  if (view.next_x2) out.push('x2')
  return out
}
export const scenesMs = (scenes) => scenes.slice(0, -1).map((k) => SCENE_MS[k])
// 정답 공개 장면 전체 길이(초): 진행자에게 '조금 기다렸다 누르세요' 안내용
export const scenesTotalSec = (scenes) => Math.round((scenes.slice(0, -1).reduce((a, k) => a + SCENE_MS[k], 0) + SCENE_MS[scenes[scenes.length - 1]]) / 1000)

// 코너 소개 문구: 코너 이름·유형으로 이모지와 한 줄 설명을 고른다
export function cornerInfo(c) {
  if (!c) return null
  const r = c.round ?? ''
  const [emoji, desc] = /시상/.test(r) ? ['🏆', '오늘의 상, 하나씩 공개합니다!']
    : /산타/.test(r) ? ['🎅', '최고의 산타, 최악의 산타를 뽑아요']
    : /요리/.test(r) ? ['🍳', '10점 만점으로 채점해요 · 우리 팀은 빠져요']
    : /그땐/.test(r) ? ['🎬', '올해 최고의 명장면 주인공은?']
    : /베팅/.test(r) ? ['🔥', '내 점수를 걸고 역전! 마지막 한 문제']
    : /연습/.test(r) ? ['✋', '점수 없이 방법만 익혀요']
    : /몸풀기/.test(r) ? ['🔥', '가볍게 몸 풀어요 · 빨리 맞힐수록 높은 점수']
    : /머리 쓰기/.test(r) ? ['🧠', '이번엔 머리를 좀 써야 해요!']
    : c.music ? ['🎵', '노래가 나와요! 귀 기울여 주세요']
    : /발언/.test(r) ? ['🗨️', '이 말, 이 사진, 누구일까요?']
    : /연도/.test(r) ? ['📅', '이 사진, 언제 찍었을까요?']
    : c.type === 'caption' ? ['🖼️', '제목학원! 사진에 제목을 지어 주세요']
    : c.photo ? ['📸', '사진이 점점 드러나요 · 먼저 알아볼수록 고득점']
    : c.type === 'survey' ? ['🙋', '다수결! 가장 많은 사람이 고른 답이 정답']
    : c.type === 'minority' ? ['🤫', '소수결! 가장 적게 고른 답이 정답']
    : c.type === 'num' ? ['🔢', '숫자로 맞혀요 · 가장 가까운 사람이 정답']
    : c.type === 'stop' ? ['⏱️', '감으로 멈춰요 · 가장 가까운 사람이 정답']
    : c.type === 'unique' ? ['🎲', '아무도 안 겹친 가장 작은 숫자가 승리']
    : /두뇌/.test(r) ? ['🧠', '잘 생각해 보세요 · 함정 주의!']
    : /리더/.test(r) ? ['🔍', '우리 리더님, 얼마나 알고 계신가요?']
    : /TMI/.test(r) ? ['🤫', '서로 얼마나 알고 있나요?']
    : /단톡|채티/.test(r) ? ['💬', '우리 단톡방, 얼마나 알고 계신가요?']
    : /탐구/.test(r) ? ['🔍', '우리끼리, 얼마나 알고 계신가요?']
    : /부서|회사/.test(r) ? ['🏢', '우리끼리만 아는 문제']
    : /추억|학창|가요/.test(r) ? ['📼', '그때 그 시절로 돌아가 볼까요?']
    : /그때/.test(r) ? ['📺', '요즘 유행부터 그때 그 시절까지']
    : /요즘|트렌드|인물/.test(r) ? ['🔥', '요즘 감 테스트!']
    : /이모지/.test(r) ? ['😀', '이모지만 보고 맞혀요']
    : /과학/.test(r) ? ['🔬', '짧고 굵은 과학 상식']
    : /상식/.test(r) ? ['📚', '알쏭달쏭 상식 문제']
    : /예능|드라마/.test(r) ? ['📺', '예능·드라마 덕후 모여라']
    : ['🎯', '빨리 맞힐수록 높은 점수']
  const n = c.n ?? 1
  return { emoji, desc, round: r, n, count: c.type === 'poll' ? (/시상/.test(r) ? `${n}개 시상` : `투표 ${n}개`) : `${n}문제` }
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

/** 팀전: 닉네임 앞의 "1팀"·"2팀"으로 팀을 묶어 점수 합산. 팀이 2개 이상일 때만 배열, 아니면 null */
export function teamRank(rows) {
  const t = {}
  for (const p of rows ?? []) {
    const m = String(p.name).match(/^\s*(\d{1,2})\s*팀/)   // 'N팀 이름' (팀 리허설 가상 참가자도 포함)
    if (!m) continue
    const k = `${+m[1]}팀`
    t[k] ??= { name: k, score: 0, members: [] }
    t[k].score += p.score ?? 0
    t[k].members.push(String(p.name).replace(/^\s*\d{1,2}\s*팀\s*/, '') || p.name)
  }
  let out = Object.values(t)
  if (out.length < 2) return null
  // 인원 보정: 팀 인원이 다르면(예: 3·3·2) 가장 많은 팀 인원 기준으로 환산한다 → 2명 팀은 합계 × 1.5.
  // 결국 '팀원 평균'으로 순위를 매기는 것과 같아서, 한 명이 빠진 팀도 공정하게 겨룬다.
  const max = Math.max(...out.map((x) => x.members.length))
  for (const x of out) {
    x.raw = x.score; x.size = x.members.length
    x.mult = x.size < max ? max / x.size : 1
    if (x.mult !== 1) x.score = Math.round(x.raw * x.mult)
  }
  out = out.sort((a, b) => b.score - a.score)
  out.forEach((x, i) => { x.rank = i > 0 && x.score === out[i - 1].score ? out[i - 1].rank : i + 1 })
  return out
}

/** 채점 투표: 보기가 전부 "N점"인 투표 → 점수 배열, 아니면 null */
// 시상식의 '퀴즈 대결 1등 팀' 순서: 투표가 아니라 팀 합산 순위를 보여 준다
export function isTeamAward(q) { return q?.type === 'poll' && !q.ref && /시상/.test(q.round ?? '') && /퀴즈/.test(q.q ?? '') }
// 시상 순서(앞에서 받은 비밀 투표 결과 공개)인지
export function isAward(q) { return !!q?.ref || isTeamAward(q) }

export function rateOf(q) {
  if (q?.type !== 'poll' || !(q.opts?.length >= 2)) return null
  const v = q.opts.map((o) => String(o).match(/^\s*(\d+)\s*점\s*$/)?.[1])
  return v.every(Boolean) ? v.map(Number) : null
}
/** 채점 투표 평균(소수 첫째 자리). 표가 없으면 null */
export function rateAvg(q, dist) {
  const v = rateOf(q); if (!v || !dist) return null
  let n = 0, s = 0
  dist.forEach((c, i) => { n += c ?? 0; s += (c ?? 0) * (v[i] ?? 0) })
  return n ? { avg: Math.round((s / n) * 10) / 10, n } : null
}
/** 닉네임·문제 글에서 "N팀" 뽑기 */
export const teamOf = (name) => { const m = String(name ?? '').match(/^\s*(\d{1,2})\s*팀/); return m ? `${+m[1]}팀` : null }
export const qTeam = (q) => { const m = String(q?.q ?? '').match(/(\d{1,2})\s*팀/); return m ? `${+m[1]}팀` : null }

/** 인원 보정 표시: 2명 팀이면 '×1.5' */
export const multTag = (t) => (t?.mult && t.mult !== 1 ? `×${+t.mult.toFixed(2)}` : '')
