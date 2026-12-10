// 브레인 악셀 레이스 진행 데모 대본. 실제 서버 없이 화면 상태(rc_view 응답 모양)를 단계별로 만든다.
// 시각 값은 ms 오프셋으로 두고, 재생할 때 '지금' 기준 ISO 로 바꿔서 보낸다(RaceDemo.jsx).
import { BENEFITS } from './api'

const Q = [
  { topic: 'trend', q: "신조어 '스불재'의 뜻은?", opts: ['스타일이 불타는 재킷', '스스로 불러온 재앙', '스케줄 불가 재택근무', '스트레스 불러오는 재미'], answer: 1 },
  { topic: 'brain', q: '달리기 시합에서 2등을 제쳤어요. 지금 나는 몇 등일까요?', opts: ['1등', '2등', '3등', '꼴찌'], answer: 1 },
  { topic: 'trend', q: "'중꺾마'는 무슨 말의 줄임말일까요?", opts: ['중요한 건 꺾이지 않는 마음', '중간에 꺾어도 마무리', '중식은 꺾어 먹는 맛', '중년의 꺾인 마음'], answer: 0 },
  { topic: 'brain', q: '규칙을 찾아보세요. O, T, T, F, F, S, S, 다음 글자는?', opts: ['N', 'E', 'T', 'S'], answer: 1 },
]
const NQ = 10
const RACERS = { 1: ['하늘', '🐯'], 2: ['바다', '🐰'], 3: ['별님', '🦊'] }
const FANS = [['민지', 2], ['도윤', 2], ['서연', 2], ['지호', 1], ['하윤', 3], ['유나', 1], ['준서', 3]]

// 팀별 누적
const S = { 1: { pos: 0, time: 0, correct: 0 }, 2: { pos: 0, time: 0, correct: 0 }, 3: { pos: 0, time: 0, correct: 0 } }
let votes = { 1: 0, 2: 0, 3: 0 }, boost = { 1: 'none', 2: 'none', 3: 'none' }
let cheerId = 0

function teams({ submitted = {}, result = {}, colors = {} } = {}) {
  return [1, 2, 3].map((t) => ({
    team: t, name: RACERS[t][0], avatar: RACERS[t][1], color: colors[t] ?? null,
    pos: S[t].pos, time_ms: S[t].time, correct: S[t].correct,
    fans: FANS.filter((f) => f[1] === t).length, votes: votes[t], boost: boost[t],
    submitted: !!submitted[t], result: result[t] ?? null,
  }))
}
const cheers = (list) => list.map(([team, emoji]) => ({ id: ++cheerId, team, emoji }))
const question = (k, qi, reveal) => ({ idx: qi, ...Q[k], accel: qi === NQ - 1, answer: reveal ? Q[k].answer : null })
// 정답 공개 채점: [팀, 고른 보기, ms] → 정답자 빠른 순 +3/+2/+1(악셀 2배), 부스터 +1
function score(k, qi, picks) {
  const accel = qi === NQ - 1, res = {}
  let n = 0
  ;[...picks].sort((a, b) => (b[1] === Q[k].answer) - (a[1] === Q[k].answer) || a[2] - b[2]).forEach(([t, c, ms]) => {
    const ok = c === Q[k].answer
    let gain = ok ? Math.max(0, 3 - n++) * (accel ? 2 : 1) : 0, b = false
    if (ok && boost[t] === 'armed') { gain += 1; b = true; boost[t] = 'used' }
    S[t].pos += gain; if (ok) { S[t].time += ms; S[t].correct++ }
    res[t] = { choice: c, correct: ok, ms, gain, boost: b }
  })
  return res
}
const me = (choices = {}, extra = {}) => ({
  r1: { role: 'racer', team: 2, name: '바다', avatar: '🐰', choice: choices[2] ?? null },
  f1: { role: 'fan', team: 1, name: '지호', boosted: extra.boosted ?? false },
})

