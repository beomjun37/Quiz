// 그랑프리 진행 데모 대본. 서버 없이 화면 상태(rc_view 응답 모양)를 단계별로 만든다.
// 시각 값(lights_at·go_at·end_at)은 ms 오프셋으로 두고, 재생할 때 '지금' 기준으로 바꾼다(RaceDemo.jsx).
const RACERS = { 1: ['하늘', '🐯'], 2: ['바다', '🐰'], 3: ['별님', '🦊'] }
const FANS = [['민지', 2], ['도윤', 2], ['서연', 1], ['지호', 3], ['하윤', 1], ['유나', 3], ['준서', 2]]
let cheerId = 0
const cheers = (list) => list.map(([team, emoji]) => ({ id: ++cheerId, team, emoji }))
// 채팅: 화면에 흘릴 새 것(chats), 응원단 폰은 최근 6개(chat_recent)
let chatId = 0
const log = []
const chats = (list) => { const out = list.map(([team, name, body]) => ({ id: ++chatId, team, name, body })); log.push(...out); return { chats: out, chat_recent: log.slice(-6) } }

// points: { r1: [score, place, pts], ... } 팀별
const P = {
  r1: { 1: [812, 2, 2], 2: [727, 1, 3], 3: [1550, 3, 1] },
  r2: { 1: [148, 1, 3], 2: [128, 2, 2], 3: [111, 3, 1] },
  r3: { 1: [1, 3, 1], 2: [2, 2, 2], 3: [4, 1, 3] },   // 눈치 숫자: 이긴 판 숫자 합
  fin: { 1: [949928, 1, 6], 2: [929882, 2, 4], 3: [22, 3, 2] },   // 숫자야구: 1000000 - 횟수×10000 - 초 / 실패 = (S+B)×10+S
}
let BAN = {}   // 🍌 맞은 바나나 수(팀별)
function teams(done, extra = {}) {
  return [1, 2, 3].map((t) => {
    const points = {}
    done.forEach((s) => { const [score, place, pts] = P[s][t]; points[s] = { score, place, pts } })
    return {
      team: t, name: RACERS[t][0], avatar: RACERS[t][1], color: extra.colors?.[t] ?? null, slot: extra.slots?.[t] ?? null,
      fans: FANS.filter((f) => f[1] === t).length,
      total: Object.values(points).reduce((a, p) => a + p.pts, 0) - (BAN[t] ?? 0), bananas: BAN[t] ?? 0, points,
      runs: extra.runs?.[t] ?? [], tele: extra.tele?.[t] ?? null, bb: extra.bb?.[t] ?? null, fan_taps: extra.fan?.[t]?.[0] ?? null, fan_active: extra.fan?.[t]?.[1] ?? null,
    }
  })
}
// 🔮 응원단 예측(대본): 라운드별 인원과 민지(응원단 폰)의 예측. 맞힌 라운드 점수 r1·r2 +1, fin +2
const PREDS = { r1: { 1: 3, 2: 3, 3: 1 }, r2: { 1: 4, 2: 2, 3: 1 }, r3: { 1: 2, 2: 3, 3: 2 }, fin: { 1: 3, 2: 3, 3: 1 } }
const MYPRED = { r1: 2, r2: 1, r3: 2, fin: 1 }
const HIT = { r1: 1, r2: 1, r3: 0, fin: 2 }
const run = (a, val, foul = false, pts = null) => ({ a, val, done: true, foul, pts })
const me = (taps = 0) => ({
  r1: { role: 'racer', team: 1, name: '하늘', avatar: '🐯' },
  f1: { role: 'fan', team: 2, name: '민지', taps },
})

export function buildSteps() {
  const S = []
  const base = { chat_on: true, chats: [], chat_recent: [], attempt: 0, ranks: [], cook_order: [], fan_names: null, cheers: [], lights_at: null, go_at: null, end_at: null }
  const push = (chapter, title, host, player, dur, view, mes = me()) => {
    const v = { ...base, chat_recent: log.slice(-6), ...view }
    if (v.stage) v.preds = PREDS[v.stage]
    const done = Object.keys(v.teams?.[0]?.points ?? {})
    const m = { ...mes, f1: { ...mes.f1, pred: v.stage ? MYPRED[v.stage] : null, pred_pts: done.reduce((a, k) => a + (HIT[k] ?? 0), 0) } }
    if (['result', 'podium', 'pick', 'end'].includes(v.phase) && done.length) v.pred_top = [{ name: '민지', team: 2, pts: m.f1.pred_pts }, { name: '서연', team: 1, pts: Math.max(0, m.f1.pred_pts - 1) }, { name: '지호', team: 3, pts: Math.max(0, m.f1.pred_pts - 2) }].filter((x) => x.pts > 0)
    S.push({ chapter, title, host, player, dur, view: v, mes: m })
  }

  // ── 입장 ──
  push('입장', '스타팅 그리드', '단톡방에 링크를 올려요. 드라이버 3명은 인증번호로, 응원단은 링크로 바로 들어와요.',
    '드라이버: 인증번호 → 이름 → 헬멧(아바타). 응원단: 이름 → 응원할 팀 → 💬 채팅은 모두의 폰에 흘러가요.', 6000,
    { phase: 'lobby', stage: null, teams: teams([]), fan_names: FANS.map(([name, team]) => ({ name, team })),
      ...chats([[2, '민지', '바다 가즈아!!'], [1, '서연', '1팀 우승 각 ㅋㅋ'], [3, '지호', '별님 믿는다']]) })

  // ── R1 스타트 신호 ──
  push('R1 스타트 신호', 'ROUND 1 · 스타트 신호', '큰 빨간불 5개가 1초에 하나씩 켜지고, 5개가 다 켜진 뒤 랜덤한 순간에 한꺼번에 꺼져요. 응원단은 이때 🔮 1등을 예측해요.',
    '불이 다 꺼지는 순간 폰 화면 아무 데나 탭! 꺼지기 전에 누르면 부정출발이에요.', 5000, { phase: 'intro', stage: 'r1', teams: teams([]) })
  push('R1 스타트 신호', '출발 1 · 빨간불…', '불이 하나씩: 🔴 → 🔴🔴 → … → 🔴🔴🔴🔴🔴. 화면에 "빨간불 3/5"처럼 몇 개 켜졌는지도 나와요. 숨죽이는 순간!',
    '반응 시간은 폰이 직접 재서 통신 속도와 상관없이 공정해요.', 8500,
    { phase: 'play', stage: 'r1', attempt: 1, lights_at: 1200, go_at: 6600, end_at: 9600, teams: teams([]) })
  push('R1 스타트 신호', '출발 1 · 기록 공개', '3명의 반응 시간이 바로 떠요. 제일 빠른 기록은 보라색!',
    '3번 출발해서 합이 짧은 순서로 순위가 정해져요.', 5000,
    { phase: 'play', stage: 'r1', attempt: 1, lights_at: -8000, go_at: -2500, end_at: 500,
      teams: teams([], { runs: { 1: [run(1, 268)], 2: [run(1, 231)], 3: [run(1, 0, true)] } }), cheers: cheers([[2, '🔥'], [3, '😂'], [1, '👏']]), ...chats([[3, '유나', '부정출발 ㅋㅋㅋㅋㅋ'], [2, '도윤', '0.231 실화냐']]) })
  push('R1 스타트 신호', 'ROUND 1 결과', '아래 순위부터 한 줄씩 공개되고, 포인트가 왼쪽 타이밍 타워에 더해져요.',
    '1등 3점 · 2등 2점 · 3등 1점.', 6000, { phase: 'result', stage: 'r1', attempt: 3, teams: teams(['r1']) })

  // ── R2 풀악셀 ──
  push('R2 풀악셀', 'ROUND 2 · 풀악셀', '10초 동안 미친 듯이 연타! 응원단 연타가 슬립스트림으로 더해져요.',
    '응원단 폰에도 큰 TAP 버튼이 떠요.', 4500, { phase: 'intro', stage: 'r2', teams: teams(['r1']) })
  push('R2 풀악셀', '3 · 2 · 1 …', '카운트다운이 끝나면 엔진 소리와 함께 출발!', '', 3500,
    { phase: 'play', stage: 'r2', attempt: 1, go_at: 3200, end_at: 13200, teams: teams(['r1'], { runs: { 1: [run(1, 0)], 2: [run(1, 0)], 3: [run(1, 0)] }, fan: { 1: [0, 0], 2: [0, 0], 3: [0, 0] } }) })
  push('R2 풀악셀', '접전!', '트랙의 차가 연타만큼 달려요. 대표 연타 + 응원단 평균 연타의 절반.',
    '응원단도 우리 팀 차를 밀어 주려고 연타 중!', 3500,
    { phase: 'play', stage: 'r2', attempt: 1, go_at: -3000, end_at: 7000, teams: teams(['r1'], { runs: { 1: [run(1, 41)], 2: [run(1, 44)], 3: [run(1, 33)] }, fan: { 1: [26, 2], 2: [36, 3], 3: [20, 2] } }) }, me(26))
  push('R2 풀악셀', '막판 스퍼트', '1팀이 응원단 힘으로 치고 나가요!', '', 3500,
    { phase: 'play', stage: 'r2', attempt: 1, go_at: -7000, end_at: 3000, teams: teams(['r1'], { runs: { 1: [run(1, 92)], 2: [run(1, 85)], 3: [run(1, 70)] }, fan: { 1: [58, 2], 2: [78, 3], 3: [44, 2] } }), ...chats([[1, '하윤', '손가락 불난다🔥'], [2, '민지', '더 빨리!!!']]) }, me(58))
  push('R2 풀악셀', 'FINISH', '10초 끝! 거리 = 대표 연타 + 응원단 슬립스트림.', '', 4500,
    { phase: 'play', stage: 'r2', attempt: 1, go_at: -11000, end_at: -1000, teams: teams(['r1'], { runs: { 1: [run(1, 128)], 2: [run(1, 110)], 3: [run(1, 96)] }, fan: { 1: [80, 2], 2: [108, 3], 3: [60, 2] } }) }, me(70))
  push('R2 풀악셀', 'ROUND 2 결과', '1팀 1위! 연타왕·응원 MVP 이름도 불러 줘요.', '', 6000,
    { phase: 'result', stage: 'r2', attempt: 1, teams: teams(['r1', 'r2']), mvp: { name: '민지', team: 2, n: 41 } })
  push('R2 풀악셀', '🍌 꼴찌 역전 찬스', '라운드가 끝나면 꼴찌 팀은 1등에게 바나나를 한 번 던질 수 있어요(-1점). 우리 팀 누구든 버튼 하나!',
    '꼴찌 3팀 폰에 [🍌 바나나 던지기!] 버튼이 떠요. 다른 팀은 \'만지작…\' 을 보며 조마조마.', 5000,
    { phase: 'result', stage: 'r2', attempt: 1, teams: teams(['r1', 'r2']), mvp: { name: '민지', team: 2, n: 41 }, banana_from: 3, banana_to: 1,
      ...chats([[3, '지호', '던져!! 던져!!'], [1, '서연', '안돼ㅠㅠㅠ']]) })
  BAN = { 1: 1 }
  push('R2 풀악셀', '🍌 미끄덩!', '바나나가 날아가면 모든 폰에 1팀 차가 빙글빙글 + 띠로리~ 1팀 -1점.', '', 5000,
    { phase: 'result', stage: 'r2', attempt: 1, teams: teams(['r1', 'r2']), mvp: { name: '민지', team: 2, n: 41 }, banana: { from: 3, to: 1, name: '지호', at: 'b1' },
      ...chats([[3, '유나', 'ㅋㅋㅋㅋㅋㅋ 미끄덩']]) })

  // ── R3 눈치 숫자 ──  1판: 1팀 5 · 2팀 5 · 3팀 4 → 5끼리 겹쳐 무효, 3팀 4로 승리
  const tele = (m) => ({ ...me(), f1: { ...me().f1, tele: m } })
  push('R3 눈치 숫자', 'ROUND 3 · 눈치 숫자', '1~5 중 숫자 하나를 몰래 골라요. 남과 겹치면 무효! 안 겹친 숫자 중 가장 큰 숫자를 낸 사람만 그 숫자만큼 점수.',
    '다들 5를 낼 것 같으면… 4? 아니면 다들 4를 낼까? 진짜 머리싸움!', 6000, { phase: 'intro', stage: 'r3', teams: teams(['r1', 'r2']) })
  push('R3 눈치 숫자', '1판 · 몰래 고르기', '20초 동안 고르고, 시간 안에는 바꿀 수 있어요. 남이 뭘 골랐는지는 ✅만 보이고 숫자는 안 보여요.',
    '응원단은 🤝 텔레파시: 우리 대표가 낼 숫자를 같이 찍어요!', 8000,
    { phase: 'play', stage: 'r3', attempt: 1, go_at: -6000, end_at: 14000,
      teams: teams(['r1', 'r2'], { runs: { 1: [run(1, 5)], 2: [run(1, null)] }, tele: { 1: { n: 2, hit: null }, 2: { n: 3, hit: null }, 3: { n: 1, hit: null } } }),
      ...chats([[2, '민지', '바다 5 낸다 무조건'], [3, '지호', '별님 눈치 백단']]) }, tele(5))
  push('R3 눈치 숫자', '🥁 공개!', '셋 다 고르면 3초 뒤 한꺼번에 공개. 1팀·2팀이 둘 다 5 → 겹쳐서 무효! 3팀이 4로 승리 +4점.', '민지는 텔레파시 성공! 바다도 5를 냈어요.', 6500,
    { phase: 'play', stage: 'r3', attempt: 1, go_at: -21000, end_at: -1000,
      teams: teams(['r1', 'r2'], { runs: { 1: [run(1, 5)], 2: [run(1, 5)], 3: [run(1, 4)] }, tele: { 1: { n: 2, hit: 1 }, 2: { n: 3, hit: 2 }, 3: { n: 2, hit: 0 } } }),
      ...chats([[3, '지호', '눈치 백단 ㅋㅋ'], [1, '서연', '아 둘 다 5ㅋㅋㅋ'], [2, '준서', '겹침 미쳤다']]) }, tele(5))
  push('R3 눈치 숫자', 'ROUND 3 결과', '3판 합계로 순위. 4·2·1로 한 판씩 나눠 가졌지만 큰 숫자로 이긴 3팀이 1위!', '', 5500,
    { phase: 'result', stage: 'r3', attempt: 3, teams: teams(['r1', 'r2', 'r3'], { runs: {
      1: [run(1, 5, false, 0), run(2, 3, false, 0), run(3, 1, false, 1)],
      2: [run(1, 5, false, 0), run(2, 2, false, 2), run(3, 5, false, 0)],
      3: [run(1, 4, false, 4), run(2, 3, false, 0), run(3, 5, false, 0)] } }) })

  // ── 결승 숫자야구 ──  비밀 숫자 472
  const SECRET = '472'
  const sb = (g) => [...g].reduce(([s, b], d, i) => (SECRET[i] === d ? [s + 1, b] : SECRET.includes(d) ? [s, b + 1] : [s, b]), [0, 0])
  const G = (list, hide = false) => list.map((g, i) => { const [s, b] = sb(g); return { n: i + 1, g: hide ? null : g, s, b } })
  const B1 = ['123', '456', '784', '472']
  const B2 = ['159', '234', '428', '342', '462', '412', '472']
  const B3 = ['987', '765', '612', '371', '573', '479']
  // 경기 중: 1팀 대표(하늘) 폰은 자기 숫자만, 나머지는 ●●● + 힌트
  const live = (n1, n2, n3) => ({ 1: G(B1.slice(0, n1)), 2: G(B2.slice(0, n2), true), 3: G(B3.slice(0, n3), true) })
  push('결승 숫자야구', 'FINAL · 숫자야구 (포인트 2배)', '비밀 숫자 3자리(1~9, 서로 다른 숫자)를 맞혀요. S는 숫자·자리 다 맞음, B는 숫자만 맞음. 적은 횟수로 맞힌 팀이 우승!',
    '2팀이 2점 앞선 상황. 결승 2배로 뒤집힐 수 있어요!', 6000, { phase: 'intro', stage: 'fin', teams: teams(['r1', 'r2', 'r3']) })
  push('결승 숫자야구', '추리 시작!', '드라이버는 키패드로 숫자를 던지고, 메모판에 ✕·○를 칠하며 추리해요. 응원단 폰에는 팀별 힌트가 실시간으로!',
    '다른 팀 숫자는 ●●●로 가려져요(컨닝 방지). 끝나면 전부 공개!', 9000,
    { phase: 'play', stage: 'fin', attempt: 1, go_at: -40000, end_at: 140000, teams: teams(['r1', 'r2', 'r3'], { bb: live(2, 3, 3) }), ...chats([[2, '민지', '침착해 바다!!'], [1, '하윤', '4랑 7 들어간다!']]) })
  push('결승 숫자야구', '⚾ 홈런!', '1팀이 4번 만에 홈런! 2팀은 2S에서 한 끗 차이, 3팀도 2S까지 왔어요.', '"2S!" 뜰 때마다 응원단 비명 ㅋㅋ', 7000,
    { phase: 'play', stage: 'fin', attempt: 1, go_at: -100000, end_at: 80000,
      teams: teams(['r1', 'r2', 'r3'], { bb: live(4, 6, 6), runs: { 1: [run(1, 4, false, 72000)] } }), ...chats([[3, '유나', '2S 미쳤다ㅋㅋ'], [2, '준서', '하나만 바꿔!!']]) })
  push('결승 숫자야구', 'FINAL 결과 · 역전!', '드럼 소리와 함께 3위부터 공개. 정답 4 7 2! 1팀 4번 만에 홈런, 바나나 맞고도 포인트 2배로 역전 우승.', '', 10000,
    { phase: 'result', stage: 'fin', attempt: 1, bb_secret: '472',
      teams: teams(['r1', 'r2', 'r3', 'fin'], { bb: { 1: G(B1), 2: G(B2), 3: G(B3) }, runs: { 1: [run(1, 4, false, 72000)], 2: [run(1, 7, false, 118000)], 3: [run(1, 6, true)] } }),
      ...chats([[1, '하윤', '바나나 맞고 우승 실화냐']]) })

  // ── 시상 · 혜택 ──
  const ranks = [1, 2, 3]
  const all = ['r1', 'r2', 'r3', 'fin']
  push('시상 · 혜택', '🏆 CHAMPION', '3위 → 2위 → 챔피언. 우승은 꽃가루와 팡파르!', '', 12500, { phase: 'podium', stage: 'fin', ranks, teams: teams(all), ...chats([[1, '서연', '하늘 최고!!!'], [3, '유나', '다들 수고했어요👏']]) })
  push('시상 · 혜택', '순위대로 뽑기 · 1등 차례', '1등부터 자기 폰에서 드레스 코드 색과 요리 차례(1·2·3번째)를 함께 골라요.', '1등 차례: 무슨 색, 몇 번째로 할까?', 5000,
    { phase: 'pick', stage: 'fin', ranks, teams: teams(all) })
  push('시상 · 혜택', '1등: 레드 · 요리 3번째', '1등은 다른 팀 요리를 보고 마지막에 하겠다며 3번째를 골랐어요. 고른 색·차례는 다음 사람 폰에서 사라져요.', '이제 2등 차례!', 5500,
    { phase: 'pick', stage: 'fin', ranks, teams: teams(all, { colors: { 1: 'red' }, slots: { 1: 3 } }) })
  push('시상 · 혜택', '2등 그린 · 1번째 → 3등은 남은 것', '2등은 그린·1번째, 3등은 남은 옐로·2번째가 자동으로 정해져요. 3등은 마지막 설거지·정리 미션까지!', '요리 순서: 2팀 → 3팀 → 1팀', 6000,
    { phase: 'pick', stage: 'fin', ranks, cook_order: [2, 3, 1], teams: teams(all, { colors: { 1: 'red', 2: 'green', 3: 'yellow' }, slots: { 1: 3, 2: 1, 3: 2 } }) })
  push('시상 · 혜택', '🏁 끝', '수고하셨습니다! 행사 후 진행자 화면에서 전체 초기화.', '', 5000,
    { phase: 'end', stage: 'fin', ranks, cook_order: [2, 3, 1], teams: teams(all, { colors: { 1: 'red', 2: 'green', 3: 'yellow' }, slots: { 1: 3, 2: 1, 3: 2 } }) })
  return S
}