export function buildSteps() {
  const steps = []
  const base = { nq: NQ, limit_sec: 15, ranks: [], cook_order: [], flash: {}, fan_names: null, cheers: [] }
  const push = (chapter, title, host, player, dur, view, mes = me()) => steps.push({ chapter, title, host, player, dur, view: { ...base, ...view }, mes })

  // 1. 입장
  push('입장', '대표 3명 · 참관 팀원 입장', '팀별 인증번호(4자리)를 대표에게 알려 줘요. 참관 팀원은 빔 화면 QR로 바로 들어와요.',
    '대표: 인증번호 → 이름 → 아바타 선택. 참관: 이름 → 응원할 팀 선택.', 6000,
    { phase: 'lobby', qi: -1, teams: teams(), fan_names: FANS.map(([name, team]) => ({ name, team })), phase_at: 0 })
  votes = { 1: 1, 2: 3, 3: 0 }; boost[2] = 'armed'
  push('입장', '응원 부스터 발동!', '같은 팀 참관자 3명이 부스터를 누르면 빔에 발동 연출이 떠요.',
    '2팀 응원단 3명이 투표 완료 → 2팀 대표가 다음에 맞히면 +1칸.', 5000,
    { phase: 'lobby', qi: -1, teams: teams(), fan_names: FANS.map(([name, team]) => ({ name, team })), flash: { team: 2, at: 'boost1' } }, me({}, { boosted: true }))

  // 2. 문제 1
  push('레이스', '1번 문제 공개 · 3초 준비', "진행자가 [1번 문제 시작]을 누르면 빔과 폰에 문제가 동시에 떠요. 3초 뒤 보기가 열려요.",
    '준비 시간 동안 문제를 읽어요. 제한 시간은 15초.', 4500,
    { phase: 'q', qi: 0, q_started_at: 3000, question: question(0, 0), teams: teams() }, me({}, { boosted: true }))
  push('레이스', '대표들이 답을 고르는 중', '빔에는 누가 냈는지만(✓) 보여요. 정답은 아직 비밀.',
    '2팀 대표는 2번을 골랐어요. 참관 팀원은 폰에서 응원 이모지를 보내요.', 6000,
    { phase: 'q', qi: 0, q_started_at: -4000, question: question(0, 0), teams: teams({ submitted: { 1: 1, 2: 1 } }),
      cheers: cheers([[2, '🔥'], [1, '👏'], [2, '🚀'], [3, '💪'], [2, '❤️'], [1, '🔥']]) }, me({ 2: 1 }, { boosted: true }))
  let r = score(0, 0, [[2, 1, 1800], [1, 1, 2600], [3, 2, 4100]])
  push('레이스', '정답 공개 → 아바타 전진', '정답자 중 빨리 누른 순서대로 +3 / +2 / +1칸. 2팀은 부스터 +1칸이 붙었어요.',
    '대표 폰에 몇 칸 갔는지, 몇 초 만에 맞혔는지 떠요.', 6500,
    { phase: 'answer', qi: 0, question: question(0, 0, true), teams: teams({ result: r }) }, me({ 2: 1 }, { boosted: true }))

  // 3. 문제 2
  push('레이스', '2번 문제 · 착각 유도 퍼즐', "주제는 '트렌드 세터'(신조어·밈·히트 상품)와 '브레인 악셀'(규칙 찾기·착각 유도) 두 가지.",
    '숫자 맞히기 없이 전부 4지선다예요.', 5500,
    { phase: 'q', qi: 1, q_started_at: -5000, question: question(1, 1), teams: teams({ submitted: { 1: 1, 2: 1, 3: 1 } }),
      cheers: cheers([[1, '😂'], [3, '👏'], [3, '🔥'], [1, '💪']]) }, me({ 2: 1 }, { boosted: true }))
  r = score(1, 1, [[3, 1, 2200], [1, 0, 1500], [2, 1, 3300]])
  push('레이스', '2번 정답 공개', '빨리 눌러도 틀리면 0칸. 3팀이 치고 나왔어요.',
    "1팀 대표는 '1등'을 눌러서 오답.", 6000,
    { phase: 'answer', qi: 1, question: question(1, 1, true), teams: teams({ result: r }) }, me({ 2: 1 }, { boosted: true }))

  // 3~9번은 건너뛴 상태
  const mid = { 1: [15, 18300, 5], 2: [11, 21800, 5], 3: [10, 17900, 5] }
  for (const t of [1, 2, 3]) { S[t].pos += mid[t][0]; S[t].time += mid[t][1]; S[t].correct += mid[t][2] }
  r = score(2, 8, [[1, 0, 1900], [2, 0, 2500], [3, 2, 3000]])
  push('레이스', '… 3~9번 문제 진행 …', '같은 방식으로 9번까지. 진행 실수가 있으면 [이전] 버튼으로 한 단계 되돌릴 수 있어요.',
    '1팀이 앞서 있어요. 마지막 문제에서 뒤집을 수 있을까요?', 6000,
    { phase: 'answer', qi: 8, question: question(2, 8, true), teams: teams({ result: r }) }, me({ 2: 0 }, { boosted: true }))

  // 4. 악셀 문제
  push('레이스', '🔥 마지막 악셀 문제 (칸 수 2배)', '마지막 문제는 +6 / +4 / +2칸. 역전 기회!',
    '빔에 "악셀 문제 · 2배" 표시.', 5500,
    { phase: 'q', qi: 9, q_started_at: -6000, question: question(3, 9), teams: teams({ submitted: { 2: 1, 3: 1 } }),
      cheers: cheers([[1, '🚀'], [2, '🔥'], [3, '🔥'], [2, '👏'], [1, '❤️'], [3, '🚀'], [2, '💪']]) }, me({ 2: 1 }, { boosted: true }))
  r = score(3, 9, [[2, 1, 2900], [3, 3, 2100], [1, 1, 5200]])
  push('레이스', '악셀 문제 정답 공개', '2팀 +6칸, 1팀 +4칸! 2팀이 마지막에 역전했어요.',
    '동점이면 정답 시간 합이 짧은 팀이 위예요.', 7000,
    { phase: 'answer', qi: 9, question: question(3, 9, true), teams: teams({ result: r }) }, me({ 2: 1 }, { boosted: true }))

  // 5. 최종 순위
  const ranks = [1, 2, 3].sort((a, b) => S[b].pos - S[a].pos || S[a].time - S[b].time)
  push('최종 순위', '3등 → 2등 → 1등 발표', '드럼 소리와 함께 3등부터 공개, 1등은 꽃가루·팡파르로 크게.',
    '대표·참관 폰에는 "빔 화면을 봐 주세요"가 떠요.', 12500,
    { phase: 'final', qi: 9, ranks, phase_at: 'final1', teams: teams() }, me({}, { boosted: true }))

  // 6. 혜택
  const C = {}
  push('혜택', '순위별 혜택 안내', `1등: ${BENEFITS[0].join(' · ')} / 2등: ${BENEFITS[1].join(' · ')} / 3등: ${BENEFITS[2].join(' · ')}`,
    '1등 대표 폰부터 드레스 코드 색을 골라요.', 6000,
    { phase: 'pick', qi: 9, ranks, teams: teams({ colors: { ...C } }) })
  C[ranks[0]] = 'red'
  push('혜택', `1등(${ranks[0]}팀)이 레드 선택`, '고른 색은 다음 사람 폰에서 사라져요.',
    `이제 2등(${ranks[1]}팀) 차례 — 옐로·그린 중에서 골라요.`, 4500,
    { phase: 'pick', qi: 9, ranks, teams: teams({ colors: { ...C } }) })
  C[ranks[1]] = 'green'; C[ranks[2]] = 'yellow'
  push('혜택', '2등 그린 → 3등은 남은 옐로', '3등은 남은 색 + 설거지·정리 미션 🧽',
    '1등 대표 폰에 "요리 대결 순서 정하기" 화면이 떠요.', 5000,
    { phase: 'pick', qi: 9, ranks, teams: teams({ colors: { ...C } }) })
  const order = [ranks[1], ranks[2], ranks[0]]
  push('혜택', '1등이 요리 대결 순서 확정', '1등 대표가 1·2·3팀 순서를 버튼으로 정하고 [순서 확정] → 빔에 바로 표시.',
    `순서: ${order.map((t) => `${t}팀`).join(' → ')}`, 6000,
    { phase: 'pick', qi: 9, ranks, cook_order: order, teams: teams({ colors: { ...C } }) })
  push('혜택', '끝 · 수고하셨습니다', '진행자가 [끝내기]. 행사 후 [전체 초기화]로 이름을 지워요.', '', 6000,
    { phase: 'end', qi: 9, ranks, cook_order: order, teams: teams({ colors: { ...C } }) })
  return steps
}
